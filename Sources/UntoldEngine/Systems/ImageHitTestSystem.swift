//
//  ImageHitTestSystem.swift
//  Untold Engine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import simd

public struct ImageHit: Sendable {
    public let entityId: EntityID

    public init(entityId: EntityID) {
        self.entityId = entityId
    }
}

/// Returns the first `interactive` Image entity whose screen-space rect contains `point`, or
/// nil if none do. `point` must already be in the same top-left-origin, y-down viewport pixel
/// space as `renderInfo.viewPort`/image rects -- callers on macOS need to flip AppKit's
/// bottom-left/y-up mouse coordinates first (`simd_float2(InputSystem.shared.mouseX,
/// renderInfo.viewPort.y - InputSystem.shared.mouseY)`); iOS touch coordinates already match.
///
/// Non-interactive images (the default) are never candidates, so decorative/background images
/// don't swallow clicks meant for an overlapping interactive element. There is no z-order
/// between images, so if more than one interactive image's rect contains the point, which one
/// wins is unspecified.
///
/// Always nil under XR stereo rendering, where there is no single screen for a pixel position
/// to mean anything -- same as the image render pass.
public func hitTestImage(at point: simd_float2) -> ImageHit? {
    guard !renderInfo.isXRStereoMode else { return nil }

    for entityId in queryEntities(with: [ImageComponent.self]) {
        guard let imageComponent = scene.get(component: ImageComponent.self, for: entityId),
              imageComponent.interactive
        else { continue }

        let rect = imageComponent.resolvedScreenRect
        if point.x >= rect.origin.x, point.x <= rect.origin.x + rect.size.x,
           point.y >= rect.origin.y, point.y <= rect.origin.y + rect.size.y
        {
            return ImageHit(entityId: entityId)
        }
    }
    return nil
}

/// Same as `hitTestImage(at:)`, but reads the current pointer position for you via
/// `currentScreenPointerPosition()` -- the convenience most callers want, since the point
/// conversion (the macOS AppKit y-flip in particular) is easy to forget.
public func hitTestImage() -> ImageHit? {
    hitTestImage(at: currentScreenPointerPosition())
}
