//
//  UntoldFontAtlasWriter.swift
//  UntoldEngineFontCook
//
//  Writes the cooked SDF atlas as a single-mip .utex (r16Unorm) and the glyph
//  metrics sidecar as pretty-printed, key-sorted JSON (the repo-wide convention
//  for cooked-artifact JSON, see UntoldGSTileBaker.swift/BuildSystem.swift).
//
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import UntoldEngine

/// Per-glyph placement and metrics, self-contained enough that a later runtime milestone
/// never has to re-derive anything from the original font file.
public struct UntoldFontGlyphMetrics: Codable, Sendable {
    public let codepoint: UInt32
    public let advanceWidth: Float
    public let bearingX: Float
    public let bearingY: Float
    public let bboxWidth: Float
    public let bboxHeight: Float
    /// Normalized [0,1] atlas UV rect of this glyph's cell (the whole cell, padding
    /// included, so a quad built from this rect samples consistently across glyphs).
    public let uvOriginX: Float
    public let uvOriginY: Float
    public let uvWidth: Float
    public let uvHeight: Float
}

/// Atlas-level metadata plus every glyph's metrics. Written alongside the `.utex` atlas
/// with the same base filename and a `.fontmetrics.json` extension.
public struct UntoldFontMetrics: Codable, Sendable {
    public let formatVersion: Int
    public let fontFamily: String
    public let fontStyle: String
    public let pointSize: Float
    public let unitsPerEm: Float
    public let ascent: Float
    public let descent: Float
    public let lineGap: Float
    public let supersample: Int
    /// SDF spread, in output atlas pixels (post-downsample).
    public let spread: Float
    /// Documents the sign convention baked into the atlas: positive outside the glyph's
    /// ink, negative inside. See UntoldFontSDFGenerator.
    public let sdfConvention: String
    public let cellSize: Int
    public let padding: Int
    public let atlasWidthPx: Int
    public let atlasHeightPx: Int
    public let charset: String
    public let glyphs: [UntoldFontGlyphMetrics]
    public let missingCodepoints: [UInt32]
}

enum UntoldFontAtlasWriter {
    /// Writes `pixels` (row-major, top-down, `width * height` entries) as a full-mip-chain,
    /// r16Unorm `.utex` file. A mip chain is required, not optional: a text label viewed from
    /// a distance minifies this texture, and without mips the GPU has no properly pre-filtered
    /// smaller version to sample -- it aliases against mip 0's full-resolution texels, which
    /// shows up as moiré-like lines at the high-contrast cell/glyph edges, worse the farther
    /// away (more minified) the label is.
    static func writeAtlas(pixels: [UInt16], width: Int, height: Int, to url: URL) throws {
        precondition(pixels.count == width * height, "pixel buffer must match width*height")

        let chain = mipChain(basePixels: pixels, width: width, height: height)

        let payloadWriter = UntoldBinaryWriter()
        var mipEntries: [NativeTexMipEntry] = []
        for level in chain {
            payloadWriter.align(to: NativeTexFormat.payloadAlignment)
            let byteOffset = UInt32(payloadWriter.count)
            for value in level.pixels {
                payloadWriter.writeUInt16LE(value)
            }
            mipEntries.append(NativeTexMipEntry(
                byteOffset: byteOffset,
                byteSize: UInt32(level.pixels.count * 2),
                widthPx: UInt32(level.width),
                heightPx: UInt32(level.height)
            ))
        }

        let header = NativeTexHeader(
            width: UInt32(width),
            height: UInt32(height),
            mipCount: UInt32(chain.count),
            pixelFormat: NativeTexFormat.r16UnormPixelFormat,
            blockWidth: 1,
            blockHeight: 1,
            payloadOffset: NativeTexFormat.payloadOffset(mipCount: chain.count),
            totalPayloadSize: UInt32(payloadWriter.count)
        )

        let writer = UntoldBinaryWriter()
        header.encode(to: writer)
        for entry in mipEntries {
            entry.encode(to: writer)
        }
        writer.align(to: NativeTexFormat.payloadAlignment)
        writer.writeData(payloadWriter.data)

        try writer.data.write(to: url, options: .atomic)
    }

    /// Mip 0 (the original pixels) followed by successive 2x2 box-filter halvings down to 1x1.
    /// Box-filtering the encoded distance values directly (rather than, say, re-running the SDF
    /// generator at each size) is appropriate here because those values vary smoothly away from
    /// glyph edges -- unlike a raw binary coverage mask, which would alias badly under naive
    /// downsampling.
    private static func mipChain(basePixels: [UInt16], width: Int, height: Int) -> [(pixels: [UInt16], width: Int, height: Int)] {
        var chain: [(pixels: [UInt16], width: Int, height: Int)] = [(basePixels, width, height)]
        var currentPixels = basePixels
        var currentWidth = width
        var currentHeight = height

        while currentWidth > 1 || currentHeight > 1 {
            let nextWidth = max(1, currentWidth / 2)
            let nextHeight = max(1, currentHeight / 2)
            var nextPixels = [UInt16](repeating: 0, count: nextWidth * nextHeight)
            for y in 0 ..< nextHeight {
                let y0 = min(y * 2, currentHeight - 1)
                let y1 = min(y * 2 + 1, currentHeight - 1)
                for x in 0 ..< nextWidth {
                    let x0 = min(x * 2, currentWidth - 1)
                    let x1 = min(x * 2 + 1, currentWidth - 1)
                    let sum = UInt32(currentPixels[y0 * currentWidth + x0]) + UInt32(currentPixels[y0 * currentWidth + x1])
                        + UInt32(currentPixels[y1 * currentWidth + x0]) + UInt32(currentPixels[y1 * currentWidth + x1])
                    nextPixels[y * nextWidth + x] = UInt16(sum / 4)
                }
            }
            chain.append((nextPixels, nextWidth, nextHeight))
            currentPixels = nextPixels
            currentWidth = nextWidth
            currentHeight = nextHeight
        }
        return chain
    }

    static func writeMetrics(_ metrics: UntoldFontMetrics, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(metrics)
        try data.write(to: url, options: .atomic)
    }
}
