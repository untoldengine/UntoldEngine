//
//  GizmoSystem.swift
//  UntoldEngine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//

import Foundation
import simd

private enum GizmoDimensions {
    static let axisLength: Float = 0.9
    static let shaftRadius: Float = 0.01
    static let arrowHeight: Float = 0.2
    static let arrowRadius: Float = 0.09
    static let scaleCubeExtent: Float = 0.16
    static let rotateRingRadius: Float = 0.9
    static let rotateRingThickness: Float = 0.01
    static let rotateHitRingThickness: Float = 0.08
    static let rotateRingSegments: Int = 48
    static let rotateHitRingSegments: Int = 36
    static let directionHandleRadius: Float = 0.08
    static let directionHandleHitRadius: Float = 0.2
    static let directionHandleOffsetY: Float = -1.0
    static let centerDiameter: Float = 0.12
}

public enum GizmoMode: String {
    case translate
    case rotate
    case scale

    public init(name: String) {
        switch name {
        case "rotateGizmo":
            self = .rotate
        case "scaleGizmo":
            self = .scale
        default:
            self = .translate
        }
    }
}

private struct GizmoHandleDescriptor {
    let mode: TransformManipulationMode
    let axis: TransformAxis
}

public struct GizmoDragRay {
    public let origin: simd_float3
    public let direction: simd_float3

    public init(origin: simd_float3, direction: simd_float3) {
        self.origin = origin
        self.direction = direction
    }
}

private struct GizmoDragState {
    let mode: TransformManipulationMode
    let axis: TransformAxis
    let axisWorldDirection: simd_float3
    let startAxisParameter: Float
    /// What the drag works on, as it stood when the drag began: the active
    /// entity, or with several selected every one the gizmo moves.
    let targets: [GizmoTargetStart]
    let startGizmoWorldPosition: simd_float3
    /// When the gizmo sits on a handle backed by a `GizmoHandleOverrideProvider`
    /// (e.g. a spline's control point), the drag moves the override instead of
    /// the entity.
    let usesHandleOverride: Bool
    var appliedAxisAmount: Float = 0.0
    /// For `.rotate`: where the ray met the rotation plane when the drag began,
    /// as a direction from the gizmo's center. Angles are measured from this.
    var rotationStartDirection: simd_float3?
    /// For `.rotate`: the raw (unsnapped) turn applied so far, so each frame
    /// only feeds its own increment into the snapping accumulator.
    var appliedRotationDegrees: Float = 0.0

    var isAxisDriven: Bool {
        mode == .translate || mode == .scale
    }

    var isRotationDriven: Bool {
        mode == .rotate
    }
}

/// A rotation drag in progress: the whole turn so far, and the part of it
/// already applied, so snapping quantizes the turn rather than each frame.
private struct GizmoRotationDrag {
    var accumulatedDegrees: Float = 0
    var appliedDegrees: Float = 0
}

private final class GizmoDragRuntimeState: @unchecked Sendable {
    let lock = NSLock()
    var dragState: GizmoDragState?
    var pendingDragRay: GizmoDragRay?
    var rotationDrag: GizmoRotationDrag?
}

private let gizmoDragRuntimeState = GizmoDragRuntimeState()

private var gizmoDragState: GizmoDragState? {
    get {
        gizmoDragRuntimeState.lock.lock()
        defer { gizmoDragRuntimeState.lock.unlock() }
        return gizmoDragRuntimeState.dragState
    }
    set {
        gizmoDragRuntimeState.lock.lock()
        gizmoDragRuntimeState.dragState = newValue
        gizmoDragRuntimeState.lock.unlock()
    }
}

private var pendingGizmoDragRay: GizmoDragRay? {
    get {
        gizmoDragRuntimeState.lock.lock()
        defer { gizmoDragRuntimeState.lock.unlock() }
        return gizmoDragRuntimeState.pendingDragRay
    }
    set {
        gizmoDragRuntimeState.lock.lock()
        gizmoDragRuntimeState.pendingDragRay = newValue
        gizmoDragRuntimeState.lock.unlock()
    }
}

private var gizmoRotationDrag: GizmoRotationDrag? {
    get {
        gizmoDragRuntimeState.lock.lock()
        defer { gizmoDragRuntimeState.lock.unlock() }
        return gizmoDragRuntimeState.rotationDrag
    }
    set {
        gizmoDragRuntimeState.lock.lock()
        gizmoDragRuntimeState.rotationDrag = newValue
        gizmoDragRuntimeState.lock.unlock()
    }
}

/// The nearest multiple of `step`, matching the editor's `EditorSnapSettings.quantize`.
private func quantize(_ amount: Float, step: Float) -> Float {
    guard step > 0, amount.isFinite else {
        return amount
    }
    return (amount / step).rounded() * step
}

/// The amount a translate/scale drag lands on: the nearest step from
/// `gizmoSnapProvider`, or the amount itself when there is no provider or no
/// snapping for this mode.
private func snappedAxisAmount(_ amount: Float, for mode: TransformManipulationMode) -> Float {
    guard let step = gizmoSnapProvider?.snapStep(for: mode), step > 0, amount.isFinite else {
        return amount
    }
    return quantize(amount, step: step)
}

public func gizmoRootWorldPosition() -> simd_float3 {
    guard parentEntityIdGizmo != .invalid else {
        return activeEntity == .invalid ? .zero : getPosition(entityId: activeEntity)
    }

    return getPosition(entityId: parentEntityIdGizmo)
}

