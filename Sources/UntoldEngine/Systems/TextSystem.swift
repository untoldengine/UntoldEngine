//
//  TextSystem.swift
//  Untold Engine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import simd

/// Attaches a Text component to `entityId`, loading `fontAsset` (an SDF atlas baked by
/// `untoldengine font-bake`: a `.utex` atlas plus its `.fontmetrics.json` sidecar,
/// resolved the same way other engine assets are, e.g. from `GameData/Fonts`).
///
/// No rendering happens yet -- this only makes the text, font atlas, color and size
/// available on the entity for a future render pass to consume.
public func setEntityText(
    entityId: EntityID,
    text: String,
    fontAsset: String,
    withExtension: String? = nil,
    color: simd_float4 = .init(1, 1, 1, 1),
    size: Float = 1.0
) {
    registerComponent(entityId: entityId, componentType: TextComponent.self)
    guard let textComponent = scene.get(component: TextComponent.self, for: entityId) else {
        handleError(.noTextComponent, entityId)
        return
    }

    let (filename, ext) = resolveAssetFilenameExtension(fontAsset, withExtension)
    guard let atlasURL = resolveProbedAssetURL(filename: filename, ext: ext, probeExtensions: ["utex"]) else {
        handleError(.fontAssetNotFound, filename)
        return
    }
    let metricsURL = atlasURL.deletingPathExtension().appendingPathExtension("fontmetrics.json")

    textComponent.text = text
    textComponent.fontAsset = filename
    textComponent.color = color
    textComponent.size = size
    textComponent.fontAtlas = FontAtlasLoader.load(atlasURL: atlasURL, metricsURL: metricsURL, device: renderInfo.device)
}

public func updateEntityText(entityId: EntityID, text: String) {
    guard let textComponent = scene.get(component: TextComponent.self, for: entityId) else {
        handleError(.noTextComponent, entityId)
        return
    }
    textComponent.text = text
}

public func getEntityText(entityId: EntityID) -> String {
    guard let textComponent = scene.get(component: TextComponent.self, for: entityId) else {
        handleError(.noTextComponent, entityId)
        return ""
    }
    return textComponent.text
}

public func updateTextColor(entityId: EntityID, color: simd_float4) {
    guard let textComponent = scene.get(component: TextComponent.self, for: entityId) else {
        handleError(.noTextComponent, entityId)
        return
    }
    textComponent.color = color
}

public func updateTextSize(entityId: EntityID, size: Float) {
    guard let textComponent = scene.get(component: TextComponent.self, for: entityId) else {
        handleError(.noTextComponent, entityId)
        return
    }
    textComponent.size = size
}

/// Pins the entity's text at a fixed anchor point on screen, offset by a pixel amount
/// (y-down) from that anchor -- a HUD/UI label, unaffected by camera movement -- switching
/// its placementMode to .screenSpace. Anchoring (rather than an absolute pixel position)
/// keeps placement resolution/aspect-independent: a label anchored .bottomRight with offset
/// (-20, -20) stays 20px from that corner on any screen size. Not supported in XR stereo
/// rendering (no single screen to pin to); the text render pass silently skips .screenSpace
/// entities while renderInfo.isXRStereoMode is true.
public func setEntityTextScreenPosition(
    entityId: EntityID, screenPoint: ScreenPoint = .topLeft, offset: simd_float2 = .zero, localPoint: ScreenPoint = .center
) {
    guard let textComponent = scene.get(component: TextComponent.self, for: entityId) else {
        handleError(.noTextComponent, entityId)
        return
    }
    textComponent.placementMode = .screenSpace
    textComponent.screenPoint = screenPoint
    textComponent.screenOffset = offset
    textComponent.localPoint = localPoint
}

/// Sets which point of the label's own bounding box (total advance width x ascent+descent)
/// aligns to its screenPoint/entity position -- e.g. `screenPoint: .center` + `localPoint:
/// .center` truly centers the label. Applies in both placement modes; use this directly for
/// world-space text, which never calls `setEntityTextScreenPosition`.
public func setTextLocalPoint(entityId: EntityID, _ localPoint: ScreenPoint) {
    guard let textComponent = scene.get(component: TextComponent.self, for: entityId) else {
        handleError(.noTextComponent, entityId)
        return
    }
    textComponent.localPoint = localPoint
}

public func getTextLocalPoint(entityId: EntityID) -> ScreenPoint {
    guard let textComponent = scene.get(component: TextComponent.self, for: entityId) else {
        handleError(.noTextComponent, entityId)
        return .center
    }
    return textComponent.localPoint
}
