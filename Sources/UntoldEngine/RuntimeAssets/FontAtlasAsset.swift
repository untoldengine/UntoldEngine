//
//  FontAtlasAsset.swift
//  UntoldEngine
//
//  Runtime mirror of the SDF font metrics schema baked by UntoldEngineFontCook's
//  `font-bake` CLI command. Defined independently here (not imported from the cook
//  module) because UntoldEngineFontCook depends on UntoldEngine, not the reverse --
//  the same split as UntoldEngineMeshCook and its C++ simplifier dependency.
//
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Metal

/// Per-glyph placement and metrics, matching `UntoldFontGlyphMetrics` field for field.
public struct FontAtlasGlyphMetrics: Codable, Sendable {
    public let codepoint: UInt32
    public let advanceWidth: Float
    public let bearingX: Float
    public let bearingY: Float
    public let bboxWidth: Float
    public let bboxHeight: Float
    public let uvOriginX: Float
    public let uvOriginY: Float
    public let uvWidth: Float
    public let uvHeight: Float
}

/// Atlas-level metadata plus every glyph's metrics, matching `UntoldFontMetrics`
/// field for field (the `.fontmetrics.json` sidecar written next to a baked `.utex`).
public struct FontAtlasMetrics: Codable, Sendable {
    public let formatVersion: Int
    public let fontFamily: String
    public let fontStyle: String
    public let pointSize: Float
    public let unitsPerEm: Float
    public let ascent: Float
    public let descent: Float
    public let lineGap: Float
    public let supersample: Int
    public let spread: Float
    public let sdfConvention: String
    public let cellSize: Int
    public let padding: Int
    public let atlasWidthPx: Int
    public let atlasHeightPx: Int
    public let charset: String
    public let glyphs: [FontAtlasGlyphMetrics]
    public let missingCodepoints: [UInt32]
}

/// A loaded font atlas: the GPU texture, its metrics, and an O(1) codepoint lookup.
public final class FontAtlasAsset {
    public let texture: MTLTexture
    public let metrics: FontAtlasMetrics
    let glyphsByCodepoint: [UInt32: FontAtlasGlyphMetrics]

    init(texture: MTLTexture, metrics: FontAtlasMetrics) {
        self.texture = texture
        self.metrics = metrics
        glyphsByCodepoint = Dictionary(uniqueKeysWithValues: metrics.glyphs.map { ($0.codepoint, $0) })
    }
}