func gizmoWorldScaleForScreenSize(
    cameraEntityId: EntityID,
    gizmoWorldPosition: simd_float3,
    viewport: simd_float2? = renderInfo.viewPort
) -> Float? {
    guard cameraEntityId != .invalid,
          let viewport,
          viewport.y > 0.0
    else {
        return nil
    }

    let distanceToCamera = length(getCameraPosition(entityId: cameraEntityId) - gizmoWorldPosition)
    let worldScale = 2.0 * distanceToCamera * tan(fov * 0.5) * (gizmoDesiredScreenSize / viewport.y)
    guard worldScale.isFinite, worldScale > 0.0 else {
        return nil
    }

    return worldScale
}

@discardableResult
public func updateGizmoScreenSpaceScale(cameraEntityId: EntityID) -> Bool {
    guard gizmoActive,
          parentEntityIdGizmo != .invalid,
          let worldScale = gizmoWorldScaleForScreenSize(
              cameraEntityId: cameraEntityId,
              gizmoWorldPosition: gizmoRootWorldPosition()
          )
    else {
        return false
    }

    scaleTo(entityId: parentEntityIdGizmo, scale: simd_float3(repeating: worldScale))
    return true
}

public func beginGizmoDrag(ray: GizmoDragRay) {
    guard activeEntity != .invalid,
          parentEntityIdGizmo != .invalid,
          let handleComponent = scene.get(component: GizmoHandleComponent.self, for: activeHitGizmoEntity)
    else {
        gizmoDragState = nil
        return
    }

    let axisDirection = gizmoAxisDirection(for: handleComponent.axis, entityId: activeEntity, space: gizmoTransformSpace)
    let normalizedRayDirection = normalizeOrNil(ray.direction) ?? ray.direction

    if handleComponent.mode == .rotate {
        beginGizmoRotationDrag()
        guard let referenceDirection = gizmoRotationPlaneDirection(
            axis: axisDirection,
            planePoint: gizmoRootWorldPosition(),
            rayOrigin: ray.origin,
            rayDirection: normalizedRayDirection
        ) else {
            gizmoDragState = nil
            return
        }

        gizmoDragState = GizmoDragState(
            mode: .rotate,
            axis: handleComponent.axis,
            axisWorldDirection: axisDirection,
            startAxisParameter: 0,
            targets: gizmoTransformTargets().map(GizmoTargetStart.init(entityId:)),
            startGizmoWorldPosition: gizmoRootWorldPosition(),
            usesHandleOverride: false,
            rotationStartDirection: referenceDirection
        )
        return
    }

    guard handleComponent.mode == .translate || handleComponent.mode == .scale,
          simd_length_squared(axisDirection) > 0.0001
    else {
        gizmoDragState = nil
        return
    }

    guard let startParameter = closestParameterOnAxis(
        axisPoint: gizmoRootWorldPosition(),
        axisDirection: axisDirection,
        rayOrigin: ray.origin,
        rayDirection: normalizedRayDirection
    ) else {
        gizmoDragState = nil
        return
    }

    gizmoDragState = GizmoDragState(
        mode: handleComponent.mode,
        axis: handleComponent.axis,
        axisWorldDirection: axisDirection,
        startAxisParameter: startParameter,
        targets: gizmoTransformTargets().map(GizmoTargetStart.init(entityId:)),
        startGizmoWorldPosition: gizmoRootWorldPosition(),
        usesHandleOverride: handleComponent.mode == .translate && gizmoHandleOverrideProvider?.activeOverrideWorldPosition() != nil
    )
}

func updateGizmoDrag(ray: GizmoDragRay) {
    guard var state = gizmoDragState else {
        return
    }

    let normalizedRayDirection = normalizeOrNil(ray.direction) ?? ray.direction

    if state.isRotationDriven {
        guard let startDirection = state.rotationStartDirection,
              let currentDirection = gizmoRotationPlaneDirection(
                  axis: state.axisWorldDirection,
                  planePoint: state.startGizmoWorldPosition,
                  rayOrigin: ray.origin,
                  rayDirection: normalizedRayDirection
              )
        else {
            return
        }

        // The ray reports the total turn since the drag began; only this
        // frame's slice of it feeds the snapping accumulator.
        let totalDegrees = signedAngleDegrees(from: startDirection, to: currentDirection, axis: state.axisWorldDirection)
        let incrementalDegrees = totalDegrees - state.appliedRotationDegrees
        guard incrementalDegrees.isFinite else {
            return
        }

        let snappedDelta = snappedGizmoRotationDelta(degrees: incrementalDegrees)
        if snappedDelta != 0 {
            applyGizmoRotation(axis: state.axisWorldDirection, degrees: snappedDelta)
        }

        state.appliedRotationDegrees = totalDegrees
        gizmoDragState = state
        return
    }

    guard state.isAxisDriven else {
        return
    }

    guard let currentParameter = closestParameterOnAxis(
        axisPoint: state.startGizmoWorldPosition,
        axisDirection: state.axisWorldDirection,
        rayOrigin: ray.origin,
        rayDirection: normalizedRayDirection
    ) else {
        return
    }

    // With snapping on, the whole drag lands on a step; the increments follow.
    let axisAmount = snappedAxisAmount(currentParameter - state.startAxisParameter, for: state.mode)
    let incrementalAmount = axisAmount - state.appliedAxisAmount
    guard incrementalAmount.isFinite else {
        return
    }

    switch state.mode {
    case .translate:
        let translation = state.axisWorldDirection * axisAmount
        if state.usesHandleOverride, gizmoHandleOverrideProvider?.moveOverride(toWorld: state.startGizmoWorldPosition + translation) == true {
            // handled by the override provider
        } else {
            // The gizmo moves in world space; an entity's position is its parent's.
            translateGizmoTargets(state.targets, byWorld: translation)
        }
        translateTo(entityId: parentEntityIdGizmo, position: state.startGizmoWorldPosition + translation)

    case .scale:
        if state.targets.count > 1 {
            // Several entities grow together, from where they stood.
            scaleGizmoTargets(
                state.targets,
                from: state.startGizmoWorldPosition,
                axis: state.axisWorldDirection,
                factor: gizmoGroupScaleFactor(forAmount: axisAmount)
            )
        } else if hasComponent(entityId: activeEntity, componentType: LightComponent.self) {
            // The engine takes the axis as which components of the scale to change.
            handleLightScaleInput(projectedAmount: incrementalAmount, axis: worldDirection(for: state.axis))
        } else {
            // The engine takes the axis as the entity's parent sees it.
            applyWorldSpaceScaleDelta(
                entityId: activeEntity,
                worldAxis: localAxis(ofWorld: state.axisWorldDirection, for: activeEntity),
                projectedAmount: incrementalAmount
            )
        }

    default:
        break
    }

    state.appliedAxisAmount = axisAmount
    gizmoDragState = state
}

