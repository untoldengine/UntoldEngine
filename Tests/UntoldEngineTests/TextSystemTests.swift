//
//  TextSystemTests.swift
//  UntoldEngine
//
//  The runtime Text component: attaching it via setEntityText (loading a real
//  font-baked atlas + metrics), its update/read functions, and its cleanup lifecycle.
//
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Metal
@testable import UntoldEngine
@testable import UntoldEngineFontCook
import XCTest

@MainActor
final class TextSystemTests: XCTestCase {
    private var previousAssetBasePath: URL?
    private var previousDevice: MTLDevice?
    private var tempRoot: URL!
    private var hasRenderDevice = false

    override func setUp() async throws {
        resetEngineTestState()

        let systemFontURL = URL(fileURLWithPath: "/System/Library/Fonts/Helvetica.ttc")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: systemFontURL.path), "no system Helvetica on this machine")

        previousAssetBasePath = assetBasePath
        previousDevice = renderInfo.device

        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("TextSystemTests-\(UUID().uuidString)", isDirectory: true)
        let fontsDirectory = tempRoot.appendingPathComponent("Fonts", isDirectory: true)
        try FileManager.default.createDirectory(at: fontsDirectory, withIntermediateDirectories: true)

        let options = UntoldFontCookOptions(fontPath: systemFontURL, outputDirectory: fontsDirectory, baseName: "TestFont", charset: "AB.")
        _ = try UntoldFontCooker.cook(options: options)
        assetBasePath = tempRoot

        if let device = MTLCreateSystemDefaultDevice() {
            renderInfo.device = device
            hasRenderDevice = true
        }
    }

    override func tearDown() async throws {
        assetBasePath = previousAssetBasePath
        if hasRenderDevice {
            renderInfo.device = previousDevice
        }
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        resetEngineTestState()
    }

    func testSetEntityTextAttachesComponentAndLoadsAtlas() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")

        let entityId = createEntity()
        setEntityText(entityId: entityId, text: "AB", fontAsset: "TestFont")

        let component = try XCTUnwrap(scene.get(component: TextComponent.self, for: entityId))
        XCTAssertEqual(component.text, "AB")
        XCTAssertEqual(component.fontAsset, "TestFont")

        let atlas = try XCTUnwrap(component.fontAtlas)
        XCTAssertEqual(atlas.texture.width, atlas.metrics.atlasWidthPx)
        XCTAssertEqual(atlas.texture.height, atlas.metrics.atlasHeightPx)
        XCTAssertNotNil(atlas.glyphsByCodepoint[UnicodeScalar("A").value])
        XCTAssertNotNil(atlas.glyphsByCodepoint[UnicodeScalar("B").value])
    }

    func testUpdateFunctionsMutateTheComponent() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")

        let entityId = createEntity()
        setEntityText(entityId: entityId, text: "A", fontAsset: "TestFont")

        updateEntityText(entityId: entityId, text: "B")
        XCTAssertEqual(getEntityText(entityId: entityId), "B")

        updateTextColor(entityId: entityId, color: .init(1, 0, 0, 1))
        let component = try XCTUnwrap(scene.get(component: TextComponent.self, for: entityId))
        XCTAssertEqual(component.color, .init(1, 0, 0, 1))

        updateTextSize(entityId: entityId, size: 2.5)
        XCTAssertEqual(component.size, 2.5)
    }

    func testUpdatingTextColorOrSizeMarksTheInstanceCacheDirtyButPlacementDoesNot() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")

        let entityId = createEntity()
        setEntityText(entityId: entityId, text: "A", fontAsset: "TestFont")
        let component = try XCTUnwrap(scene.get(component: TextComponent.self, for: entityId))

        component.isDirty = false // simulate the render pass having already cached the buffer
        updateEntityText(entityId: entityId, text: "B")
        XCTAssertTrue(component.isDirty, "changing text should invalidate the cached instance buffer")

        component.isDirty = false
        updateTextColor(entityId: entityId, color: .init(1, 0, 0, 1))
        XCTAssertTrue(component.isDirty, "changing color should invalidate the cached instance buffer")

        component.isDirty = false
        updateTextSize(entityId: entityId, size: 2)
        XCTAssertTrue(component.isDirty, "changing size should invalidate the cached instance buffer")

        component.isDirty = false
        setEntityTextScreenPosition(entityId: entityId, position: .init(10, 10))
        XCTAssertFalse(component.isDirty, "placement alone doesn't change glyph layout, so it shouldn't invalidate the cache")
    }

    func testUpdateFunctionsLogAndNoOpWithoutAComponent() {
        let entityId = createEntity()

        updateEntityText(entityId: entityId, text: "unused")
        updateTextColor(entityId: entityId, color: .init(0, 0, 0, 0))
        updateTextSize(entityId: entityId, size: 1)

        XCTAssertNil(scene.get(component: TextComponent.self, for: entityId))
        XCTAssertEqual(getEntityText(entityId: entityId), "")
    }

    func testDestroyEntityRemovesTheTextComponent() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")

        let entityId = createEntity()
        setEntityText(entityId: entityId, text: "A", fontAsset: "TestFont")
        XCTAssertNotNil(scene.get(component: TextComponent.self, for: entityId))

        destroyEntity(entityId: entityId)
        finalizePendingDestroys()

        XCTAssertNil(scene.get(component: TextComponent.self, for: entityId))
    }

    func testSetEntityTextWithUnknownFontAssetLogsAndDoesNotAttachAnAtlas() throws {
        let entityId = createEntity()
        setEntityText(entityId: entityId, text: "A", fontAsset: "NoSuchFont")

        let component = try XCTUnwrap(scene.get(component: TextComponent.self, for: entityId))
        XCTAssertNil(component.fontAtlas)
    }
}
