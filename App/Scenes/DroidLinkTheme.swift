import SwiftUI
import AppKit

/// Centralized `Matte Sculpt × Graphite Cobalt` design tokens for open-source DroidMirroring macOS.
/// Shares the flat printed-plate geometry of KodaPad while giving DroidMirroring its own
/// cool anodized Graphite + Cobalt Blue (`#3B82F6` / `#1E5EFF`) open-source hardware identity.
enum DLTheme {
  private static func adaptive(dark: (CGFloat, CGFloat, CGFloat, CGFloat), light: (CGFloat, CGFloat, CGFloat, CGFloat)) -> Color {
    Color(nsColor: NSColor(name: nil) { appearance in
      let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
      let c = isDark ? dark : light
      return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: c.3)
    })
  }

  private static func hex(_ rgb: UInt32, alpha: CGFloat = 1.0) -> (CGFloat, CGFloat, CGFloat, CGFloat) {
    (
      CGFloat((rgb >> 16) & 0xFF) / 255.0,
      CGFloat((rgb >> 8) & 0xFF) / 255.0,
      CGFloat(rgb & 0xFF) / 255.0,
      alpha
    )
  }

  // MARK: Surfaces (Cool Anodized Graphite & Ceramic Slate)
  static let canvas        = adaptive(dark: hex(0x13161B), light: hex(0xECEFF3))
  static let sidebar       = adaptive(dark: hex(0x171A20), light: hex(0xE3E7EE))
  static let tile          = adaptive(dark: hex(0x1F232B), light: hex(0xFFFFFF))
  static let raised        = adaptive(dark: hex(0x2C323D), light: hex(0xEDF0F5))
  static let mute          = adaptive(dark: hex(0x434B59), light: hex(0xC7CFDB))
  static let hairline      = adaptive(dark: hex(0xFFFFFF, alpha: 0.09), light: hex(0x000000, alpha: 0.075))
  static let leader        = adaptive(dark: hex(0xFFFFFF, alpha: 0.13), light: hex(0x000000, alpha: 0.11))

  // MARK: Inverted Focal Tile (At most ONE per screen)
  static let inverse       = adaptive(dark: hex(0xF8FAFC), light: hex(0x151921))
  static let onInverse     = adaptive(dark: hex(0x141820), light: hex(0xFFFFFF))
  static let onInverse2    = adaptive(dark: hex(0x5E6778), light: hex(0x98A2B3))
  static let inverseRaised = adaptive(dark: hex(0xE6EAF0), light: hex(0x262D3A))

  // MARK: Ink
  static let ink           = adaptive(dark: hex(0xF8FAFC), light: hex(0x141820))
  static let ink2          = adaptive(dark: hex(0x9BA3B0), light: hex(0x606978))
  static let ink3          = adaptive(dark: hex(0x636C7A), light: hex(0x9099A8))

  // MARK: Signal Colors — Graphite Cobalt Primary Accent (Token alias preserved for shared views)
  static let scarlet       = adaptive(dark: hex(0x3B82F6), light: hex(0x1E5EFF))
  static let periwinkle    = adaptive(dark: hex(0x60A5FA), light: hex(0x2563EB))
  static let apricot       = adaptive(dark: hex(0xF2B968), light: hex(0xC27410))

  // MARK: Radii
  static let tileRadius: CGFloat = 22
  static let chipRadius: CGFloat = 10
}

// MARK: - Engraved Mono Data Label (Voice 2)

struct DLMonoLabel: View {
  let text: String
  var color: Color = DLTheme.ink2

  init(_ text: String, color: Color = DLTheme.ink2) {
    self.text = text
    self.color = color
  }

  var body: some View {
    Text(text.uppercased())
      .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
      .tracking(0.65)
      .foregroundStyle(color)
      .lineLimit(1)
  }
}

// MARK: - Compressed Heavy Numeral + Two-Line Stacked Unit Lockup (Voice 1)

struct DLNumeralLockup: View {
  let value: String
  let unitTop: String
  let unitBottom: String
  var size: CGFloat = 48
  var ink: Color = DLTheme.ink
  var unitInk: Color = DLTheme.ink2