public func queueGizmoDragUpdate(ray: GizmoDragRay) {
    pendingGizmoDragRay = ray
}

@discardableResult
public func applyPendingGizmoDragUpdate() -> Bool {
    guard let ray = pendingGizmoDragRay else {
        return false
    }

    pendingGizmoDragRay = nil
    updateGizmoDrag(ray: ray)
    return true
}

public func endGizmoDrag() {
    gizmoDragState = nil
    pendingGizmoDragRay = nil
    gizmoRotationDrag = nil
    reanchorGizmoOnTargets()
}

public func hasActiveAxisGizmoDrag() -> Bool {
    gizmoDragState?.isAxisDriven == true
}

func applyGizmoRotationDelta(entityId: EntityID, axis: simd_float3, degrees: Float) {
    guard entityId != .invalid,
          degrees.isFinite,
          simd_length_squared(axis) > 0.0001,
          let localTransform = scene.get(component: LocalTransformComponent.self, for: entityId)
    else {
        return
    }

    // `axis` is the world's; the rotation is stored relative to the parent.
    let axisForParent = localAxis(ofWorld: simd_normalize(axis), for: entityId)
    let delta = simd_quatf(angle: degreesToRadians(degrees: degrees), axis: simd_normalize(axisForParent))
    let currentRotation = normalizedRotationOrIdentity(localTransform.rotation)
    localTransform.rotation = simd_normalize(simd_mul(delta, currentRotation))
    translateTo(entityId: entityId, position: localTransform.position)
    syncStoredAxisRotationsFromQuaternion(entityId: entityId)
    if entityId == activeEntity {
        syncGizmoOrientation()
    }
}

private func normalizedRotationOrIdentity(_ rotation: simd_quatf) -> simd_quatf {
    let lengthSquared = rotation.real * rotation.real + simd_length_squared(rotation.vector)
    guard lengthSquared.isFinite, lengthSquared > 0.0001 else {
        return simd_quatf(real: 1.0, imag: .zero)
    }

    return simd_normalize(rotation)
}

private func syncStoredAxisRotationsFromQuaternion(entityId: EntityID) {
    guard let localTransform = scene.get(component: LocalTransformComponent.self, for: entityId) else {
        return
    }

    let euler = transformQuaternionToEulerAngles(q: localTransform.rotation)
    localTransform.rotationX = euler.pitch
    localTransform.rotationY = euler.yaw
    localTransform.rotationZ = euler.roll
}

/// The entity's parent, or nil for a root. An entity outside the scene graph
/// has none, which the engine's `getEntityParent` would report as an error.
public func parentInSceneGraph(of entityId: EntityID) -> EntityID? {
    guard hasComponent(entityId: entityId, componentType: ScenegraphComponent.self),
          let parent = getEntityParent(entityId: entityId),
          parent != .invalid
    else {
        return nil
    }
    return parent
}

/// A movement in world space as the entity's parent measures it. An entity's
/// position is relative to its parent, so under a parent that is turned or
/// scaled the same movement has other numbers: half a turn around Y reverses
/// its X and Z, a parent twice the size halves it.
func localTranslation(ofWorld translation: simd_float3, for entityId: EntityID) -> simd_float3 {
    guard let parent = parentInSceneGraph(of: entityId),
          let parentSpace = scene.get(component: WorldTransformComponent.self, for: parent)?.space
    else {
        return translation
    }

    let determinant = simd_determinant(parentSpace)
    guard determinant.isFinite, abs(determinant) > 1e-12 else {
        // A parent squashed flat has no way back; its turn alone still has.
        return simd_act(entityWorldRotation(entityId: parent).inverse, translation)
    }
    let local = simd_mul(parentSpace.inverse, simd_float4(translation, 0))
    return simd_float3(local.x, local.y, local.z)
}

/// An axis of the world as the entity's parent sees it, for a turn that is
/// stored relative to the parent.
func localAxis(ofWorld axis: simd_float3, for entityId: EntityID) -> simd_float3 {
    guard let parent = parentInSceneGraph(of: entityId) else {
        return axis
    }
    return simd_act(entityWorldRotation(entityId: parent).inverse, axis)
}

/// The entity's rotation in world space: its own composed with its ancestors',
/// from the local transforms, so it is right before the frame's world update.
func entityWorldRotation(entityId: EntityID) -> simd_quatf {
    var rotation = simd_quatf(real: 1, imag: .zero)
    var current: EntityID? = entityId
    var depth = 0
    while let id = current, id != .invalid, depth < 64 {
        if let local = scene.get(component: LocalTransformComponent.self, for: id) {
            rotation = simd_normalize(simd_mul(normalizedRotationOrIdentity(local.rotation), rotation))
        }
        current = parentInSceneGraph(of: id)
        depth += 1
    }
    return rotation
}

