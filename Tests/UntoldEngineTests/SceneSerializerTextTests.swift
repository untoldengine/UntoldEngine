//
//  SceneSerializerTextTests.swift
//  UntoldEngine
//
//  Scene save/load and the editor's Play/Stop snapshot round-trip a TextComponent
//  the same way they already round-trip animations (GH #1474).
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
final class SceneSerializerTextTests: XCTestCase {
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
            .appendingPathComponent("SceneSerializerTextTests-\(UUID().uuidString)", isDirectory: true)
        let fontsDirectory = tempRoot.appendingPathComponent("Fonts", isDirectory: true)
        try FileManager.default.createDirectory(at: fontsDirectory, withIntermediateDirectories: true)

        let options = UntoldFontCookOptions(fontPath: systemFontURL, outputDirectory: fontsDirectory, baseName: "TestFont", charset: "AB.")
        _ = try UntoldFontCooker.cook(options: options)
        assetBasePath = tempRoot

        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal device available")
        }
        renderInfo.device = device
        hasRenderDevice = true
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

    func testSceneRoundTripRestoresWorldSpaceText() throws {
        let entityId = createEntity()
        setEntityName(entityId: entityId, name: "Label")
        setEntityText(entityId: entityId, text: "AB", fontAsset: "TestFont", color: .init(0.1, 0.2, 0.3, 1.0), size: 2.5)

        let snapshot = serializeScene()
        resetEngineTestState()

        deserializeScene(sceneData: snapshot, meshLoadingMode: .sync)

        let restored = try XCTUnwrap(reverseEntityNameMap["Label"]?.first)
        let component = try XCTUnwrap(scene.get(component: TextComponent.self, for: restored))
        XCTAssertEqual(component.text, "AB")
        XCTAssertEqual(component.fontAsset, "TestFont")
        XCTAssertEqual(component.color, .init(0.1, 0.2, 0.3, 1.0))
        XCTAssertEqual(component.size, 2.5)
        XCTAssertEqual(component.placementMode, .worldSpace)
        XCTAssertNotNil(component.fontAtlas, "the atlas should reload the same way setEntityText loads it")
    }

    func testSceneRoundTripRestoresScreenSpacePlacement() throws {
        let entityId = createEntity()
        setEntityName(entityId: entityId, name: "HUDLabel")
        setEntityText(entityId: entityId, text: "A", fontAsset: "TestFont")
        setEntityTextScreenPosition(entityId: entityId, screenPoint: .bottomRight, offset: .init(12, 34))

        let snapshot = serializeScene()
        resetEngineTestState()

        deserializeScene(sceneData: snapshot, meshLoadingMode: .sync)

        let restored = try XCTUnwrap(reverseEntityNameMap["HUDLabel"]?.first)
        let component = try XCTUnwrap(scene.get(component: TextComponent.self, for: restored))
        XCTAssertEqual(component.placementMode, .screenSpace)
        XCTAssertEqual(component.screenPoint, .bottomRight)
        XCTAssertEqual(component.screenOffset, .init(12, 34))
    }

    func testSceneDataWithoutTextComponentDoesNotAttachOne() throws {
        let entityId = createEntity()
        setEntityName(entityId: entityId, name: "Plain")

        let snapshot = serializeScene()
        resetEngineTestState()

        deserializeScene(sceneData: snapshot, meshLoadingMode: .sync)

        let restored = try XCTUnwrap(reverseEntityNameMap["Plain"]?.first)
        XCTAssertNil(scene.get(component: TextComponent.self, for: restored))
    }
}
