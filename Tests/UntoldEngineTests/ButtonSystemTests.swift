//
//  ButtonSystemTests.swift
//  UntoldEngine
//
//  updateButtons(at:isPressed:): hover/pressed tinting, press-edge click detection,
//  and that it never reports a plain (non-Button) interactive image.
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
import XCTest

@MainActor
final class ButtonSystemTests: XCTestCase {
    private var originalViewport: simd_float2!
    private var originalXRStereoMode = false
    private var previousAssetBasePath: URL?
    private var previousDevice: MTLDevice?
    private var tempRoot: URL!
    private var hasRenderDevice = false

    private let normalTint = simd_float4(1, 1, 1, 1)
    private let hoverTint = simd_float4(0.9, 0.9, 0.9, 1)
    private let pressedTint = simd_float4(0.7, 0.7, 0.7, 1)

    override func setUp() async throws {
        resetEngineTestState()
        originalViewport = renderInfo.viewPort
        originalXRStereoMode = renderInfo.isXRStereoMode
        renderInfo.viewPort = simd_float2(1000, 1000)
        renderInfo.isXRStereoMode = false
        // Reset the "was pressed last call" runtime state deterministically.
        _ = updateButtons(at: .zero, isPressed: false)
        _ = updateButtonsMultiTouch(pointers: [])

        previousAssetBasePath = assetBasePath
        previousDevice = renderInfo.device
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ButtonSystemTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        assetBasePath = tempRoot
        if let device = MTLCreateSystemDefaultDevice() {
            renderInfo.device = device
            hasRenderDevice = true
        }
        NativeTextureLoader.purgeSharedCache()
    }

    override func tearDown() async throws {
        renderInfo.viewPort = originalViewport
        renderInfo.isXRStereoMode = originalXRStereoMode
        assetBasePath = previousAssetBasePath
        if hasRenderDevice {
            renderInfo.device = previousDevice
        }
        NativeTextureLoader.purgeSharedCache()
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        resetEngineTestState()
    }

    /// Writes a minimal valid single-mip 8x8 `.utex` file under Images/ and returns its URL.
    /// Mirrors ImageSystemTests' fixture, local to this file per this codebase's convention
    /// of each test file owning its own `.utex` fixture helper.
    @discardableResult
    private func writeMinimalUtex(named name: String, side: Int = 8) throws -> URL {
        let pixelFormat: UInt32 = 186 // ASTC 4x4 sRGB (MTLPixelFormat.astc_4x4_sRGB)
        let blockW: UInt8 = 4
        let blockH: UInt8 = 4
        let blocks = max(1, (side + Int(blockW) - 1) / Int(blockW))
        let totalPayload = UInt32(blocks * blocks * 16)

        let header = NativeTexHeader(
            flags: NativeTexFlags.hasAlpha,
            width: UInt32(side),
            height: UInt32(side),
            mipCount: 1,
            pixelFormat: pixelFormat,
            blockWidth: blockW,
            blockHeight: blockH,
            payloadOffset: NativeTexFormat.payloadOffset(mipCount: 1),
            totalPayloadSize: totalPayload
        )

        let writer = UntoldBinaryWriter()
        header.encode(to: writer)
        NativeTexMipEntry(byteOffset: 0, byteSize: totalPayload, widthPx: UInt32(side), heightPx: UInt32(side)).encode(to: writer)
        writer.writeData(Data(count: Int(totalPayload)))

        let imagesDir = tempRoot.appendingPathComponent("Images", isDirectory: true)
        try FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        let url = imagesDir.appendingPathComponent("\(name).utex")
        try writer.data.write(to: url)
        return url
    }

    /// Attaches Image + Button components directly, bypassing texture loading -- tint-state
    /// logic never reads the backing texture.
    @discardableResult
    private func makeButton(
        screenPoint: ScreenPoint = .topLeft,
        offset: simd_float2 = .zero,
        size: simd_float2 = .init(100, 50)
    ) -> EntityID {
        let entityId = createEntity()
        registerComponent(entityId: entityId, componentType: ImageComponent.self)
        let image = scene.get(component: ImageComponent.self, for: entityId)!
        image.screenPoint = screenPoint
        image.screenOffset = offset
        image.size = size
        image.interactive = true
        // Pinned explicitly: ImageComponent.localPoint now defaults to .center (matching
        // Unity), but these tests' rect math is written assuming screenPoint is the content's
        // own top-left corner.
        image.localPoint = .topLeft

        registerComponent(entityId: entityId, componentType: ButtonComponent.self)
        let button = scene.get(component: ButtonComponent.self, for: entityId)!
        button.normalTint = normalTint
        button.hoverTint = hoverTint
        button.pressedTint = pressedTint
        return entityId
    }

