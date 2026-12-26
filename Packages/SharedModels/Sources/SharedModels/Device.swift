import Foundation

public struct Device: Identifiable, Hashable, Sendable, Codable {
  public enum Transport: String, Sendable, Codable { case usb, wifi, unknown }
  public enum State: String, Sendable, Codable { case online, offline, unauthorized, recovery }

  public let id: String              // adb serial
  public var model: String
  public var manufacturer: String
  public var androidSDK: Int
  public var transport: Transport
  public var state: State
  public var hardwareSerial: String? = nil
  public var marketName: String? = nil

  // Never combine phones based on their model alone.
  public var phoneID: String {
    if let serial = hardwareSerial, !serial.isEmpty, !["unknown","null","0123456789abcdef"].contains(serial.lowercased()) { return serial }
    return id
  }
  public var linkName: String { transport == .usb ? "USB" : "Wi-Fi" }
  public var displayTitle: String {
    if let marketName, !marketName.isEmpty {return marketName}
    return model.isEmpty ? id : model
  }

  public init(
    id: String,
    model: String = "",
    manufacturer: String = "",
    androidSDK: Int = 0,
    transport: Transport = .unknown,
    state: State = .offline
  ) {
    self.id = id
    self.model = model
    self.manufacturer = manufacturer
    self.androidSDK = androidSDK
    self.transport = transport
    self.state = state
  }
}

public extension Device {
  var isSamsung: Bool { manufacturer.lowercased() == "samsung" }
  var supportsFreeform: Bool { androidSDK >= 34 }
}
