import Foundation
import IOKit

/// What macOS itself sees on USB, independent of adb.
public enum USBPresence {
  /// Whether a USB device with this serial number is attached to the Mac. adb serials
  /// of USB phones are their USB serial numbers; a wireless serial (`ip:port`) never matches.
  public static func isAttached(serial: String) -> Bool {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator) == KERN_SUCCESS else {
      return false
    }
    defer { IOObjectRelease(iterator) }
    while case let service = IOIteratorNext(iterator), service != 0 {
      let value = IORegistryEntryCreateCFProperty(service, "USB Serial Number" as CFString, kCFAllocatorDefault, 0)?
        .takeRetainedValue() as? String
      IOObjectRelease(service)
      if value == serial { return true }
    }
    return false
  }
}
