//
//  JoystickSystem.swift
//  Untold Engine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import simd

/// Attaches an interactive Image component to `entityId` (the joystick's base/ring, see
/// `setEntityImage`) plus a Joystick component, and creates a second entity for the
/// draggable knob with its own (non-interactive) Image component. `entityId` is the handle
/// callers use for everything afterward -- `updateJoystick(at:isPressed:)` reads/writes both
/// entities via `JoystickComponent.knobEntityId`.
public func setEntityJoystick(
    entityId: EntityID,
    baseImageAsset: String,
    knobImageAsset: String,
    withExtension: String? = nil,
    baseSize: simd_float2 = .init(120, 120),
    knobSize: simd_float2 = .init(56, 56),
    radius: Float = 32,
    deadZone: Float = 0.1,
    normalTint: simd_float4 = .init(1, 1, 1, 1),
    activeTint: simd_float4 = .init(1, 1, 1, 1)
) {
    setEntityImage(entityId: entityId, imageAsset: baseImageAsset, withExtension: withExtension, size: baseSize, tint: normalTint, interactive: true)

    let knobEntityId = createEntity()
    setEntityImage(entityId: knobEntityId, imageAsset: knobImageAsset, withExtension: withExtension, size: knobSize, tint: normalTint, interactive: false)

    registerComponent(entityId: entityId, componentType: JoystickComponent.self)
    guard let joystickComponent = scene.get(component: JoystickComponent.self, for: entityId) else {
        handleError(.noJoystickComponent, entityId)
        return
    }
    joystickComponent.knobEntityId = knobEntityId
    joystickComponent.radius = radius
    joystickComponent.deadZone = deadZone
    joystickComponent.normalTint = normalTint
    joystickComponent.activeTint = activeTint
}

public func updateJoystickTints(
    entityId: EntityID, normalTint: simd_float4, activeTint: simd_float4
) {
    guard let joystickComponent = scene.get(component: JoystickComponent.self, for: entityId) else {
        handleError(.noJoystickComponent, entityId)
        return
    }
    joystickComponent.normalTint = normalTint
    joystickComponent.activeTint = activeTint
}

public func getJoystickKnobEntityId(entityId: EntityID) -> EntityID? {
    guard let joystickComponent = scene.get(component: JoystickComponent.self, for: entityId) else {
        handleError(.noJoystickComponent, entityId)
        return nil
    }
    return joystickComponent.knobEntityId
}

public struct JoystickUpdateResult: Sendable {
    public let activeEntityId: EntityID?
    /// Direction from the base's center to the (clamped) knob position, scaled so its
    /// magnitude is 0...1 at `radius` -- `.zero` whenever no joystick is being dragged, or
    /// the drag hasn't cleared `deadZone` yet.
    public let direction: simd_float2

    public init(activeEntityId: EntityID?, direction: simd_float2) {
        self.activeEntityId = activeEntityId
        self.direction = direction
    }
}

private final class JoystickRuntimeState: @unchecked Sendable {
    let lock = NSLock()
    var activeEntityId: EntityID?
    var wasPressed = false
}

private let joystickRuntimeState = JoystickRuntimeState()

