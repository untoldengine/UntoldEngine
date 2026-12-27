//
//  UntoldFontCookOptions.swift
//  UntoldEngineFontCook
//
//  Options, result, and error types for baking a font into an SDF glyph atlas.
//
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

public struct UntoldFontCookOptions: Sendable {
    public var fontPath: URL
    public var outputDirectory: URL
    /// Base filename for the written `.utex`/`.fontmetrics.json` pair. Defaults to the
    /// font's sanitized family name when nil.
    public var baseName: String?
    /// Point size the font is rasterized at before the SDF is computed. SDF atlases are
    /// typically authored at one size and scaled freely at runtime; this only affects
    /// glyph detail and em-relative metrics precision, not the runtime display size.
    public var pointSize: Float
    /// Square atlas cell edge, in output (post-downsample) pixels. nil auto-derives the
    /// smallest cell that fits every glyph's ink bounding box plus padding.
    public var cellSize: Int?
    /// Signed-distance spread, in output atlas pixels. Distances beyond ±spread clamp.
    public var spread: Float
    /// Oversampling factor used while rasterizing+computing the distance field, before
    /// it is downsampled into the atlas cell.
    public var supersample: Int
    /// Characters to bake, in the order they are written to the atlas.
    public var charset: String

    public static let defaultCharset: String = {
        var scalars = String.UnicodeScalarView()
        for value in 0x20 ... 0x7E {
            scalars.append(UnicodeScalar(value)!)
        }
        return String(scalars)
    }()

    public init(
        fontPath: URL,
        outputDirectory: URL,
        baseName: String? = nil,
        pointSize: Float = 48,
        cellSize: Int? = nil,
        spread: Float = 8,
        supersample: Int = 4,
        charset: String = UntoldFontCookOptions.defaultCharset
    ) {
        self.fontPath = fontPath
        self.outputDirectory = outputDirectory
        self.baseName = baseName
        self.pointSize = pointSize
        self.cellSize = cellSize
        self.spread = spread
        self.supersample = supersample
        self.charset = charset
    }

    func validate() throws {
        guard pointSize > 0 else {
            throw UntoldFontCookError.invalidOption("--point-size must be greater than 0")
        }
        guard spread > 0 else {
            throw UntoldFontCookError.invalidOption("--spread must be greater than 0")
        }
        guard supersample >= 1 else {
            throw UntoldFontCookError.invalidOption("--supersample must be at least 1")
        }
        guard !charset.isEmpty else {
            throw UntoldFontCookError.emptyCharset
        }
        if let cellSize {
            guard cellSize > 0 else {
                throw UntoldFontCookError.invalidOption("--cell-size must be greater than 0")
            }
        }
    }
}

/// A cooked font atlas and the sidecar metrics describing it.
public struct UntoldFontCookResult: Sendable {
    public let atlasURL: URL
    public let metricsURL: URL
    public let glyphCount: Int
    public let atlasWidthPx: Int
    public let atlasHeightPx: Int
    /// Charset entries the font had no glyph for. Non-fatal; those codepoints are simply
    /// absent from the baked atlas.
    public let missingCodepoints: [UInt32]
    public let fontFamily: String
    public let fontStyle: String
}

public enum UntoldFontCookError: Error, Sendable, Equatable, LocalizedError {
    case fontNotFound(String)
    case fontNotLoadable(String)
    case emptyCharset
    case invalidOption(String)
    case cellSizeTooSmall(required: Int, provided: Int)

    public var errorDescription: String? {
        switch self {
        case let .fontNotFound(path):
            "Font not found: \(path)"
        case let .fontNotLoadable(path):
            "CoreText could not load a font from: \(path)"
        case .emptyCharset:
            "--charset must not be empty"
        case let .invalidOption(message):
            message
        case let .cellSizeTooSmall(required, provided):
            "--cell-size \(provided) is too small to fit every glyph plus padding (needs at least \(required))"
        }
    }
}
