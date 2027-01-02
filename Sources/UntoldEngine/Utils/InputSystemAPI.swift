//
//  InputSystemAPI.swift
//  UntoldEngine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import simd

// MARK: - Input Config

public enum XRInputProperty: Sendable {
    case pickingBackend(ScenePickingBackendPreference)
    case twoHandRotateAxisMode(XRSpatialTwoHandRotateAxisMode)
    case sceneReady(Bool)
}

public enum InputProperty: Sendable {
    case xr(XRInputProperty)
}

public func setInput(_ property: InputProperty) {
    switch property {
    case let .xr(xrProperty):
        applyXRInputProperty(xrProperty)
    }
}

private func applyXRInputProperty(_ property: XRInputProperty) {
    switch property {
    case let .pickingBackend(preference):
        InputSystem.shared.setXRSpatialPickingBackendPreference(preference)
    case let .twoHandRotateAxisMode(mode):
        InputSystem.shared.setXRTwoHandRotateAxisMode(mode)
    case let .sceneReady(ready):
        InputSystem.shared.setXRSceneReady(ready)
    }
}

// MARK: - Input Actions

public func registerXREvents() {
    InputSystem.shared.registerXREvents()
}

public func unregisterXREvents() {
    InputSystem.shared.unregisterXREvents()
}

public func registerKeyboardEvents() {
    InputSystem.shared.registerKeyboardEvents()
}

public func unregisterKeyboardEvents() {
    InputSystem.shared.unregisterKeyboardEvents()
}

public func registerMouseEvents() {
    InputSystem.shared.registerMouseEvents()
}

#if os(iOS)
    import UIKit

    public func registerTouchEvents(view: UIView) {
        InputSystem.shared.registerTouchEvents(view: view)
    }

    public func unregisterTouchEvents() {
        InputSystem.shared.unregisterTouchEvents()
    }
#endif

// MARK: - Input Queries

public func getXRSpatialInputState() -> XRSpatialInputState {
    InputSystem.shared.xrSpatialInputState
}

public func isXRSceneReady() -> Bool {
    InputSystem.shared.isXRSceneReady()
}

public func getPSVR2SenseState() -> PSVR2SenseControllerState {
    InputSystem.shared.psvr2SenseControllerState
}

public func isPSVR2SenseConnected() -> Bool {
    InputSystem.shared.psvr2SenseControllerState.isConnected
}

public func getKeyboardState() -> KeyState {
    InputSystem.shared.keyState
}

public func getGameControllerState() -> GameControllerState {
    InputSystem.shared.gameControllerState
}

public func getIOSTouchState() -> IOSTouchState {
    InputSystem.shared.iosTouchState
}

/// The current pointer position already converted to the top-left-origin, y-down pixel space
/// `renderInfo.viewPort`/screen-space rects use -- the single place this platform difference is
/// handled, so callers (hitTestImage, updateButtons) never have to remember it themselves.
///
/// macOS mouse coordinates (`InputSystem.shared.mouseX/mouseY`) are AppKit's bottom-left-origin,
/// y-up; this flips them. iOS touch coordinates (`getIOSTouchState().touchX/touchY`) already
/// match and are passed through unchanged -- this is the continuous touch-down position (see
/// `IOSTouchState.isTouching`), not the old one-frame tap pulse, so it stays valid for the
/// whole duration of a press/drag. Always `.zero` on other platforms (XR screen-space hit
/// testing is a no-op there already, via `renderInfo.isXRStereoMode`).
public func currentScreenPointerPosition() -> simd_float2 {
    #if os(macOS)
        let input = InputSystem.shared
        return simd_float2(input.mouseX, renderInfo.viewPort.y - input.mouseY)
    #elseif os(iOS)
        let touch = getIOSTouchState()
        return simd_float2(touch.touchX, touch.touchY)
    #else
        return .zero
    #endif
}

/// Whether the screen pointer (mouse or finger) is currently held down -- the cross-platform
/// `isPressed` source `updateButtons`/the virtual joystick poll, paired with
/// `currentScreenPointerPosition()`. macOS reads `keyState.leftMousePressed`; iOS reads
/// `IOSTouchState.isTouching` (continuous touch-down, not the one-frame tap pulse). Always
/// `false` on other platforms, matching `currentScreenPointerPosition()`'s `.zero`.
public func isScreenPointerPressed() -> Bool {
    #if os(macOS)
        return InputSystem.shared.keyState.leftMousePressed
    #elseif os(iOS)
        return getIOSTouchState().isTouching
    #else
        return false
    #endif
}

