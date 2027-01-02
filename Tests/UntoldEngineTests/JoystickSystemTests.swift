//
//  JoystickSystemTests.swift
//  UntoldEngine
//
//  setEntityJoystick: component/knob-entity attachment, teardown (including the knob
//  entity, which destroyEntity's own parent/child cleanup doesn't reach), and accessors.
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
final class JoystickSystemTests: XCTestCase {
    private var previousAssetBasePath: URL?
    private var previousDevice: MTLDevice?
    private var tempRoot: URL!
    private var hasRenderDevice = false
    private var originalViewport: simd_float2!

    private let normalTint = simd_float4(1, 1, 1, 1)
    private let activeTint = simd_float4(0.7, 0.7, 0.7, 1)

    override func setUp() async throws {
        resetEngineTestState()
        originalViewport = renderInfo.viewPort
        renderInfo.viewPort = simd_float2(1000, 1000)
        // Reset the "active joystick"/"was pressed last call" runtime state deterministically
        // -- it's module-level (one cursor/touch can only drag one joystick at a time), so it
        // survives resetEngineTestState() and otherwise leaks across tests.
        _ = updateJoystick(at: .zero, isPressed: false)
        _ = updateJoystickMultiTouch(pointers: [])
        previousAssetBasePath = assetBasePath
        previousDevice = renderInfo.device
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("JoystickSystemTests-\(UUID().uuidString)", isDirectory: true)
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
    /// Mirrors ButtonSystemTests'/ImageSystemTests' fixture helper.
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

    func testSetEntityJoystickAttachesComponentAndCreatesKnobEntity() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")
        try writeMinimalUtex(named: "JoystickBase")
        try writeMinimalUtex(named: "JoystickKnob")

        let entityId = createEntity()
        setEntityJoystick(
            entityId: entityId,
            baseImageAsset: "JoystickBase",
            knobImageAsset: "JoystickKnob",
            radius: 40,
            deadZone: 0.2,
            normalTint: normalTint,
            activeTint: activeTint
        )

        let image = try XCTUnwrap(scene.get(component: ImageComponent.self, for: entityId))
        XCTAssertTrue(image.interactive)

        let joystick = try XCTUnwrap(scene.get(component: JoystickComponent.self, for: entityId))
        XCTAssertEqual(joystick.radius, 40)
        XCTAssertEqual(joystick.deadZone, 0.2, accuracy: 0.0001)
        XCTAssertEqual(joystick.normalTint, normalTint)
        XCTAssertEqual(joystick.activeTint, activeTint)
        XCTAssertNotEqual(joystick.knobEntityId, .invalid)
        XCTAssertNotEqual(joystick.knobEntityId, entityId)

        let knobImage = try XCTUnwrap(scene.get(component: ImageComponent.self, for: joystick.knobEntityId))
        XCTAssertFalse(knobImage.interactive, "the knob itself is not a separate hit-test target")
    }

    func testUpdateJoystickTintsUpdatesComponent() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")
        try writeMinimalUtex(named: "JoystickBase")
        try writeMinimalUtex(named: "JoystickKnob")

        let entityId = createEntity()
        setEntityJoystick(entityId: entityId, baseImageAsset: "JoystickBase", knobImageAsset: "JoystickKnob")

        let newNormal = simd_float4(0.5, 0.5, 0.5, 1)
        let newActive = simd_float4(0.2, 0.2, 0.2, 1)
        updateJoystickTints(entityId: entityId, normalTint: newNormal, activeTint: newActive)

