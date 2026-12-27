//
//  UntoldFontCookTests.swift
//  UntoldEngine
//
//  The font-bake cook: the SDF generator's sign convention and accuracy on synthetic
//  bitmaps, the atlas packer's layout math, and an end-to-end bake of a real system font.
//
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
@testable import UntoldEngine
@testable import UntoldEngineFontCook
import XCTest

final class UntoldFontCookTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("UntoldFontCookTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    // MARK: - SDF generator

    func testSignedDistanceIsNegativeInsideAndPositiveOutside() {
        // A 9x9 filled square centered in a 32x32 field.
        let size = 32
        let squareMin = 11
        let squareMax = 20 // exclusive
        var coverage = [UInt8](repeating: 0, count: size * size)
        for y in squareMin ..< squareMax {
            for x in squareMin ..< squareMax {
                coverage[y * size + x] = 255
            }
        }

        let distances = UntoldFontSDFGenerator.signedDistanceField(coverage: coverage, width: size, height: size)

        let center = 15 * size + 15
        XCTAssertLessThan(distances[center], 0, "deep inside the filled square should be negative")
        XCTAssertEqual(distances[center], -5.0, accuracy: 0.6, "distance from the center pixel (15) to the nearest outside pixel (10 or 20) is 5")

        let farOutside = 1 * size + 1
        XCTAssertGreaterThan(distances[farOutside], 0, "far outside the square should be positive")
        XCTAssertEqual(distances[farOutside], 14.14, accuracy: 1.0, "diagonal distance from (1,1) to the nearest square corner (11,11)")

        let onBoundary = squareMin * size + 15 // top edge of the square, an "inside" pixel
        XCTAssertLessThan(abs(distances[onBoundary]), 1.5, "a pixel right on the boundary should be near zero")
    }

    // MARK: - Normalize / decode round trip

    func testEncodeDecodeRoundTripsWithinQuantizationError() {
        let spread: Float = 8
        for distance: Float in [-8, -3.5, 0, 2.25, 8] {
            let encoded = UntoldFontSDFGenerator.encode(distance: distance, spread: spread)
            let decoded = UntoldFontSDFGenerator.decode(encoded, spread: spread)
            let quantizationError = (1.0 / 65535.0) * 2 * spread
            XCTAssertEqual(decoded, distance, accuracy: quantizationError, "round trip through the 16-bit channel should only lose quantization precision")
        }
    }

    func testEncodeClampsBeyondTheSpread() {
        XCTAssertEqual(UntoldFontSDFGenerator.encode(distance: -100, spread: 8), 0)
        XCTAssertEqual(UntoldFontSDFGenerator.encode(distance: 100, spread: 8), 65535)
        XCTAssertEqual(Double(UntoldFontSDFGenerator.encode(distance: 0, spread: 8)), 32768, accuracy: 1)
    }

    // MARK: - Atlas packer

    func testPackerProducesNonOverlappingUniqueCellsCoveringEveryGlyph() throws {
        var bboxes: [UntoldFontAtlasPacker.GlyphBBox] = []
        for index in 0 ..< 37 {
            let width: Float = 10 + Float(index % 5)
            let height: Float = 20 + Float(index % 3)
            bboxes.append(UntoldFontAtlasPacker.GlyphBBox(codepoint: UInt32(index), widthPx: width, heightPx: height))
        }
        let layout = try UntoldFontAtlasPacker.pack(bboxes: bboxes, spread: 8, cellSizeOverride: nil)

        XCTAssertGreaterThanOrEqual(layout.columns * layout.rows, bboxes.count)

        // Cells are strided by cellSize + gutter (real empty space between them, so no texture
        // filtering footprint can bleed into a neighboring glyph), not packed edge to edge.
        let gutter = max(layout.padding, 2)
        let stride = layout.cellSize + gutter
        let neededWidth = layout.columns * stride - gutter
        let neededHeight = layout.rows * stride - gutter
        XCTAssertEqual(layout.atlasWidthPx, neededWidth + neededWidth.paddingToMultipleOf4)
        XCTAssertEqual(layout.atlasHeightPx, neededHeight + neededHeight.paddingToMultipleOf4)

        var seenOrigins = Set<Int>()
        for glyph in layout.glyphs {
            XCTAssertGreaterThanOrEqual(glyph.originX, 0)
            XCTAssertGreaterThanOrEqual(glyph.originY, 0)
            XCTAssertLessThanOrEqual(glyph.originX + layout.cellSize, layout.atlasWidthPx)
            XCTAssertLessThanOrEqual(glyph.originY + layout.cellSize, layout.atlasHeightPx)
            let key = glyph.originY * layout.atlasWidthPx + glyph.originX
            XCTAssertTrue(seenOrigins.insert(key).inserted, "every glyph must get its own cell origin")
        }
        XCTAssertEqual(seenOrigins.count, bboxes.count)

        // Every cell must be separated from its horizontal/vertical neighbor by at least the
        // gutter -- the actual property this milestone's fix depends on, not just non-overlap.
        let originsByRow = Dictionary(grouping: layout.glyphs, by: { $0.originY })
        for (_, rowGlyphs) in originsByRow {
            let sortedX = rowGlyphs.map(\.originX).sorted()
            for index in 1 ..< sortedX.count {
                XCTAssertGreaterThanOrEqual(sortedX[index] - sortedX[index - 1], layout.cellSize + gutter)
            }
        }
    }

    func testPackerRejectsACellSizeOverrideTooSmallForTheLargestGlyph() {
        let bboxes = [UntoldFontAtlasPacker.GlyphBBox(codepoint: 65, widthPx: 100, heightPx: 100)]
        XCTAssertThrowsError(try UntoldFontAtlasPacker.pack(bboxes: bboxes, spread: 8, cellSizeOverride: 50)) { error in
            guard case UntoldFontCookError.cellSizeTooSmall = error else {
                return XCTFail("expected cellSizeTooSmall, got \(error)")
            }
        }
    }

    // MARK: - End-to-end bake

    func testBakingASystemFontProducesAReadableAtlasAndMetrics() throws {
        let systemFontURL = URL(fileURLWithPath: "/System/Library/Fonts/Helvetica.ttc")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: systemFontURL.path), "no system Helvetica on this machine")

        let options = UntoldFontCookOptions(fontPath: systemFontURL, outputDirectory: directory, baseName: "TestFont")
        let result = try UntoldFontCooker.cook(options: options)

        XCTAssertEqual(result.glyphCount, UntoldFontCookOptions.defaultCharset.count)
        XCTAssertTrue(result.missingCodepoints.isEmpty)

        // The atlas round-trips through the engine's own .utex reader.
        let atlasData = try Data(contentsOf: result.atlasURL)
        let (header, mips) = try NativeTexReader().read(from: atlasData)
        XCTAssertEqual(header.pixelFormat, NativeTexFormat.r16UnormPixelFormat)
        XCTAssertEqual(header.blockWidth, 1)
        XCTAssertEqual(header.blockHeight, 1)
        // A full mip chain (down to 1x1), not just mip 0 -- required for correctly-filtered
        // minification when a text label is viewed from a distance.
        XCTAssertGreaterThan(mips.count, 1)
        XCTAssertEqual(mips.first?.widthPx, UInt32(result.atlasWidthPx))
        XCTAssertEqual(mips.first?.heightPx, UInt32(result.atlasHeightPx))
        XCTAssertEqual(mips.last?.widthPx, 1)
        XCTAssertEqual(mips.last?.heightPx, 1)
        XCTAssertEqual(Int(header.width), result.atlasWidthPx)
        XCTAssertEqual(Int(header.height), result.atlasHeightPx)

        // The metrics sidecar round-trips through JSONDecoder.
        let metricsData = try Data(contentsOf: result.metricsURL)
        let metrics = try JSONDecoder().decode(UntoldFontMetrics.self, from: metricsData)
        XCTAssertEqual(metrics.glyphs.count, UntoldFontCookOptions.defaultCharset.count)

        var seenCodepoints = Set<UInt32>()
        for scalar in UntoldFontCookOptions.defaultCharset.unicodeScalars {
            XCTAssertTrue(seenCodepoints.insert(scalar.value).inserted, "charset itself should have no duplicates")
        }
        let metricsCodepoints = Set(metrics.glyphs.map(\.codepoint))
        XCTAssertEqual(metricsCodepoints, seenCodepoints, "every charset codepoint should have exactly one metrics entry")

        guard let period = metrics.glyphs.first(where: { $0.codepoint == UnicodeScalar(".").value }),
              let capitalM = metrics.glyphs.first(where: { $0.codepoint == UnicodeScalar("M").value })
        else {
            return XCTFail("expected both '.' and 'M' in the default ASCII charset")
        }
        XCTAssertGreaterThan(period.advanceWidth, 0)
        XCTAssertGreaterThan(capitalM.advanceWidth, 0)
        XCTAssertGreaterThan(period.uvWidth, 0)
        XCTAssertGreaterThan(capitalM.uvWidth, 0)
        XCTAssertLessThan(period.bboxWidth, capitalM.bboxWidth, "'.' should be narrower than 'M'")
    }

    func testBakingTwiceWithIdenticalOptionsIsDeterministic() throws {
        let systemFontURL = URL(fileURLWithPath: "/System/Library/Fonts/Helvetica.ttc")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: systemFontURL.path), "no system Helvetica on this machine")

        let firstRunDirectory = directory.appendingPathComponent("run1", isDirectory: true)
        let secondRunDirectory = directory.appendingPathComponent("run2", isDirectory: true)
        let optionsA = UntoldFontCookOptions(fontPath: systemFontURL, outputDirectory: firstRunDirectory, baseName: "TestFont")
        let optionsB = UntoldFontCookOptions(fontPath: systemFontURL, outputDirectory: secondRunDirectory, baseName: "TestFont")

        let resultA = try UntoldFontCooker.cook(options: optionsA)
        let resultB = try UntoldFontCooker.cook(options: optionsB)

        XCTAssertEqual(try Data(contentsOf: resultA.atlasURL), try Data(contentsOf: resultB.atlasURL))
        XCTAssertEqual(try Data(contentsOf: resultA.metricsURL), try Data(contentsOf: resultB.metricsURL))
    }
}

private extension Int {
    /// How many bytes `roundUpToMultiple(_:of: 4)` would add to this value, for asserting
    /// the packer's atlas-dimension rounding without duplicating its private helper.
    var paddingToMultipleOf4: Int {
        let remainder = self % 4
        return remainder == 0 ? 0 : 4 - remainder
    }
}