/// The world direction of a gizmo axis: the world's axis, or in Local space
/// the entity's own, which its world rotation turns the world axis into.
public func gizmoAxisDirection(for axis: TransformAxis, entityId: EntityID, space: TransformSpace) -> simd_float3 {
    let direction = worldDirection(for: axis)
    guard space == .local, entityId != .invalid, simd_length_squared(direction) > 0 else {
        return direction
    }
    return simd_normalize(simd_act(entityWorldRotation(entityId: entityId), direction))
}

/// The rotation the gizmo root has: the entity's own in Local space, so the
/// handles lie along the entity's axes, and none in World space.
public func gizmoRootRotation() -> simd_quatf {
    guard activeEntity != .invalid, gizmoTransformSpace == .local else {
        return simd_quatf(real: 1, imag: .zero)
    }
    return entityWorldRotation(entityId: activeEntity)
}

/// Turns the gizmo to the entity's own axes in Local space, and back to the
/// world's in World space.
public func syncGizmoOrientation() {
    guard parentEntityIdGizmo != .invalid, activeEntity != .invalid else { return }
    rotateTo(entityId: parentEntityIdGizmo, rotation: gizmoRootRotation())
}

/// The gizmo follows a turn of its entity made elsewhere than on the gizmo:
/// the Inspector's fields, the sun's elevation and azimuth, a reset. Its
/// axes turn with the entity in Local space, and the direction handle of a
/// light goes along the new emission. Nothing happens for another entity.
public func syncGizmoToTurn(of entityId: EntityID) {
    guard entityId != .invalid, entityId == activeEntity, gizmoActive else { return }
    syncGizmoOrientation()
    syncLightDirectionHandleToActiveLight(entityId: entityId)
}

/// Starts accumulating a rotation drag, so snapping can quantize the whole
/// turn rather than each frame's part of it.
func beginGizmoRotationDrag() {
    gizmoRotationDrag = GizmoRotationDrag()
}

/// The rotation to apply for this frame's `degrees`: the amount itself, or
/// with rotation snapping on, the steps the accumulated turn has crossed.
public func snappedGizmoRotationDelta(degrees: Float) -> Float {
    guard degrees.isFinite else {
        return 0
    }
    guard var drag = gizmoRotationDrag, let step = gizmoSnapProvider?.snapStep(for: .rotate) else {
        return degrees
    }
    drag.accumulatedDegrees += degrees
    let target = quantize(drag.accumulatedDegrees, step: step)
    let delta = target - drag.appliedDegrees
    drag.appliedDegrees = target
    gizmoRotationDrag = drag
    return delta
}

/// The world's axis for a handle's axis; also what names a component of a
/// scale to the engine's light scale handler.
func worldDirection(for axis: TransformAxis) -> simd_float3 {
    switch axis {
    case .x:
        return simd_float3(1.0, 0.0, 0.0)
    case .y:
        return simd_float3(0.0, 1.0, 0.0)
    case .z:
        return simd_float3(0.0, 0.0, 1.0)
    case .none:
        return .zero
    }
}

private func normalizeOrNil(_ value: simd_float3) -> simd_float3? {
    let lengthSquared = simd_length_squared(value)
    guard lengthSquared.isFinite, lengthSquared > 0.0001 else {
        return nil
    }
    return value / sqrt(lengthSquared)
}

private func closestParameterOnAxis(
    axisPoint: simd_float3,
    axisDirection: simd_float3,
    rayOrigin: simd_float3,
    rayDirection: simd_float3
) -> Float? {
    guard let axis = normalizeOrNil(axisDirection),
          let ray = normalizeOrNil(rayDirection)
    else {
        return nil
    }

    let w = axisPoint - rayOrigin
    let axisRayDot = simd_dot(axis, ray)
    let axisPointDot = simd_dot(axis, w)
    let rayPointDot = simd_dot(ray, w)
    let denominator = 1.0 - axisRayDot * axisRayDot

    guard abs(denominator) > 0.0001 else {
        return nil
    }

    let parameter = (axisRayDot * rayPointDot - axisPointDot) / denominator
    return parameter.isFinite ? parameter : nil
}

/// Where a ray meets the plane through `planePoint` perpendicular to `axis`,
/// as a unit direction from `planePoint` — the point on a rotation ring a
/// drag ray is pointing at.
private func gizmoRotationPlaneDirection(
    axis: simd_float3,
    planePoint: simd_float3,
    rayOrigin: simd_float3,
    rayDirection: simd_float3
) -> simd_float3? {
    guard let normal = normalizeOrNil(axis), let direction = normalizeOrNil(rayDirection) else {
        return nil
    }

    let denominator = simd_dot(normal, direction)
    guard abs(denominator) > 0.0001 else {
        return nil
    }

    let distance = simd_dot(normal, planePoint - rayOrigin) / denominator
    guard distance.isFinite else {
        return nil
    }

    let intersection = rayOrigin + direction * distance
    return normalizeOrNil(intersection - planePoint)
}

/// The signed turn in degrees from `from` to `to`, both already in the plane
/// perpendicular to `axis`: positive turns right-handed about `axis`.
private func signedAngleDegrees(from: simd_float3, to: simd_float3, axis: simd_float3) -> Float {
    guard let normalizedAxis = normalizeOrNil(axis) else {
        return 0
    }

    let dotValue = simd_dot(from, to)
    let crossValue = simd_cross(from, to)
    let angleRadians = atan2(simd_dot(crossValue, normalizedAxis), dotValue)
    return angleRadians.isFinite ? radiansToDegrees(radians: angleRadians) : 0
}

private func applyGizmoHandleColor(entityId: EntityID, color: simd_float4) {
    guard let renderComponent = scene.get(component: RenderComponent.self, for: entityId) else {
        return
    }

    for meshIndex in renderComponent.mesh.indices {
        for subMeshIndex in renderComponent.mesh[meshIndex].submeshes.indices {
            guard var material = renderComponent.mesh[meshIndex].submeshes[subMeshIndex].material else {
                continue
            }

            material.baseColorValue = color
            material.emissiveValue = simd_float3(color.x, color.y, color.z)
            material.interactWithLight = false
            renderComponent.mesh[meshIndex].submeshes[subMeshIndex].material = material
        }
    }
}