/// Updates every Joystick entity's knob position/tint for this frame and reports the
/// direction of whichever one is actively being dragged, if any. `point` and `isPressed`
/// are whatever the app already computed for `hitTestImage(at:)`/its own press tracking --
/// same per-frame-poll convention as `updateButtons(at:isPressed:)`, not a callback.
///
/// Only one joystick can be active at a time (one touch/cursor): a drag is captured by
/// whichever joystick's base rect contains `point` on the press-down edge (`isPressed` and
/// `!wasPressed`), and stays captured -- even if the knob is later dragged outside the base
/// rect -- until `isPressed` goes false. Every joystick not currently captured snaps its
/// knob back to center and shows `normalTint`, so releasing/lifting always resets visually.
@discardableResult
public func updateJoystick(at point: simd_float2, isPressed: Bool) -> JoystickUpdateResult {
    joystickRuntimeState.lock.lock()
    var activeEntityId = joystickRuntimeState.activeEntityId
    let wasPressed = joystickRuntimeState.wasPressed
    joystickRuntimeState.lock.unlock()

    var resultActiveEntityId: EntityID?
    var resultDirection: simd_float2 = .zero

    for entityId in queryEntities(with: [JoystickComponent.self, ImageComponent.self]) {
        guard let joystickComponent = scene.get(component: JoystickComponent.self, for: entityId),
              let baseImageComponent = scene.get(component: ImageComponent.self, for: entityId),
              let knobImageComponent = scene.get(component: ImageComponent.self, for: joystickComponent.knobEntityId)
        else { continue }

        let baseRect = baseImageComponent.resolvedScreenRect
        let baseCenter = baseRect.origin + baseRect.size * 0.5

        if isPressed, !wasPressed, activeEntityId == nil,
           point.x >= baseRect.origin.x, point.x <= baseRect.origin.x + baseRect.size.x,
           point.y >= baseRect.origin.y, point.y <= baseRect.origin.y + baseRect.size.y
        {
            activeEntityId = entityId
        }

        guard isPressed, activeEntityId == entityId else {
            setImageScreenPoint(entityId: joystickComponent.knobEntityId, screenPoint: .topLeft, offset: baseCenter, localPoint: .center)
            knobImageComponent.tint = joystickComponent.normalTint
            continue
        }

        var delta = point - baseCenter
        let distance = simd_length(delta)
        if joystickComponent.radius > 0, distance > joystickComponent.radius {
            delta *= joystickComponent.radius / distance
        }

        setImageScreenPoint(entityId: joystickComponent.knobEntityId, screenPoint: .topLeft, offset: baseCenter + delta, localPoint: .center)
        knobImageComponent.tint = joystickComponent.activeTint

        let clampedDistance = min(distance, joystickComponent.radius)
        if joystickComponent.radius > 0, clampedDistance >= joystickComponent.deadZone * joystickComponent.radius {
            resultDirection = delta / joystickComponent.radius
        } else {
            resultDirection = .zero
        }
        resultActiveEntityId = entityId
    }

    if !isPressed {
        activeEntityId = nil
    }

    joystickRuntimeState.lock.lock()
    joystickRuntimeState.activeEntityId = activeEntityId
    joystickRuntimeState.wasPressed = isPressed
    joystickRuntimeState.lock.unlock()

    return JoystickUpdateResult(activeEntityId: resultActiveEntityId, direction: resultDirection)
}

/// Same as `updateJoystick(at:isPressed:)`, but reads both arguments for you via
/// `currentScreenPointerPosition()`/`isScreenPointerPressed()` -- the one-line call site
/// that works unchanged on macOS and iOS.
@discardableResult
public func updateJoystick() -> JoystickUpdateResult {
    updateJoystick(at: currentScreenPointerPosition(), isPressed: isScreenPointerPressed())
}

private final class MultiTouchJoystickRuntimeState: @unchecked Sendable {
    let lock = NSLock()
    var activeEntityByPointer: [Int: EntityID] = [:]
    var wasPressedByPointer: [Int: Bool] = [:]
}

private let multiTouchJoystickRuntimeState = MultiTouchJoystickRuntimeState()

/// Multi-touch-aware counterpart to `updateJoystick()`: polls `activeScreenPointers()`
/// instead of a single position/isPressed pair, so each pointer can independently capture
/// and drag its own joystick -- e.g. one finger holding a movement joystick while a
/// different finger taps a button (`updateButtonsMultiTouch()`) or a second joystick. Each
/// pointer can capture at most one joystick, and each joystick can be captured by at most
/// one pointer (first pointer to land on an uncaptured base's rect, on that pointer's
/// press-down edge, wins) -- same capture rule as `updateJoystick(at:isPressed:)`,
/// generalized across pointers instead of assuming there is only one.
@discardableResult
public func updateJoystickMultiTouch() -> [JoystickUpdateResult] {
    updateJoystickMultiTouch(pointers: activeScreenPointers())
}

