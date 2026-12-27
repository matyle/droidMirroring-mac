import Foundation
import Darwin

/// Delegate wireless authentication to the bundled Android platform tools.
public actor ADBWirelessClient {
  public enum WirelessError:Error,Sendable,Equatable {
    case timedOut, refused, unreachable, pairingInvalidCode, pairingSwitchFailed
    case connectUnverified, addressInvalid, adbMissing, adb(stderr:String)
  }
  private let adbBinary:URL
  public init(adbBinary:URL) {self.adbBinary=adbBinary}

  @discardableResult
  public func pair(host:String,port:Int,code:String) async throws -> String? {
    try validate(host,port)
    guard code.count==6,code.allSatisfy({$0.isASCII && $0.isNumber}) else {
      throw WirelessError.pairingInvalidCode
    }
    // Keep the pairing secret out of process listings, logs and error messages.
    let result=try await runAdb(["pair","\(host):\(port)"],input:code,timeout:14)
    let text=result.text.replacingOccurrences(of:code,with:"******")
    guard result.status==0,text.lowercased().contains("successfully paired to") else {
      throw Self.classify(text,pairing:true)
    }
    guard let marker=text.range(of:"guid=",options:.caseInsensitive) else {return nil}
    let guid=String(text[marker.upperBound...].prefix{!$0.isWhitespace && $0 != "]"})
    return guid.isEmpty ? nil:guid
  }

  // The CLI can report success for an offline transport. The UI must also
  // observe this exact phone in track-devices before reporting success.
  public func connect(host:String,port:Int) async throws {
    try validate(host,port)
    let result=try await runAdb(["connect","\(host):\(port)"],timeout:8)
    let text=result.text.lowercased()
    guard result.status==0,text.contains("connected to "),!text.contains("failed"),
          !text.contains("cannot"),!text.contains("disconnected") else {
      throw Self.classify(result.text,pairing:false)
    }
  }

  public func disconnect(host:String,port:Int) async throws {
    try validate(host,port)
    _=try await runAdb(["disconnect","\(host):\(port)"],timeout:5)
  }

  public func disconnectService(_ name:String) async throws {
    guard name.contains("._adb"),!name.hasPrefix("-"),!name.utf8.contains(0) else {throw WirelessError.addressInvalid}
    _=try await runAdb(["disconnect",name],timeout:5)
  }

  public func mdnsServices() async throws ->String {
    let result=try await runAdb(["mdns","services"],timeout:3)
    return result.status==0 ? result.text:""
  }

  private func validate(_ host:String,_ port:Int) throws {
    var ip=in_addr()
    guard !host.utf8.contains(0),inet_pton(AF_INET,host,&ip)==1,(1...65535).contains(port)
      else {throw WirelessError.addressInvalid}
  }

  struct AdbResult:Sendable {
    let status:Int32
    let text:String
  }

  func runAdb(_ args:[String],input:String?=nil,timeout:TimeInterval) async throws ->AdbResult {
    guard FileManager.default.isExecutableFile(atPath:adbBinary.path) else {throw WirelessError.adbMissing}
    try Task.checkCancellation()
    let process=Process()
    process.executableURL=adbBinary
    process.arguments=args
    let output=Pipe(), secret=Pipe()
    process.standardOutput=output
    process.standardError=output
    process.standardInput=secret
    // Install the exit notification before launching even a short-lived client.
    // waitUntilExit on a different worker can miss the original run loop wakeup.
    let (exits,report)=AsyncStream.makeStream(of:Int32.self)
    process.terminationHandler = { finished in
      report.yield(finished.terminationStatus)
      report.finish()
    }
    try process.run()
    _ = fcntl(secret.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    if let input {try? secret.fileHandleForWriting.write(contentsOf:Data((input+"\n").utf8))}
    try? secret.fileHandleForWriting.close()
    let gate = ProcessGate(process)
    let timer=Task.detached {
      do {try await Task.sleep(for:.seconds(timeout))} catch {return}
      gate.timeout()
    }
    defer { timer.cancel() }
    let response:AdbResult=await withTaskCancellationHandler {
      let data:Data=await withCheckedContinuation { continuation in
        DispatchQueue.global(qos:.userInitiated).async {
          continuation.resume(returning:output.fileHandleForReading.readDataToEndOfFile())
        }
      }
      var iterator=exits.makeAsyncIterator()
      let status=await iterator.next() ?? -1
      return AdbResult(status:status,text:String(decoding:data,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines))
    } onCancel: {
      gate.cancel()
    }
    try Task.checkCancellation()
    if gate.didTimeout {throw WirelessError.timedOut}
    return response
  }

  private final class ProcessGate: @unchecked Sendable {
    private let lock = NSLock()
    private let process: Process
    private var timedOut = false
    init(_ process: Process) { self.process = process }
    var didTimeout: Bool { lock.withLock { timedOut } }
    func timeout() {
      lock.withLock {
        if process.isRunning {
          timedOut = true
          process.terminate()
        }
      }
    }
    func cancel() {
      lock.withLock {
        if process.isRunning { process.terminate() }
      }
    }
  }

  static func classify(_ message:String,pairing:Bool)->WirelessError {
    let text=message.lowercased()
    if text.contains("no route") || text.contains("unreachable") || text.contains("not permitted") {return .unreachable}
    if text.contains("refused") {return .refused}
    if text.contains("timed out") || text.contains("timeout") {return .timedOut}
    if text.contains("wrong password") || text.contains("invalid pairing") {return .pairingInvalidCode}
    if text.contains("authenticate") || text.contains("not authorized") || text.contains("unverified") || text.contains("not trusted") {return .connectUnverified}
    if pairing {return .pairingSwitchFailed}
    return .adb(stderr:String(message.suffix(180)))
  }
}
