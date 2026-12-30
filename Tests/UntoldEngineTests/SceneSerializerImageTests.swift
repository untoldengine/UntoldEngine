//
//  SceneSerializerImageTests.swift
//  UntoldEngine
//
//  Scene save/load and the editor's Play/Stop snapshot round-trip an ImageComponent/
//  ButtonComponent the same way TextComponent already does (GH #1474), closing the gap
//  tracked in GH #1482.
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
final class SceneSerializerImageTests: XCTestCase {
    private var previousAssetBasePath: URL?
    private var previousDevice: MTLDevice?
    private var tempRoot: URL!
    private var hasRenderDevice = false

    override func setUp() async throws {
        resetEngineTestState()

        previousAssetBasePath = assetBasePath
        previousDevice = renderInfo.device

        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("SceneSerializerImageTests-\(UUID().uuidString)", isDirectory: true)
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

    func testSceneRoundTripRestoresImageComponent() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")
        try writeMinimalUtex(named: "TestImage")

        let entityId = createEntity()
        setEntityName(entityId: entityId, name: "HUDImage")
        setEntityImage(entityId: entityId, imageAsset: "TestImage", size: .init(32, 16), tint: .init(0.2, 0.4, 0.6, 0.8), interactive: true)
        updateImageUVRect(entityId: entityId, uvRect: .init(0.25, 0.0, 0.5, 1.0))
        setImageScreenPoint(entityId: entityId, screenPoint: .bottomRight, offset: .init(12, 34), localPoint: .bottomRight)

        let snapshot = serializeScene()
        resetEngineTestState()

        deserializeScene(sceneData: snapshot, meshLoadingMode: .sync)

        let restored = try XCTUnwrap(reverseEntityNameMap["HUDImage"]?.first)
        let component = try XCTUnwrap(scene.get(component: ImageComponent.self, for: restored))
        XCTAssertEqual(component.imageAsset, "TestImage")
        XCTAssertEqual(component.size, .init(32, 16))
        XCTAssertEqual(component.tint, .init(0.2, 0.4, 0.6, 0.8))
        XCTAssertEqual(component.uvRect, .init(0.25, 0.0, 0.5, 1.0))
        XCTAssertEqual(component.screenPoint, .bottomRight)
        XCTAssertEqual(component.screenOffset, .init(12, 34))
        XCTAssertEqual(component.localPoint, .bottomRight)
        XCTAssertTrue(component.interactive)
        XCTAssertNotNil(component.image, "the texture should reload the same way setEntityImage loads it")
    }

    func testSceneRoundTripRestoresButtonComponentAlongsideImage() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")
        try writeMinimalUtex(named: "TestButton")

        let entityId = createEntity()
        setEntityName(entityId: entityId, name: "PlayButton")
        setEntityButton(
            entityId: entityId,
            imageAsset: "TestButton",
            size: .init(128, 48),
            normalTint: .init(1, 1, 1, 1),
            hoverTint: .init(0.9, 0.9, 0.9, 1),
            pressedTint: .init(0.7, 0.7, 0.7, 1)
        )

        let snapshot = serializeScene()
        resetEngineTestState()

        deserializeScene(sceneData: snapshot, meshLoadingMode: .sync)

        let restored = try XCTUnwrap(reverseEntityNameMap["PlayButton"]?.first)
        let imageComponent = try XCTUnwrap(scene.get(component: ImageComponent.self, for: restored))
        XCTAssertEqual(imageComponent.imageAsset, "TestButton")
        XCTAssertTrue(imageComponent.interactive, "a button's backing image must stay interactive across a round-trip")

        let buttonComponent = try XCTUnwrap(scene.get(component: ButtonComponent.self, for: restored))
        XCTAssertEqual(buttonComponent.normalTint, .init(1, 1, 1, 1))
        XCTAssertEqual(buttonComponent.hoverTint, .init(0.9, 0.9, 0.9, 1))
        XCTAssertEqual(buttonComponent.pressedTint, .init(0.7, 0.7, 0.7, 1))
    }

    func testSceneDataWithoutImageComponentDoesNotAttachOne() throws {
        let entityId = createEntity()
        setEntityName(entityId: entityId, name: "Plain")

        let snapshot = serializeScene()
        resetEngineTestState()

        deserializeScene(sceneData: snapshot, meshLoadingMode: .sync)

        let restored = try XCTUnwrap(reverseEntityNameMap["Plain"]?.first)
        XCTAssertNil(scene.get(component: ImageComponent.self, for: restored))
        XCTAssertNil(scene.get(component: ButtonComponent.self, for: restored))
    }

    // MARK: - Fixture helpers

    /// Writes a minimal valid single-mip 8x8 `.utex` file to the temp asset root. Mirrors
    /// ImageSystemTests' fixture, local to this file since each test file in this codebase
    /// owns its own `.utex` fixture helper rather than sharing one across test targets.
    private func writeMinimalUtex(named name: String, side: Int = 8) throws {
        // ASTC 4x4 sRGB -- raw value 186 (MTLPixelFormat.astc_4x4_sRGB)
        let pixelFormat: UInt32 = 186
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
    }
}