        let joystick = try XCTUnwrap(scene.get(component: JoystickComponent.self, for: entityId))
        XCTAssertEqual(joystick.normalTint, newNormal)
        XCTAssertEqual(joystick.activeTint, newActive)
    }

    func testGetJoystickKnobEntityIdReturnsTheCreatedKnob() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")
        try writeMinimalUtex(named: "JoystickBase")
        try writeMinimalUtex(named: "JoystickKnob")

        let entityId = createEntity()
        setEntityJoystick(entityId: entityId, baseImageAsset: "JoystickBase", knobImageAsset: "JoystickKnob")

        let joystick = try XCTUnwrap(scene.get(component: JoystickComponent.self, for: entityId))
        XCTAssertEqual(getJoystickKnobEntityId(entityId: entityId), joystick.knobEntityId)
    }

    /// Anchors the base at the exact center of the 1000x1000 test viewport (`screenPoint:
    /// .center`, `localPoint: .center`, zero offset), so the base's resolved center is
    /// simply `(500, 500)` -- easy to reason about by hand.
    private static let testBaseCenter = simd_float2(500, 500)

    @discardableResult
    private func makeJoystick(
        baseSize: simd_float2 = .init(100, 100),
        knobSize: simd_float2 = .init(40, 40),
        radius: Float = 30,
        deadZone: Float = 0.2,
        offset: simd_float2 = .zero
    ) throws -> EntityID {
        try writeMinimalUtex(named: "JoystickBase")
        try writeMinimalUtex(named: "JoystickKnob")

        let entityId = createEntity()
        setEntityJoystick(
            entityId: entityId,
            baseImageAsset: "JoystickBase",
            knobImageAsset: "JoystickKnob",
            baseSize: baseSize,
            knobSize: knobSize,
            radius: radius,
            deadZone: deadZone
        )
        setImageScreenPoint(entityId: entityId, screenPoint: .center, offset: offset, localPoint: .center)
        return entityId
    }

    func testDragWithinRadiusReportsScaledDirection() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")
        let entityId = try makeJoystick()
        let joystick = try XCTUnwrap(scene.get(component: JoystickComponent.self, for: entityId))
        let baseCenter = Self.testBaseCenter

        _ = updateJoystick(at: baseCenter, isPressed: true) // press-down edge, inside base
        let result = updateJoystick(at: baseCenter + simd_float2(15, 0), isPressed: true)

        XCTAssertEqual(result.activeEntityId, entityId)
        XCTAssertEqual(result.direction.x, 0.5, accuracy: 0.001) // 15 / radius(30)
        XCTAssertEqual(result.direction.y, 0, accuracy: 0.001)

        let knobImage = try XCTUnwrap(scene.get(component: ImageComponent.self, for: joystick.knobEntityId))
        XCTAssertEqual(knobImage.tint, joystick.activeTint)
    }

    func testDragBeyondRadiusClampsDirectionToUnitMagnitude() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")
        let entityId = try makeJoystick()
        let baseCenter = Self.testBaseCenter

        _ = updateJoystick(at: baseCenter, isPressed: true)
        let result = updateJoystick(at: baseCenter + simd_float2(300, 0), isPressed: true)

        XCTAssertEqual(result.activeEntityId, entityId)
        XCTAssertEqual(result.direction.x, 1.0, accuracy: 0.001)
        XCTAssertEqual(result.direction.y, 0, accuracy: 0.001)
    }

    func testDragWithinDeadZoneReportsZeroDirection() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")
        let entityId = try makeJoystick() // deadZone 0.2 * radius 30 = 6px
        let baseCenter = Self.testBaseCenter

        _ = updateJoystick(at: baseCenter, isPressed: true)
        let result = updateJoystick(at: baseCenter + simd_float2(3, 0), isPressed: true)

        XCTAssertEqual(result.activeEntityId, entityId)
        XCTAssertEqual(result.direction, .zero)
    }

    func testReleaseSnapsKnobBackToCenterAndZeroesDirection() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")
        let entityId = try makeJoystick()
        let joystick = try XCTUnwrap(scene.get(component: JoystickComponent.self, for: entityId))
        let baseCenter = Self.testBaseCenter

        _ = updateJoystick(at: baseCenter, isPressed: true)
        _ = updateJoystick(at: baseCenter + simd_float2(20, 0), isPressed: true)

        let released = updateJoystick(at: baseCenter + simd_float2(20, 0), isPressed: false)
        XCTAssertNil(released.activeEntityId)
        XCTAssertEqual(released.direction, .zero)

        let knobImage = try XCTUnwrap(scene.get(component: ImageComponent.self, for: joystick.knobEntityId))
        XCTAssertEqual(knobImage.tint, joystick.normalTint)
        XCTAssertEqual(knobImage.screenOffset, baseCenter)
    }

    func testPressOutsideBaseDoesNotCaptureTheJoystick() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")
        let entityId = try makeJoystick()
        _ = entityId

        let result = updateJoystick(at: simd_float2(900, 900), isPressed: true)
        XCTAssertNil(result.activeEntityId)
        XCTAssertEqual(result.direction, .zero)
    }

    // MARK: - Multi-touch (#1499)

    func testMultiTouchTwoPointersDragTwoJoysticksIndependently() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")
        let leftOffset = simd_float2(-300, 0)
        let rightOffset = simd_float2(300, 0)
        let leftJoystick = try makeJoystick(offset: leftOffset)
        let rightJoystick = try makeJoystick(offset: rightOffset)
        let leftCenter = Self.testBaseCenter + leftOffset
        let rightCenter = Self.testBaseCenter + rightOffset

        let pointerLeft = ScreenPointer(id: 1, position: leftCenter, isPressed: true)
        let pointerRight = ScreenPointer(id: 2, position: rightCenter, isPressed: true)
        _ = updateJoystickMultiTouch(pointers: [pointerLeft, pointerRight]) // capture both, press-down edge

        let draggedLeft = ScreenPointer(id: 1, position: leftCenter + simd_float2(10, 0), isPressed: true)
        let draggedRight = ScreenPointer(id: 2, position: rightCenter + simd_float2(0, -10), isPressed: true)
        let results = updateJoystickMultiTouch(pointers: [draggedLeft, draggedRight])

        let byEntity = Dictionary(uniqueKeysWithValues: results.compactMap { result -> (EntityID, simd_float2)? in
            guard let id = result.activeEntityId else { return nil }
            return (id, result.direction)
        })
        XCTAssertEqual(byEntity[leftJoystick]?.x ?? -1, 10.0 / 30.0, accuracy: 0.001)
        XCTAssertEqual(byEntity[leftJoystick]?.y ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(byEntity[rightJoystick]?.x ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(byEntity[rightJoystick]?.y ?? -1, -10.0 / 30.0, accuracy: 0.001)
    }

    func testMultiTouchReleasingOnePointerDoesNotAffectTheOthersJoystick() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")
        let leftOffset = simd_float2(-300, 0)
        let rightOffset = simd_float2(300, 0)
        let leftJoystick = try makeJoystick(offset: leftOffset)
        let rightJoystick = try makeJoystick(offset: rightOffset)
        let leftCenter = Self.testBaseCenter + leftOffset
        let rightCenter = Self.testBaseCenter + rightOffset

        _ = updateJoystickMultiTouch(pointers: [
            ScreenPointer(id: 1, position: leftCenter, isPressed: true),
            ScreenPointer(id: 2, position: rightCenter, isPressed: true),
        ])

        // Pointer 1 releases; pointer 2 keeps dragging.
        let results = updateJoystickMultiTouch(pointers: [
            ScreenPointer(id: 2, position: rightCenter + simd_float2(15, 0), isPressed: true),
        ])

        XCTAssertFalse(results.contains { $0.activeEntityId == leftJoystick }, "released pointer's joystick must not still report active")
        XCTAssertTrue(results.contains { $0.activeEntityId == rightJoystick })

        let leftJoystickComponent = try XCTUnwrap(scene.get(component: JoystickComponent.self, for: leftJoystick))
        let leftKnobImage = try XCTUnwrap(scene.get(component: ImageComponent.self, for: leftJoystickComponent.knobEntityId))
        XCTAssertEqual(leftKnobImage.tint, leftJoystickComponent.normalTint, "left knob must snap back once its pointer releases")
    }

    func testMultiTouchSecondPointerCannotCaptureAnAlreadyCapturedJoystick() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")
        let entityId = try makeJoystick()
        let center = Self.testBaseCenter

        // Pointer 1 captures the one joystick on its press-down edge.
        _ = updateJoystickMultiTouch(pointers: [ScreenPointer(id: 1, position: center, isPressed: true)])

        // Pointer 2 lands on the same base on its own press-down edge -- nothing left to capture.
        let results = updateJoystickMultiTouch(pointers: [
            ScreenPointer(id: 1, position: center, isPressed: true),
            ScreenPointer(id: 2, position: center, isPressed: true),
        ])

        XCTAssertEqual(results.filter { $0.activeEntityId == entityId }.count, 1, "only one pointer may hold a given joystick at a time")
    }

    func testDestroyEntityRemovesJoystickComponentAndKnobEntity() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")
        try writeMinimalUtex(named: "JoystickBase")
        try writeMinimalUtex(named: "JoystickKnob")

        let entityId = createEntity()
        setEntityJoystick(entityId: entityId, baseImageAsset: "JoystickBase", knobImageAsset: "JoystickKnob")
        let joystick = try XCTUnwrap(scene.get(component: JoystickComponent.self, for: entityId))
        let knobEntityId = joystick.knobEntityId

        destroyEntity(entityId: entityId)
        finalizePendingDestroys()

        XCTAssertNil(scene.get(component: JoystickComponent.self, for: entityId))
        XCTAssertNil(scene.get(component: ImageComponent.self, for: knobEntityId), "the knob entity must be torn down too, not leaked")
    }
}
