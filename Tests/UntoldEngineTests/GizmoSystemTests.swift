//
//  GizmoSystemTests.swift
//  UntoldEngine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// These unit tests were jump-started with AI assistance — then refined by humans. If you spot an issue, please submit an issue.

import ModelIO
@testable import UntoldEngine
import XCTest

@MainActor
final class GizmoSystemTests: XCTestCase {
    private var originalParentGizmo: EntityID!
    private var originalGizmoActive: Bool!
    private var originalActiveHitGizmoEntity: EntityID!
    private var originalDirectionHandleEntityId: EntityID!
    private var originalActiveCamera: EntityID?
    private var originalViewport: simd_float2?

    override func setUp() {
        super.setUp()
        resetEngineTestState()

        originalParentGizmo = parentEntityIdGizmo
        originalGizmoActive = gizmoActive
        originalActiveHitGizmoEntity = activeHitGizmoEntity
        originalDirectionHandleEntityId = directionHandleEntityId
        originalActiveCamera = CameraSystem.shared.activeCamera
        originalViewport = renderInfo.viewPort

        // Put engine in a clean state
        parentEntityIdGizmo = .invalid
        gizmoActive = false
        activeHitGizmoEntity = .invalid
        directionHandleEntityId = .invalid

        guard let device = MTLCreateSystemDefaultDevice() else {
            assertionFailure("Metal device is not available.")
            return
        }

        renderInfo.device = device
        vertexDescriptor.model = MDLVertexDescriptor()
    }

    override func tearDown() {
        if parentEntityIdGizmo != .invalid {
            removeGizmo()
        }
        endGizmoDrag()
        parentEntityIdGizmo = originalParentGizmo
        gizmoActive = originalGizmoActive
        activeHitGizmoEntity = originalActiveHitGizmoEntity
        directionHandleEntityId = originalDirectionHandleEntityId
        CameraSystem.shared.activeCamera = originalActiveCamera
        renderInfo.viewPort = originalViewport

        super.tearDown()
    }

    // MARK: - Helpers

    private func makeEntity(name: String? = nil,
                            pos: SIMD3<Float>? = nil,
                            isLight: Bool = false) -> EntityID
    {
        let e = createEntity()
        if !hasComponent(entityId: e, componentType: LocalTransformComponent.self) {
            registerTransformComponent(entityId: e)
        }
        if let name { setEntityName(entityId: e, name: name) }
        if let p = pos { translateTo(entityId: e, position: p) }
        if isLight { registerComponent(entityId: e, componentType: LightComponent.self) }
        return e
    }

    private func makeCamera(eye: SIMD3<Float>, target: SIMD3<Float> = .zero) -> EntityID {
        let camera = createEntity()
        createGameCamera(entityId: camera)
        cameraLookAt(entityId: camera, eye: eye, target: target, up: cameraUpDefault)
        CameraSystem.shared.activeCamera = camera
        return camera
    }

    private func makeGizmoHandle(mode: TransformManipulationMode, axis: TransformAxis) -> EntityID {
        let e = makeEntity(name: "metadataHandle")
        registerComponent(entityId: e, componentType: GizmoComponent.self)
        let handle = scene.assign(to: e, component: GizmoHandleComponent.self)
        handle?.mode = mode
        handle?.axis = axis
        return e
    }

    private func findGizmoHandle(mode: TransformManipulationMode, axis: TransformAxis) -> EntityID {
        getEntityChildren(parentId: parentEntityIdGizmo).first(where: {
            guard let handle = scene.get(component: GizmoHandleComponent.self, for: $0) else { return false }
            return handle.mode == mode && handle.axis == axis
        }) ?? .invalid
    }

    private func rayThroughGizmoAxis(_ axis: TransformAxis, amount: Float) -> GizmoDragRay {
        switch axis {
        case .x:
            return GizmoDragRay(origin: SIMD3<Float>(amount, 1.0, 0.0), direction: SIMD3<Float>(0.0, -1.0, 0.0))
        case .y:
            return GizmoDragRay(origin: SIMD3<Float>(1.0, amount, 0.0), direction: SIMD3<Float>(-1.0, 0.0, 0.0))
        case .z:
            return GizmoDragRay(origin: SIMD3<Float>(0.0, 1.0, amount), direction: SIMD3<Float>(0.0, -1.0, 0.0))
        case .none:
            return GizmoDragRay(origin: SIMD3<Float>(0.0, 1.0, 0.0), direction: SIMD3<Float>(0.0, -1.0, 0.0))
        }
    }