  var body: some View {
    HStack(alignment: .lastTextBaseline, spacing: 6) {
      Text(value)
        .font(.system(size: size, weight: .heavy).width(.compressed))
        .monospacedDigit()
        .foregroundStyle(ink)
        .lineLimit(1)

      VStack(alignment: .leading, spacing: 1) {
        Text(unitTop.uppercased())
        Text(unitBottom.uppercased())
      }
      .font(.system(size: max(9.5, size * 0.21), weight: .heavy).width(.condensed))
      .tracking(0.4)
      .foregroundStyle(unitInk)
      .offset(y: -2)
    }
  }
}

// MARK: - Flat Printed Slate / Ceramic Tile Container

struct DLTile<Content: View>: View {
  var inverted: Bool = false
  var dashed: Bool = false
  var padding: CGFloat = 18
  @ViewBuilder let content: () -> Content
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    content()
      .padding(padding)
      .frame(maxWidth: .infinity, alignment: .topLeading)
      .background(
        RoundedRectangle(cornerRadius: DLTheme.tileRadius, style: .continuous)
          .fill(inverted ? DLTheme.inverse : DLTheme.tile)
      )
      .overlay {
        if dashed {
          RoundedRectangle(cornerRadius: DLTheme.tileRadius, style: .continuous)
            .strokeBorder(DLTheme.leader, style: StrokeStyle(lineWidth: 1.2, dash: [6, 5]))
        } else if scheme == .light && !inverted {
          RoundedRectangle(cornerRadius: DLTheme.tileRadius, style: .continuous)
            .strokeBorder(DLTheme.hairline, lineWidth: 0.5)
        }
      }
      .shadow(
        color: (scheme == .light && !inverted) ? .black.opacity(0.035) : .clear,
        radius: 10,
        y: 2
      )
  }
}

// MARK: - Matte Sculpt Leader Row (Label — Hairline — Value)

struct DLLeaderRow: View {
  var prefix: String? = nil
  let title: String
  let value: String
  var valueColor: Color = DLTheme.ink
  var action: (() -> Void)? = nil

  var body: some View {
    let row = HStack(spacing: 10) {
      if let prefix {
        Text(prefix)
          .font(.system(size: 11, weight: .medium, design: .monospaced))
          .foregroundStyle(DLTheme.ink2)
          .fixedSize()
      }
      Text(title)
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(DLTheme.ink)
        .lineLimit(1)
        .truncationMode(.middle)

      Rectangle()
        .fill(DLTheme.leader)
        .frame(minWidth: 18, maxHeight: 1)

      Text(value)
        .font(.system(size: 12, weight: .bold, design: .monospaced))
        .foregroundStyle(valueColor)
        .fixedSize()
    }
    .contentShape(Rectangle())

    if let action {
      Button(action: action) { row }.buttonStyle(.plain)
    } else {
      row
    }
  }
}

// MARK: - Tactile Buttons (Sculpted Cobalt Pill & Raised Key)

struct DLScarletPillStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 13, weight: .bold))
      .foregroundStyle(.white)
      .padding(.horizontal, 18)
      .frame(height: 38)
      .background(
        Capsule(style: .continuous)
          .fill(DLTheme.scarlet.opacity(configuration.isPressed ? 0.88 : 1.0))
          .shadow(color: Color(red: 0.14, green: 0.40, blue: 0.92).opacity(0.26), radius: 8, y: 4)
      )
      .overlay(
        Capsule(style: .continuous)
          .strokeBorder(.white.opacity(0.20), lineWidth: 0.75)
      )
      .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
      .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
  }
}

struct DLRaisedKeyStyle: ButtonStyle {
  var invertedHost: Bool = false
  var height: CGFloat = 36

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(invertedHost ? DLTheme.onInverse : DLTheme.ink)
      .padding(.horizontal, 13)
      .frame(height: height)
      .background(
        Capsule(style: .continuous)
          .fill((invertedHost ? DLTheme.inverseRaised : DLTheme.raised).opacity(configuration.isPressed ? 0.8 : 1.0))
      )
      .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
      .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
  }
}
