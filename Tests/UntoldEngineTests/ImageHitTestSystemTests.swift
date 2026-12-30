//
//  ImageHitTestSystemTests.swift
//  UntoldEngine
//
//  hitTestImage(at:): interactive opt-in, rect containment, XR-stereo gating.
//
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import simd
@testable import UntoldEngine
import XCTest

@MainActor
final class ImageHitTestSystemTests: XCTestCase {
    private var originalViewport: simd_float2!
    private var originalXRStereoMode = false

    override func setUp() {
        super.setUp()
        resetEngineTestState()
        originalViewport = renderInfo.viewPort
        originalXRStereoMode = renderInfo.isXRStereoMode
        renderInfo.viewPort = simd_float2(1000, 1000)
        renderInfo.isXRStereoMode = false
    }

    override func tearDown() {
        renderInfo.viewPort = originalViewport
        renderInfo.isXRStereoMode = originalXRStereoMode
        resetEngineTestState()
        super.tearDown()
    }

    /// Attaches an ImageComponent directly, bypassing texture loading entirely -- hit-testing
    /// only reads placement/size/interactive fields, never the backing texture.
    @discardableResult
    private func makeImage(
        screenPoint: ScreenPoint = .topLeft,
        offset: simd_float2 = .zero,
        size: simd_float2 = .init(100, 50),
        interactive: Bool = false
    ) -> EntityID {
        let entityId = createEntity()
        registerComponent(entityId: entityId, componentType: ImageComponent.self)
        let component = scene.get(component: ImageComponent.self, for: entityId)!
        component.screenPoint = screenPoint
        component.screenOffset = offset
        component.size = size
        component.interactive = interactive
        // Pinned explicitly: ImageComponent.localPoint now defaults to .center (matching
        // Unity), but these tests' rect math is written assuming screenPoint is the content's
        // own top-left corner.
        component.localPoint = .topLeft
        return entityId
    }

    func testPointInsideInteractiveImageRectHits() {
        let entityId = makeImage(screenPoint: .topLeft, offset: .zero, size: .init(100, 50), interactive: true)
        let hit = hitTestImage(at: simd_float2(50, 25))
        XCTAssertEqual(hit?.entityId, entityId)
    }

    func testPointOutsideInteractiveImageRectMisses() {
        makeImage(screenPoint: .topLeft, offset: .zero, size: .init(100, 50), interactive: true)
        XCTAssertNil(hitTestImage(at: simd_float2(200, 200)))
    }

    func testNonInteractiveImageNeverHitsEvenInsideItsRect() {
        makeImage(screenPoint: .topLeft, offset: .zero, size: .init(100, 50), interactive: false)
        XCTAssertNil(hitTestImage(at: simd_float2(50, 25)))
    }

    func testInteractiveDefaultsToFalseFromSetEntityImage() {
        let entityId = createEntity()
        setEntityImage(entityId: entityId, imageAsset: "NoSuchAsset")
        XCTAssertFalse(getImageInteractive(entityId: entityId))
    }

    func testXRStereoModeAlwaysMissesRegardlessOfPoint() {
        let entityId = makeImage(screenPoint: .topLeft, offset: .zero, size: .init(100, 50), interactive: true)
        renderInfo.isXRStereoMode = true
        XCTAssertNil(hitTestImage(at: simd_float2(50, 25)))
        _ = entityId
    }

    func testTwoNonOverlappingInteractiveImagesEachResolveToTheirOwnEntity() {
        let left = makeImage(screenPoint: .topLeft, offset: .zero, size: .init(100, 50), interactive: true)
        let right = makeImage(screenPoint: .topRight, offset: simd_float2(-100, 0), size: .init(100, 50), interactive: true)

        XCTAssertEqual(hitTestImage(at: simd_float2(50, 25))?.entityId, left)
        XCTAssertEqual(hitTestImage(at: simd_float2(950, 25))?.entityId, right)
    }
}
