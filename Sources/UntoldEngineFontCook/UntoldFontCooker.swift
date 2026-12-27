//
//  UntoldFontCooker.swift
//  UntoldEngineFontCook
//
//  Cook-time entry point: rasterizes a font via CoreText into a single-channel SDF
//  glyph atlas (.utex) plus a glyph-metrics sidecar (.fontmetrics.json). No runtime
//  rendering lives here — this only produces the baked assets a later milestone
//  will load.
//
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CoreText
import Foundation

public enum UntoldFontCooker {
    public static func cook(options: UntoldFontCookOptions) throws -> UntoldFontCookResult {
        try options.validate()

        guard FileManager.default.fileExists(atPath: options.fontPath.path) else {
            throw UntoldFontCookError.fontNotFound(options.fontPath.path)
        }
        guard let font = UntoldFontGlyphRasterizer.loadFont(at: options.fontPath, pointSize: CGFloat(options.pointSize)) else {
            throw UntoldFontCookError.fontNotLoadable(options.fontPath.path)
        }

        let (glyphInfos, missingCodepoints) = UntoldFontGlyphRasterizer.measureGlyphs(font: font, charset: options.charset)
        guard !glyphInfos.isEmpty else {
            throw UntoldFontCookError.emptyCharset
        }

        let bboxes = glyphInfos.map {
            UntoldFontAtlasPacker.GlyphBBox(codepoint: $0.codepoint, widthPx: Float($0.bbox.width), heightPx: Float($0.bbox.height))
        }
        let layout = try UntoldFontAtlasPacker.pack(bboxes: bboxes, spread: options.spread, cellSizeOverride: options.cellSize)
        let rasterSize = layout.cellSize * options.supersample

        // 0xFFFF decodes to the maximum positive (outside) distance -- fully transparent -- so
        // the gutter between cells, and any unused atlas area past the last cell, stays safely
        // invisible if ever sampled. 0 (the naive default) would decode to the *most inside*
        // distance and render as solid opaque ink, which is exactly wrong for empty space.
        var atlasPixels = [UInt16](repeating: 0xFFFF, count: layout.atlasWidthPx * layout.atlasHeightPx)
        var glyphMetrics: [UntoldFontGlyphMetrics] = []
        glyphMetrics.reserveCapacity(glyphInfos.count)

        for (info, packed) in zip(glyphInfos, layout.glyphs) {
            let coverage = UntoldFontGlyphRasterizer.rasterizeCoverage(
                font: font,
                glyph: info.glyph,
                bbox: info.bbox,
                cellSize: layout.cellSize,
                supersample: options.supersample,
                padding: layout.padding
            )
            let distances = UntoldFontSDFGenerator.signedDistanceField(coverage: coverage, width: rasterSize, height: rasterSize)
            let encodedCell = UntoldFontSDFGenerator.downsampleAndEncode(
                distances: distances,
                width: rasterSize,
                height: rasterSize,
                supersample: options.supersample,
                cellSize: layout.cellSize,
                spread: options.spread
            )

            for y in 0 ..< layout.cellSize {
                let destRowStart = (packed.originY + y) * layout.atlasWidthPx + packed.originX
                let srcRowStart = y * layout.cellSize
                for x in 0 ..< layout.cellSize {
                    atlasPixels[destRowStart + x] = encodedCell[srcRowStart + x]
                }
            }

            glyphMetrics.append(UntoldFontGlyphMetrics(
                codepoint: info.codepoint,
                advanceWidth: info.advance,
                bearingX: Float(info.bbox.minX),
                bearingY: Float(info.bbox.minY),
                bboxWidth: Float(info.bbox.width),
                bboxHeight: Float(info.bbox.height),
                uvOriginX: Float(packed.originX) / Float(layout.atlasWidthPx),
                uvOriginY: Float(packed.originY) / Float(layout.atlasHeightPx),
                uvWidth: Float(layout.cellSize) / Float(layout.atlasWidthPx),
                uvHeight: Float(layout.cellSize) / Float(layout.atlasHeightPx)
            ))
        }

        let fontFamily = (CTFontCopyName(font, kCTFontFamilyNameKey) as String?) ?? "Unknown"
        let fontStyle = (CTFontCopyName(font, kCTFontStyleNameKey) as String?) ?? "Regular"
        let baseName = options.baseName ?? sanitizedFileName(fontFamily)

        try FileManager.default.createDirectory(at: options.outputDirectory, withIntermediateDirectories: true)
        let atlasURL = options.outputDirectory.appendingPathComponent("\(baseName).utex")
        let metricsURL = options.outputDirectory.appendingPathComponent("\(baseName).fontmetrics.json")

        try UntoldFontAtlasWriter.writeAtlas(pixels: atlasPixels, width: layout.atlasWidthPx, height: layout.atlasHeightPx, to: atlasURL)

        let metrics = UntoldFontMetrics(
            formatVersion: 1,
            fontFamily: fontFamily,
            fontStyle: fontStyle,
            pointSize: options.pointSize,
            unitsPerEm: Float(CTFontGetUnitsPerEm(font)),
            ascent: Float(CTFontGetAscent(font)),
            descent: Float(CTFontGetDescent(font)),
            lineGap: Float(CTFontGetLeading(font)),
            supersample: options.supersample,
            spread: options.spread,
            sdfConvention: "positiveOutside",
            cellSize: layout.cellSize,
            padding: layout.padding,
            atlasWidthPx: layout.atlasWidthPx,
            atlasHeightPx: layout.atlasHeightPx,
            charset: options.charset,
            glyphs: glyphMetrics,
            missingCodepoints: missingCodepoints
        )
        try UntoldFontAtlasWriter.writeMetrics(metrics, to: metricsURL)

        return UntoldFontCookResult(
            atlasURL: atlasURL,
            metricsURL: metricsURL,
            glyphCount: glyphInfos.count,
            atlasWidthPx: layout.atlasWidthPx,
            atlasHeightPx: layout.atlasHeightPx,
            missingCodepoints: missingCodepoints,
            fontFamily: fontFamily,
            fontStyle: fontStyle
        )
    }

    private static func sanitizedFileName(_ name: String) -> String {
        let cleaned = String(name.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "_" })
        return cleaned.isEmpty ? "Font" : cleaned
    }
}
