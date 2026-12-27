//
//  UntoldFontAtlasPacker.swift
//  UntoldEngineFontCook
//
//  A fixed-grid atlas layout: every glyph gets the same square cell, sized to the
//  largest glyph's ink bounding box plus padding. Charset sizes here (tens to low
//  hundreds of glyphs) make a real bin-packer unnecessary complexity for the byte
//  savings it would buy.
//
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

enum UntoldFontAtlasPacker {
    struct GlyphBBox {
        let codepoint: UInt32
        let widthPx: Float
        let heightPx: Float
    }

    struct PackedGlyph {
        let codepoint: UInt32
        let originX: Int
        let originY: Int
    }

    struct Layout {
        let cellSize: Int
        let padding: Int
        let columns: Int
        let rows: Int
        let atlasWidthPx: Int
        let atlasHeightPx: Int
        let glyphs: [PackedGlyph]
    }

    static func pack(bboxes: [GlyphBBox], spread: Float, cellSizeOverride: Int?) throws -> Layout {
        precondition(!bboxes.isEmpty, "pack requires at least one glyph")

        let padding = Int(spread.rounded(.up))
        let maxGlyphDimension = bboxes.reduce(Float(0)) { max($0, max($1.widthPx, $1.heightPx)) }
        let minimumCellSize = Int(maxGlyphDimension.rounded(.up)) + 2 * padding

        let cellSize: Int
        if let cellSizeOverride {
            guard cellSizeOverride >= minimumCellSize else {
                throw UntoldFontCookError.cellSizeTooSmall(required: minimumCellSize, provided: cellSizeOverride)
            }
            cellSize = cellSizeOverride
        } else {
            cellSize = max(minimumCellSize, 1)
        }

        let glyphCount = bboxes.count
        let columns = max(Int(Double(glyphCount).squareRoot().rounded(.up)), 1)
        let rows = max(Int((Double(glyphCount) / Double(columns)).rounded(.up)), 1)

        // Real empty space between cells (not exposed in the UV rect, which still only spans
        // `cellSize`), so no filtering footprint -- plain bilinear, or the wider taps some
        // platforms' foveated/upscaled rendering uses -- can ever reach a neighboring glyph's
        // data. A thin runtime UV inset alone wasn't enough margin on visionOS; this is the
        // robust fix recommended for SDF atlases generally.
        let gutter = max(padding, 2)
        let stride = cellSize + gutter

        func roundUpToMultiple(_ value: Int, of multiple: Int) -> Int {
            let remainder = value % multiple
            return remainder == 0 ? value : value + (multiple - remainder)
        }
        let atlasWidthPx = roundUpToMultiple(columns * stride - gutter, of: 4)
        let atlasHeightPx = roundUpToMultiple(rows * stride - gutter, of: 4)

        var glyphs: [PackedGlyph] = []
        glyphs.reserveCapacity(glyphCount)
        for (index, bbox) in bboxes.enumerated() {
            let column = index % columns
            let row = index / columns
            glyphs.append(PackedGlyph(codepoint: bbox.codepoint, originX: column * stride, originY: row * stride))
        }

        return Layout(
            cellSize: cellSize,
            padding: padding,
            columns: columns,
            rows: rows,
            atlasWidthPx: atlasWidthPx,
            atlasHeightPx: atlasHeightPx,
            glyphs: glyphs
        )
    }
}