private func gizmoAnchorWorldPosition(entityId: EntityID) -> simd_float3 {
    guard let worldTransform = scene.get(component: WorldTransformComponent.self, for: entityId) else {
        return getPosition(entityId: entityId)
    }

    @inline(__always)
    func localBoundsCenter(for target: EntityID) -> simd_float3? {
        guard let localTransform = scene.get(component: LocalTransformComponent.self, for: target) else {
            return nil
        }
        return (localTransform.boundingBox.min + localTransform.boundingBox.max) * 0.5
    }

    var localCenter: simd_float3?

    if hasComponent(entityId: entityId, componentType: RenderComponent.self) {
        localCenter = localBoundsCenter(for: entityId)
    } else {
        // Imported USD roots often have no RenderComponent, while renderable children carry bounds.
        // Match highlight behavior by anchoring from children's effective local bounds.
        var minBounds = simd_float3(Float.greatestFiniteMagnitude, Float.greatestFiniteMagnitude, Float.greatestFiniteMagnitude)
        var maxBounds = simd_float3(-Float.greatestFiniteMagnitude, -Float.greatestFiniteMagnitude, -Float.greatestFiniteMagnitude)
        var foundRenderableChild = false

        let children = getEntityChildren(parentId: entityId)
        for childId in children {
            guard hasComponent(entityId: childId, componentType: RenderComponent.self),
                  let childTransform = scene.get(component: LocalTransformComponent.self, for: childId)
            else {
                continue
            }

            let translatedMin = childTransform.boundingBox.min + childTransform.position
            let translatedMax = childTransform.boundingBox.max + childTransform.position
            minBounds = simd_min(minBounds, translatedMin)
            maxBounds = simd_max(maxBounds, translatedMax)
            foundRenderableChild = true
        }

        if foundRenderableChild {
            localCenter = (minBounds + maxBounds) * 0.5
        }
    }

    guard let localCenter else {
        return getPosition(entityId: entityId)
    }

    let modelMatrix = simd_mul(worldTransform.space, matrix4x4Translation(localCenter.x, localCenter.y, localCenter.z))
    return simd_float3(modelMatrix.columns.3.x, modelMatrix.columns.3.y, modelMatrix.columns.3.z)
}

@discardableResult
private func createGizmoHandle(
    parentId: EntityID,
    name: String,
    meshes: [Mesh],
    localPosition: simd_float3,
    color: simd_float4,
    descriptor: GizmoHandleDescriptor,
    rotation: (angle: Float, axis: simd_float3)? = nil,
    isHitProxy: Bool = false
) -> EntityID {
    let handle = createEntity()
    setEntityName(entityId: handle, name: name)
    setEntityMeshDirect(entityId: handle, meshes: meshes, assetName: name)
    setParent(childId: handle, parentId: parentId)
    translateTo(entityId: handle, position: localPosition)
    if let rotation {
        rotateTo(entityId: handle, angle: rotation.angle, axis: rotation.axis)
    }
    registerComponent(entityId: handle, componentType: GizmoComponent.self)
    registerComponent(entityId: handle, componentType: GizmoHandleComponent.self)
    if let handleComponent = scene.get(component: GizmoHandleComponent.self, for: handle) {
        handleComponent.mode = descriptor.mode
        handleComponent.axis = descriptor.axis
    }
    if isHitProxy {
        registerComponent(entityId: handle, componentType: GizmoHitProxyComponent.self)
    }
    applyGizmoHandleColor(entityId: handle, color: color)
    return handle
}

/// The white dot where the gizmo's axes meet. It shows where the gizmo is
/// and is no handle: picking passes through it.
@discardableResult
private func makeGizmoCenter() -> EntityID {
    let center = createEntity()
    setEntityName(entityId: center, name: "gizmoCenter")
    setEntityMeshDirect(
        entityId: center,
        meshes: BasicPrimitives.createSphere(extent: GizmoDimensions.centerDiameter, segments: [24, 12]),
        assetName: "gizmoCenter"
    )
    setParent(childId: center, parentId: parentEntityIdGizmo)
    translateTo(entityId: center, position: .zero)
    registerComponent(entityId: center, componentType: GizmoComponent.self)
    registerComponent(entityId: center, componentType: GizmoCenterComponent.self)
    setEntityPickParticipation(entityId: center, enabled: false)
    applyGizmoHandleColor(entityId: center, color: GizmoPalette.center)
    return center
}

@discardableResult
private func makeDirectionHandle() -> EntityID {
    let handleColor = simd_float4(1.0, 1.0, 0.0, 1.0)
    let localPosition = initialLightDirectionHandleOffset()
    let visibleHandle = createGizmoHandle(
        parentId: parentEntityIdGizmo,
        name: "directionHandle",
        meshes: BasicPrimitives.createSphere(extent: GizmoDimensions.directionHandleRadius, segments: [24, 12]),
        localPosition: localPosition,
        color: handleColor,
        descriptor: GizmoHandleDescriptor(mode: .lightRotate, axis: .none)
    )

    createGizmoHandle(
        parentId: parentEntityIdGizmo,
        name: "directionHandleHitProxy",
        meshes: BasicPrimitives.createSphere(extent: GizmoDimensions.directionHandleHitRadius, segments: [16, 8]),
        localPosition: localPosition,
        color: simd_float4(0.0, 0.0, 0.0, 0.0),
        descriptor: GizmoHandleDescriptor(mode: .lightRotate, axis: .none),
        isHitProxy: true
    )

    return visibleHandle
}

