//
//  ImageSystemTests.swift
//  UntoldEngine
//
//  The runtime Image component: attaching it via setEntityImage (loading a real
//  .utex sprite texture), its update/read functions, and its cleanup lifecycle.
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
final class ImageSystemTests: XCTestCase {
    private var previousAssetBasePath: URL?
    private var previousDevice: MTLDevice?
    private var tempRoot: URL!
    private var hasRenderDevice = false

    override func setUp() async throws {
        resetEngineTestState()

        previousAssetBasePath = assetBasePath
        previousDevice = renderInfo.device

        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ImageSystemTests-\(UUID().uuidString)", isDirectory: true)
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

    func testSetEntityImageAttachesComponentAndLoadsTexture() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")

        let url = try writeMinimalUtex(named: "TestImage")
        _ = url

        let entityId = createEntity()
        setEntityImage(entityId: entityId, imageAsset: "TestImage")

        let component = try XCTUnwrap(scene.get(component: ImageComponent.self, for: entityId))
        XCTAssertEqual(component.imageAsset, "TestImage")

        let asset = try XCTUnwrap(component.image)
        XCTAssertEqual(asset.texture.width, 8)
        XCTAssertEqual(asset.texture.height, 8)
    }

    func testUpdateFunctionsMutateTheComponent() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")
        _ = try writeMinimalUtex(named: "TestImage")

        let entityId = createEntity()
        setEntityImage(entityId: entityId, imageAsset: "TestImage")

        updateImageTint(entityId: entityId, tint: .init(1, 0, 0, 1))
        XCTAssertEqual(getImageTint(entityId: entityId), .init(1, 0, 0, 1))

        updateImageSize(entityId: entityId, size: .init(128, 32))
        XCTAssertEqual(getImageSize(entityId: entityId), .init(128, 32))

        updateImageUVRect(entityId: entityId, uvRect: .init(0.5, 0, 0.5, 1))
        let component = try XCTUnwrap(scene.get(component: ImageComponent.self, for: entityId))
        XCTAssertEqual(component.uvRect, .init(0.5, 0, 0.5, 1))
    }

    func testSetImageScreenAnchorDefaultsToTopLeftAnchorWithZeroOffset() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")
        _ = try writeMinimalUtex(named: "TestImage")

        let entityId = createEntity()
        setEntityImage(entityId: entityId, imageAsset: "TestImage")
        setImageScreenAnchor(entityId: entityId)

        let component = try XCTUnwrap(scene.get(component: ImageComponent.self, for: entityId))
        XCTAssertEqual(component.screenAnchor, .topLeft)
        XCTAssertEqual(component.screenOffset, .zero)
    }

    func testSetImageScreenAnchorStoresAnchorAndOffsetIndependently() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")
        _ = try writeMinimalUtex(named: "TestImage")

        let entityId = createEntity()
        setEntityImage(entityId: entityId, imageAsset: "TestImage")
        setImageScreenAnchor(entityId: entityId, anchor: .bottomRight, offset: .init(-20, -20))

        let component = try XCTUnwrap(scene.get(component: ImageComponent.self, for: entityId))
        XCTAssertEqual(component.screenAnchor, .bottomRight)
        XCTAssertEqual(component.screenOffset, .init(-20, -20))
    }

    func testUpdateFunctionsLogAndNoOpWithoutAComponent() {
        let entityId = createEntity()

        updateImageTint(entityId: entityId, tint: .init(0, 0, 0, 0))
        updateImageSize(entityId: entityId, size: .zero)

        XCTAssertNil(scene.get(component: ImageComponent.self, for: entityId))
        XCTAssertEqual(getImageTint(entityId: entityId), .init(1, 1, 1, 1))
        XCTAssertEqual(getImageSize(entityId: entityId), .zero)
    }

    func testDestroyEntityRemovesTheImageComponent() throws {
        try XCTSkipUnless(hasRenderDevice, "no Metal device on this machine")
        _ = try writeMinimalUtex(named: "TestImage")

        let entityId = createEntity()
        setEntityImage(entityId: entityId, imageAsset: "TestImage")
        XCTAssertNotNil(scene.get(component: ImageComponent.self, for: entityId))

        destroyEntity(entityId: entityId)
        finalizePendingDestroys()

        XCTAssertNil(scene.get(component: ImageComponent.self, for: entityId))
    }

    func testSetEntityImageWithUnknownAssetLogsAndDoesNotAttachATexture() throws {
        let entityId = createEntity()
        setEntityImage(entityId: entityId, imageAsset: "NoSuchImage")

        let component = try XCTUnwrap(scene.get(component: ImageComponent.self, for: entityId))
        XCTAssertNil(component.image)
    }

    // MARK: - Fixture helpers

    /// Writes a minimal valid single-mip 8x8 `.utex` file to the temp asset root and returns
    /// its URL. Mirrors NativeTextureLoaderTests' fixture, local to this file since each test
    /// file in this codebase owns its own `.utex` fixture helper rather than sharing one
    /// across test targets.
    @discardableResult
    private func writeMinimalUtex(named name: String, side: Int = 8) throws -> URL {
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

        // Written under Images/, mirroring the real GameData/Images layout -- setEntityImage
        // resolves by filename alone, so this is what actually exercises LoadingSystem's
        // "Images" search path rather than its flat-root fallback.
        let imagesDir = tempRoot.appendingPathComponent("Images", isDirectory: true)
        try FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        let url = imagesDir.appendingPathComponent("\(name).utex")
        try writer.data.write(to: url)
        return url
    }
}
