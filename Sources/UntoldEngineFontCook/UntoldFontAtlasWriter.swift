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
    /// Writes `pixels` (row-major, top-down, `width * height` entries) as a single-mip,
    /// r16Unorm `.utex` file.
    static func writeAtlas(pixels: [UInt16], width: Int, height: Int, to url: URL) throws {
        precondition(pixels.count == width * height, "pixel buffer must match width*height")

        let payloadByteSize = UInt32(pixels.count * 2)
        let mipEntry = NativeTexMipEntry(
            byteOffset: 0,
            byteSize: payloadByteSize,
            widthPx: UInt32(width),
            heightPx: UInt32(height)
        )
        let header = NativeTexHeader(
            width: UInt32(width),
            height: UInt32(height),
            mipCount: 1,
            pixelFormat: NativeTexFormat.r16UnormPixelFormat,
            blockWidth: 1,
            blockHeight: 1,
            payloadOffset: NativeTexFormat.payloadOffset(mipCount: 1),
            totalPayloadSize: payloadByteSize
        )

        let writer = UntoldBinaryWriter()
        header.encode(to: writer)
        mipEntry.encode(to: writer)
        writer.align(to: NativeTexFormat.payloadAlignment)
        for value in pixels {
            writer.writeUInt16LE(value)
        }

        try writer.data.write(to: url, options: .atomic)
    }

    static func writeMetrics(_ metrics: UntoldFontMetrics, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(metrics)
        try data.write(to: url, options: .atomic)
    }
}
