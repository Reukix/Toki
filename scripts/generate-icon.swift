#!/usr/bin/env swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Masks Toki's Light & Dark source artworks into Apple HIG continuous superellipse squircles
// with subtle Dock elevation shadows & crisp hairline rims, packs AppIcon.icns, writes Light/Dark
// UI + Dock PNGs, and extracts a supersampled monochrome Menu Bar template silhouette directly
// from the chosen ghost-and-disc artwork.
//
// Usage: generate-icon.swift <light-source> <dark-source> <output-icns> <icons-output-dir>
guard CommandLine.arguments.count == 5 else {
    fputs("Usage: generate-icon.swift <light-source> <dark-source> <output-icns> <icons-output-dir>\n", stderr)
    exit(1)
}

let lightSourceURL = URL(fileURLWithPath: CommandLine.arguments[1])
let darkSourceURL  = URL(fileURLWithPath: CommandLine.arguments[2])
let outputICNS     = URL(fileURLWithPath: CommandLine.arguments[3])
let iconsOutDir    = URL(fileURLWithPath: CommandLine.arguments[4])

try FileManager.default.createDirectory(at: outputICNS.deletingLastPathComponent(), withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: iconsOutDir, withIntermediateDirectories: true)

func loadCGImage(at url: URL) -> CGImage {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        fputs("Error: could not load icon image at \(url.path)\n", stderr)
        exit(1)
    }
    return img
}

let lightSourceImage = loadCGImage(at: lightSourceURL)
let darkSourceImage  = loadCGImage(at: darkSourceURL)

/// Exact Apple HIG continuous superellipse squircle (`|x/a|^4.6 + |y/b|^4.6 = 1`).
func makeSquirclePath(in rect: CGRect) -> CGPath {
    let path = CGMutablePath()
    let cx = rect.midX
    let cy = rect.midY
    let a = rect.width / 2.0
    let b = rect.height / 2.0
    let exp = 2.0 / 4.6
    let steps = 200

    for i in 0...steps {
        let t = (Double(i) / Double(steps)) * (.pi * 2.0)
        let ct = cos(t)
        let st = sin(t)
        let x = cx + a * CGFloat(copysign(pow(abs(ct), exp), ct))
        let y = cy + b * CGFloat(copysign(pow(abs(st), exp), st))
        if i == 0 {
            path.move(to: CGPoint(x: x, y: y))
        } else {
            path.addLine(to: CGPoint(x: x, y: y))
        }
    }
    path.closeSubpath()
    return path
}

func encodePNG(_ image: CGImage) throws -> Data {
    let out = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "TokiIcon", code: 3)
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "TokiIcon", code: 4)
    }
    return out as Data
}

func renderMaskedIconPNGData(
    sourceImage: CGImage,
    pixelSize: Int,
    isDark: Bool,
    includeDockMargin: Bool
) throws -> Data {
    let size = CGFloat(pixelSize)
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
          let cg = CGContext(
              data: nil,
              width: pixelSize,
              height: pixelSize,
              bitsPerComponent: 8,
              bytesPerRow: 0,
              space: colorSpace,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          ) else {
        throw NSError(domain: "TokiIcon", code: 1)
    }

    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)
    cg.interpolationQuality = .high

    let margin = includeDockMargin ? size * 0.098 : size * 0.025
    let cardRect = CGRect(x: margin, y: margin, width: size - margin * 2, height: size - margin * 2)
    let squircle = makeSquirclePath(in: cardRect)

    // 1. Subtle macOS Dock elevation shadow
    if includeDockMargin {
        cg.saveGState()
        cg.setShadow(
            offset: CGSize(width: 0, height: -size * 0.018),
            blur: size * 0.042,
            color: CGColor(colorSpace: colorSpace, components: [0.0, 0.0, 0.0, isDark ? 0.44 : 0.22])!
        )
        cg.addPath(squircle)
        let fillComp: [CGFloat] = isDark ? [0.141, 0.145, 0.157, 1.0] : [1.0, 1.0, 1.0, 1.0]
        cg.setFillColor(CGColor(colorSpace: colorSpace, components: fillComp)!)
        cg.fillPath()
        cg.restoreGState()
    }

    // 2. Draw full-bleed artwork clipped inside exact Apple squircle
    cg.saveGState()
    cg.addPath(squircle)
    cg.clip()
    cg.draw(sourceImage, in: cardRect)

    // 3. Crisp hairline inner rim so white tiles stay defined on white UI and dark tiles on dark UI
    let rimInset = max(0.75, size * 0.004)
    let rimSquircle = makeSquirclePath(in: cardRect.insetBy(dx: rimInset, dy: rimInset))
    cg.addPath(rimSquircle)
    let rimComp: [CGFloat] = isDark
        ? [1.0, 1.0, 1.0, includeDockMargin ? 0.13 : 0.16]
        : [0.0, 0.0, 0.0, includeDockMargin ? 0.085 : 0.11]
    cg.setStrokeColor(CGColor(colorSpace: colorSpace, components: rimComp)!)
    cg.setLineWidth(max(1.0, size * (includeDockMargin ? 0.006 : 0.010)))
    cg.strokePath()
    cg.restoreGState()

    guard let image = cg.makeImage() else {
        throw NSError(domain: "TokiIcon", code: 2)
    }
    return try encodePNG(image)
}

