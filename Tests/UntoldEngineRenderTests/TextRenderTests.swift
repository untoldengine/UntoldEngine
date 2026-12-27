//
//  TextRenderTests.swift
//  UntoldEngine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CShaderTypes
import simd
@testable import UntoldEngine
@testable import UntoldEngineFontCook
import XCTest

final class TextRenderTests: BaseRenderSetup {
    private var fontDirectory: URL!
    private var fontAssetPath: String!

    override func initializeAssets() {
        super.initializeAssets()

        fontDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TextRenderTests-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: fontDirectory, withIntermediateDirectories: true)
            let systemFontURL = URL(fileURLWithPath: "/System/Library/Fonts/Helvetica.ttc")
            let options = UntoldFontCookOptions(fontPath: systemFontURL, outputDirectory: fontDirectory, baseName: "TextRenderTestFont", pointSize: 48)
            let result = try UntoldFontCooker.cook(options: options)
            // Pass the baked atlas by its absolute path (minus extension) so tests don't need
            // to touch the global assetBasePath the base scene's own assets rely on.
            fontAssetPath = result.atlasURL.deletingPathExtension().path

            let entityId = createEntity()
            setEntityText(entityId: entityId, text: "Hi", fontAsset: fontAssetPath, withExtension: "utex", size: 3)
            translateTo(entityId: entityId, position: .zero)
        } catch {
            XCTFail("Failed to bake test font: \(error)")
        }
    }

    /// Adds a screen-space HUD label on top of the world-space "Hi" label already created in
    /// initializeAssets, so the screen-space tests prove both placement modes composite
    /// correctly together in one frame.
    private func addScreenSpaceLabel() {
        let entityId = createEntity()
        setEntityText(entityId: entityId, text: "FPS", fontAsset: fontAssetPath, withExtension: "utex", size: 32)
        setEntityTextScreenPosition(entityId: entityId, position: simd_float2(40, 60))
    }

    override func tearDown() async throws {
        if let fontDirectory {
            try? FileManager.default.removeItem(at: fontDirectory)
        }
        try await super.tearDown()
    }

    func testTextLabelRendersCorrectly() throws {
        guard Bundle.module.url(forResource: "TextLabelReference", withExtension: "png") != nil else {
            throw XCTSkip("No TextLabelReference.png yet. Generate one with UNTOLD_REGENERATE_REFERENCES=1.")
        }
        XCTAssertNotNil(renderer, "Renderer should be initialized")

        renderer.draw(in: renderer.metalView)
        renderInfo.lastCommandBuffer?.waitUntilCompleted()

        guard let texture = textureResources.deferredColorMap else {
            XCTFail("deferredColorMap should exist after a frame")
            return
        }
        psnrTest(targetName: "TextLabel", texture: texture)
    }

    func testGenerateTextLabelReferenceImage() throws {
        guard ProcessInfo.processInfo.environment["UNTOLD_REGENERATE_REFERENCES"] == "1" else {
            throw XCTSkip("Reference generation is opt-in. Set UNTOLD_REGENERATE_REFERENCES=1 to run.")
        }
        XCTAssertNotNil(renderer, "Renderer should be initialized")

        renderer.draw(in: renderer.metalView)
        renderInfo.lastCommandBuffer?.waitUntilCompleted()

        guard let texture = textureResources.deferredColorMap else {
            XCTFail("deferredColorMap should exist after a frame")
            return
        }
        testGenerateRenderTarget(targetName: "TextLabel", texture: texture)
    }

    func testScreenSpaceTextLabelRendersCorrectly() throws {
        guard Bundle.module.url(forResource: "TextLabelScreenSpaceReference", withExtension: "png") != nil else {
            throw XCTSkip("No TextLabelScreenSpaceReference.png yet. Generate one with UNTOLD_REGENERATE_REFERENCES=1.")
        }
        XCTAssertNotNil(renderer, "Renderer should be initialized")
        addScreenSpaceLabel()

        renderer.draw(in: renderer.metalView)
        renderInfo.lastCommandBuffer?.waitUntilCompleted()

        guard let texture = textureResources.deferredColorMap else {
            XCTFail("deferredColorMap should exist after a frame")
            return
        }
        psnrTest(targetName: "TextLabelScreenSpace", texture: texture)
    }

    func testGenerateTextLabelScreenSpaceReferenceImage() throws {
        guard ProcessInfo.processInfo.environment["UNTOLD_REGENERATE_REFERENCES"] == "1" else {
            throw XCTSkip("Reference generation is opt-in. Set UNTOLD_REGENERATE_REFERENCES=1 to run.")
        }
        XCTAssertNotNil(renderer, "Renderer should be initialized")
        addScreenSpaceLabel()

        renderer.draw(in: renderer.metalView)
        renderInfo.lastCommandBuffer?.waitUntilCompleted()

        guard let texture = textureResources.deferredColorMap else {
            XCTFail("deferredColorMap should exist after a frame")
            return
        }
        testGenerateRenderTarget(targetName: "TextLabelScreenSpace", texture: texture)
    }
}
