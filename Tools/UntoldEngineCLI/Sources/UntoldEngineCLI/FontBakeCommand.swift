//
//  FontBakeCommand.swift
//  UntoldEngine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import ArgumentParser
import Foundation
import UntoldEngineFontCook

struct FontBakeCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "font-bake",
        abstract: "Bake a font into an SDF glyph atlas + metrics sidecar",
        discussion: """
        Rasterizes a font via CoreText into a single-channel signed-distance-field
        glyph atlas (<name>.utex) and a glyph metrics sidecar (<name>.fontmetrics.json),
        written to --output. --name defaults to the font's sanitized family name.

        The default charset is the printable ASCII range (0x20-0x7E, 95 characters).

        Examples:
          untoldengine font-bake --font Fonts/Inter-Regular.ttf --output GameData/Fonts
          untoldengine font-bake --font /System/Library/Fonts/Helvetica.ttc --output /tmp/fontbake --point-size 64
        """
    )

    @Option(name: .long, help: "Path to a .ttf/.otf/.ttc font file")
    var font: String

    @Option(name: .long, help: "Directory to write <name>.utex and <name>.fontmetrics.json into")
    var output: String

    @Option(name: .long, help: "Base filename for the output pair; defaults to the font's family name")
    var name: String?

    @Option(name: .customLong("point-size"), help: "Point size the font is rasterized at before the SDF is computed")
    var pointSize: Float = 48

    @Option(name: .customLong("spread"), help: "Signed-distance spread, in output atlas pixels")
    var spread: Float = 8

    @Option(name: .customLong("supersample"), help: "Oversampling factor used while computing the distance field")
    var supersample: Int = 4

    @Option(name: .customLong("cell-size"), help: "Square atlas cell edge in pixels; auto-sized to the largest glyph if omitted")
    var cellSize: Int?

    @Option(name: .long, help: "Characters to bake, in the order they are written to the atlas")
    var charset: String = UntoldFontCookOptions.defaultCharset

    func run() throws {
        let fontURL = resolvePath(font).standardizedFileURL
        guard FileManager.default.fileExists(atPath: fontURL.path) else {
            throw FontBakeError.fontNotFound(fontURL.path)
        }
        let outputURL = resolvePath(output).standardizedFileURL

        let options = UntoldFontCookOptions(
            fontPath: fontURL,
            outputDirectory: outputURL,
            baseName: name,
            pointSize: pointSize,
            cellSize: cellSize,
            spread: spread,
            supersample: supersample,
            charset: charset
        )

        let result = try UntoldFontCooker.cook(options: options)
        Self.printReport(result)
    }

    static func printReport(_ result: UntoldFontCookResult) {
        for codepoint in result.missingCodepoints {
            printWarning("No glyph for U+\(String(codepoint, radix: 16, uppercase: true)) in \(result.fontFamily)")
        }
        printSuccess(
            "Baked \(result.fontFamily) \(result.fontStyle): \(result.glyphCount) glyph(s), " +
                "\(result.atlasWidthPx)x\(result.atlasHeightPx) atlas"
        )
        printInfo("  \(result.atlasURL.lastPathComponent)")
        printInfo("  \(result.metricsURL.lastPathComponent)")
    }
}

enum FontBakeError: LocalizedError, Equatable {
    case fontNotFound(String)

    var errorDescription: String? {
        switch self {
        case let .fontNotFound(path):
            "Font not found: \(path)"
        }
    }
}
