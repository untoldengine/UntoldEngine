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

private final class MultiTouchButtonRuntimeState: @unchecked Sendable {
    let lock = NSLock()
    var wasPressedByPointer: [Int: Bool] = [:]
}

private let multiTouchButtonRuntimeState = MultiTouchButtonRuntimeState()

/// Multi-touch-aware counterpart to `updateButtons()`: polls `activeScreenPointers()`
/// instead of a single position/isPressed pair, so independent simultaneous touches each
/// drive their own hover/press/click state -- e.g. tapping a button with one finger while
/// a different finger holds a virtual joystick (`updateJoystickMultiTouch()`) doesn't
/// interfere with either. On macOS (one pointer, the mouse) this behaves the same as
/// `updateButtons()`; use whichever matches your app's input model, not both for the same
/// buttons in the same frame (each has its own runtime state, so mixing them per-entity is
/// undefined in practice even though nothing stops you from calling both).
///
/// Tint is resolved once per button from *all* pointers together, not per pointer, so a
/// button isn't repeatedly reset to `normalTint` by a pointer not hovering it just because
/// another pointer is handled later in the pass: pressed beats hovered beats normal.
@discardableResult
public func updateButtonsMultiTouch() -> [ButtonUpdateResult] {
    updateButtonsMultiTouch(pointers: activeScreenPointers())
}

/// The pointer-list-taking core of `updateButtonsMultiTouch()`, split out so tests can
/// inject synthetic pointers -- `activeScreenPointers()` only ever reports one real pointer
/// on macOS (the platform tests run on), so exercising independent multi-pointer behavior
/// deterministically needs this seam.
func updateButtonsMultiTouch(pointers: [ScreenPointer]) -> [ButtonUpdateResult] {
    var hoveredEntityByPointer: [Int: EntityID] = [:]
    for pointer in pointers {
        if let hit = hitTestImage(at: pointer.position),
           scene.get(component: ButtonComponent.self, for: hit.entityId) != nil
        {
            hoveredEntityByPointer[pointer.id] = hit.entityId
        }
    }

    for entityId in queryEntities(with: [ButtonComponent.self, ImageComponent.self]) {
        guard let buttonComponent = scene.get(component: ButtonComponent.self, for: entityId),
              let imageComponent = scene.get(component: ImageComponent.self, for: entityId)
        else { continue }

        var isHovered = false
        var isPressed = false
        for pointer in pointers where hoveredEntityByPointer[pointer.id] == entityId {
            isHovered = true
            if pointer.isPressed { isPressed = true }
        }

        imageComponent.tint = isPressed ? buttonComponent.pressedTint : (isHovered ? buttonComponent.hoverTint : buttonComponent.normalTint)
    }

    multiTouchButtonRuntimeState.lock.lock()
    let wasPressedByPointer = multiTouchButtonRuntimeState.wasPressedByPointer
    multiTouchButtonRuntimeState.lock.unlock()

    var results: [ButtonUpdateResult] = []
    var newWasPressedByPointer: [Int: Bool] = [:]
    for pointer in pointers {
        newWasPressedByPointer[pointer.id] = pointer.isPressed
        guard let hoveredEntityId = hoveredEntityByPointer[pointer.id] else { continue }

        let wasPressed = wasPressedByPointer[pointer.id] ?? false
        let clickedEntityId = (pointer.isPressed && !wasPressed) ? hoveredEntityId : nil
        results.append(ButtonUpdateResult(hoveredEntityId: hoveredEntityId, clickedEntityId: clickedEntityId))
    }

    multiTouchButtonRuntimeState.lock.lock()
    multiTouchButtonRuntimeState.wasPressedByPointer = newWasPressedByPointer
    multiTouchButtonRuntimeState.lock.unlock()

    return results
}
