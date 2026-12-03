//
//  GameScene.swift
//  UntoldEngine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//
//  GameScene.swift
//  InteractionGameplayDemo
//

#if os(macOS)
    import AppKit
    import DemoUtils
    import Foundation
    import simd
    import UntoldEngine

    final class GameScene: @unchecked Sendable {
        private enum Constants {
            static let cameraEye = simd_float3(0.0, 7.0, 15.0)
            static let cameraTarget = simd_float3(0.0, 0.0, 0.0)
            static let playerStart = simd_float3(0.0, 0.0, 0.0)
            static let ballLocalOffset = simd_float3(0.0, 0.6, 1.0)
            static let maxPlayerSpeed: Float = 5.0
            static let turnSpeed: Float = 5.0
            static let ballRollDegreesPerSecond: Float = 240.0
        }

        private var stadium: EntityID?
        private var redPlayer: EntityID?
        private var ball: EntityID?
        private var startMoving = false
        private var currentAnimation = "idle"
        private var ballAttached = false

        // Gizmo click-to-select / drag state.
        private var wasLeftMousePressed = false
        private var isDraggingGizmo = false
        private var wasSpacePressed = false
        private var wasTabPressed = false
        private var gizmoMode: GizmoMode = .translate

        init() {
            configureDemoEngine(assetBasePath: demoResourcesURL(), registerKeyboard: true, registerMouse: true)
            makeDemoCamera(name: "Gameplay Camera", eye: Constants.cameraEye, target: Constants.cameraTarget)
            makeDemoSunLight(name: "Sun", pitch: -55.0, color: simd_float3(1.0, 0.94, 0.86), intensity: 1.6)
            loadScene()
            setSceneReady(true)
        }

        func update(deltaTime: Float) {
            // The engine only invokes this callback while gameMode == true (see
            // UntoldEngine.swift's render loop); gizmo drag-flushing happens in
            // handleInput() instead, which runs unconditionally every frame.
            if isSceneReady() == false { return }

            guard let redPlayer else { return }

            if startMoving {
                playAnimationIfNeeded("running")
                pausePhysicsComponent(entityId: redPlayer, isPaused: false)
            } else {
                playAnimationIfNeeded("idle")
                pausePhysicsComponent(entityId: redPlayer, isPaused: true)
                return
            }

            let targetPosition = movementTarget(from: getPosition(entityId: redPlayer))
            steerSeek(
                entityId: redPlayer,
                targetPosition: targetPosition,
                maxSpeed: Constants.maxPlayerSpeed,
                deltaTime: deltaTime,
                turnSpeed: Constants.turnSpeed
            )

            if let ball {
                rotateBy(
                    entityId: ball,
                    angle: Constants.ballRollDegreesPerSecond * deltaTime,
                    axis: getRightAxisVector(entityId: ball)
                )
            }
        }

        func handleInput() {
            if isSceneReady() == false { return }

            let input = InputSystem.shared.keyState
            defer { wasSpacePressed = input.spacePressed }

            // Space toggles between gameplay (WASD movement) and edit mode (gizmo).
            if input.spacePressed, !wasSpacePressed {
                gameMode.toggle()

                // Entering play mode: a gizmo created while editing must not keep
                // drawing (or being draggable) through gameplay.
                if gameMode {
                    activeEntity = .invalid
                    removeGizmo()
                    isDraggingGizmo = false
                }
            }

            // Edit mode: the engine never calls update(deltaTime:) while gameMode == false,
            // so the gizmo's queued drag update must be flushed here instead, where
            // (unlike gameUpdate) this callback keeps running regardless of gameMode.
            if gameMode == false {
                applyPendingGizmoDragUpdate()
                handleGizmoInput()

                // Tab cycles the gizmo tool (translate -> rotate -> scale) while an
                // entity is selected, so rotate/scale are reachable from the keyboard.
                if input.tabPressed, !wasTabPressed, activeEntity != .invalid {
                    gizmoMode = nextGizmoMode(after: gizmoMode)
                    createGizmo(mode: gizmoMode)
                }
                wasTabPressed = input.tabPressed

                return
            }

            startMoving = input.wPressed || input.aPressed || input.sPressed || input.dPressed
        }

        // MARK: - Gizmo click-to-select / drag

        /// Polls the mouse button state each frame (this demo has no NSEvent-based
        /// mouse handling of its own) and drives the gizmo select/drag lifecycle from
        /// the press/drag/release edges.
        private func handleGizmoInput() {
            guard let camera = CameraSystem.shared.activeCamera else { return }

            let isPressed = InputSystem.shared.keyState.leftMousePressed
            defer { wasLeftMousePressed = isPressed }

            if isPressed, !wasLeftMousePressed {
                gizmoMouseDown(cameraEntityId: camera)
            } else if isPressed, isDraggingGizmo {
                if let ray = currentMouseRay(cameraEntityId: camera) {
                    queueGizmoDragUpdate(ray: GizmoDragRay(origin: ray.origin, direction: ray.direction))
                }
            } else if !isPressed, wasLeftMousePressed, isDraggingGizmo {
                endGizmoDrag()
                isDraggingGizmo = false
            }
        }

        private func gizmoMouseDown(cameraEntityId: EntityID) {
            guard let ray = currentMouseRay(cameraEntityId: cameraEntityId) else { return }
            let dragRay = GizmoDragRay(origin: ray.origin, direction: ray.direction)

            // Prefer an existing gizmo handle over re-selecting a scene entity.
            if let gizmoHit = pickEntity(
                rayOrigin: ray.origin,
                rayDirection: ray.direction,
                options: ScenePickOptions(gizmoOnly: true)
            ), hitGizmoToolAxis(entityId: gizmoHit.entityId) {
                processGizmoAction(entityId: gizmoHit.entityId)
                beginGizmoDrag(ray: dragRay)
                isDraggingGizmo = true
                return
            }

            if let hit = pickEntity(rayOrigin: ray.origin, rayDirection: ray.direction, options: ScenePickOptions()) {
                activeEntity = hit.entityId
                gizmoMode = .translate
                createGizmo(mode: gizmoMode)
            } else {
                activeEntity = .invalid
                removeGizmo()
            }
        }

        /// Translate -> rotate -> scale -> translate, for the Tab-key tool cycle.
        private func nextGizmoMode(after mode: GizmoMode) -> GizmoMode {
            switch mode {
            case .translate: return .rotate
            case .rotate: return .scale
            case .scale: return .translate
            }
        }

        /// Builds a world-space ray from the current mouse position using only
        /// public engine API (no private renderer/camera internals).
        private func currentMouseRay(cameraEntityId: EntityID) -> (origin: simd_float3, direction: simd_float3)? {
            // `update`/`handleInput` are always invoked from the renderer's main-thread
            // callbacks (see CLAUDE.md: the simulation thread is the main thread on
            // macOS/iOS), so this call is safe even though GameScene itself isn't
            // statically @MainActor-isolated.
            let windowSize: CGSize? = MainActor.assumeIsolated {
                NSApp.keyWindow?.contentView?.bounds.size
            }
            guard let viewSize = windowSize, viewSize.width > 0, viewSize.height > 0 else { return nil }

            let viewport = renderInfo.viewPort ?? simd_float2(Float(viewSize.width), Float(viewSize.height))
            let scale = simd_float2(viewport.x / Float(viewSize.width), viewport.y / Float(viewSize.height))

            let input = InputSystem.shared
            let mouseLocation = simd_float2(input.mouseX, input.mouseY) * scale

            let rayDirection = rayDirectionInWorldSpace(
                uMouseLocation: mouseLocation,
                uViewPortDim: viewport,
                uPerspectiveSpace: renderInfo.perspectiveSpace,
                uViewSpace: cameraViewMatrix(entityId: cameraEntityId)
            )

            return (getPosition(entityId: cameraEntityId), rayDirection)
        }

        /// Reconstructs the camera's view matrix from public transform accessors,
        /// mirroring `updateCameraViewMatrix`'s internal construction exactly.
        private func cameraViewMatrix(entityId: EntityID) -> simd_float4x4 {
            var view = getMatrix4x4FromQuaternion(q: getRotationQuaternion(entityId: entityId))

            let xAxis = getRightAxisVector(entityId: entityId)
            let yAxis = getUpAxisVector(entityId: entityId)
            let zAxis = getForwardAxisVector(entityId: entityId)
            let position = getPosition(entityId: entityId)

            view.columns.3 = simd_float4(
                -simd_dot(xAxis, position),
                -simd_dot(yAxis, position),
                -simd_dot(zAxis, position),
                1.0
            )

            return view
        }

        private func loadScene() {
            loadStadium { [weak self] entity, success in
                self?.stadium = entity
                if success == false {
                    Logger.log(message: "Failed to load stadium")
                }
            }

            loadPlayer { [weak self] entity, success in
                self?.redPlayer = entity
                self?.attachBallToPlayerIfReady()
                setSceneReady(success)
            }

            loadBall { [weak self] entity, success in
                self?.ball = entity
                self?.attachBallToPlayerIfReady()
                if success == false {
                    Logger.log(message: "Failed to load ball")
                }
            }
        }

        private func loadStadium(completion: @escaping @Sendable (EntityID?, Bool) -> Void) {
            let entity = createEntity()
            setEntityName(entityId: entity, name: "Stadium")
            setEntityMeshAsync(entityId: entity, filename: "stadium", withExtension: "untold") { success in
                guard success else {
                    completion(nil, false)
                    return
                }

                rotateTo(entityId: entity, angle: -90.0, axis: simd_float3(1.0, 0.0, 0.0))
                completion(entity, true)
            }
        }

        private func loadPlayer(completion: @escaping @Sendable (EntityID?, Bool) -> Void) {
            let entity = createEntity()
            setEntityName(entityId: entity, name: "Red Player")
            setEntityMeshAsync(entityId: entity, filename: "redplayer", withExtension: "untold") { success in
                guard success else {
                    completion(nil, false)
                    return
                }

                translateTo(entityId: entity, position: Constants.playerStart)
                setEntityAnimations(entityId: entity, filename: "running", withExtension: "untold", name: "running")
                setEntityAnimations(entityId: entity, filename: "idle", withExtension: "untold", name: "idle")
                changeAnimation(entityId: entity, name: "idle")
                setEntityKinetics(entityId: entity)
                setGravityScale(entityId: entity, gravityScale: 0.0)
                setLinearDragCoefficient(entityId: entity, coefficients: simd_float2(1.5, 0.2))
                pausePhysicsComponent(entityId: entity, isPaused: true)
                completion(entity, true)
            }
        }

        private func loadBall(completion: @escaping @Sendable (EntityID?, Bool) -> Void) {
            let entity = createEntity()
            setEntityName(entityId: entity, name: "Ball")
            setEntityMeshAsync(entityId: entity, filename: "ball", withExtension: "untold") { success in
                guard success else {
                    completion(nil, false)
                    return
                }

                translateTo(entityId: entity, position: Constants.ballLocalOffset)
                completion(entity, true)
            }
        }

        private func attachBallToPlayerIfReady() {
            guard ballAttached == false, let ball, let redPlayer else { return }
            setParent(childId: ball, parentId: redPlayer)
            ballAttached = true
        }

        private func movementTarget(from currentPosition: simd_float3) -> simd_float3 {
            let input = InputSystem.shared.keyState
            var targetPosition = currentPosition

            if input.wPressed { targetPosition.z += 1.0 }
            if input.sPressed { targetPosition.z -= 1.0 }
            if input.aPressed { targetPosition.x -= 1.0 }
            if input.dPressed { targetPosition.x += 1.0 }

            return targetPosition
        }

        private func playAnimationIfNeeded(_ name: String) {
            guard let redPlayer, currentAnimation != name else { return }
            currentAnimation = name
            changeAnimation(entityId: redPlayer, name: name)
        }
    }
#endif