/// The pointer-list-taking core of `updateJoystickMultiTouch()`, split out so tests can
/// inject synthetic pointers -- see `updateButtonsMultiTouch(pointers:)`'s doc comment for
/// why.
func updateJoystickMultiTouch(pointers: [ScreenPointer]) -> [JoystickUpdateResult] {
    multiTouchJoystickRuntimeState.lock.lock()
    var activeEntityByPointer = multiTouchJoystickRuntimeState.activeEntityByPointer
    let wasPressedByPointer = multiTouchJoystickRuntimeState.wasPressedByPointer
    multiTouchJoystickRuntimeState.lock.unlock()

    // Drop captures for pointers that are no longer down.
    for pointerId in activeEntityByPointer.keys where !pointers.contains(where: { $0.id == pointerId && $0.isPressed }) {
        activeEntityByPointer.removeValue(forKey: pointerId)
    }

    var claimedEntities = Set(activeEntityByPointer.values)

    // Capture pass: on each pointer's press-down edge, claim the first uncaptured
    // joystick whose base rect contains it.
    for pointer in pointers {
        let wasPressed = wasPressedByPointer[pointer.id] ?? false
        guard pointer.isPressed, !wasPressed, activeEntityByPointer[pointer.id] == nil else { continue }

        for entityId in queryEntities(with: [JoystickComponent.self, ImageComponent.self]) {
            guard !claimedEntities.contains(entityId),
                  let baseImageComponent = scene.get(component: ImageComponent.self, for: entityId)
            else { continue }

            let baseRect = baseImageComponent.resolvedScreenRect
            if pointer.position.x >= baseRect.origin.x, pointer.position.x <= baseRect.origin.x + baseRect.size.x,
               pointer.position.y >= baseRect.origin.y, pointer.position.y <= baseRect.origin.y + baseRect.size.y
            {
                activeEntityByPointer[pointer.id] = entityId
                claimedEntities.insert(entityId)
                break
            }
        }
    }

    var pointerByEntity: [EntityID: ScreenPointer] = [:]
    for pointer in pointers {
        if let entityId = activeEntityByPointer[pointer.id] {
            pointerByEntity[entityId] = pointer
        }
    }

    var results: [JoystickUpdateResult] = []
    for entityId in queryEntities(with: [JoystickComponent.self, ImageComponent.self]) {
        guard let joystickComponent = scene.get(component: JoystickComponent.self, for: entityId),
              let baseImageComponent = scene.get(component: ImageComponent.self, for: entityId),
              let knobImageComponent = scene.get(component: ImageComponent.self, for: joystickComponent.knobEntityId)
        else { continue }

        let baseRect = baseImageComponent.resolvedScreenRect
        let baseCenter = baseRect.origin + baseRect.size * 0.5

        guard let pointer = pointerByEntity[entityId] else {
            setImageScreenPoint(entityId: joystickComponent.knobEntityId, screenPoint: .topLeft, offset: baseCenter, localPoint: .center)
            knobImageComponent.tint = joystickComponent.normalTint
            continue
        }

        var delta = pointer.position - baseCenter
        let distance = simd_length(delta)
        if joystickComponent.radius > 0, distance > joystickComponent.radius {
            delta *= joystickComponent.radius / distance
        }

        setImageScreenPoint(entityId: joystickComponent.knobEntityId, screenPoint: .topLeft, offset: baseCenter + delta, localPoint: .center)
        knobImageComponent.tint = joystickComponent.activeTint

        let clampedDistance = min(distance, joystickComponent.radius)
        let direction: simd_float2 = (joystickComponent.radius > 0 && clampedDistance >= joystickComponent.deadZone * joystickComponent.radius)
            ? delta / joystickComponent.radius
            : .zero
        results.append(JoystickUpdateResult(activeEntityId: entityId, direction: direction))
    }

    var newWasPressedByPointer: [Int: Bool] = [:]
    for pointer in pointers {
        newWasPressedByPointer[pointer.id] = pointer.isPressed
    }

    multiTouchJoystickRuntimeState.lock.lock()
    multiTouchJoystickRuntimeState.activeEntityByPointer = activeEntityByPointer
    multiTouchJoystickRuntimeState.wasPressedByPointer = newWasPressedByPointer
    multiTouchJoystickRuntimeState.lock.unlock()

    return results
}