/// Extracts a supersampled monochrome Menu Bar template icon (72x72 @3x Retina) directly from
/// the Dark Mode ghost-and-disc artwork:
/// - Solid 100% alpha deadpan ghost body
/// - Crisp 0% alpha transparent negative-space oval eyes
/// - Translucent ~42% alpha background disc crescent separated by a clean knockout gap
func renderMenuBarTemplatePNGData(from darkImage: CGImage, outSize: Int = 72) throws -> Data {
    let w = darkImage.width
    let h = darkImage.height
    guard let cs = CGColorSpace(name: CGColorSpace.sRGB) else {
        throw NSError(domain: "TokiIcon", code: 10)
    }
    var rgba = [UInt8](repeating: 0, count: w * h * 4)
    guard let srcCtx = CGContext(
        data: &rgba,
        width: w,
        height: h,
        bitsPerComponent: 8,
        bytesPerRow: w * 4,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw NSError(domain: "TokiIcon", code: 11)
    }
    srcCtx.draw(darkImage, in: CGRect(x: 0, y: 0, width: w, height: h))

    // Classify pixels into: ghost (cream), disc (persimmon orange), background/eyes (dark)
    var ghostMask = [UInt8](repeating: 0, count: w * h)
    var discMask  = [UInt8](repeating: 0, count: w * h)
    var minX = w, maxX = 0, minY = h, maxY = 0

    for y in 0..<h {
        for x in 0..<w {
            let i = y * w + x
            let p = i * 4
            let r = Int(rgba[p])
            let g = Int(rgba[p + 1])
            let b = Int(rgba[p + 2])
            let lum = (r * 299 + g * 587 + b * 114) / 1000
            let orangeSat = r - b

            // Cream ghost body: bright & low-to-moderate warmth (R~246, G~236, B~217 => lum~236, warmSat~29)
            if lum > 155 && orangeSat < 65 {
                let cov = min(255, max(0, (lum - 155) * 255 / 65))
                ghostMask[i] = UInt8(cov)
            } else if orangeSat >= 65 && r > 130 {
                // Warm golden crescent moon (R~244, G~206, B~105 => warmSat~139) or sun disc
                let cov = min(255, max(0, (orangeSat - 65) * 255 / 60))
                discMask[i] = UInt8(cov)
            }

            if ghostMask[i] > 24 || discMask[i] > 24 {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
    }

    // Compute a crisp ~28px knockout buffer around the solid ghost contour so the translucent
    // rear disc never bleeds into the ghost silhouette when scaled down to 16pt in the Menu Bar.
    // Note: flood-fill exterior + disc only (so interior eyes do NOT trigger the knockout halo,
    // keeping eye cutouts sharp and exact!).
    let haloRadius = max(12, Int(round(Double(max(w, h)) * 0.026)))
    var distFromGhost = [Int](repeating: haloRadius + 1, count: w * h)
    var q = [Int]()
    q.reserveCapacity(w * h / 3)
    for i in 0..<(w * h) {
        if ghostMask[i] >= 128 {
            distFromGhost[i] = 0
            q.append(i)
        }
    }
    var head = 0
    while head < q.count {
        let cur = q[head]
        head += 1
        let d = distFromGhost[cur]
        if d >= haloRadius { continue }
        let x = cur % w, y = cur / w
        let neighbors = [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]
        for (nx, ny) in neighbors where nx >= 0 && nx < w && ny >= 0 && ny < h {
            let ni = ny * w + nx
            if distFromGhost[ni] > d + 1 {
                distFromGhost[ni] = d + 1
                q.append(ni)
            }
        }
    }

    // Compose high-res monochrome alpha image (RGB=0, premultiplied alpha)
    var mono = [UInt8](repeating: 0, count: w * h * 4)
    for i in 0..<(w * h) {
        let gCov = Int(ghostMask[i])
        let dCov = Int(discMask[i])
        let alpha: Int
        if gCov > 0 {
            alpha = gCov
        } else if dCov > 0 && distFromGhost[i] >= haloRadius {
            // Subtle secondary alpha (~50%) for the rear crescent moon silhouette
            alpha = (dCov * 128) / 255
        } else {
            alpha = 0
        }
        mono[i * 4 + 3] = UInt8(alpha)
    }

    guard maxX > minX, maxY > minY,
          let hiCtx = CGContext(
              data: &mono,
              width: w,
              height: h,
              bitsPerComponent: 8,
              bytesPerRow: w * 4,
              space: cs,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          ),
          let fullMono = hiCtx.makeImage() else {
        throw NSError(domain: "TokiIcon", code: 12)
    }

    let pad = max(8, Int(Double(max(maxX - minX, maxY - minY)) * 0.04))
    let cx0 = max(0, minX - pad)
    let cy0 = max(0, minY - pad)
    let cw = min(w - cx0, maxX - minX + 1 + pad * 2)
    let ch = min(h - cy0, maxY - minY + 1 + pad * 2)
    guard let cropped = fullMono.cropping(to: CGRect(x: cx0, y: cy0, width: cw, height: ch)) else {
        throw NSError(domain: "TokiIcon", code: 13)
    }

    // Downsample cleanly into 72x72 (@3x Retina) with balanced optical margin
    guard let outCtx = CGContext(
        data: nil,
        width: outSize,
        height: outSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw NSError(domain: "TokiIcon", code: 14)
    }
    outCtx.setAllowsAntialiasing(true)
    outCtx.setShouldAntialias(true)
    outCtx.interpolationQuality = .high

    let s = CGFloat(outSize)
    let maxDim = s * 0.88
    let aspect = CGFloat(cropped.width) / CGFloat(cropped.height)
    let drawW = aspect >= 1 ? maxDim : maxDim * aspect
    let drawH = aspect >= 1 ? maxDim / aspect : maxDim
    let drawRect = CGRect(x: (s - drawW) / 2.0, y: (s - drawH) / 2.0, width: drawW, height: drawH)
    outCtx.draw(cropped, in: drawRect)

    guard let finalImg = outCtx.makeImage() else {
        throw NSError(domain: "TokiIcon", code: 15)
    }
    return try encodePNG(finalImg)
}

// 1. Pack AppIcon.icns (Light mode white-background squircle default)
let icnsEntries: [(String, Int)] = [
    ("icp4", 16),
    ("ic11", 32),
    ("icp5", 32),
    ("ic12", 64),
    ("ic07", 128),
    ("ic13", 256),
    ("ic08", 256),
    ("ic14", 512),
    ("ic09", 512),
    ("ic10", 1024)
]

var pngCache: [Int: Data] = [:]
var body = Data()

func appendUInt32BE(_ value: UInt32, to data: inout Data) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

for (osType, px) in icnsEntries {
    let png: Data
    if let cached = pngCache[px] {
        png = cached
    } else {
        png = try renderMaskedIconPNGData(sourceImage: lightSourceImage, pixelSize: px, isDark: false, includeDockMargin: true)
        pngCache[px] = png
    }
    body.append(contentsOf: osType.utf8)
    appendUInt32BE(UInt32(8 + png.count), to: &body)
    body.append(png)
}

var icns = Data()
icns.append(contentsOf: "icns".utf8)
appendUInt32BE(UInt32(8 + body.count), to: &icns)
icns.append(body)
try icns.write(to: outputICNS, options: .atomic)

// 2. Write Light & Dark compact UI glyphs (256px)
let lightUIPNG = try renderMaskedIconPNGData(sourceImage: lightSourceImage, pixelSize: 256, isDark: false, includeDockMargin: false)
let darkUIPNG  = try renderMaskedIconPNGData(sourceImage: darkSourceImage, pixelSize: 256, isDark: true, includeDockMargin: false)
try lightUIPNG.write(to: iconsOutDir.appendingPathComponent("toki-appicon-light.png"), options: .atomic)
try darkUIPNG.write(to: iconsOutDir.appendingPathComponent("toki-appicon-dark.png"), options: .atomic)

// 3. Write Light & Dark full Dock icons (512px) for dynamic NSApp.applicationIconImage switching
let lightDockPNG = try renderMaskedIconPNGData(sourceImage: lightSourceImage, pixelSize: 512, isDark: false, includeDockMargin: true)
let darkDockPNG  = try renderMaskedIconPNGData(sourceImage: darkSourceImage, pixelSize: 512, isDark: true, includeDockMargin: true)
try lightDockPNG.write(to: iconsOutDir.appendingPathComponent("toki-dock-light.png"), options: .atomic)
try darkDockPNG.write(to: iconsOutDir.appendingPathComponent("toki-dock-dark.png"), options: .atomic)

// 4. Write matching supersampled monochrome Menu Bar template icon (72px @3x)
let menuBarPNG = try renderMenuBarTemplatePNGData(from: darkSourceImage, outSize: 72)
try menuBarPNG.write(to: iconsOutDir.appendingPathComponent("toki-menubar-template.png"), options: .atomic)

// Remove legacy single-mode toki-appicon.png if present so bundle stays clean
let legacyIconURL = iconsOutDir.appendingPathComponent("toki-appicon.png")
if FileManager.default.fileExists(atPath: legacyIconURL.path) {
    try? FileManager.default.removeItem(at: legacyIconURL)
}
