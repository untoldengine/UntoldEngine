//
//  GizmoGroupTests.swift
//  UntoldEngine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// These unit tests were jump-started with AI assistance — then refined by humans. If you spot an issue, please submit an issue.

import ModelIO
import simd
@testable import UntoldEngine
import XCTest

private struct TestSnapProvider: GizmoSnapProvider {
    var translateStep: Float?
    var rotateStep: Float?

    func snapStep(for mode: TransformManipulationMode) -> Float? {
        switch mode {
        case .translate, .scale:
            return translateStep
        case .rotate:
            return rotateStep
        default:
            return nil
        }
    }
}

/// One gizmo on several entities: it moves them by the same distance, turns
/// them round itself and scales them from itself.
@MainActor
final class GizmoGroupTests: XCTestCase {
    /// Which kind of gizmo `select(_:)` creates, replacing the editor's
    /// `EditorViewportSettings.shared.tool`.
    private var currentMode: GizmoMode = .translate
    /// The entities the (now absent) `SelectionManager` would have tracked,
    /// kept here only so `selectionBounds()` can reproduce
    /// `SelectionManager.selectionBounds()`.
    private var selectedEntities: [EntityID] = []

    override func setUp() {
        super.setUp()
        resetEngineTestState()

        guard let device = MTLCreateSystemDefaultDevice() else {
            XCTFail("Metal device is not available.")
            return
        }
        renderInfo.device = device
        vertexDescriptor.model = MDLVertexDescriptor()

        gizmoTargets = []
        gizmoSnapProvider = nil
        currentMode = .translate
        selectedEntities = []
    }

