//
//  ImageSystem.swift
//  Untold Engine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import simd

/// Attaches an Image component to `entityId`, loading `imageAsset` (a sprite texture baked by
/// `untoldengine texbake`: a `.utex` file, resolved the same way other engine assets are).
///
/// The image is a screen-space HUD element by default, anchored to the top-left of the
/// viewport at `screenOffset` zero -- use `setImageScreenPoint` to change that.
public func setEntityImage(
    entityId: EntityID,
    imageAsset: String,
    withExtension: String? = nil,
    size: simd_float2 = .init(64, 64),
    tint: simd_float4 = .init(1, 1, 1, 1),
    interactive: Bool = false
) {
    registerComponent(entityId: entityId, componentType: ImageComponent.self)
    guard let imageComponent = scene.get(component: ImageComponent.self, for: entityId) else {
        handleError(.noImageComponent, entityId)
        return
    }

    let (filename, ext) = resolveAssetFilenameExtension(imageAsset, withExtension)
    guard let imageURL = resolveProbedAssetURL(filename: filename, ext: ext, probeExtensions: ["utex"]) else {
        handleError(.imageAssetNotFound, filename)
        return
    }

    imageComponent.imageAsset = filename
    imageComponent.size = size
    imageComponent.tint = tint
    imageComponent.interactive = interactive
    imageComponent.image = ImageAssetLoader.load(url: imageURL, device: renderInfo.device)
}

public func updateImageTint(entityId: EntityID, tint: simd_float4) {
    guard let imageComponent = scene.get(component: ImageComponent.self, for: entityId) else {
        handleError(.noImageComponent, entityId)
        return
    }
    imageComponent.tint = tint
}

public func getImageTint(entityId: EntityID) -> simd_float4 {
    guard let imageComponent = scene.get(component: ImageComponent.self, for: entityId) else {
        handleError(.noImageComponent, entityId)
        return .init(1, 1, 1, 1)
    }
    return imageComponent.tint
}

public func updateImageSize(entityId: EntityID, size: simd_float2) {
    guard let imageComponent = scene.get(component: ImageComponent.self, for: entityId) else {
        handleError(.noImageComponent, entityId)
        return
    }
    imageComponent.size = size
}

public func getImageSize(entityId: EntityID) -> simd_float2 {
    guard let imageComponent = scene.get(component: ImageComponent.self, for: entityId) else {
        handleError(.noImageComponent, entityId)
        return .zero
    }
    return imageComponent.size
}

/// Sets the normalized sub-region of the texture to sample (xy = origin, zw = size),
/// reserved for a future sprite-sheet/atlas feature.
public func updateImageUVRect(entityId: EntityID, uvRect: simd_float4) {
    guard let imageComponent = scene.get(component: ImageComponent.self, for: entityId) else {
        handleError(.noImageComponent, entityId)
        return
    }
    imageComponent.uvRect = uvRect
}

/// Sets whether `hitTestImage(at:)` should consider this image a click/tap target. Defaults
/// to false from `setEntityImage` -- decorative/background images don't swallow clicks meant
/// for an overlapping interactive element.
public func setImageInteractive(entityId: EntityID, _ interactive: Bool) {
    guard let imageComponent = scene.get(component: ImageComponent.self, for: entityId) else {
        handleError(.noImageComponent, entityId)
        return
    }
    imageComponent.interactive = interactive
}

public func getImageInteractive(entityId: EntityID) -> Bool {
    guard let imageComponent = scene.get(component: ImageComponent.self, for: entityId) else {
        handleError(.noImageComponent, entityId)
        return false
    }
    return imageComponent.interactive
}

/// Pins the entity's image at a fixed reference point on screen, offset by a pixel amount
/// (y-down) from that point, same convention as `setEntityTextScreenPosition`. Not
/// supported in XR stereo rendering; the image render pass silently skips all entities
/// while renderInfo.isXRStereoMode is true.
public func setImageScreenPoint(
    entityId: EntityID, screenPoint: ScreenPoint = .topLeft, offset: simd_float2 = .zero, localPoint: ScreenPoint = .center
) {
    guard let imageComponent = scene.get(component: ImageComponent.self, for: entityId) else {
        handleError(.noImageComponent, entityId)
        return
    }
    imageComponent.screenPoint = screenPoint
    imageComponent.screenOffset = offset
    imageComponent.localPoint = localPoint
}

/// Sets which point of the image's own rect aligns to its resolved screenPoint -- e.g.
/// `screenPoint: .center` + `localPoint: .center` truly centers the image. Independent of
/// `setImageScreenPoint`'s screenPoint/offset, for changing localPoint alone.
public func setImageLocalPoint(entityId: EntityID, _ localPoint: ScreenPoint) {
    guard let imageComponent = scene.get(component: ImageComponent.self, for: entityId) else {
        handleError(.noImageComponent, entityId)
        return
    }
    imageComponent.localPoint = localPoint
}

public func getImageLocalPoint(entityId: EntityID) -> ScreenPoint {
    guard let imageComponent = scene.get(component: ImageComponent.self, for: entityId) else {
        handleError(.noImageComponent, entityId)
        return .center
    }
    return imageComponent.localPoint
}
