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
