//
//  ScreenPointTests.swift
//  UntoldEngine
//
//  screenPoint+localPoint resolution: ImageComponent.resolvedScreenRect's localPoint
//  subtraction, and RenderPasses.localPointOffset's baseline-relative mapping for text.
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
final class ScreenPointTests: XCTestCase {
    private var originalViewport: simd_float2!

    override func setUp() {
        super.setUp()
        resetEngineTestState()
        originalViewport = renderInfo.viewPort
        renderInfo.viewPort = simd_float2(1000, 1000)
    }

    override func tearDown() {
        renderInfo.viewPort = originalViewport
        resetEngineTestState()
        super.tearDown()
    }

    // MARK: - ImageComponent.resolvedScreenRect

    private func makeImage(screenPoint: ScreenPoint, localPoint: ScreenPoint, offset: simd_float2 = .zero, size: simd_float2 = .init(100, 50)) -> ImageComponent {
        let entityId = createEntity()
        registerComponent(entityId: entityId, componentType: ImageComponent.self)
        let component = scene.get(component: ImageComponent.self, for: entityId)!
        component.screenPoint = screenPoint
        component.screenOffset = offset
        component.localPoint = localPoint
        component.size = size
        return component
    }

    func testTopLeftLocalPointMatchesPreExistingBehavior() {
        let image = makeImage(screenPoint: .topLeft, localPoint: .topLeft)
        let rect = image.resolvedScreenRect
        XCTAssertEqual(rect.origin, .zero, "default localPoint must not change the existing top-left-screenPoint behavior")
    }

    func testCenterScreenPointWithCenterLocalPointTrulyCenters() {
        let image = makeImage(screenPoint: .center, localPoint: .center, size: .init(100, 50))
        let rect = image.resolvedScreenRect
        // viewport center (500,500) minus half the size (50,25) = the content's top-left corner.
        XCTAssertEqual(rect.origin, simd_float2(450, 475))
        let contentCenter = rect.origin + rect.size / 2
        XCTAssertEqual(contentCenter, simd_float2(500, 500), "the content's own center must land exactly on the viewport's center")
    }

    func testBottomRightScreenPointWithBottomRightLocalPointStaysFlushInTheCorner() {
        let image = makeImage(screenPoint: .bottomRight, localPoint: .bottomRight, offset: simd_float2(-20, -20), size: .init(100, 50))
        let rect = image.resolvedScreenRect
        let contentBottomRight = rect.origin + rect.size
        // viewport bottom-right is (1000,1000); inset by the 20px offset on both axes.
        XCTAssertEqual(contentBottomRight, simd_float2(980, 980), "bottom-right localPoint must keep the content's own bottom-right corner, not its top-left, at the inset position")
    }

    // MARK: - RenderPasses.localPointOffset (text)

    private func makeTextComponent(localPoint: ScreenPoint, width: Float, ascent: Float, descent: Float) -> TextComponent {
        let component = TextComponent()
        component.localPoint = localPoint
        component.cachedBoundsWidth = width
        component.cachedBoundsAscent = ascent
        component.cachedBoundsDescent = descent
        return component
    }

    func testTopLeftLocalPointOffsetIsZeroXAndTheFullAscent() {
        let component = makeTextComponent(localPoint: .topLeft, width: 100, ascent: 20, descent: 5)
        let offset = RenderPasses.localPointOffset(for: component)
        // top-left localPoint: x=0 (left edge), y=ascent (the visual top, in baseline-relative y-up space).
        XCTAssertEqual(offset, simd_float2(0, 20))
    }

    func testCenterLocalPointOffsetIsHalfWidthAndHalfOfAscentMinusDescent() {
        let component = makeTextComponent(localPoint: .center, width: 100, ascent: 20, descent: 10)
        let offset = RenderPasses.localPointOffset(for: component)
        // x = half the width; y = ascent - 0.5*(ascent+descent) = 0.5*(ascent-descent).
        XCTAssertEqual(offset, simd_float2(50, 5))
    }

    func testBottomRightLocalPointOffsetIsFullWidthAndNegativeDescent() {
        let component = makeTextComponent(localPoint: .bottomRight, width: 100, ascent: 20, descent: 10)
        let offset = RenderPasses.localPointOffset(for: component)
        // x = full width; y = ascent - 1.0*(ascent+descent) = -descent (the visual bottom).
        XCTAssertEqual(offset, simd_float2(100, -10))
    }
}
