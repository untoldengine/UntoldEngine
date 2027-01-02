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
