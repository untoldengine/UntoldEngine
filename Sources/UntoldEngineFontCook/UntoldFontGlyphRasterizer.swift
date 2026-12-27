//
//  UntoldFontGlyphRasterizer.swift
//  UntoldEngineFontCook
//
//  CoreText glue: loads a font, measures glyph metrics, and rasterizes a glyph's
//  ink into a binary coverage mask the SDF generator can consume.
//
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CoreGraphics
import CoreText
import Foundation

enum UntoldFontGlyphRasterizer {
    struct GlyphInfo {
        let codepoint: UInt32
        let glyph: CGGlyph
        /// Ink bounding box in points, at the font's rasterization point size.
        let bbox: CGRect
        /// Horizontal advance in points.
        let advance: Float
    }

    static func loadFont(at url: URL, pointSize: CGFloat) -> CTFont? {
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let descriptor = descriptors.first
        else {
            return nil
        }
        return CTFontCreateWithFontDescriptor(descriptor, pointSize, nil)
    }

    /// Looks up every charset character in `font`, in charset order. Characters outside
    /// the Basic Multilingual Plane are unsupported in this milestone and reported as
    /// missing, same as a character the font has no glyph for.
    static func measureGlyphs(font: CTFont, charset: String) -> (glyphs: [GlyphInfo], missingCodepoints: [UInt32]) {
        var infos: [GlyphInfo] = []
        var missing: [UInt32] = []

        for scalar in charset.unicodeScalars {
            guard scalar.value <= 0xFFFF else {
                missing.append(scalar.value)
                continue
            }

            var unichars: [UniChar] = [UniChar(scalar.value)]
            var glyphs: [CGGlyph] = [0]
            let found = CTFontGetGlyphsForCharacters(font, &unichars, &glyphs, 1)
            let glyph = glyphs[0]
            guard found, glyph != 0 else {
                missing.append(scalar.value)
                continue
            }

            var glyphsForLookup: [CGGlyph] = [glyph]
            var bboxes = [CGRect](repeating: .zero, count: 1)
            CTFontGetBoundingRectsForGlyphs(font, .default, &glyphsForLookup, &bboxes, 1)
            var advances = [CGSize](repeating: .zero, count: 1)
            CTFontGetAdvancesForGlyphs(font, .default, &glyphsForLookup, &advances, 1)

            let bbox = bboxes[0]
            // Glyphs with no ink (e.g. space) still need a non-degenerate cell so the
            // packer can allocate one and downstream math never divides by zero.
            let safeBBox = (bbox.width > 0 && bbox.height > 0)
                ? bbox
                : CGRect(x: bbox.minX, y: bbox.minY, width: 1, height: 1)

            infos.append(GlyphInfo(codepoint: scalar.value, glyph: glyph, bbox: safeBBox, advance: Float(advances[0].width)))
        }

        return (infos, missing)
    }

    /// Rasterizes `glyph`'s ink into a binary (0/255) coverage mask, `cellSize * supersample`
    /// pixels square, with the glyph's bounding-box origin placed at `(padding, padding)`
    /// before the supersample scale-up. Anti-aliasing is disabled: the SDF generator needs a
    /// crisp binary boundary, not partially-covered edge pixels. CGContext's default CTM
    /// (y-up, origin bottom-left) is left unflipped, so memory row 0 is the *bottom* of the
    /// cell; the atlas and UV rects inherit this same bottom-up row order.
    static func rasterizeCoverage(font: CTFont, glyph: CGGlyph, bbox: CGRect, cellSize: Int, supersample: Int, padding: Int) -> [UInt8] {
        let rasterSize = cellSize * supersample
        let pixelCount = rasterSize * rasterSize
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let context = CGContext(
            data: nil,
            width: rasterSize,
            height: rasterSize,
            bitsPerComponent: 8,
            bytesPerRow: rasterSize,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return [UInt8](repeating: 0, count: pixelCount)
        }

        context.setShouldAntialias(false)
        context.setAllowsAntialiasing(false)
        context.setFillColor(gray: 1.0, alpha: 1.0)

        if let path = CTFontCreatePathForGlyph(font, glyph, nil) {
            var transform = CGAffineTransform(translationX: -bbox.minX + CGFloat(padding), y: -bbox.minY + CGFloat(padding))
                .concatenating(CGAffineTransform(scaleX: CGFloat(supersample), y: CGFloat(supersample)))
            if let transformedPath = path.copy(using: &transform) {
                context.addPath(transformedPath)
                context.fillPath(using: .winding)
            }
        }
        // A glyph with no path (e.g. space) leaves the mask empty, which is correct.

        guard let data = context.data else {
            return [UInt8](repeating: 0, count: pixelCount)
        }
        let buffer = data.bindMemory(to: UInt8.self, capacity: pixelCount)
        return Array(UnsafeBufferPointer(start: buffer, count: pixelCount))
    }
}
