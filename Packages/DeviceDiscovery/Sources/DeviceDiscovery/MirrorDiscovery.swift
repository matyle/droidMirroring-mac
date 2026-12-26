import Foundation
import SharedModels

/// Only automatic wireless sessions are eligible for cable recovery.
/// A cable is eligible for automatic use if its exact hardware serial matches
/// a previously trusted wireless route that is currently online.
public enum MirrorDiscovery {
  public static func candidate(
    routes:[Device], trusted:Set<String>, active:Set<String>, busy:Set<String>,
    stopped:Set<String>, attempted:Set<String>
  ) -> Device? {
    let online=routes.filter { $0.state == .online }
    let available=online.filter { route in
      let phone=route.phoneID
      guard !active.contains(phone), !busy.contains(phone), !stopped.contains(phone),
            !attempted.contains(route.id) else {return false}
      return trusted.contains(route.id) || (route.transport == .usb && route.id == phone &&
        online.contains { $0.phoneID == phone && trusted.contains($0.id) })
    }
    return available.first { $0.transport == .usb } ?? available.first
  }

  public static func recoveryCable(active:Device, automaticallySelected:Bool,
                                    routes:[Device], recording:Bool) -> Device? {
    guard automaticallySelected, !recording, active.transport == .wifi,
          active.state == .online else {return nil}
    return routes.first {
      $0.transport == .usb && $0.state == .online &&
      $0.phoneID == active.phoneID && $0.id == active.phoneID
    }
  }

  /// A disconnected cable or a transient adb offline state must not immediately
  /// release an active controller or forget a user's explicit stop.
  public static func requiresGrace(online:[Device], activeSerials:Set<String>, stopped:Set<String>) -> Bool {
    let ids=Set(online.map(\.id))
    let phones=Set(online.map(\.phoneID))
    return !activeSerials.isSubset(of:ids) || !stopped.isSubset(of:phones)
  }

  /// Filter on the phone so the Mac receives only numeric display IDs. Ordinary
  /// rotation is handled by scrcpy's stream metadata, not by relaunching the server.
  public static let displayIDQuery = #"cmd display get-displays | sed -nE 's/^[[:space:]]*Display id ([0-9]+):.*, type (INTERNAL|EXTERNAL),.*/\1/p'"#

  public static func requiresPanelCheck(_ response:String, current:Int?) -> Bool {
    let ids=Set(response.split(whereSeparator: \.isWhitespace).compactMap { Int($0) })
    return ids.count != 1 || current != ids.first
  }
}
