#!/usr/bin/env swift
// Generates the AppIcon.appiconset PNGs from scripts/icon-artwork.png.
//
// The artwork is a full-bleed 1024 px square whose corners outside its rounded shape are opaque
// white. Each PNG puts it on the macOS icon grid: an 824/1024 rounded square centred on a
// transparent canvas, clipped past those white corners, with a soft shadow below.
//
// Run:  swift scripts/generate-icon.swift
// Out:  App/Resources/Assets.xcassets/AppIcon.appiconset/icon_<px>.png

import AppKit
import CoreGraphics
import Foundation

let artworkURL = URL(fileURLWithPath: "scripts/icon-artwork.png")
let outDir = URL(fileURLWithPath: "App/Resources/Assets.xcassets/AppIcon.appiconset")

/// Share of the canvas the rounded square covers (Apple's macOS icon template).
let bodyScale: CGFloat = 824.0 / 1024.0
/// Corner radius as a share of the square's width. The artwork's own corner reaches 6.4% in
/// along the diagonal, so a circular corner needs at least 21.9% to cut all of its white.
let cornerScale: CGFloat = 0.235

guard let artwork = NSImage(contentsOf: artworkURL)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
  fatalError("cannot read \(artworkURL.path)")
}

func drawIcon(_ pixels: Int) -> Data? {
  let size = CGFloat(pixels)
  guard let ctx = CGContext(
    data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
  ) else { return nil }
  ctx.interpolationQuality = .high

  let side = size * bodyScale
  let body = CGRect(x: (size - side) / 2, y: (size - side) / 2, width: side, height: side)
  let shape = CGPath(roundedRect: body, cornerWidth: side * cornerScale, cornerHeight: side * cornerScale, transform: nil)

  ctx.saveGState()
  ctx.setShadow(offset: CGSize(width: 0, height: -size * 0.012), blur: size * 0.03, color: CGColor(gray: 0, alpha: 0.3))
  ctx.addPath(shape)
  ctx.setFillColor(CGColor(gray: 0, alpha: 1))
  ctx.fillPath()
  ctx.restoreGState()

  ctx.addPath(shape)
  ctx.clip()
  ctx.draw(artwork, in: body)

  guard let image = ctx.makeImage() else { return nil }
  return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
}

for px in [16, 32, 64, 128, 256, 512, 1024] {
  guard let data = drawIcon(px) else { fatalError("cannot render \(px) px") }
  let url = outDir.appendingPathComponent("icon_\(px).png")
  try data.write(to: url)
  print("wrote \(url.path)")
}
