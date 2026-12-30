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
import simd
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

    func testSetEntityTextScreenPositionDefaultsToTopLeftAnchorWithZeroOffset() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")

        let entityId = createEntity()
        setEntityText(entityId: entityId, text: "A", fontAsset: "TestFont")
        setEntityTextScreenPosition(entityId: entityId)

        let component = try XCTUnwrap(scene.get(component: TextComponent.self, for: entityId))
        XCTAssertEqual(component.placementMode, .screenSpace)
        XCTAssertEqual(component.screenPoint, .topLeft)
        XCTAssertEqual(component.screenOffset, .zero)
    }

    func testSetEntityTextScreenPositionStoresAnchorAndOffsetIndependently() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")

        let entityId = createEntity()
        setEntityText(entityId: entityId, text: "A", fontAsset: "TestFont")
        setEntityTextScreenPosition(entityId: entityId, screenPoint: .bottomRight, offset: .init(-20, -20))

        let component = try XCTUnwrap(scene.get(component: TextComponent.self, for: entityId))
        XCTAssertEqual(component.placementMode, .screenSpace)
        XCTAssertEqual(component.screenPoint, .bottomRight)
        XCTAssertEqual(component.screenOffset, .init(-20, -20))
    }

    /// A given anchor + offset must resolve to the *same relative position* on any viewport
    /// size -- the whole point of anchoring instead of a raw absolute pixel position (#1476).
    func testAnchorNormalizedPointResolvesProportionallyAcrossViewportSizes() {
        let offset = simd_float2(-20, -20)
        let smallViewport = simd_float2(390, 844)
        let largeViewport = simd_float2(1920, 1080)

        let smallPosition = ScreenPoint.bottomRight.normalizedPoint * smallViewport + offset
        let largePosition = ScreenPoint.bottomRight.normalizedPoint * largeViewport + offset

        // Same fixed inset from the corner on both screens, not a fraction that balloons with
        // viewport size, and not pinned to one absolute coordinate regardless of viewport size.
        XCTAssertEqual(smallPosition, smallViewport + offset)
        XCTAssertEqual(largePosition, largeViewport + offset)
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
        setEntityTextScreenPosition(entityId: entityId, offset: .init(10, 10))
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

    func testLocalPointDefaultsToCenterAndCanBeSetIndependentlyOfScreenPoint() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")

        let entityId = createEntity()
        setEntityText(entityId: entityId, text: "AB", fontAsset: "TestFont")
        let component = try XCTUnwrap(scene.get(component: TextComponent.self, for: entityId))
        XCTAssertEqual(component.localPoint, .center, "default localPoint matches Unity's RectTransform default pivot")

        setEntityTextScreenPosition(entityId: entityId, screenPoint: .topLeft, offset: .zero, localPoint: .topLeft)
        XCTAssertEqual(component.screenPoint, .topLeft)
        XCTAssertEqual(component.localPoint, .topLeft)

        setTextLocalPoint(entityId: entityId, .bottomRight)
        XCTAssertEqual(component.localPoint, .bottomRight)
        XCTAssertEqual(getTextLocalPoint(entityId: entityId), .bottomRight)
        // screenPoint is untouched by setTextLocalPoint -- the two fields are independent.
        XCTAssertEqual(component.screenPoint, .topLeft)
    }

    func testCenterLocalPointOffsetUsesRealGlyphLayoutBounds() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")

        let entityId = createEntity()
        setEntityText(entityId: entityId, text: "AB", fontAsset: "TestFont")
        let component = try XCTUnwrap(scene.get(component: TextComponent.self, for: entityId))
        let atlas = try XCTUnwrap(component.fontAtlas)

        // Triggers the same glyph layout + bounds caching the render pass performs.
        _ = try XCTUnwrap(RenderPasses.instanceBuffer(for: component, fontAtlas: atlas))
        XCTAssertGreaterThan(component.cachedBoundsWidth, 0, "laying out a non-empty string must produce a positive width")
        XCTAssertGreaterThan(component.cachedBoundsAscent, 0)

        setTextLocalPoint(entityId: entityId, .center)
        let offset = RenderPasses.localPointOffset(for: component)
        XCTAssertEqual(offset.x, component.cachedBoundsWidth / 2, accuracy: 0.001)
        XCTAssertEqual(offset.y, (component.cachedBoundsAscent - component.cachedBoundsDescent) / 2, accuracy: 0.001)
    }
}