/// One active screen pointer -- a mouse cursor on macOS, or a single finger on iOS. `id` is
/// stable for that pointer's lifetime (see `activeScreenPointers()`), not meaningful beyond
/// identity/equality comparisons across calls within the same press/touch.
public struct ScreenPointer: Sendable {
    public let id: Int
    public let position: simd_float2
    public let isPressed: Bool

    public init(id: Int, position: simd_float2, isPressed: Bool) {
        self.id = id
        self.position = position
        self.isPressed = isPressed
    }
}

/// Every screen pointer active *this frame* -- the multi-touch-aware counterpart to
/// `currentScreenPointerPosition()`/`isScreenPointerPressed()`, which only ever describe one
/// pointer. `updateButtonsMultiTouch()`/`updateJoystickMultiTouch()` (`ButtonSystem.swift`/
/// `JoystickSystem.swift`) poll this so simultaneous, independent interactions work -- e.g.
/// holding a joystick with one finger while tapping a button with another.
///
/// - **macOS**: always exactly one entry (`id: 0`), mirroring the mouse -- `isPressed`
///   reflects `leftMousePressed` even when `false`, so hover still works through this path
///   too. There's genuinely only one cursor; this isn't a simulated multi-touch.
/// - **iOS**: one entry per currently-down finger, each always `isPressed: true` -- a touch
///   that isn't down doesn't exist, so there's no iOS equivalent of hover here either (same
///   reasoning as the single-pointer path). Empty when no finger is down.
/// - Other platforms (e.g. visionOS stereo rendering): always `[]`, matching
///   `currentScreenPointerPosition()`'s `.zero`/`isScreenPointerPressed()`'s `false` -- no
///   single-screen pointer concept once rendering splits per eye.
public func activeScreenPointers() -> [ScreenPointer] {
    #if os(macOS)
        return [ScreenPointer(id: 0, position: currentScreenPointerPosition(), isPressed: isScreenPointerPressed())]
    #elseif os(iOS)
        return getIOSTouchState().activeTouches.map { token, position in
            ScreenPointer(id: token, position: position, isPressed: true)
        }
    #else
        return []
    #endif
}

// MARK: - Spatial Manipulation Config (visionOS)