    override func tearDown() {
        endGizmoDrag()
        removeGizmo()
        gizmoTargets = []
        activeHitGizmoEntity = .invalid
        gizmoSnapProvider = nil
        selectedEntities = []
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeBox(_ name: String, at position: simd_float3 = .zero, halfExtent: Float = 0.5) -> EntityID {
        let entity = createEntity()
        setEntityName(entityId: entity, name: name)
        registerTransformComponent(entityId: entity)
        registerSceneGraphComponent(entityId: entity)
        registerComponent(entityId: entity, componentType: RenderComponent.self)
        scene.get(component: LocalTransformComponent.self, for: entity)?.boundingBox = (
            min: simd_float3(repeating: -halfExtent),
            max: simd_float3(repeating: halfExtent)
        )
        translateTo(entityId: entity, position: position)
        return entity
    }

    /// A box under a parent turned half around Y and moved away, so that the
    /// parent's X and Z point the other way.
    private func makeBoxUnderATurnedParent(_ name: String, atWorld position: simd_float3) -> EntityID {
        let parent = createEntity()
        registerTransformComponent(entityId: parent)
        registerSceneGraphComponent(entityId: parent)
        translateTo(entityId: parent, position: simd_float3(5, 0, 0))
        rotateTo(entityId: parent, rotation: simd_quatf(angle: .pi, axis: simd_float3(0, 1, 0)))

        let child = makeBox(name)
        setParent(childId: child, parentId: parent)
        translateTo(entityId: child, position: localPosition(ofWorld: position, for: child))
        return child
    }

    private func handle(_ mode: TransformManipulationMode, _ axis: TransformAxis) -> EntityID {
        getEntityChildren(parentId: parentEntityIdGizmo).first(where: {
            guard let handle = scene.get(component: GizmoHandleComponent.self, for: $0) else { return false }
            return handle.mode == mode && handle.axis == axis
        }) ?? .invalid
    }

    /// A ray that meets the X axis through the gizmo at `amount` along it.
    private func rayOnX(at amount: Float) -> GizmoDragRay {
        GizmoDragRay(origin: simd_float3(amount, 50, 0), direction: simd_float3(0, -1, 0))
    }

    private func assertNearlyEqual(_ lhs: simd_float3, _ rhs: simd_float3, accuracy: Float = 0.001, message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(lhs.x, rhs.x, accuracy: accuracy, message, file: file, line: line)
        XCTAssertEqual(lhs.y, rhs.y, accuracy: accuracy, message, file: file, line: line)
        XCTAssertEqual(lhs.z, rhs.z, accuracy: accuracy, message, file: file, line: line)
    }

    /// What an entity's own X axis points along in the world.
    private func worldXAxis(of entityId: EntityID) -> simd_float3 {
        simd_act(entityWorldRotation(entityId: entityId), simd_float3(1, 0, 0))
    }

    /// Mirrors the editor's `SelectionManager.selectEntities`/`inspectEntity`:
    /// one entity becomes the sole active entity, several become
    /// `gizmoTargets` with the last one active, and a gizmo for
    /// `currentMode` is (re)created on the result — same as the editor's
    /// `createGizmo(forTool:)` call from `selectEntity`/`activateSeveral`.
    private func select(_ entities: [EntityID]) {
        selectedEntities = entities.filter { $0 != .invalid }

        if selectedEntities.count > 1 {
            gizmoTargets = selectedEntities
            activeEntity = selectedEntities.last ?? .invalid
        } else {
            gizmoTargets = []
            activeEntity = selectedEntities.first ?? .invalid
        }

        if activeEntity != .invalid {
            createGizmo(mode: currentMode)
        } else {
            removeGizmo()
        }
    }

    /// What `SelectionManager.selectionBounds()` computed: the box around
    /// what the selection draws.
    private func selectionBounds() -> (min: simd_float3, max: simd_float3)? {
        var bounds: (min: simd_float3, max: simd_float3)?
        for entity in selectedEntities {
            guard let box = worldBoundsOfRenderableHierarchy(entityId: entity) else { continue }
            bounds = bounds.map { (simd_min($0.min, box.min), simd_max($0.max, box.max)) } ?? box
        }
        return bounds
    }

    // MARK: - What the gizmo works on

    func test_withOneEntity_theGizmoWorksOnTheActiveOne() {
        let box = makeBox("Box")
        activeEntity = box

        XCTAssertEqual(gizmoTransformTargets(), [box])
    }

    func test_withNoActiveEntity_itWorksOnNothing() {
        gizmoTargets = [makeBox("First"), makeBox("Second")]
        activeEntity = .invalid

        XCTAssertEqual(gizmoTransformTargets(), [])
    }

    func test_withSeveral_itWorksOnAllOfThem() {
        let first = makeBox("First"), second = makeBox("Second")
        select([first, second])

        XCTAssertEqual(gizmoTransformTargets(), [first, second])
    }

    func test_targetsLeftFromAnotherSelection_areNotMoved() {
        let first = makeBox("First"), second = makeBox("Second"), other = makeBox("Other")
        gizmoTargets = [first, second]
        activeEntity = other

        XCTAssertEqual(gizmoTransformTargets(), [other])
    }

    func test_anEntityThatLeftTheScene_isNoTarget() {
        let first = makeBox("First"), second = makeBox("Second"), third = makeBox("Third")
        select([first, second, third])

        destroyEntity(entityId: first)
        finalizePendingDestroys()

        XCTAssertEqual(gizmoTransformTargets(), [second, third])
    }

    func test_anEntityWithoutItsPlaceInTheWorld_isNoTargetAmongSeveral() {
        let first = makeBox("First"), second = makeBox("Second"), third = makeBox("Third")
        select([first, second, third])

        // The engine takes an entity's two transforms away together; a turn
        // and a scale of several start from the one taken here.
        scene.remove(component: WorldTransformComponent.self, from: first)

        XCTAssertFalse(hasBothTransforms(first))
        XCTAssertEqual(gizmoTransformTargets(), [second, third])
    }

    func test_anEntityTheEngineMade_hasBothTransforms_untilItLeavesTheScene() {
        let entity = createEntity()
        XCTAssertTrue(hasBothTransforms(entity), "the engine gives an entity the two together")

        destroyEntity(entityId: entity)
        finalizePendingDestroys()

        XCTAssertFalse(hasBothTransforms(entity))
    }

    // MARK: - Moving

    func test_aDragOfTheMoveGizmo_carriesEveryEntityTheSameWay() {
        let first = makeBox("First", at: simd_float3(-2, 0, 0))
        let second = makeBox("Second", at: simd_float3(2, 1, 0))
        select([first, second])
        let gizmoStart = getPosition(entityId: parentEntityIdGizmo)

        activeHitGizmoEntity = handle(.translate, .x)
        XCTAssertNotEqual(activeHitGizmoEntity, .invalid)
        beginGizmoDrag(ray: rayOnX(at: 0))
        updateGizmoDrag(ray: rayOnX(at: 3))
        updateGizmoDrag(ray: rayOnX(at: 1.5))

        assertNearlyEqual(getPosition(entityId: first), simd_float3(-0.5, 0, 0))
        assertNearlyEqual(getPosition(entityId: second), simd_float3(3.5, 1, 0))
        assertNearlyEqual(getPosition(entityId: parentEntityIdGizmo), gizmoStart + simd_float3(1.5, 0, 0))
    }

    func test_anEntityUnderATurnedParent_goesTheSameWayInTheWorld() {
        let root = makeBox("Root", at: simd_float3(-2, 0, 0))
        let child = makeBoxUnderATurnedParent("Child", atWorld: simd_float3(2, 0, 3))
        assertNearlyEqual(getPosition(entityId: child), simd_float3(2, 0, 3))
        select([root, child])

        activeHitGizmoEntity = handle(.translate, .x)
        beginGizmoDrag(ray: rayOnX(at: 0))
        updateGizmoDrag(ray: rayOnX(at: 2))

        assertNearlyEqual(getPosition(entityId: root), simd_float3(0, 0, 0))
        assertNearlyEqual(getPosition(entityId: child), simd_float3(4, 0, 3))
    }

    func test_movingWithSnapping_landsAllOfThemOnTheSameSteps() {
        gizmoSnapProvider = TestSnapProvider(translateStep: 0.5, rotateStep: nil)
        let first = makeBox("First", at: simd_float3(-2, 0, 0))
        let second = makeBox("Second", at: simd_float3(2.2, 0, 0))
        select([first, second])

        activeHitGizmoEntity = handle(.translate, .x)
        beginGizmoDrag(ray: rayOnX(at: 0))
        updateGizmoDrag(ray: rayOnX(at: 1.3))

        assertNearlyEqual(getPosition(entityId: first), simd_float3(-0.5, 0, 0), message: "1.3 is nearest to three steps of a half")
        assertNearlyEqual(getPosition(entityId: second), simd_float3(3.7, 0, 0))
    }

    func test_aMoveFromTheKeys_carriesAllOfThem() {
        let first = makeBox("First", at: simd_float3(-2, 0, 0))
        let second = makeBoxUnderATurnedParent("Second", atWorld: simd_float3(2, 0, 0))
        select([first, second])

        applyGizmoTranslation(byWorld: simd_float3(0, 0, 1.5))

        assertNearlyEqual(getPosition(entityId: first), simd_float3(-2, 0, 1.5))
        assertNearlyEqual(getPosition(entityId: second), simd_float3(2, 0, 1.5))
    }

    func test_aMoveFromTheKeys_withOneEntity_movesThatOne() {
        let box = makeBox("Box", at: simd_float3(1, 0, 0))
        let other = makeBox("Other", at: simd_float3(5, 0, 0))
        select([box])

        applyGizmoTranslation(byWorld: simd_float3(0, 2, 0))

        assertNearlyEqual(getPosition(entityId: box), simd_float3(1, 2, 0))
        assertNearlyEqual(getPosition(entityId: other), simd_float3(5, 0, 0))
    }

    // MARK: - Turning

    func test_aTurn_takesThemRoundTheGizmo_andTurnsEachTheSame() {
        let first = makeBox("First", at: simd_float3(-2, 0, 0))
        let second = makeBox("Second", at: simd_float3(2, 0, 0))
        currentMode = .rotate
        select([first, second])
        assertNearlyEqual(gizmoRootWorldPosition(), .zero)

        applyGizmoRotation(axis: simd_float3(0, 1, 0), degrees: 90)

        // A quarter turn about Y takes +X to -Z.
        assertNearlyEqual(getPosition(entityId: first), simd_float3(0, 0, 2))
        assertNearlyEqual(getPosition(entityId: second), simd_float3(0, 0, -2))
        assertNearlyEqual(worldXAxis(of: first), simd_float3(0, 0, -1))
        assertNearlyEqual(worldXAxis(of: second), simd_float3(0, 0, -1))
    }

    func test_aTurn_underATurnedParent_isTheSameTurnInTheWorld() {
        let root = makeBox("Root", at: simd_float3(-2, 0, 0))
        let child = makeBoxUnderATurnedParent("Child", atWorld: simd_float3(2, 0, 0))
        let childAxisBefore = worldXAxis(of: child)
        assertNearlyEqual(childAxisBefore, simd_float3(-1, 0, 0))
        currentMode = .rotate
        select([root, child])

        applyGizmoRotation(axis: simd_float3(0, 1, 0), degrees: 90)

        assertNearlyEqual(getPosition(entityId: root), simd_float3(0, 0, 2))
        assertNearlyEqual(getPosition(entityId: child), simd_float3(0, 0, -2))
        assertNearlyEqual(worldXAxis(of: child), simd_float3(0, 0, 1), message: "its own X pointed to -X, and turned a quarter like the rest")
    }

    func test_smallTurns_addUpToTheWholeTurn() {
        let first = makeBox("First", at: simd_float3(-2, 0, 0))
        let second = makeBox("Second", at: simd_float3(2, 0, 0))
        currentMode = .rotate
        select([first, second])

        for _ in 0 ..< 36 {
            applyGizmoRotation(axis: simd_float3(0, 0, 1), degrees: 5)
        }

        // Half a turn about Z.
        assertNearlyEqual(getPosition(entityId: first), simd_float3(2, 0, 0), accuracy: 0.01)
        assertNearlyEqual(getPosition(entityId: second), simd_float3(-2, 0, 0), accuracy: 0.01)
        XCTAssertEqual(simd_distance(getPosition(entityId: first), getPosition(entityId: second)), 4, accuracy: 0.01, "they keep their distance")
    }

    func test_aTurn_withOneEntity_turnsItWhereItStands() {
        let box = makeBox("Box", at: simd_float3(3, 0, 0))
        currentMode = .rotate
        select([box])

        applyGizmoRotation(axis: simd_float3(0, 1, 0), degrees: 90)

        assertNearlyEqual(getPosition(entityId: box), simd_float3(3, 0, 0))
        assertNearlyEqual(worldXAxis(of: box), simd_float3(0, 0, -1))
    }

    // MARK: - Scaling

    func test_theFactor_isOneMoreThanTheDrag_andNeverNothing() {
        XCTAssertEqual(gizmoGroupScaleFactor(forAmount: 0), 1)
        XCTAssertEqual(gizmoGroupScaleFactor(forAmount: 1), 2)
        XCTAssertEqual(gizmoGroupScaleFactor(forAmount: -0.5), 0.5)
        XCTAssertEqual(gizmoGroupScaleFactor(forAmount: -3), gizmoMinimumScale)
        XCTAssertEqual(gizmoGroupScaleFactor(forAmount: .nan), 1)
    }

    func test_aDragOfTheScaleGizmo_growsThem_andTheirDistanceFromIt() {
        let first = makeBox("First", at: simd_float3(-2, 0, 0))
        let second = makeBox("Second", at: simd_float3(2, 1, 0))
        currentMode = .scale
        select([first, second])
        let pivot = gizmoRootWorldPosition()
        assertNearlyEqual(pivot, simd_float3(0, 0.5, 0))

        activeHitGizmoEntity = handle(.scale, .x)
        XCTAssertNotEqual(activeHitGizmoEntity, .invalid)
        beginGizmoDrag(ray: rayOnX(at: 0))
        updateGizmoDrag(ray: rayOnX(at: 0.4))
        updateGizmoDrag(ray: rayOnX(at: 1))

        // Twice the size along X, from where they stood: not 1.4 times and then more.
        assertNearlyEqual(getPosition(entityId: first), simd_float3(-4, 0, 0))
        assertNearlyEqual(getPosition(entityId: second), simd_float3(4, 1, 0))
        assertNearlyEqual(getScale(entityId: first), simd_float3(2, 1, 1))
        assertNearlyEqual(getScale(entityId: second), simd_float3(2, 1, 1))
    }

    func test_aTurnedEntity_growsAlongItsOwnAxisThatLiesAlongTheGizmos() {
        let first = makeBox("First", at: simd_float3(-2, 0, 0))
        let turned = makeBox("Turned", at: simd_float3(2, 0, 0))
        // A quarter turn about Y: its own Z lies along the world's X.
        rotateTo(entityId: turned, rotation: simd_quatf(angle: .pi / 2, axis: simd_float3(0, 1, 0)))
        currentMode = .scale
        select([first, turned])

        activeHitGizmoEntity = handle(.scale, .x)
        beginGizmoDrag(ray: rayOnX(at: 0))
        updateGizmoDrag(ray: rayOnX(at: 0.5))

        assertNearlyEqual(getScale(entityId: first), simd_float3(1.5, 1, 1))
        assertNearlyEqual(getScale(entityId: turned), simd_float3(1, 1, 1.5))
    }

    func test_aLight_movesWithTheRest_andKeepsItsSize() {
        let box = makeBox("Box", at: simd_float3(-2, 0, 0))
        let light = makeBox("Light", at: simd_float3(2, 0, 0))
        registerComponent(entityId: light, componentType: LightComponent.self)
        currentMode = .scale
        select([box, light])

        activeHitGizmoEntity = handle(.scale, .x)
        beginGizmoDrag(ray: rayOnX(at: 0))
        updateGizmoDrag(ray: rayOnX(at: 1))

        assertNearlyEqual(getPosition(entityId: light), simd_float3(4, 0, 0))
        assertNearlyEqual(getScale(entityId: light), simd_float3(1, 1, 1))
        assertNearlyEqual(getScale(entityId: box), simd_float3(2, 1, 1))
    }

    func test_aScaleFromTheKeys_growsThemFromWhereTheyAre() {
        let first = makeBox("First", at: simd_float3(-2, 0, 0))
        let second = makeBox("Second", at: simd_float3(2, 0, 0))
        currentMode = .scale
        select([first, second])

        applyGizmoScale(axis: simd_float3(1, 0, 0), amount: 0.5, handle: .x)
        applyGizmoScale(axis: simd_float3(1, 0, 0), amount: 0.5, handle: .x)

        assertNearlyEqual(getScale(entityId: first), simd_float3(2.25, 1, 1))
        assertNearlyEqual(getPosition(entityId: second), simd_float3(4.5, 0, 0))
    }

    func test_aScaleFromTheKeys_withOneEntity_isTheEnginesOwn() {
        let box = makeBox("Box", at: simd_float3(3, 0, 0))
        currentMode = .scale
        select([box])

        applyGizmoScale(axis: simd_float3(1, 0, 0), amount: 0.5, handle: .x)

        assertNearlyEqual(getScale(entityId: box), simd_float3(1.5, 1, 1))
        assertNearlyEqual(getPosition(entityId: box), simd_float3(3, 0, 0))
    }

    // MARK: - Where the gizmo stands afterwards

    func test_afterADrag_theGizmoIsBackInTheMiddle() {
        let first = makeBox("First", at: simd_float3(-2, 0, 0))
        let second = makeBox("Second", at: simd_float3(2, 0, 0), halfExtent: 1)
        currentMode = .rotate
        select([first, second])
        let pivot = gizmoRootWorldPosition()
        assertNearlyEqual(pivot, simd_float3(0.25, 0, 0))

        applyGizmoRotation(axis: simd_float3(0, 1, 0), degrees: 90)
        assertNearlyEqual(gizmoRootWorldPosition(), pivot, message: "during the drag it stays where they turn around")
        endGizmoDrag()

        let bounds = selectionBounds()
        XCTAssertNotNil(bounds)
        if let bounds {
            assertNearlyEqual(gizmoRootWorldPosition(), (bounds.min + bounds.max) * 0.5)
        }
    }

    // MARK: - A point as the parent measures it

    func test_aPointOfTheWorld_asTheParentMeasuresIt() {
        let child = makeBoxUnderATurnedParent("Child", atWorld: simd_float3(4, 0, 0))

        // The parent stands at (5, 0, 0), turned half around Y.
        assertNearlyEqual(localPosition(ofWorld: simd_float3(4, 2, 3), for: child), simd_float3(1, 2, -3))

        let root = makeBox("Root")
        assertNearlyEqual(localPosition(ofWorld: simd_float3(4, 2, 3), for: root), simd_float3(4, 2, 3))
    }
}