/// Where the light direction handle sits under the gizmo root: along the
/// light's emission, which its rotation turns the local -Z into, in the
/// root's own frame. In World space the root is not turned and the offset is
/// the emission itself; in Local space the root is turned with the entity,
/// so the offset is the emission as the entity sees it, straight along -Z.
private func initialLightDirectionHandleOffset() -> simd_float3 {
    guard activeEntity != .invalid else {
        return simd_float3(0.0, GizmoDimensions.directionHandleOffsetY, 0.0)
    }

    let emission = simd_act(entityWorldRotation(entityId: activeEntity), simd_float3(0.0, 0.0, -1.0))
    let offset = simd_act(gizmoRootRotation().inverse, emission)
    let handleDirection = simd_length_squared(offset) > 0.0001 ? simd_normalize(offset) : simd_float3(0.0, -1.0, 0.0)
    return handleDirection * abs(GizmoDimensions.directionHandleOffsetY)
}

/// Repositions the light direction handle (and its hit proxy) to match the given light
/// entity's current orientation. Call this after changing a light's rotation through any
/// path other than dragging the handle itself (e.g. editing the Orientation fields in the
/// Inspector), so the gizmo doesn't go stale relative to the light it represents.
public func syncLightDirectionHandleToActiveLight(entityId: EntityID) {
    guard entityId != .invalid,
          entityId == activeEntity,
          gizmoActive,
          parentEntityIdGizmo != .invalid,
          hasComponent(entityId: entityId, componentType: LightComponent.self)
    else {
        return
    }

    let localPosition = initialLightDirectionHandleOffset()

    for handle in getEntityChildren(parentId: parentEntityIdGizmo) {
        guard let handleComponent = scene.get(component: GizmoHandleComponent.self, for: handle),
              handleComponent.mode == .lightRotate, handleComponent.axis == .none
        else {
            continue
        }
        translateTo(entityId: handle, position: localPosition)
    }
}

private func rotationFromYAxis(to direction: simd_float3) -> (angle: Float, axis: simd_float3)? {
    let up = simd_float3(0.0, 1.0, 0.0)
    let dirLength = simd_length(direction)
    if dirLength < 0.0001 {
        return nil
    }

    let dir = simd_normalize(direction)
    let dotValue = simd_dot(up, dir)
    let clampedDot = max(-1.0, min(1.0, dotValue))
    let angleRadians = acos(clampedDot)

    if angleRadians < 0.0001 {
        return nil
    }

    var axis = simd_cross(up, dir)
    if simd_length(axis) < 0.0001 {
        axis = simd_float3(1.0, 0.0, 0.0)
    } else {
        axis = simd_normalize(axis)
    }

    let angleDegrees = angleRadians * (180.0 / Float.pi)
    return (angleDegrees, axis)
}

private func makeRotationRing(
    handleName: String,
    color: simd_float4,
    axisA: simd_float3,
    axisB: simd_float3,
    startAngle: Float = 0.0,
    sweepAngle: Float = 2.0 * Float.pi
) {
    let fullTurn = 2.0 * Float.pi
    let normalizedSweep = max(0.0001, abs(sweepAngle))
    let segmentCount = max(1, Int(round(Float(GizmoDimensions.rotateRingSegments) * (normalizedSweep / fullTurn))))
    let radius = GizmoDimensions.rotateRingRadius
    let delta = sweepAngle / Float(segmentCount)
    let segmentLength = 2.0 * radius * sin(abs(delta) * 0.5) * 0.9

    @inline(__always)
    func makeRingSegmentMesh() -> [Mesh] {
        BasicPrimitives.createCylinder(
            height: segmentLength,
            radius: GizmoDimensions.rotateRingThickness,
            segments: [12, 1]
        )
    }

    for i in 0 ..< segmentCount {
        let theta = startAngle + (Float(i) + 0.5) * delta
        let c = cos(theta)
        let s = sin(theta)

        let localPos = axisA * (radius * c) + axisB * (radius * s)
        let tangent = axisA * -s + axisB * c
        let rotation = rotationFromYAxis(to: tangent)

        createGizmoHandle(
            parentId: parentEntityIdGizmo,
            name: handleName,
            meshes: makeRingSegmentMesh(),
            localPosition: localPos,
            color: color,
            descriptor: GizmoHandleDescriptor(mode: .rotate, axis: axisForRotationHandleName(handleName)),
            rotation: rotation
        )
    }
}

private func makeRotationHitRing(
    handleName: String,
    axisA: simd_float3,
    axisB: simd_float3,
    startAngle: Float = 0.0,
    sweepAngle: Float = 2.0 * Float.pi
) {
    let fullTurn = 2.0 * Float.pi
    let normalizedSweep = max(0.0001, abs(sweepAngle))
    let segmentCount = max(1, Int(round(Float(GizmoDimensions.rotateHitRingSegments) * (normalizedSweep / fullTurn))))
    let radius = GizmoDimensions.rotateRingRadius
    let delta = sweepAngle / Float(segmentCount)
    let segmentLength = 2.0 * radius * sin(abs(delta) * 0.5)
    let descriptor = GizmoHandleDescriptor(mode: .rotate, axis: axisForRotationHandleName(handleName))

    @inline(__always)
    func makeHitSegmentMesh() -> [Mesh] {
        BasicPrimitives.createCylinder(
            height: segmentLength,
            radius: GizmoDimensions.rotateHitRingThickness,
            segments: [16, 1]
        )
    }

    for i in 0 ..< segmentCount {
        let theta = startAngle + (Float(i) + 0.5) * delta
        let c = cos(theta)
        let s = sin(theta)

        let localPos = axisA * (radius * c) + axisB * (radius * s)
        let tangent = axisA * -s + axisB * c
        let rotation = rotationFromYAxis(to: tangent)

        createGizmoHandle(
            parentId: parentEntityIdGizmo,
            name: "\(handleName)HitProxy",
            meshes: makeHitSegmentMesh(),
            localPosition: localPos,
            color: simd_float4(0.0, 0.0, 0.0, 0.0),
            descriptor: descriptor,
            rotation: rotation,
            isHitProxy: true
        )
    }
}