#if os(visionOS)

    public enum SpatialManipulationProperty: Sendable {
        case inputEpsilon(Float)
        case intentTranslationThreshold(Float)
        case intentRotationThreshold(Float)
        case intentDominanceRatio(Float)
        case zoomScale(min: Float, max: Float)
        case rotationDeltaLimit(perFrame: Float, twoHand: Float)
        case twoHandRotationDeadzone(Float)
        case rotationSmoothing(factor: Float, deadzone: Float)
        case classificationFrames(Int)
    }

    public func setSpatialManipulation(_ property: SpatialManipulationProperty) {
        let system = SpatialManipulationSystem.shared
        switch property {
        case let .inputEpsilon(value):
            system.inputEpsilon = max(value, 0)
        case let .intentTranslationThreshold(value):
            system.intentTranslationThresholdMeters = max(value, 0)
        case let .intentRotationThreshold(value):
            system.intentRotationThresholdRadians = max(value, 0)
        case let .intentDominanceRatio(value):
            system.intentDominanceRatio = max(value, 1)
        case let .zoomScale(minScale, maxScale):
            system.minZoomScale = min(minScale, maxScale)
            system.maxZoomScale = max(minScale, maxScale)
        case let .rotationDeltaLimit(perFrame, twoHand):
            system.maxRotationDeltaPerFrameRadians = max(perFrame, 0)
            system.maxTwoHandRotationDeltaPerFrameRadians = max(twoHand, 0)
        case let .twoHandRotationDeadzone(value):
            system.twoHandRotationDeadzoneRadians = max(value, 0)
        case let .rotationSmoothing(factor, deadzone):
            system.rotationDeltaSmoothingFactor = min(max(factor, 0), 1)
            system.rotationDeltaDeadzoneRadians = max(deadzone, 0)
        case let .classificationFrames(value):
            system.manipulationClassificationFrames = max(value, 0)
        }
    }

    // MARK: - Spatial Manipulation Lifecycle

    public func processPinchTransformLifecycle(from state: XRSpatialInputState) {
        SpatialManipulationSystem.shared.processPinchTransformLifecycle(from: state)
    }

    public func applyPinchDragIfNeeded(
        from state: XRSpatialInputState,
        entityId: EntityID? = nil,
        sensitivity: Float = 1.0
    ) {
        SpatialManipulationSystem.shared.applyPinchDragIfNeeded(from: state, entityId: entityId, sensitivity: sensitivity)
    }

    public func processAnchoredPinchDragLifecycle(
        from state: XRSpatialInputState,
        entityId: EntityID? = nil,
        sensitivity: Float = 1.0,
        dragPlane: SpatialDragPlane = .unconstrained,
        positionTransform: ((simd_float3) -> simd_float3)? = nil
    ) {
        SpatialManipulationSystem.shared.processAnchoredPinchDragLifecycle(
            from: state,
            entityId: entityId,
            sensitivity: sensitivity,
            dragPlane: dragPlane,
            positionTransform: positionTransform
        )
    }

    public func processAnchoredSceneDragLifecycle(from state: XRSpatialInputState, sensitivity: Float = 1.0) {
        SpatialManipulationSystem.shared.processAnchoredSceneDragLifecycle(from: state, sensitivity: sensitivity)
    }

    public func processAnchoredSceneManipulationLifecycle(
        from state: XRSpatialInputState,
        dragSensitivity: Float = 1.0,
        rotateSensitivity: Float = 1.0
    ) {
        SpatialManipulationSystem.shared.processAnchoredSceneManipulationLifecycle(
            from: state,
            dragSensitivity: dragSensitivity,
            rotateSensitivity: rotateSensitivity
        )
    }

    public func processAnchoredSceneRotateLifecycle(from state: XRSpatialInputState, sensitivity: Float = 1.0) {
        SpatialManipulationSystem.shared.processAnchoredSceneRotateLifecycle(from: state, sensitivity: sensitivity)
    }

    public func applyTwoHandZoomIfNeeded(
        from state: XRSpatialInputState,
        entityId: EntityID? = nil,
        sensitivity: Float = 1.0
    ) {
        SpatialManipulationSystem.shared.applyTwoHandZoomIfNeeded(from: state, entityId: entityId, sensitivity: sensitivity)
    }

    public func applyTwoHandRotateIfNeeded(
        from state: XRSpatialInputState,
        entityId: EntityID? = nil,
        sensitivity: Float = 1.0,
        axisOverrideWorld: simd_float3? = nil
    ) {
        SpatialManipulationSystem.shared.applyTwoHandRotateIfNeeded(
            from: state,
            entityId: entityId,
            sensitivity: sensitivity,
            axisOverrideWorld: axisOverrideWorld
        )
    }

    // MARK: - Spatial Manipulation Session Control

    public func resetSpatialManipulation() {
        SpatialManipulationSystem.shared.reset()
    }

    public func endSpatialManipulation() {
        SpatialManipulationSystem.shared.endSpatialManipulation()
    }

    public func beginAnchoredPinchDragIfNeeded(
        from state: XRSpatialInputState,
        entityId: EntityID? = nil,
        dragPlane: SpatialDragPlane = .unconstrained
    ) {
        SpatialManipulationSystem.shared.beginAnchoredPinchDragIfNeeded(
            from: state,
            entityId: entityId,
            dragPlane: dragPlane
        )
    }

    public func endAnchoredPinchDrag() {
        SpatialManipulationSystem.shared.endAnchoredPinchDrag()
    }

    public func beginAnchoredSceneDragIfNeeded(from state: XRSpatialInputState) {
        SpatialManipulationSystem.shared.beginAnchoredSceneDragIfNeeded(from: state)
    }

    public func endAnchoredSceneDrag() {
        SpatialManipulationSystem.shared.endAnchoredSceneDrag()
    }

    public func endAnchoredSceneManipulation() {
        SpatialManipulationSystem.shared.endAnchoredSceneManipulation()
    }

    public func endAnchoredSceneRotate() {
        SpatialManipulationSystem.shared.endAnchoredSceneRotate()
    }

#endif
