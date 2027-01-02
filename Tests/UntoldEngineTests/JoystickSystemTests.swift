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

    private let normalTint = simd_float4(1, 1, 1, 1)
    private let activeTint = simd_float4(0.7, 0.7, 0.7, 1)

    override func setUp() async throws {
        resetEngineTestState()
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