private func axisForRotationHandleName(_ handleName: String) -> TransformAxis {
    switch handleName {
    case "xAxisRotate":
        return .x
    case "yAxisRotate":
        return .y
    case "zAxisRotate":
        return .z
    default:
        return .none
    }
}

func makeTranslateGizmo() {
    @inline(__always)
    func makeShaftMeshes() -> [Mesh] {
        BasicPrimitives.createCylinder(
            height: GizmoDimensions.axisLength,
            radius: GizmoDimensions.shaftRadius,
            segments: [16, 1]
        )
    }

    @inline(__always)
    func makeArrowMeshes() -> [Mesh] {
        BasicPrimitives.createCone(
            height: GizmoDimensions.arrowHeight,
            radius: GizmoDimensions.arrowRadius,
            segments: [20, 1]
        )
    }

    let halfShaft = GizmoDimensions.axisLength * 0.5
    let tipOffset = GizmoDimensions.axisLength + GizmoDimensions.arrowHeight

    // X axis
    let xColor = GizmoPalette.x
    let yColor = GizmoPalette.y
    let zColor = GizmoPalette.z

    createGizmoHandle(
        parentId: parentEntityIdGizmo,
        name: "xAxisTranslate",
        meshes: makeShaftMeshes(),
        localPosition: simd_float3(halfShaft, 0.0, 0.0),
        color: xColor,
        descriptor: GizmoHandleDescriptor(mode: .translate, axis: .x),
        rotation: (90.0, simd_float3(0.0, 0.0, 1.0))
    )
    createGizmoHandle(
        parentId: parentEntityIdGizmo,
        name: "xAxisTranslate",
        meshes: makeArrowMeshes(),
        localPosition: simd_float3(tipOffset, 0.0, 0.0),
        color: xColor,
        descriptor: GizmoHandleDescriptor(mode: .translate, axis: .x),
        rotation: (-90.0, simd_float3(0.0, 0.0, 1.0))
    )

    // Y axis
    createGizmoHandle(
        parentId: parentEntityIdGizmo,
        name: "yAxisTranslate",
        meshes: makeShaftMeshes(),
        localPosition: simd_float3(0.0, halfShaft, 0.0),
        color: yColor,
        descriptor: GizmoHandleDescriptor(mode: .translate, axis: .y)
    )
    createGizmoHandle(
        parentId: parentEntityIdGizmo,
        name: "yAxisTranslate",
        meshes: makeArrowMeshes(),
        localPosition: simd_float3(0.0, tipOffset, 0.0),
        color: yColor,
        descriptor: GizmoHandleDescriptor(mode: .translate, axis: .y)
    )

    // Z axis
    createGizmoHandle(
        parentId: parentEntityIdGizmo,
        name: "zAxisTranslate",
        meshes: makeShaftMeshes(),
        localPosition: simd_float3(0.0, 0.0, halfShaft),
        color: zColor,
        descriptor: GizmoHandleDescriptor(mode: .translate, axis: .z),
        rotation: (90.0, simd_float3(1.0, 0.0, 0.0))
    )
    createGizmoHandle(
        parentId: parentEntityIdGizmo,
        name: "zAxisTranslate",
        meshes: makeArrowMeshes(),
        localPosition: simd_float3(0.0, 0.0, tipOffset),
        color: zColor,
        descriptor: GizmoHandleDescriptor(mode: .translate, axis: .z),
        rotation: (90.0, simd_float3(1.0, 0.0, 0.0))
    )
}

func makeScaleGizmo() {
    @inline(__always)
    func makeShaftMeshes() -> [Mesh] {
        BasicPrimitives.createCylinder(
            height: GizmoDimensions.axisLength,
            radius: GizmoDimensions.shaftRadius,
            segments: [16, 1]
        )
    }

    @inline(__always)
    func makeTipCubeMeshes() -> [Mesh] {
        BasicPrimitives.createCube(extent: GizmoDimensions.scaleCubeExtent)
    }

    let halfShaft = GizmoDimensions.axisLength * 0.5
    let cubeCenterOffset = GizmoDimensions.axisLength + (GizmoDimensions.scaleCubeExtent * 0.5)

    // X axis
    let xColor = GizmoPalette.x
    let yColor = GizmoPalette.y
    let zColor = GizmoPalette.z

    createGizmoHandle(
        parentId: parentEntityIdGizmo,
        name: "xAxisScale",
        meshes: makeShaftMeshes(),
        localPosition: simd_float3(halfShaft, 0.0, 0.0),
        color: xColor,
        descriptor: GizmoHandleDescriptor(mode: .scale, axis: .x),
        rotation: (90.0, simd_float3(0.0, 0.0, 1.0))
    )
    createGizmoHandle(
        parentId: parentEntityIdGizmo,
        name: "xAxisScale",
        meshes: makeTipCubeMeshes(),
        localPosition: simd_float3(cubeCenterOffset, 0.0, 0.0),
        color: xColor,
        descriptor: GizmoHandleDescriptor(mode: .scale, axis: .x)
    )

    // Y axis
    createGizmoHandle(
        parentId: parentEntityIdGizmo,
        name: "yAxisScale",
        meshes: makeShaftMeshes(),
        localPosition: simd_float3(0.0, halfShaft, 0.0),
        color: yColor,
        descriptor: GizmoHandleDescriptor(mode: .scale, axis: .y)
    )
    createGizmoHandle(
        parentId: parentEntityIdGizmo,
        name: "yAxisScale",
        meshes: makeTipCubeMeshes(),
        localPosition: simd_float3(0.0, cubeCenterOffset, 0.0),
        color: yColor,
        descriptor: GizmoHandleDescriptor(mode: .scale, axis: .y)
    )

    // Z axis
    createGizmoHandle(
        parentId: parentEntityIdGizmo,
        name: "zAxisScale",
        meshes: makeShaftMeshes(),
        localPosition: simd_float3(0.0, 0.0, halfShaft),
        color: zColor,
        descriptor: GizmoHandleDescriptor(mode: .scale, axis: .z),
        rotation: (90.0, simd_float3(1.0, 0.0, 0.0))
    )
    createGizmoHandle(
        parentId: parentEntityIdGizmo,
        name: "zAxisScale",
        meshes: makeTipCubeMeshes(),
        localPosition: simd_float3(0.0, 0.0, cubeCenterOffset),
        color: zColor,
        descriptor: GizmoHandleDescriptor(mode: .scale, axis: .z)
    )
}

