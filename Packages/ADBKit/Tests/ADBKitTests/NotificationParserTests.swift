import XCTest
@testable import ADBKit

final class NotificationParserTests: XCTestCase {
  func test_parseDeliverable_extractsUserNotificationAndFiltersOngoingAndSystem() {
    let sample = """
      NotificationRecord(0x1234: pkg=com.whatsapp user=UserHandle{0} id=1 tag=null importance=4 key=0|com.whatsapp|1|null|10123: Notification(channel=msg))
        uid=10123 userId=0
        flags=0x10
        extras={
          android.title=String (Alice)
          android.text=SpannableString (See you at 6!)
        }
      NotificationRecord(0x5678: pkg=com.spotify.music user=UserHandle{0} id=2 tag=null importance=2 key=0|com.spotify.music|2|null|10200: Notification(channel=playback))
        flags=0x42
        extras={
          android.title=String (Now Playing)
          android.text=String (Track 1)
        }
      NotificationRecord(0x9abc: pkg=com.whatsapp user=UserHandle{0} id=3 tag=null importance=4 key=0|com.whatsapp|3|null|10123: Notification(channel=msg))
        flags=0x210
        extras={
          android.title=String (WhatsApp)
          android.text=String (2 new messages)
        }
      NotificationRecord(0xdef0: pkg=com.android.systemui user=UserHandle{0} id=4 tag=null importance=2 key=0|com.android.systemui|4|null|1000: Notification(channel=usb))
        flags=0x10
        extras={
          android.title=String (USB debugging connected)
          android.text=String (Tap to turn off)
        }
    """

    let all = NotificationParser.parse(sample)
    XCTAssertEqual(all.count, 4)

    let deliverable = NotificationParser.parseDeliverable(sample)
    XCTAssertEqual(deliverable.count, 1)
    XCTAssertEqual(deliverable[0].key, "0|com.whatsapp|1|null|10123")
    XCTAssertEqual(deliverable[0].packageName, "com.whatsapp")
    XCTAssertEqual(deliverable[0].title, "Alice")
    XCTAssertEqual(deliverable[0].text, "See you at 6!")
  }

  func test_parseDeliverable_fallsBackToBigTextWhenTextIsNull() {
    let sample = """
      NotificationRecord(0x1111: pkg=org.telegram.messenger user=UserHandle{0} id=9 tag=null key=0|org.telegram.messenger|9|null|10300: Notification())
        flags=0x10
        extras={
          android.title=String (Bob)
          android.text=null
          android.bigText=String (Long message body)
        }
    """

    let deliverable = NotificationParser.parseDeliverable(sample)
    XCTAssertEqual(deliverable.count, 1)
    XCTAssertEqual(deliverable[0].title, "Bob")
    XCTAssertEqual(deliverable[0].text, "Long message body")
  }

  func test_parseDeliverable_parsesInlineFlagsAndStopsBeforeHistory() {
    let sample = """
      Notification List:
        NotificationRecord(0x1: pkg=com.tencent.mm user=UserHandle{0} id=1 tag=null key=0|com.tencent.mm|1|null|10100: Notification(channel=msg flags=0x10))
          extras={
            android.title=String (WeChat)
            android.text=String (Hello)
          }
        NotificationRecord(0x2: pkg=com.tencent.mm user=UserHandle{0} id=2 tag=null key=0|com.tencent.mm|2|null|10100: Notification(channel=fg flags=0x42))
          extras={
            android.title=String (Running)
            android.text=String (Foreground)
          }
      Notification History:
        NotificationRecord(0x3: pkg=com.tencent.mm user=UserHandle{0} id=3 tag=null key=0|com.tencent.mm|3|null|10100: Notification(channel=msg flags=0x10))
          extras={
            android.title=String (Old)
            android.text=String (History)
          }
    """

    let deliverable = NotificationParser.parseDeliverable(sample)
    XCTAssertEqual(deliverable.count, 1)
    XCTAssertEqual(deliverable[0].title, "WeChat")
    XCTAssertEqual(deliverable[0].text, "Hello")
    // Verify fingerprint changes when message text updates on the same key.
    let updated = AndroidNotification(key: deliverable[0].key, packageName: deliverable[0].packageName, title: "WeChat", text: "New message")
    XCTAssertNotEqual(deliverable[0].contentFingerprint, updated.contentFingerprint)
  }
}
