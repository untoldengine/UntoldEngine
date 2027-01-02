//
//  ButtonSystem.swift
//  Untold Engine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import simd

/// Attaches an interactive Image component to `entityId` (see `setEntityImage`) plus a Button
/// component holding per-state tints, which `updateButtons(at:isPressed:)` applies each frame.
public func setEntityButton(
    entityId: EntityID,
    imageAsset: String,
    withExtension: String? = nil,
    size: simd_float2 = .init(128, 48),
    normalTint: simd_float4 = .init(1, 1, 1, 1),
    hoverTint: simd_float4 = .init(1, 1, 1, 1),
    pressedTint: simd_float4 = .init(1, 1, 1, 1)
) {
    setEntityImage(entityId: entityId, imageAsset: imageAsset, withExtension: withExtension, size: size, tint: normalTint, interactive: true)

    registerComponent(entityId: entityId, componentType: ButtonComponent.self)
    guard let buttonComponent = scene.get(component: ButtonComponent.self, for: entityId) else {
        handleError(.noButtonComponent, entityId)
        return
    }
    buttonComponent.normalTint = normalTint
    buttonComponent.hoverTint = hoverTint
    buttonComponent.pressedTint = pressedTint
}

public func updateButtonTints(
    entityId: EntityID, normalTint: simd_float4, hoverTint: simd_float4, pressedTint: simd_float4
) {
    guard let buttonComponent = scene.get(component: ButtonComponent.self, for: entityId) else {
        handleError(.noButtonComponent, entityId)
        return
    }
    buttonComponent.normalTint = normalTint
    buttonComponent.hoverTint = hoverTint
    buttonComponent.pressedTint = pressedTint
}

public struct ButtonUpdateResult: Sendable {
    public let hoveredEntityId: EntityID?
    public let clickedEntityId: EntityID?

    public init(hoveredEntityId: EntityID?, clickedEntityId: EntityID?) {
        self.hoveredEntityId = hoveredEntityId
        self.clickedEntityId = clickedEntityId
    }
}

private final class ButtonRuntimeState: @unchecked Sendable {
    let lock = NSLock()
    var wasPressed = false
}

private let buttonRuntimeState = ButtonRuntimeState()

/// Updates every Button entity's tint for this frame (hover/pressed/normal) and reports which
/// one, if any, is hovered and which was just clicked. `point` and `isPressed` are whatever the
/// app already computed for `hitTestImage(at:)`/its own press tracking -- this is a plain
/// per-frame poll, same convention as the rest of the input system, not a callback.
///
/// Hover/press are purely visual (no camera/scene dependency); "clicked" fires on the
/// press-down edge (isPressed transitions false -> true while hovering a button), not on
/// release -- there's no "drag off before releasing cancels the click" tracking in v1.
@discardableResult
public func updateButtons(at point: simd_float2, isPressed: Bool) -> ButtonUpdateResult {
    let hit = hitTestImage(at: point)
    let hoveredEntityId: EntityID? = hit.flatMap { hit in
        scene.get(component: ButtonComponent.self, for: hit.entityId) != nil ? hit.entityId : nil
    }

    for entityId in queryEntities(with: [ButtonComponent.self, ImageComponent.self]) {
        guard let buttonComponent = scene.get(component: ButtonComponent.self, for: entityId),
              let imageComponent = scene.get(component: ImageComponent.self, for: entityId)
        else { continue }

        if entityId == hoveredEntityId {
            imageComponent.tint = isPressed ? buttonComponent.pressedTint : buttonComponent.hoverTint
        } else {
            imageComponent.tint = buttonComponent.normalTint
        }
    }

    buttonRuntimeState.lock.lock()
    let wasPressed = buttonRuntimeState.wasPressed
    buttonRuntimeState.wasPressed = isPressed
    buttonRuntimeState.lock.unlock()

    let clickedEntityId = (isPressed && !wasPressed) ? hoveredEntityId : nil
    return ButtonUpdateResult(hoveredEntityId: hoveredEntityId, clickedEntityId: clickedEntityId)
}

/// Same as `updateButtons(at:isPressed:)`, but reads the current pointer position for you via
/// `currentScreenPointerPosition()` -- the convenience most callers want, since the point
/// conversion (the macOS AppKit y-flip in particular) is easy to forget.
@discardableResult
public func updateButtons(isPressed: Bool) -> ButtonUpdateResult {
    updateButtons(at: currentScreenPointerPosition(), isPressed: isPressed)
}

/// Same as `updateButtons(isPressed:)`, but also reads `isPressed` for you via
/// `isScreenPointerPressed()` -- the one-line call site that works unchanged on macOS
/// (mouse) and iOS (touch). Hover tint never triggers on iOS: there's no "near but not
/// touching" signal on a touchscreen, so only the pressed/normal tints are reachable there.
@discardableResult
public func updateButtons() -> ButtonUpdateResult {
    updateButtons(at: currentScreenPointerPosition(), isPressed: isScreenPointerPressed())
}