func makeRotationGizmo() {
    let xColor = GizmoPalette.x
    let yColor = GizmoPalette.y
    let zColor = GizmoPalette.z
    let positiveArcStart: Float = 0.0
    let positiveArcSweep = Float.pi * 0.5

    // X-axis rotation ring (YZ plane)
    makeRotationRing(
        handleName: "xAxisRotate",
        color: xColor,
        axisA: simd_float3(0.0, 1.0, 0.0),
        axisB: simd_float3(0.0, 0.0, 1.0),
        startAngle: positiveArcStart,
        sweepAngle: positiveArcSweep
    )
    makeRotationHitRing(
        handleName: "xAxisRotate",
        axisA: simd_float3(0.0, 1.0, 0.0),
        axisB: simd_float3(0.0, 0.0, 1.0),
        startAngle: positiveArcStart,
        sweepAngle: positiveArcSweep
    )

    // Y-axis rotation ring (XZ plane)
    makeRotationRing(
        handleName: "yAxisRotate",
        color: yColor,
        axisA: simd_float3(1.0, 0.0, 0.0),
        axisB: simd_float3(0.0, 0.0, 1.0),
        startAngle: positiveArcStart,
        sweepAngle: positiveArcSweep
    )
    makeRotationHitRing(
        handleName: "yAxisRotate",
        axisA: simd_float3(1.0, 0.0, 0.0),
        axisB: simd_float3(0.0, 0.0, 1.0),
        startAngle: positiveArcStart,
        sweepAngle: positiveArcSweep
    )

    // Z-axis rotation ring (XY plane)
    makeRotationRing(
        handleName: "zAxisRotate",
        color: zColor,
        axisA: simd_float3(1.0, 0.0, 0.0),
        axisB: simd_float3(0.0, 1.0, 0.0),
        startAngle: positiveArcStart,
        sweepAngle: positiveArcSweep
    )
    makeRotationHitRing(
        handleName: "zAxisRotate",
        axisA: simd_float3(1.0, 0.0, 0.0),
        axisB: simd_float3(0.0, 1.0, 0.0),
        startAngle: positiveArcStart,
        sweepAngle: positiveArcSweep
    )
}

public func createGizmo(name: String) {
    createGizmo(mode: GizmoMode(name: name))
}

public func createGizmo(mode: GizmoMode) {
    removeGizmo()
    directionHandleEntityId = .invalid

    if activeEntity == .invalid {
        return
    }

    // create parent gizmo entity
    parentEntityIdGizmo = createEntity()

    registerTransformComponent(entityId: parentEntityIdGizmo)
    registerSceneGraphComponent(entityId: parentEntityIdGizmo)
    registerComponent(entityId: parentEntityIdGizmo, componentType: GizmoComponent.self)

    // With several selected the gizmo stands in the middle of them.
    let targets = gizmoTransformTargets()
    let anchor = gizmoHandleOverrideProvider?.activeOverrideWorldPosition()
        ?? (targets.count > 1 ? gizmoGroupAnchorWorldPosition(of: targets) : nil)
        ?? gizmoAnchorWorldPosition(entityId: activeEntity)
    translateTo(entityId: parentEntityIdGizmo, position: anchor)

    switch mode {
    case .translate:
        makeTranslateGizmo()
    case .rotate:
        makeRotationGizmo()
    case .scale:
        makeScaleGizmo()
    }
    makeGizmoCenter()

    // The handle that aims a light is for that light alone.
    if targets.count <= 1, hasComponent(entityId: activeEntity, componentType: LightComponent.self) {
        directionHandleEntityId = makeDirectionHandle()
    }

    gizmoActive = true
    syncGizmoOrientation()

    if let cameraEntityId = CameraSystem.shared.activeCamera {
        updateGizmoScreenSpaceScale(cameraEntityId: cameraEntityId)
    }
}

public func processGizmoAction(entityId: EntityID) {
    if entityId == .invalid {
        return
    }

    guard let handleComponent = scene.get(component: GizmoHandleComponent.self, for: entityId) else {
        activeHitGizmoEntity = .invalid
        gizmoHoverMode = .none
        gizmoHoverAxis = .none
        return
    }

    activeHitGizmoEntity = entityId
    gizmoHoverAxis = handleComponent.axis
    gizmoHoverMode = handleComponent.mode
}

public func hitGizmoToolAxis(entityId: EntityID) -> Bool {
    if entityId == .invalid {
        return false
    }

    return scene.get(component: GizmoHandleComponent.self, for: entityId) != nil
}

public func removeGizmo() {
    if parentEntityIdGizmo != .invalid {
        destroyEntity(entityId: parentEntityIdGizmo)
        parentEntityIdGizmo = .invalid
    }

    directionHandleEntityId = .invalid
    gizmoActive = false
}
