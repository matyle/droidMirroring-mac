import Foundation
import Combine
import ADBKit
import SharedModels

@MainActor
public final class DeviceMonitor: ObservableObject {
  @Published public private(set) var devices: [Device] = []
  @Published public private(set) var lastError: String?

  private let adb: ADBClient
  private let adbBinary: URL?
  private var trackTask: Task<Void, Never>?
  /// Per-serial cache of SDK/manufacturer/model gathered via `getprop`. Skip
  /// re-querying every time host:track-devices pings us; props are static for
  /// the device's session.
  private var propsCache: [String: (sdk: Int, manufacturer: String, hardware: String, market: String)] = [:]
  private var lastServerStart = Date.distantPast

  public init(adb: ADBClient = ADBClient(), adbBinary: URL? = nil) {
    self.adb = adb
    self.adbBinary = adbBinary
  }

  public func start() {
    guard trackTask == nil else { return }
    trackTask = Task { [weak self] in
      await self?.restartServer()
      await self?.trackLoop()
    }
  }

  public func stop() {
    trackTask?.cancel()
    trackTask = nil
  }

  /// Runs `adb start-server` off the main thread, at most every 5 s. A no-op when
  /// the server is already up.
  private func restartServer() async {
    guard let binary = adbBinary, Date().timeIntervalSince(lastServerStart) > 5 else { return }
    lastServerStart = Date()
    let failure = await Task.detached { () -> String? in
      let process = Process()
      process.executableURL = binary
      process.arguments = ["start-server"]
      process.standardOutput = FileHandle.nullDevice
      process.standardError = FileHandle.nullDevice
      do {
        try process.run()
        process.waitUntilExit()
        return nil
      } catch {
        return "adb start-server: \(error)"
      }
    }.value
    if let failure { lastError = failure }
  }

  /// `host:track-devices` keeps the connection open and pushes a fresh device list
  /// every time the daemon's view changes (USB plug, Wi-Fi pair, auth change).
  private func trackLoop() async {
    while !Task.isCancelled {
      do {
        try await trackOnce()
      } catch {
        guard !Task.isCancelled else {return}
        lastError = "\(error)"
        // The adb server doesn't come back by itself after it exits or crashes
        // (it can crash when a USB phone drops), so start it again.
        await restartServer()
        try? await Task.sleep(nanoseconds: 1_500_000_000)
      }
    }
  }

  private func trackOnce() async throws {
    let conn = ADBConnection()
    defer {Task {await conn.close()}}
    try await conn.open()
    try await conn.sendCommand("host:track-devices-l")
    while !Task.isCancelled {
      let payload = try await conn.readLengthPrefixedString()
      let parsed = payload.split(separator: "\n").compactMap(ADBClient.parseDeviceLine)
      let onlineIDs = Set(parsed.filter { $0.state == .online }.map(\.id))
      propsCache = propsCache.filter {onlineIDs.contains($0.key)}
      let enriched = await enrich(parsed)
      guard !Task.isCancelled else {return}
      if devices != enriched {devices = enriched}
      if lastError != nil {lastError = nil}
    }
  }

  /// Kill any scrcpy server processes left over from a previous crash / hard
  /// quit of this app. Each leaked process holds a virtual display open on
  /// the device until reboot.
  public func sweepStaleScrcpyServers() async {
    let online = await MainActor.run { self.devices.filter { $0.state == .online } }
    for device in online {
      _ = try? await adb.shell(
        "pkill -f 'scrcpy.Server' || true; pkill -f 'scrcpy.CleanUp' || true",
        serial: device.id
      )
    }
  }

  /// Backfill SDK + manufacturer for each online device. `host:track-devices-l`
  /// only reports id/model/transport — Fusion gating needs the SDK level too.
  private func enrich(_ devices: [Device]) async -> [Device] {
    var result: [Device] = []
    for device in devices {
      if device.state != .online {
        result.append(device); continue
      }
      let cached = await MainActor.run { self.propsCache[device.id] }
      if let cached {
        var d = device
        d.androidSDK = cached.sdk
        d.manufacturer = cached.manufacturer
        d.hardwareSerial = cached.hardware
        d.marketName = cached.market
        result.append(d)
        continue
      }
      let props = (try? await adb.shell(
        "getprop ro.build.version.sdk; getprop ro.product.manufacturer; getprop ro.serialno; getprop ro.vendor.oplus.market.name; getprop ro.product.marketname",
        serial: device.id
      )) ?? ""
      let lines = props.split(separator: "\n", omittingEmptySubsequences:false).map {
        $0.trimmingCharacters(in: .whitespacesAndNewlines)
      }
      let sdk = lines.first.flatMap { Int($0) } ?? 0
      let manufacturer = lines.count > 1 ? lines[1] : ""
      var d = device
      d.androidSDK = sdk
      d.manufacturer = manufacturer
      let hardware = lines.count > 2 ? lines[2] : ""
      let market = lines.dropFirst(3).first(where:{!$0.isEmpty}) ?? ""
      d.hardwareSerial = hardware
      d.marketName = market
      if sdk > 0 && lines.count >= 3 {
        await MainActor.run {
          self.propsCache[device.id] = (sdk: sdk, manufacturer: manufacturer, hardware: hardware, market: market)
        }
      }
      result.append(d)
    }
    return result
  }
}
