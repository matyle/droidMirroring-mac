import CryptoKit
import Foundation

/// Trusted paired Android Companion device record.
public struct TrustedCompanionPeer: Codable, Identifiable, Equatable, Sendable {
  public let deviceID: String
  public var name: String
  public let fingerprint: String
  public let sharedSecretHex: String
  public let pairedAt: Date
  public var id: String { deviceID }

  public init(
    deviceID: String,
    name: String,
    fingerprint: String,
    sharedSecretHex: String,
    pairedAt: Date = Date()
  ) {
    self.deviceID = deviceID
    self.name = name
    self.fingerprint = fingerprint
    self.sharedSecretHex = sharedSecretHex
    self.pairedAt = pairedAt
  }
}

/// Manages local ECDSA P-256 identity fingerprint and paired peer persistence.
public final class CompanionTrustStore: @unchecked Sendable {
  private let lock = NSLock()
  private let defaults: UserDefaults
  private let peersKey = "companion.trustedPeers.v1"
  private let identityKey = "companion.identityKey.v1"

  public init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
  }

  /// Stable SHA-256 hex fingerprint of this Mac's P-256 public key.
  public func localFingerprint() -> String {
    lock.withLock {
      let privateKey: P256.Signing.PrivateKey
      if let raw = defaults.data(forKey: identityKey),
         let restored = try? P256.Signing.PrivateKey(rawRepresentation: raw) {
        privateKey = restored
      } else {
        privateKey = P256.Signing.PrivateKey()
        defaults.set(privateKey.rawRepresentation, forKey: identityKey)
      }
      let digest = SHA256.hash(data: privateKey.publicKey.rawRepresentation)
      return digest.map { String(format: "%02x", $0) }.joined()
    }
  }

  public static func randomToken(byteCount: Int = 24) -> String {
    var bytes = [UInt8](repeating: 0, count: byteCount)
    _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
    return bytes.map { String(format: "%02x", $0) }.joined()
  }

  public func allPeers() -> [TrustedCompanionPeer] {
    lock.withLock { loadLocked() }
  }

  public func peer(for deviceID: String) -> TrustedCompanionPeer? {
    lock.withLock { loadLocked().first { $0.deviceID == deviceID } }
  }

  public func save(_ peer: TrustedCompanionPeer) {
    lock.withLock {
      var list = loadLocked().filter { $0.deviceID != peer.deviceID }
      list.append(peer)
      saveLocked(list)
    }
  }

  public func remove(deviceID: String) {
    lock.withLock {
      let list = loadLocked().filter { $0.deviceID != deviceID }
      saveLocked(list)
    }
  }

  private func loadLocked() -> [TrustedCompanionPeer] {
    guard let data = defaults.data(forKey: peersKey),
          let decoded = try? JSONDecoder().decode([TrustedCompanionPeer].self, from: data) else {
      return []
    }
    return decoded
  }

  private func saveLocked(_ peers: [TrustedCompanionPeer]) {
    if let data = try? JSONEncoder().encode(peers) {
      defaults.set(data, forKey: peersKey)
    }
  }
}