    private func vector(for axis: TransformAxis, amount: Float) -> SIMD3<Float> {
        switch axis {
        case .x:
            return SIMD3<Float>(amount, 0.0, 0.0)
        case .y:
            return SIMD3<Float>(0.0, amount, 0.0)
        case .z:
            return SIMD3<Float>(0.0, 0.0, amount)
        case .none:
            return .zero
        }
    }

    private func component(of vector: SIMD3<Float>, along axis: TransformAxis) -> Float {
        switch axis {
        case .x:
            return vector.x
        case .y:
            return vector.y
        case .z:
            return vector.z
        case .none:
            return 0.0
        }
    }

    private func assertNearlyEqual(_ lhs: simd_float3, _ rhs: simd_float3, accuracy: Float = 0.0001, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(lhs.x, rhs.x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(lhs.y, rhs.y, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(lhs.z, rhs.z, accuracy: accuracy, file: file, line: line)
    }

    // MARK: - createGizmo()

    func test_createGizmo_noActiveEntity_doesNothing() {
        activeEntity = .invalid
        createGizmo(name: "translateGizmo")

        XCTAssertEqual(parentEntityIdGizmo, .invalid, "No gizmo should be created without an active entity.")
        XCTAssertFalse(gizmoActive, "gizmoActive should remain false.")
    }

    func test_createGizmo_createsParentAndActivatesAtActiveEntityPosition() {
        // Arrange: active entity at a known spot
        let active = makeEntity(name: "Cube", pos: SIMD3<Float>(1, 2, 3))
        activeEntity = active

        // Act
        createGizmo(name: "translateGizmo")

        // Assert
        XCTAssertNotEqual(parentEntityIdGizmo, .invalid, "Gizmo parent should be created.")
        XCTAssertTrue(gizmoActive, "gizmoActive should be true after creation.")

        // Must have these components
        XCTAssertTrue(hasComponent(entityId: parentEntityIdGizmo, componentType: GizmoComponent.self),
                      "Gizmo parent must have GizmoComponent.")

        XCTAssertTrue(hasComponent(entityId: parentEntityIdGizmo, componentType: LocalTransformComponent.self),
                      "Gizmo parent must have Transform.")
        XCTAssertTrue(hasComponent(entityId: parentEntityIdGizmo, componentType: ScenegraphComponent.self),
                      "Gizmo parent must have SceneGraph.")

        // Position should match active entity
        XCTAssertEqual(getPosition(entityId: parentEntityIdGizmo),
                       getPosition(entityId: active),
                       "Gizmo should be placed at active entity's position.")
    }

    func test_createGizmo_appliesScreenSpaceScaleImmediatelyForFarEntity() throws {
        renderInfo.viewPort = simd_float2(1280.0, 720.0)
        let camera = makeCamera(eye: simd_float3(0.0, 0.0, 0.0))
        let active = makeEntity(name: "FarCube", pos: SIMD3<Float>(0.0, 0.0, -60.0))
        activeEntity = active

        createGizmo(name: "translateGizmo")

        let expectedScale = gizmoWorldScaleForScreenSize(
            cameraEntityId: camera,
            gizmoWorldPosition: getPosition(entityId: parentEntityIdGizmo),
            viewport: renderInfo.viewPort
        )
        XCTAssertNotNil(expectedScale)
        XCTAssertEqual(getScale(entityId: parentEntityIdGizmo).x, try XCTUnwrap(expectedScale), accuracy: 0.0001)
        XCTAssertGreaterThan(getScale(entityId: parentEntityIdGizmo).x, 1.0)
    }

    func test_createGizmo_overridesNameForLightEntities() {
        let light = makeEntity(name: "KeyLight", pos: SIMD3<Float>(0, 0, 0), isLight: true)
        activeEntity = light

        // Passing any name; LightComponent should force "translateGizmo_light" internally.
        createGizmo(name: "translateGizmo")

        XCTAssertNotEqual(parentEntityIdGizmo, .invalid, "Gizmo should be created for lights too.")
        XCTAssertTrue(gizmoActive)
    }

    func test_createGizmo_usesMeshLocalOffsetForAnchorPosition() {
        let active = makeEntity(name: "ImportedChild", pos: SIMD3<Float>(0, 0, 0))
        var meshes = BasicPrimitives.createCube()
        XCTAssertFalse(meshes.isEmpty, "Expected primitive mesh for test setup.")

        let meshOffset = simd_float3(3.0, 4.0, 5.0)
        meshes[0].localSpace = matrix4x4Translation(meshOffset.x, meshOffset.y, meshOffset.z)
        meshes[0].worldSpace = meshes[0].localSpace

        let dummyURL = URL(fileURLWithPath: "/tmp/gizmo-anchor-test")
        associateMeshesToEntity(entityId: active, meshes: meshes)
        registerRenderComponent(entityId: active, meshes: meshes, url: dummyURL, assetName: "ImportedChild")

        activeEntity = active
        createGizmo(name: "translateGizmo")

        XCTAssertEqual(getLocalPosition(entityId: parentEntityIdGizmo), meshOffset,
                       "Gizmo should anchor at rendered mesh pivot when entity transform is zero.")
    }

    func test_createGizmo_usesRenderableChildrenBounds_whenSelectedEntityHasNoRenderComponent() {
        let parent = makeEntity(name: "ImportedRoot", pos: SIMD3<Float>(0, 0, 0))
        let child = makeEntity(name: "ImportedChild", pos: SIMD3<Float>(0, 0, 0))
        setParent(childId: child, parentId: parent)

        var meshes = BasicPrimitives.createCube()
        XCTAssertFalse(meshes.isEmpty, "Expected primitive mesh for test setup.")

        let meshOffset = simd_float3(6.0, 2.0, -3.0)
        meshes[0].localSpace = matrix4x4Translation(meshOffset.x, meshOffset.y, meshOffset.z)
        meshes[0].worldSpace = meshes[0].localSpace

        let dummyURL = URL(fileURLWithPath: "/tmp/gizmo-parent-anchor-test")
        associateMeshesToEntity(entityId: child, meshes: meshes)
        registerRenderComponent(entityId: child, meshes: meshes, url: dummyURL, assetName: "ImportedChild")

        activeEntity = parent
        createGizmo(name: "translateGizmo")

        XCTAssertEqual(getLocalPosition(entityId: parentEntityIdGizmo), meshOffset,
                       "Gizmo should anchor from renderable child bounds when selected entity is a non-render root.")
    }

    // MARK: - hitGizmoToolAxis()

    func test_hitGizmoToolAxis_usesHandleMetadata() {
        let valid = makeGizmoHandle(mode: .translate, axis: .x)
        XCTAssertTrue(hitGizmoToolAxis(entityId: valid), "Expected metadata handle to be recognized.")

        let legacyNameOnly = makeEntity(name: "xAxisTranslate")
        XCTAssertFalse(hitGizmoToolAxis(entityId: legacyNameOnly), "Names alone should not make an entity a gizmo handle.")

        let invalid = makeEntity(name: "randomNode")
        XCTAssertFalse(hitGizmoToolAxis(entityId: invalid), "Non-gizmo nodes should return false.")
        XCTAssertFalse(hitGizmoToolAxis(entityId: .invalid), "Invalid entity must return false.")
    }

    // MARK: - processGizmoAction()

    func test_processGizmoAction_setsAxisAndModeForKnownHandles() {
        let cases: [(TransformManipulationMode, TransformAxis)] = [
            (.translate, .x),
            (.translate, .y),
            (.translate, .z),
            (.rotate, .x),
            (.rotate, .y),
            (.rotate, .z),
            (.scale, .x),
            (.scale, .y),
            (.scale, .z),
            (.lightRotate, .none),
        ]

        for (expMode, expAxis) in cases {
            let e = makeGizmoHandle(mode: expMode, axis: expAxis)
            processGizmoAction(entityId: e)

            XCTAssertEqual(gizmoHoverAxis, expAxis)
            XCTAssertEqual(gizmoHoverMode, expMode)
        }

        // Unknown handle → reset to none
        let unknown = makeEntity(name: "notAGizmoPart")
        processGizmoAction(entityId: unknown)
        XCTAssertEqual(gizmoHoverAxis, .none)
        XCTAssertEqual(gizmoHoverMode, .none)
    }

    /// Regression for a real bug: `processGizmoAction` used to only reset
    /// `activeHitGizmoEntity` on a miss, never set it on a hit. Since `beginGizmoDrag`
    /// reads that global to find which handle to drag, every drag silently failed.
    func test_processGizmoAction_setsActiveHitGizmoEntityOnHit() {
        let handle = makeGizmoHandle(mode: .translate, axis: .x)
        activeHitGizmoEntity = .invalid

        processGizmoAction(entityId: handle)

        XCTAssertEqual(activeHitGizmoEntity, handle)
    }

    func test_processGizmoAction_resetsActiveHitGizmoEntityOnMiss() {
        let notAHandle = makeEntity(name: "notAGizmoPart")
        activeHitGizmoEntity = notAHandle

        processGizmoAction(entityId: notAHandle)

        XCTAssertEqual(activeHitGizmoEntity, .invalid)
    }

    func test_processGizmoAction_earlyReturnOnInvalid() {
        // Seed with values that should remain unchanged
        let handle = makeGizmoHandle(mode: .translate, axis: .x)
        processGizmoAction(entityId: handle)
        XCTAssertEqual(gizmoHoverAxis, .x)
        XCTAssertEqual(gizmoHoverMode, .translate)

        // Act
        processGizmoAction(entityId: .invalid)

        // Assert
        XCTAssertEqual(gizmoHoverAxis, .x, "Should not modify axis when entity is invalid.")
        XCTAssertEqual(gizmoHoverMode, .translate, "Should not modify mode when entity is invalid.")
    }

    // MARK: - removeGizmo()

    func test_removeGizmo_destroysAndResets() {
        // Create an active entity and then a gizmo
        let active = makeEntity(name: "Box", pos: SIMD3<Float>(0, 0, 0))
        activeEntity = active
        createGizmo(name: "translateGizmo")

        let gizmoParent = parentEntityIdGizmo
        XCTAssertNotEqual(gizmoParent, .invalid)

        // Act
        removeGizmo()

        // Assert: back to defaults and parent entity gone
        XCTAssertEqual(parentEntityIdGizmo, .invalid)
        XCTAssertFalse(gizmoActive)
    }

    func test_createGizmo_addsTypedHandleMetadataToChildren() {
        let active = makeEntity(name: "Box", pos: SIMD3<Float>(0, 0, 0))
        activeEntity = active

        createGizmo(mode: .translate)

        // Every child is a handle but the dot at the centre, which is only drawn.
        let children = getEntityChildren(parentId: parentEntityIdGizmo)
            .filter { hasComponent(entityId: $0, componentType: GizmoCenterComponent.self) == false }
        XCTAssertFalse(children.isEmpty)
        XCTAssertTrue(children.allSatisfy { hitGizmoToolAxis(entityId: $0) })
        XCTAssertTrue(children.contains {
            guard let handle = scene.get(component: GizmoHandleComponent.self, for: $0) else { return false }
            return handle.mode == .translate && handle.axis == .x
        })
    }

    func test_everyGizmo_hasAWhiteCenterThatIsDrawnAndNeverPicked() {
        let active = makeEntity(name: "Box", pos: SIMD3<Float>(2, 0, 0))
        activeEntity = active

        for mode in [GizmoMode.translate, .rotate, .scale] {
            createGizmo(mode: mode)

            let centers = getEntityChildren(parentId: parentEntityIdGizmo)
                .filter { hasComponent(entityId: $0, componentType: GizmoCenterComponent.self) }
            XCTAssertEqual(centers.count, 1, "\(mode)")
            guard let center = centers.first else { continue }

            XCTAssertTrue(hasComponent(entityId: center, componentType: GizmoComponent.self), "drawn with the gizmo")
            XCTAssertFalse(hitGizmoToolAxis(entityId: center), "no handle")
            XCTAssertFalse(getEntityPickParticipation(entityId: center), "picking passes through it")
            assertNearlyEqual(getPosition(entityId: center), getPosition(entityId: parentEntityIdGizmo))

            let material = scene.get(component: RenderComponent.self, for: center)?.mesh.first?.submeshes.first?.material
            XCTAssertEqual(material?.baseColorValue, GizmoPalette.center)
            removeGizmo()
        }
    }

    func test_theHandles_takeTheColoursOfTheSpec() {
        let active = makeEntity(name: "Box", pos: SIMD3<Float>(0, 0, 0))
        activeEntity = active
        createGizmo(mode: .translate)

        let expected: [TransformAxis: simd_float4] = [.x: GizmoPalette.x, .y: GizmoPalette.y, .z: GizmoPalette.z]
        for (axis, color) in expected {
            let handle = findGizmoHandle(mode: .translate, axis: axis)
            let material = scene.get(component: RenderComponent.self, for: handle)?.mesh.first?.submeshes.first?.material
            XCTAssertEqual(material?.baseColorValue, color, "\(axis)")
            XCTAssertEqual(material?.interactWithLight, false, "\(axis)")
        }
    }

    func test_createRotateGizmo_addsHiddenHitProxyHandlesForEveryAxis() {
        let active = makeEntity(name: "RotatableBox", pos: SIMD3<Float>(0, 0, 0))
        activeEntity = active

        createGizmo(mode: .rotate)

        let children = getEntityChildren(parentId: parentEntityIdGizmo)
        for axis in [TransformAxis.x, .y, .z] {
            let proxies = children.filter {
                guard hasComponent(entityId: $0, componentType: GizmoHitProxyComponent.self),
                      let handle = scene.get(component: GizmoHandleComponent.self, for: $0)
                else {
                    return false
                }
                return handle.mode == .rotate && handle.axis == axis
            }

            XCTAssertFalse(proxies.isEmpty, "Expected hidden rotate hit proxies for \(axis)-axis.")
        }
    }

    func test_createGizmo_addsHiddenHitProxyForLightDirectionHandle() {
        let light = makeEntity(name: "DirectionalLight", pos: SIMD3<Float>(0, 0, 0), isLight: true)
        activeEntity = light

        createGizmo(mode: .translate)

        let children = getEntityChildren(parentId: parentEntityIdGizmo)
        let proxies = children.filter {
            guard hasComponent(entityId: $0, componentType: GizmoHitProxyComponent.self),
                  let handle = scene.get(component: GizmoHandleComponent.self, for: $0)
            else {
                return false
            }

            return handle.mode == .lightRotate && handle.axis == .none
        }

        XCTAssertFalse(proxies.isEmpty, "Expected hidden hit proxy for the light direction handle.")
    }

    func test_createGizmo_placesLightDirectionHandleAlongCurrentLightEmissionAfterReselect() {
        let light = makeEntity(name: "DirectionalLight", pos: SIMD3<Float>(0, 0, 0), isLight: true)
        activeEntity = light
        rotateTo(entityId: light, angle: 35.0, axis: SIMD3<Float>(0.0, 1.0, 0.0))
        rotateTo(entityId: light, angle: -20.0, axis: SIMD3<Float>(1.0, 0.0, 0.0))

        createGizmo(mode: .translate)
        removeGizmo()

        createGizmo(mode: .translate)

        let directionHandle = findGizmoHandle(mode: .lightRotate, axis: .none)
        guard directionHandle != .invalid else {
            XCTFail("Expected light direction handle.")
            return
        }

        let expectedOffset = simd_normalize(getLightEmissionDirection(entityId: light))
        assertNearlyEqual(getLocalPosition(entityId: directionHandle), expectedOffset, accuracy: 0.0002)
    }

    func test_createGizmo_placesLightDirectionHandleFromLocalRotationWhenWorldTransformIsStale() {
        let light = makeEntity(name: "DirectionalLight", pos: SIMD3<Float>(0, 0, 0), isLight: true)
        activeEntity = light

        guard let localTransform = scene.get(component: LocalTransformComponent.self, for: light) else {
            XCTFail("Expected LocalTransformComponent for light.")
            return
        }

        localTransform.rotation = simd_quatf(
            angle: degreesToRadians(degrees: 90.0),
            axis: SIMD3<Float>(0.0, 1.0, 0.0)
        )

        createGizmo(mode: .translate)

        let directionHandle = findGizmoHandle(mode: .lightRotate, axis: .none)
        guard directionHandle != .invalid else {
            XCTFail("Expected light direction handle.")
            return
        }

        assertNearlyEqual(getLocalPosition(entityId: directionHandle), SIMD3<Float>(-1.0, 0.0, 0.0), accuracy: 0.0002)
    }

    func test_createGizmo_placesAreaLightDirectionHandleAlongAreaEmission() {
        let area = createEntity()
        createAreaLight(entityId: area)
        activeEntity = area

        createGizmo(mode: .translate)

        let directionHandle = findGizmoHandle(mode: .lightRotate, axis: .none)
        guard directionHandle != .invalid else {
            XCTFail("Expected light direction handle.")
            return
        }

        let expectedOffset = simd_normalize(getLightEmissionDirection(entityId: area))
        assertNearlyEqual(getLocalPosition(entityId: directionHandle), expectedOffset, accuracy: 0.0002)
        assertNearlyEqual(expectedOffset, simd_float3(0.0, -1.0, 0.0), accuracy: 0.0002)
    }

    func test_gizmoRootWorldPosition_usesGizmoParentWhenAvailable() {
        let active = makeEntity(name: "OffsetBox", pos: SIMD3<Float>(1, 2, 3))
        activeEntity = active
        createGizmo(mode: .translate)
        translateTo(entityId: parentEntityIdGizmo, position: SIMD3<Float>(9, 8, 7))

        XCTAssertEqual(gizmoRootWorldPosition(), SIMD3<Float>(9, 8, 7))
    }

    func test_axisGizmoDrag_translatesFromCurrentRayConstraint() {
        let active = makeEntity(name: "DraggedBox", pos: SIMD3<Float>(0, 0, 0))
        activeEntity = active
        createGizmo(mode: .translate)

        let xHandle = findGizmoHandle(mode: .translate, axis: .x)
        guard xHandle != .invalid else {
            XCTFail("Expected x-axis translate handle.")
            return
        }

        activeHitGizmoEntity = xHandle
        beginGizmoDrag(
            ray: GizmoDragRay(
                origin: SIMD3<Float>(0, 1, 0),
                direction: SIMD3<Float>(0, -1, 0)
            )
        )
        updateGizmoDrag(
            ray: GizmoDragRay(
                origin: SIMD3<Float>(2, 1, 0),
                direction: SIMD3<Float>(0, -1, 0)
            )
        )

        XCTAssertEqual(getLocalPosition(entityId: active), SIMD3<Float>(2, 0, 0))
        XCTAssertEqual(getPosition(entityId: parentEntityIdGizmo), SIMD3<Float>(2, 0, 0))
    }

    /// Regression test: `beginGizmoDrag`/`updateGizmoDrag` used to discard `.rotate`
    /// drags entirely (the ray→angle path was never wired in), so a rotate handle
    /// never turned the entity even though the documented drag lifecycle implies it
    /// works uniformly across translate/rotate/scale.
    func test_axisGizmoDrag_rotatesFromCurrentRayConstraint() {
        let active = makeEntity(name: "RotatedBox", pos: .zero)
        activeEntity = active
        createGizmo(mode: .rotate)

        let yHandle = findGizmoHandle(mode: .rotate, axis: .y)
        guard yHandle != .invalid else {
            XCTFail("Expected y-axis rotate handle.")
            return
        }

        activeHitGizmoEntity = yHandle
        // A ray through (1, 0, 0) on the rotation plane...
        beginGizmoDrag(
            ray: GizmoDragRay(origin: SIMD3<Float>(1, 5, 0), direction: SIMD3<Float>(0, -1, 0))
        )
        // ...dragged to a ray through (0, 0, 1): a quarter turn about Y.
        updateGizmoDrag(
            ray: GizmoDragRay(origin: SIMD3<Float>(0, 5, 1), direction: SIMD3<Float>(0, -1, 0))
        )

        let expected = simd_quatf(angle: -Float.pi / 2, axis: SIMD3<Float>(0, 1, 0))
        let actual = getRotationQuaternion(entityId: active)
        XCTAssertEqual(actual.real, expected.real, accuracy: 0.001)
        assertNearlyEqual(actual.imag, expected.imag, accuracy: 0.001)
    }

    func test_axisGizmoDrag_translationTracksAbsoluteAxisPositionForAllAxes() {
        let axes: [TransformAxis] = [.x, .y, .z]

        for axis in axes {
            let startPosition = SIMD3<Float>(0.25, -0.5, 1.0)
            let active = makeEntity(name: "AbsoluteTranslate-\(axis)", pos: startPosition)
            activeEntity = active
            createGizmo(mode: .translate)

            let handle = findGizmoHandle(mode: .translate, axis: axis)
            guard handle != .invalid else {
                XCTFail("Expected translate handle for axis \(axis).")
                return
            }

            activeHitGizmoEntity = handle
            let startAxisAmount = component(of: startPosition, along: axis)
            beginGizmoDrag(ray: rayThroughGizmoAxis(axis, amount: startAxisAmount))
            updateGizmoDrag(ray: rayThroughGizmoAxis(axis, amount: startAxisAmount + 1.5))
            updateGizmoDrag(ray: rayThroughGizmoAxis(axis, amount: startAxisAmount - 0.75))

            let expectedEntityPosition = startPosition + vector(for: axis, amount: -0.75)
            let expectedGizmoPosition = startPosition + vector(for: axis, amount: -0.75)
            assertNearlyEqual(getLocalPosition(entityId: active), expectedEntityPosition)
            assertNearlyEqual(getPosition(entityId: parentEntityIdGizmo), expectedGizmoPosition)

            endGizmoDrag()
            removeGizmo()
        }
    }

    /// A child under a parent turned half around Y, as an object exported with
    /// its orientation converted: the parent's X and Z point the other way.
    private func makeChildOfATurnedParent() -> EntityID {
        let parent = makeEntity(name: "TurnedParent", pos: SIMD3<Float>(5, 0, 0))
        rotateTo(entityId: parent, rotation: simd_quatf(angle: .pi, axis: SIMD3<Float>(0, 1, 0)))
        let child = makeEntity(name: "Child")
        setParent(childId: child, parentId: parent)
        translateTo(entityId: child, position: SIMD3<Float>(1, 0, 0))
        return child
    }

    func test_axisGizmoDrag_underATurnedParent_movesTheEntityWithTheGizmo() {
        let axes: [TransformAxis] = [.x, .y, .z]

        for axis in axes {
            let child = makeChildOfATurnedParent()
            let startWorldPosition = getPosition(entityId: child)
            assertNearlyEqual(startWorldPosition, SIMD3<Float>(4, 0, 0))
            activeEntity = child
            createGizmo(mode: .translate)

            let handle = findGizmoHandle(mode: .translate, axis: axis)
            guard handle != .invalid else {
                XCTFail("Expected translate handle for axis \(axis).")
                return
            }

            activeHitGizmoEntity = handle
            let startAxisAmount = component(of: startWorldPosition, along: axis)
            beginGizmoDrag(ray: rayThroughGizmoAxis(axis, amount: startAxisAmount))
            updateGizmoDrag(ray: rayThroughGizmoAxis(axis, amount: startAxisAmount + 1.5))

            let expected = startWorldPosition + vector(for: axis, amount: 1.5)
            assertNearlyEqual(getPosition(entityId: parentEntityIdGizmo), expected)
            assertNearlyEqual(getPosition(entityId: child), expected)

            endGizmoDrag()
            removeGizmo()
        }
    }

    func test_localTranslation_isTheWorldMovementAsTheParentMeasuresIt() {
        let child = makeChildOfATurnedParent()
        assertNearlyEqual(localTranslation(ofWorld: SIMD3<Float>(1, 2, 3), for: child), SIMD3<Float>(-1, 2, -3))

        let root = makeEntity(name: "Root", pos: SIMD3<Float>(3, 0, 0))
        assertNearlyEqual(localTranslation(ofWorld: SIMD3<Float>(1, 2, 3), for: root), SIMD3<Float>(1, 2, 3))

        // A parent twice the size halves what its child has to move.
        let bigParent = makeEntity(name: "BigParent")
        scaleTo(entityId: bigParent, scale: SIMD3<Float>(repeating: 2))
        let smallChild = makeEntity(name: "SmallChild")
        setParent(childId: smallChild, parentId: bigParent)
        assertNearlyEqual(localTranslation(ofWorld: SIMD3<Float>(1, 2, 3), for: smallChild), SIMD3<Float>(0.5, 1, 1.5))
    }

    func test_axisGizmoDrag_underATurnedParent_scalesTheAxisThatLiesAlongTheHandle() {
        // Under a parent turned a quarter around Y the child's own Z lies along the world's X.
        let parent = makeEntity(name: "QuarterTurnedParent")
        rotateTo(entityId: parent, rotation: simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(0, 1, 0)))
        let child = makeEntity(name: "ScaledChild")
        setParent(childId: child, parentId: parent)
        activeEntity = child
        createGizmo(mode: .scale)

        let xHandle = findGizmoHandle(mode: .scale, axis: .x)
        guard xHandle != .invalid else {
            XCTFail("Expected x-axis scale handle.")
            return
        }

        activeHitGizmoEntity = xHandle
        beginGizmoDrag(ray: rayThroughGizmoAxis(.x, amount: 0))
        updateGizmoDrag(ray: rayThroughGizmoAxis(.x, amount: 0.5))

        let scale = scene.get(component: LocalTransformComponent.self, for: child)?.scale ?? .zero
        assertNearlyEqual(scale, SIMD3<Float>(1.0, 1.0, 1.5))
    }

    func test_rotationDelta_underATurnedParent_turnsAboutTheWorldAxis() {
        let child = makeChildOfATurnedParent()

        applyGizmoRotationDelta(entityId: child, axis: SIMD3<Float>(1, 0, 0), degrees: 90)

        // A quarter turn about the world's X carries what pointed up to the world's Z.
        let worldRotation = entityWorldRotation(entityId: child)
        let parentRotation = simd_quatf(angle: .pi, axis: SIMD3<Float>(0, 1, 0))
        let upBefore = simd_act(parentRotation, SIMD3<Float>(0, 1, 0))
        let quarterTurn = simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0))
        assertNearlyEqual(simd_act(worldRotation, SIMD3<Float>(0, 1, 0)), simd_act(quarterTurn, upBefore))
        assertNearlyEqual(simd_act(worldRotation, SIMD3<Float>(0, 1, 0)), SIMD3<Float>(0, 0, 1))
    }

    func test_axisGizmoDrag_scalesFromCurrentRayConstraint() {
        let active = makeEntity(name: "ScaledBox", pos: SIMD3<Float>(0, 0, 0))
        activeEntity = active
        createGizmo(mode: .scale)

        let xHandle = findGizmoHandle(mode: .scale, axis: .x)
        guard xHandle != .invalid else {
            XCTFail("Expected x-axis scale handle.")
            return
        }

        activeHitGizmoEntity = xHandle
        beginGizmoDrag(
            ray: GizmoDragRay(
                origin: SIMD3<Float>(0, 1, 0),
                direction: SIMD3<Float>(0, -1, 0)
            )
        )
        updateGizmoDrag(
            ray: GizmoDragRay(
                origin: SIMD3<Float>(0.5, 1, 0),
                direction: SIMD3<Float>(0, -1, 0)
            )
        )

        let scale = scene.get(component: LocalTransformComponent.self, for: active)?.scale
        XCTAssertEqual(scale, SIMD3<Float>(1.5, 1.0, 1.0))
    }

    func test_axisGizmoDrag_scaleTracksAbsoluteAxisPositionForAllAxes() {
        let axes: [TransformAxis] = [.x, .y, .z]

        for axis in axes {
            let active = makeEntity(name: "AbsoluteScale-\(axis)", pos: SIMD3<Float>(0, 0, 0))
            activeEntity = active
            createGizmo(mode: .scale)

            let handle = findGizmoHandle(mode: .scale, axis: axis)
            guard handle != .invalid else {
                XCTFail("Expected scale handle for axis \(axis).")
                return
            }

            activeHitGizmoEntity = handle
            beginGizmoDrag(ray: rayThroughGizmoAxis(axis, amount: 0.0))
            updateGizmoDrag(ray: rayThroughGizmoAxis(axis, amount: 0.4))
            updateGizmoDrag(ray: rayThroughGizmoAxis(axis, amount: 1.25))

            let expectedScale = SIMD3<Float>(repeating: 1.0) + vector(for: axis, amount: 1.25)
            guard let scale = scene.get(component: LocalTransformComponent.self, for: active)?.scale else {
                XCTFail("Expected LocalTransformComponent for scaled entity.")
                return
            }
            assertNearlyEqual(scale, expectedScale)

            endGizmoDrag()
            removeGizmo()
        }
    }

    func test_applyGizmoRotationDelta_repeatedYAxisRotationsStayOnYAxis() {
        let active = makeEntity(name: "RepeatedYRotation", pos: SIMD3<Float>(0, 0, 0))

        applyGizmoRotationDelta(entityId: active, axis: SIMD3<Float>(0, 1, 0), degrees: 30)
        applyGizmoRotationDelta(entityId: active, axis: SIMD3<Float>(0, 1, 0), degrees: 15)

        let orientation = getLocalOrientation(entityId: active)
        let forward = simd_normalize(orientation * SIMD3<Float>(0, 0, 1))
        let expectedForward = simd_normalize(
            simd_quatf(angle: Float.pi / 4, axis: SIMD3<Float>(0, 1, 0)).act(SIMD3<Float>(0, 0, 1))
        )

        assertNearlyEqual(forward, expectedForward, accuracy: 0.0002)
        XCTAssertEqual(forward.y, 0.0, accuracy: 0.0002)
    }

    func test_applyGizmoRotationDelta_afterExistingRotationUsesWorldAxis() {
        let active = makeEntity(name: "WorldAxisRotation", pos: SIMD3<Float>(0, 0, 0))

        applyGizmoRotationDelta(entityId: active, axis: SIMD3<Float>(1, 0, 0), degrees: 45)
        let beforeUp = getLocalOrientation(entityId: active) * SIMD3<Float>(0, 1, 0)

        applyGizmoRotationDelta(entityId: active, axis: SIMD3<Float>(0, 1, 0), degrees: 30)
        let afterUp = getLocalOrientation(entityId: active) * SIMD3<Float>(0, 1, 0)

        let expectedAfterUp = simd_quatf(angle: Float.pi / 6, axis: SIMD3<Float>(0, 1, 0)).act(beforeUp)
        assertNearlyEqual(afterUp, expectedAfterUp, accuracy: 0.0002)
    }

    func test_applyGizmoRotationDelta_usesExplicitWorldAxisForEveryAxis() {
        let cases: [(TransformAxis, SIMD3<Float>, Float)] = [
            (.x, SIMD3<Float>(1.0, 0.0, 0.0), 20.0),
            (.y, SIMD3<Float>(0.0, 1.0, 0.0), -35.0),
            (.z, SIMD3<Float>(0.0, 0.0, 1.0), 50.0),
        ]

        for (axisName, axisVector, degrees) in cases {
            let active = makeEntity(name: "WorldRotation-\(axisName)", pos: SIMD3<Float>(0, 0, 0))

            applyGizmoRotationDelta(entityId: active, axis: axisVector, degrees: degrees)

            let orientation = getLocalOrientation(entityId: active)
            let expected = simd_quatf(angle: degreesToRadians(degrees: degrees), axis: axisVector)
            assertNearlyEqual(simd_mul(orientation, SIMD3<Float>(1.0, 0.0, 0.0)), expected.act(SIMD3<Float>(1.0, 0.0, 0.0)), accuracy: 0.0002)
            assertNearlyEqual(simd_mul(orientation, SIMD3<Float>(0.0, 1.0, 0.0)), expected.act(SIMD3<Float>(0.0, 1.0, 0.0)), accuracy: 0.0002)
            assertNearlyEqual(simd_mul(orientation, SIMD3<Float>(0.0, 0.0, 1.0)), expected.act(SIMD3<Float>(0.0, 0.0, 1.0)), accuracy: 0.0002)
        }
    }
}
