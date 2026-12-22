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
//

#if os(macOS)
    import Foundation
    import simd
    import UntoldEngine

    final class GameScene {
        private enum Constants {
            static let orbitTargetOffset: Float = 8.0
            static let cameraMoveSpeed: Float = 1.0
            static let cameraInputDeltaTime: Float = 0.1
        }

        private(set) var loadedEntity: EntityID?
        private var wasRightMousePressed: Bool = false
        private var frameCount: Int = 0

        init() {
            configureEngineSystems()
            setupDefaultSceneObjects()
            setSceneReady(false)

            // Make sure to convert your usdz files to .untold format as explained in docs/API/UsingTheExporter

            // Issue #1455 test: the "Ceramic Studio" capture, cooked with the new octree
            // partitioning (--splat-tile-octree) instead of the uniform grid, via:
            //   untoldengine export --input "Ceramic Studio/scene.ply" \
            //     --output ceramic-studio-output/scene.untoldgs --splat-tile-octree
            // 164 adaptively-sized tiles. If the capture renders upside-down/flipped, re-cook
            // with --splat-flip-yz -- this hasn't been visually verified yet.
//            setRendering(.gpuPassTiming(.enabled))
//            Logger.enable(category: .tileStreaming)
//            setSpatialDebug(.tileBounds(enabled: true, maxTileNodeCount: 500))
//            setSpatialDebug(.octreeLeafBounds(.enabled(colorMode: .residency)))
            GaussianRuntimeLimits.workingSetSplatsOverride = 750_000
            loadTiledScene(url: URL(fileURLWithPath: "/Users/haroldserrano/Downloads/ceramic-studio-output/scene_tiles_tiles.json")) { success in
                Logger.log(message: "[TileStreaming] Ceramic Studio manifest load success=\(success)")
            }

            setSceneReady(true)

            // Uncomment to render a simple mesh.

            /*
             let entity = createEntity()
             setEntityMeshAsync(entityId: entity, filename: "/path/to/file", withExtension: "untold") { success in
              setEntityName(entityId: entity, name: "redplayer")
              if success {
                  loadSceneAuthored(filename: "/path/to/file", withExtension: "untold")
              }
              setSceneReady(success)
             }
             */

            // Uncomment to render a streamed scene
        }

        private func configureEngineSystems() {
            gameMode = true
            AnimationSystem.shared.isEnabled = true
            InputSystem.shared.registerKeyboardEvents()
            InputSystem.shared.registerMouseEvents()
            bypassPostProcessing = false
        }

        private func setupDefaultSceneObjects() {
            let camera = createEntity()
            setEntityName(entityId: camera, name: "Main Camera")
            createGameCamera(entityId: camera)
            setCamera(.active(camera))
            setOrbitOffset(entityId: camera, uTargetOffset: Constants.orbitTargetOffset)

            let light = createEntity()
            setEntityName(entityId: light, name: "Directional Light")
            createDirLight(entityId: light)
        }

        func update(deltaTime _: Float) {
            if gameMode == false { return }
//
//            frameCount += 1
//            if frameCount % 120 == 0 {
//                let passes = GPUPassTiming.shared.averages()
//                let total = passes.reduce(0) { $0 + $1.totalMs }
//                let breakdown = passes.map { String(format: "%@=%.3fms", $0.label, $0.totalMs) }.joined(separator: " ")
//                Logger.log(message: "[GPUPassTiming] total=\(String(format: "%.3f", total))ms \(breakdown)")
//
//                if let snap = gaussianBudgetSnapshot() {
//                    Logger.log(message: "[GaussianBudget] requested=\(snap.requestedSplats) quota=\(snap.quotaSplats) densityCap=\(snap.densityCap) farCap=\(snap.farDensityCap) budget=\(snap.budget) coarseChunks=\(snap.coarseChunks) coarseSplats=\(snap.coarseSplats)")
//                }
//            }
        }

        func handleInput() {
            if gameMode == false { return }
            if isSceneReady() == false { return }

            guard let camera = CameraSystem.shared.activeCamera else {
                Logger.log(message: "No main camera found")
                return
            }

            let input = InputSystem.shared

            moveCameraWithInput(
                entityId: camera,
                input: (
                    w: input.keyState.wPressed,
                    a: input.keyState.aPressed,
                    s: input.keyState.sPressed,
                    d: input.keyState.dPressed,
                    q: input.keyState.qPressed,
                    e: input.keyState.ePressed
                ),
                speed: Constants.cameraMoveSpeed,
                deltaTime: Constants.cameraInputDeltaTime
            )

            if input.keyState.rightMousePressed {
                if !wasRightMousePressed {
                    setOrbitOffset(entityId: camera, uTargetOffset: Constants.orbitTargetOffset)
                }

                var dx = input.mouseDeltaX
                var dy = input.mouseDeltaY
                if abs(dx) < abs(dy) { dx = 0 } else { dy = 0 }
                orbitCameraAround(entityId: camera, uDelta: simd_float2(dx, dy))
            }

            wasRightMousePressed = input.keyState.rightMousePressed
        }
    }

#endif