    func testSetEntityButtonAttachesBothComponentsWithTints() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")
        try writeMinimalUtex(named: "TestButton")

        let entityId = createEntity()
        setEntityButton(entityId: entityId, imageAsset: "TestButton", normalTint: normalTint, hoverTint: hoverTint, pressedTint: pressedTint)

        let image = try XCTUnwrap(scene.get(component: ImageComponent.self, for: entityId))
        XCTAssertTrue(image.interactive)

        let button = try XCTUnwrap(scene.get(component: ButtonComponent.self, for: entityId))
        XCTAssertEqual(button.normalTint, normalTint)
        XCTAssertEqual(button.hoverTint, hoverTint)
        XCTAssertEqual(button.pressedTint, pressedTint)
    }

    func testHoveringSetsHoverTintAndReportsHoveredEntity() throws {
        let entityId = makeButton()
        let result = updateButtons(at: simd_float2(50, 25), isPressed: false)

        XCTAssertEqual(result.hoveredEntityId, entityId)
        XCTAssertNil(result.clickedEntityId)
        let image = try XCTUnwrap(scene.get(component: ImageComponent.self, for: entityId))
        XCTAssertEqual(image.tint, hoverTint)
    }

    func testHoveringWhilePressedSetsPressedTint() throws {
        let entityId = makeButton()
        _ = updateButtons(at: simd_float2(50, 25), isPressed: true)

        let image = try XCTUnwrap(scene.get(component: ImageComponent.self, for: entityId))
        XCTAssertEqual(image.tint, pressedTint)
    }

    func testNotHoveringAnyButtonResetsToNormalTintAndReportsNilHover() throws {
        let entityId = makeButton()
        _ = updateButtons(at: simd_float2(50, 25), isPressed: false) // hover first
        let result = updateButtons(at: simd_float2(900, 900), isPressed: false) // then move off

        XCTAssertNil(result.hoveredEntityId)
        let image = try XCTUnwrap(scene.get(component: ImageComponent.self, for: entityId))
        XCTAssertEqual(image.tint, normalTint)
    }

    func testClickFiresOnlyOnThePressDownEdge() {
        let entityId = makeButton()
        let point = simd_float2(50, 25)

        let firstPress = updateButtons(at: point, isPressed: true)
        XCTAssertEqual(firstPress.clickedEntityId, entityId)

        let stillHeld = updateButtons(at: point, isPressed: true)
        XCTAssertNil(stillHeld.clickedEntityId, "holding the button down must not re-fire a click")

        let released = updateButtons(at: point, isPressed: false)
        XCTAssertNil(released.clickedEntityId)

        let secondPress = updateButtons(at: point, isPressed: true)
        XCTAssertEqual(secondPress.clickedEntityId, entityId, "a new press-down edge should click again")
    }

    func testPlainInteractiveImageWithoutButtonComponentIsNeverReported() throws {
        let entityId = createEntity()
        registerComponent(entityId: entityId, componentType: ImageComponent.self)
        let image = try XCTUnwrap(scene.get(component: ImageComponent.self, for: entityId))
        image.size = .init(100, 50)
        image.interactive = true

        let result = updateButtons(at: simd_float2(50, 25), isPressed: true)
        XCTAssertNil(result.hoveredEntityId)
        XCTAssertNil(result.clickedEntityId)
    }

    #if os(macOS)
        /// Covers the iOS-oriented #1492 wiring (`isScreenPointerPressed`, zero-arg
        /// `updateButtons()`) from the macOS side, since that's what this suite runs under;
        /// the iOS branch of both functions is exercised by `IOSTouchStateTests`.
        func testUpdateButtonsZeroArgReadsLiveMouseStateOnMacOS() throws {
            let entityId = makeButton()
            let input = InputSystem.shared
            let previousMouseX = input.mouseX
            let previousMouseY = input.mouseY
            let previousPressed = input.keyState.leftMousePressed
            defer {
                input.mouseX = previousMouseX
                input.mouseY = previousMouseY
                input.keyState.leftMousePressed = previousPressed
            }

            // currentScreenPointerPosition() flips macOS's bottom-left-origin mouseY against
            // the 1000x1000 viewport set up in setUp(), so mouseY = 975 lands on point (50, 25).
            input.mouseX = 50
            input.mouseY = renderInfo.viewPort.y - 25
            input.keyState.leftMousePressed = true

            XCTAssertTrue(isScreenPointerPressed())
            let result = updateButtons()

            XCTAssertEqual(result.hoveredEntityId, entityId)
            XCTAssertEqual(result.clickedEntityId, entityId)
            let image = try XCTUnwrap(scene.get(component: ImageComponent.self, for: entityId))
            XCTAssertEqual(image.tint, pressedTint)
        }

        /// macOS always reports exactly one pointer (id 0) through `activeScreenPointers()`
        /// -- there's genuinely only one cursor, unlike iOS's per-finger tokens (see
        /// `IOSTouchStateTests.test_activeScreenPointers_iOS_oneEntryPerActiveTouch`).
        func testActiveScreenPointersMacOSAlwaysReportsExactlyOnePointer() {
            let input = InputSystem.shared
            let previousMouseX = input.mouseX
            let previousMouseY = input.mouseY
            let previousPressed = input.keyState.leftMousePressed
            defer {
                input.mouseX = previousMouseX
                input.mouseY = previousMouseY
                input.keyState.leftMousePressed = previousPressed
            }

            input.mouseX = 50
            input.mouseY = renderInfo.viewPort.y - 25
            input.keyState.leftMousePressed = true

            let pointers = activeScreenPointers()
            XCTAssertEqual(pointers.count, 1)
            XCTAssertEqual(pointers[0].id, 0)
            XCTAssertEqual(pointers[0].position, simd_float2(50, 25))
            XCTAssertTrue(pointers[0].isPressed)
        }
    #endif

    // MARK: - Multi-touch (#1499)

    func testMultiTouchTwoPointersClickTwoDifferentButtonsIndependently() {
        let buttonA = makeButton(screenPoint: .topLeft, size: .init(100, 50))
        let buttonB = makeButton(screenPoint: .topLeft, offset: simd_float2(0, 200), size: .init(100, 50))

        let pointerA = ScreenPointer(id: 1, position: simd_float2(50, 25), isPressed: true)
        let pointerB = ScreenPointer(id: 2, position: simd_float2(50, 225), isPressed: true)

        let results = updateButtonsMultiTouch(pointers: [pointerA, pointerB])

        let clicked = Set(results.compactMap(\.clickedEntityId))
        XCTAssertEqual(clicked, [buttonA, buttonB], "each pointer should click its own button independently")
    }

    func testMultiTouchOnePointerPressingDoesNotResetAnotherPointersHover() throws {
        let buttonA = makeButton(screenPoint: .topLeft, size: .init(100, 50))
        let buttonB = makeButton(screenPoint: .topLeft, offset: simd_float2(0, 200), size: .init(100, 50))

        let pointerA = ScreenPointer(id: 1, position: simd_float2(50, 25), isPressed: true) // pressing buttonA
        let pointerB = ScreenPointer(id: 2, position: simd_float2(50, 225), isPressed: false) // hovering buttonB

        _ = updateButtonsMultiTouch(pointers: [pointerA, pointerB])

        let imageA = try XCTUnwrap(scene.get(component: ImageComponent.self, for: buttonA))
        let imageB = try XCTUnwrap(scene.get(component: ImageComponent.self, for: buttonB))
        XCTAssertEqual(imageA.tint, pressedTint)
        XCTAssertEqual(imageB.tint, hoverTint, "buttonB's hover must survive buttonA's pointer being handled in the same pass")
    }

    func testMultiTouchClickFiresOncePerPointerPressDownEdge() {
        let entityId = makeButton()
        let pointer = ScreenPointer(id: 1, position: simd_float2(50, 25), isPressed: true)

        let first = updateButtonsMultiTouch(pointers: [pointer])
        XCTAssertEqual(first.first?.clickedEntityId, entityId)

        let stillHeld = updateButtonsMultiTouch(pointers: [pointer])
        XCTAssertNil(stillHeld.first?.clickedEntityId, "holding must not re-fire a click for the same pointer")

        let released = updateButtonsMultiTouch(pointers: [])
        XCTAssertTrue(released.isEmpty)

        let secondPress = updateButtonsMultiTouch(pointers: [pointer])
        XCTAssertEqual(secondPress.first?.clickedEntityId, entityId, "a new press-down edge on the same pointer id should click again")
    }

    func testDestroyEntityRemovesTheButtonComponent() {
        let entityId = makeButton()
        XCTAssertNotNil(scene.get(component: ButtonComponent.self, for: entityId))

        destroyEntity(entityId: entityId)
        finalizePendingDestroys()

        XCTAssertNil(scene.get(component: ButtonComponent.self, for: entityId))
    }
}
