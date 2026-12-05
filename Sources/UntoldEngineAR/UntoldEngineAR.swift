//
//  UntoldEngineAR.swift
//  UntoldEngine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#if os(iOS)
    #if canImport(ARKit)
        import ARKit
    #endif
    import CShaderTypes
    import Foundation
    import Metal
    import MetalKit
    import UntoldEngine

    public enum UntoldARMode {
        case worldTracking
        case faceTracking
        case imageTracking
    }

    enum ARSystemState { case paused, running, stopped }

    /// Vertex data for an image plane
    let kImagePlaneVertexData: [Float] = [
        -1.0, -1.0, 0.0, 1.0,
        1.0, -1.0, 1.0, 1.0,
        -1.0, 1.0, 0.0, 0.0,
        1.0, 1.0, 1.0, 0.0,
    ]

    @MainActor
    public final class UntoldEngineAR {
        private var renderer: UntoldRenderer?

        #if canImport(ARKit)
            private var arSession = ARSession()
        #else
            private let arSession: Any? = nil
        #endif

        /// Initialize to nil so the initializer does not need to assign it.
        private let arFrame: ARFrame? = nil
        /// Provide a sensible default; can be changed later as needed.
        private var arMode: UntoldARMode = .worldTracking

        // AR Camera feed textures
        public var capturedImageTextureY: CVMetalTexture?
        public var capturedImageTextureCbCr: CVMetalTexture?

        /// Captured image texture cache
        var capturedImageTextureCache: CVMetalTextureCache!

        var imagePlaneVertexBuffer: MTLBuffer!
        var capturedImagePipelineState: MTLRenderPipelineState!
        var capturedImageDepthState: MTLDepthStencilState!

        var viewportSizeDidChange: Bool = false

        var currentARCamera: simd_float4x4 = .init(1.0)
        var currentARProjection: simd_float4x4 = .init(1.0)

        public init?(session: ARSession, device: MTLDevice, view: MTKView) {
            arSession = session

            guard let untoldrenderer = UntoldRenderer.createAR(configuration: nil, device: device, view: view) else {
                print("Failed to initialize the renderer")
                return nil
            }

            renderer = untoldrenderer

            initializeCapturedImagePipeline()
        }

        public func setupCallbacks(
            gameUpdate: @escaping (_ deltaTime: Float) -> Void,
            handleInput: @escaping () -> Void
        ) {
            renderer?.setupCallbacks(gameUpdate: gameUpdate, handleInput: handleInput)
        }

        /// Installs the game's per-frame callbacks with the frame's time (see `FrameTime`).
        public func setupCallbacks(
            frameUpdate: @escaping (_ frame: FrameTime) -> Void,
            handleInput: @escaping () -> Void
        ) {
            renderer?.setupCallbacks(frameUpdate: frameUpdate, handleInput: handleInput)
        }

        public func drawRectResized(size: CGSize) {
            renderInfo.viewPort = simd_float2(Float(size.width), Float(size.height))
            viewportSizeDidChange = true
            renderer?.initSizeableResources()
        }

        /// Call this from a `UITapGestureRecognizer` on the app's `MTKView` to place
        /// content on a detected real-world surface. Computes a world-space ray through
        /// the tap point using the live ARKit camera, then feeds it into the same
        /// `XRSpatialInputState` that `getXRSpatialInputState()` exposes on visionOS —
        /// so `pickRealSurfacePosition(rayOrigin:rayDirection:filter:)` works identically
        /// on iOS AR and visionOS.
        public func handleTap(at point: CGPoint, in view: MTKView) {
            guard let frame = arSession.currentFrame else { return }

            let viewSize = view.bounds.size
            guard viewSize.width > 0, viewSize.height > 0 else { return }

            let viewport: simd_float2 = renderInfo.viewPort
            let scale = simd_float2(viewport.x / Float(viewSize.width), viewport.y / Float(viewSize.height))

            // rayDirectionInWorldSpace expects bottom-up input (y = 0 at the bottom),
            // matching AppKit's locationInWindow convention used elsewhere in the engine.
            // UIKit touch points are top-down (y = 0 at the top), so flip before scaling.
            let flippedY = Float(viewSize.height) - Float(point.y)
            let tapLocation = simd_float2(Float(point.x), flippedY) * scale

            let vpSize = CGSize(width: CGFloat(viewport.x), height: CGFloat(viewport.y))
            let viewMatrix = frame.camera.viewMatrix(for: .landscapeRight)
            // Must be the standard forward-Z projection (matching rayDirectionInWorldSpace's
            // own clip-space assumption), not the reverse-Z matrix draw(in:) builds for
            // rendering — using that one here would unproject through the wrong plane.
            let forwardZProjection = frame.camera.projectionMatrix(
                for: .landscapeRight, viewportSize: vpSize, zNear: 0.001, zFar: 1000
            )

            let rayDirection = rayDirectionInWorldSpace(
                uMouseLocation: tapLocation,
                uViewPortDim: viewport,
                uPerspectiveSpace: forwardZProjection,
                uViewSpace: viewMatrix
            )

            let cameraTranslation = frame.camera.transform.columns.3
            let rayOrigin = simd_float3(cameraTranslation.x, cameraTranslation.y, cameraTranslation.z)

            InputSystem.shared.enqueueXRSpatialSnapshot(
                XRSpatialInputSnapshot(
                    phase: .ended,
                    intent: .automatic,
                    rayOriginWorld: rayOrigin,
                    rayDirectionWorld: rayDirection
                )
            )
        }

        public func draw(in view: MTKView) {
            // The app is inactive or in the background: the GPU would refuse the frame.
            guard GPUSubmissionGate.shared.isOpen else { return }
            guard let renderer else {
                return
            }

            guard let currentFrame = arSession.currentFrame else {
                return
            }

            // Wait for available command buffer slot to prevent unbounded memory growth
            commandBufferSemaphore.wait()

            // Create a new command buffer for each renderpass to the current drawable
            guard let commandBuffer = renderInfo.commandQueue.makeCommandBuffer() else {
                // Failed to create command buffer - release semaphore
                commandBufferSemaphore.signal()
                return
            }

            commandBuffer.label = "AR Command Buffer"

            // Retain our CVMetalTextures for the duration of the rendering cycle. The MTLTextures
            //   we use from the CVMetalTextures are not valid unless their parent CVMetalTextures
            //   are retained. Since we may release our CVMetalTexture ivars during the rendering
            //   cycle, we must retain them separately here.
            var textures = [capturedImageTextureY, capturedImageTextureCbCr]
            commandBuffer.addCompletedHandler { _ in
                // Signal that this command buffer slot is now available
                commandBufferSemaphore.signal()
                textures.removeAll()
            }

            currentARCamera = currentFrame.camera.viewMatrix(for: .landscapeRight)

            // Mirrors UntoldEngineXR's syncStreamingCameraPosition: CameraComponent.localPosition
            // is read by the Gaussian chunk cull/LOD/budget distance math and by the
            // streaming/LOD systems, not by the view matrix passed to renderXR below. Without
            // this, that position stays wherever it was last left (e.g. the origin) instead of
            // tracking the live ARKit pose, which desyncs splat LOD/chunk prioritization from
            // the real camera as the device moves (see #1441).
            let arCameraWorldPosition = currentFrame.camera.transform.columns.3
            renderer.setXRCameraWorldPosition(simd_float3(arCameraWorldPosition.x, arCameraWorldPosition.y, arCameraWorldPosition.z))

            let vpSize = CGSize(width: CGFloat(renderInfo.viewPort.x), height: CGFloat(renderInfo.viewPort.y))
            let arZNear: CGFloat = 0.001
            let arZFar: CGFloat = 1000
            let forwardZProjection = currentFrame.camera.projectionMatrix(for: .landscapeRight, viewportSize: vpSize, zNear: arZNear, zFar: arZFar)
            // Every depth compare, HZB occlusion test, and shadow depth downstream assumes
            // reverseZEnabled's near->1/far->0 mapping (see matrixPerspectiveRightHandReverseZ);
            // ARKit's matrix is the standard near->0/far->1 one, so it must be converted here —
            // there is no other camera path in the engine that hands reverseZEnabled a
            // non-reversed projection.
            currentARProjection = renderInfo.reverseZEnabled
                ? matrixPerspectiveReverseZ(fromForwardZ: forwardZProjection, nearZ: Float(arZNear), farZ: Float(arZFar))
                : forwardZProjection

            EngineProfiler.shared.beginScope(.renderPrep)
            updateARStates(currentFrame: currentFrame)
            EngineProfiler.shared.endScope(.renderPrep)

            // The host's display link target, if it gave one; otherwise the engine poses the
            // frame one of the view's periods ahead of now (an MTKView predicts no
            // presentation time), as the renderer's own draw does.
            let presentationTime = renderer.predictedPresentationTime
            renderer.predictedPresentationTime = nil
            let period = 1.0 / Double(max(view.preferredFramesPerSecond, 1))
            renderer.updateXR(presentationTime: presentationTime, nominalPeriod: period)

            if let renderPassDescriptor = view.currentRenderPassDescriptor {
                renderInfo.renderPassDescriptor = renderPassDescriptor

                EngineProfiler.shared.beginScope(.encode)
                drawCapturedImage(commandBuffer: commandBuffer)

                renderer.renderXR(commandBuffer: commandBuffer,
                                  passDescriptor: renderPassDescriptor,
                                  viewMatrix: currentARCamera,
                                  projectionMatrix: currentARProjection,
                                  eyeIndex: 0)
                EngineProfiler.shared.endScope(.encode)

                // Schedule a present once the framebuffer is complete using the current drawable
                if let drawable = view.currentDrawable {
                    commandBuffer.present(drawable)
                }
            }

            EngineProfiler.shared.attach(to: commandBuffer, label: "ARFrame")

            // Finalize rendering here & push the command buffer to the GPU
            commandBuffer.commit()
            GPUSubmissionGate.shared.noteCommitted(commandBuffer)
        }

        func updateARStates(currentFrame: ARFrame) {
            // updateAnchors(frame: currentFrame)
            updateCapturedImageTextures(frame: currentFrame)
            updateRealSurfacePlanes(frame: currentFrame)
            updateARSpatialInputState()

            if viewportSizeDidChange {
                viewportSizeDidChange = false

                updateImagePlane(frame: currentFrame)
            }
        }

        /// Feeds ARKit's detected plane anchors into `RealSurfacePlaneStore`, the same
        /// store `UntoldEngineXR` populates from `PlaneDetectionProvider` on visionOS.
        /// `pickRealSurfacePosition` reads from this store regardless of which platform
        /// filled it, so no engine-core changes are needed to support AR.
        func updateRealSurfacePlanes(frame: ARFrame) {
            let planeAnchors = frame.anchors.compactMap { $0 as? ARPlaneAnchor }

            let trackedPlanes = planeAnchors.map { anchor -> TrackedPlane in
                TrackedPlane(
                    id: anchor.identifier,
                    originFromAnchorTransform: anchor.transform,
                    anchorFromExtentTransform: matrix4x4Translation(
                        anchor.center.x, anchor.center.y, anchor.center.z
                    ),
                    extentWidth: anchor.planeExtent.width,
                    extentHeight: anchor.planeExtent.height,
                    alignment: anchor.alignment == .horizontal ? .horizontal : .vertical,
                    classification: mapPlaneClassification(anchor)
                )
            }

            RealSurfacePlaneStore.shared.update(planes: trackedPlanes)
        }

        private func mapPlaneClassification(_ anchor: ARPlaneAnchor) -> RealSurfaceKind {
            // `.none` covers both "ARKit still classifying" and "classified with low
            // confidence" (see ARPlaneAnchor.classificationStatus) — both map to .unknown.
            switch anchor.classification {
            case .wall: return .wall
            case .floor: return .floor
            case .ceiling: return .ceiling
            case .table: return .table
            case .seat: return .seat
            case .door: return .door
            case .window: return .window
            case .none: return .unknown
            @unknown default: return .unknown
            }
        }

        /// Drains taps enqueued by `handleTap(at:in:)` and applies the latest one to
        /// `InputSystem.shared.xrSpatialInputState`, edge-triggering `spatialTapActive`
        /// for exactly the frame it arrives in — mirroring (a simplified version of)
        /// what `XRSpatialGestureRecognizer.updateSpatialInputState()` does on visionOS.
        /// AR taps have no drag/pinch/zoom concept, so the full gesture state machine
        /// isn't needed here.
        ///
        /// Mirrors `UntoldEngineXR`'s `allowSpatialInputProcessing` gate: while an async
        /// load is in flight or the scene isn't marked ready, a queued tap is dropped
        /// instead of applied, so a tap can't pick/mutate a half-initialized world.
        private func updateARSpatialInputState() {
            let snapshots = InputSystem.shared.drainXRSpatialSnapshots()

            guard !AssetLoadingGate.shared.isLoadingAny, isSceneReady() else {
                InputSystem.shared.xrSpatialInputState = XRSpatialInputState()
                return
            }

            var state = InputSystem.shared.xrSpatialInputState
            state.spatialTapActive = false

            if let latest = snapshots.last {
                state.rayOriginWorld = latest.rayOriginWorld
                state.rayDirectionWorld = latest.rayDirectionWorld
                state.currentPhase = latest.phase
                state.timestamp = latest.timestamp
                state.spatialTapActive = latest.phase == .ended
            }

            InputSystem.shared.xrSpatialInputState = state
        }

        func initializeCapturedImagePipeline() {
            // Create a vertex buffer with our image plane vertex data.
            let imagePlaneVertexDataCount = kImagePlaneVertexData.count * MemoryLayout<Float>.size
            imagePlaneVertexBuffer = renderInfo.device.makeBuffer(bytes: kImagePlaneVertexData, length: imagePlaneVertexDataCount, options: [])
            imagePlaneVertexBuffer.label = "ImagePlaneVertexBuffer"

            let capturedImageVertexFunction = renderInfo.library.makeFunction(name: "capturedImageVertexTransform")!
            let capturedImageFragmentFunction = renderInfo.library.makeFunction(name: "capturedImageFragmentShader")!

            // Create a vertex descriptor for our image plane vertex buffer
            let imagePlaneVertexDescriptor = MTLVertexDescriptor()

            // Positions.
            imagePlaneVertexDescriptor.attributes[Int(kVertexAttributePosition.rawValue)].format = .float2
            imagePlaneVertexDescriptor.attributes[Int(kVertexAttributePosition.rawValue)].offset = 0
            imagePlaneVertexDescriptor.attributes[Int(kVertexAttributePosition.rawValue)].bufferIndex = Int(imagePlaneARPositions.rawValue)

            // Texture coordinates.
            imagePlaneVertexDescriptor.attributes[Int(kVertexAttributeTexcoord.rawValue)].format = .float2
            imagePlaneVertexDescriptor.attributes[Int(kVertexAttributeTexcoord.rawValue)].offset = 8
            imagePlaneVertexDescriptor.attributes[Int(kVertexAttributeTexcoord.rawValue)].bufferIndex = Int(imagePlaneARPositions.rawValue)

            // Buffer Layout
            imagePlaneVertexDescriptor.layouts[Int(imagePlaneARPositions.rawValue)].stride = 16
            imagePlaneVertexDescriptor.layouts[Int(imagePlaneARPositions.rawValue)].stepRate = 1
            imagePlaneVertexDescriptor.layouts[Int(imagePlaneARPositions.rawValue)].stepFunction = .perVertex

            // Create a pipeline state for rendering the captured image
            let capturedImagePipelineStateDescriptor = MTLRenderPipelineDescriptor()
            capturedImagePipelineStateDescriptor.label = "MyCapturedImagePipeline"
            capturedImagePipelineStateDescriptor.rasterSampleCount = 1
            capturedImagePipelineStateDescriptor.vertexFunction = capturedImageVertexFunction
            capturedImagePipelineStateDescriptor.fragmentFunction = capturedImageFragmentFunction
            capturedImagePipelineStateDescriptor.vertexDescriptor = imagePlaneVertexDescriptor
            capturedImagePipelineStateDescriptor.colorAttachments[0].pixelFormat =
                textureResources.environmentColorMap?.pixelFormat ?? .bgra8Unorm_srgb
            capturedImagePipelineStateDescriptor.depthAttachmentPixelFormat = .depth32Float
            // capturedImagePipelineStateDescriptor.stencilAttachmentPixelFormat = .depth32Float_stencil8

            do {
                try capturedImagePipelineState = renderInfo.device.makeRenderPipelineState(descriptor: capturedImagePipelineStateDescriptor)
            } catch {
                print("Failed to created captured image pipeline state, error \(error)")
            }

            let capturedImageDepthStateDescriptor = MTLDepthStencilDescriptor()
            capturedImageDepthStateDescriptor.depthCompareFunction = .always
            capturedImageDepthStateDescriptor.isDepthWriteEnabled = false
            capturedImageDepthState = renderInfo.device.makeDepthStencilState(descriptor: capturedImageDepthStateDescriptor)

            // Create captured image texture cache
            var textureCache: CVMetalTextureCache?
            CVMetalTextureCacheCreate(nil, nil, renderInfo.device, nil, &textureCache)
            capturedImageTextureCache = textureCache
        }

        func createTexture(fromPixelBuffer pixelBuffer: CVPixelBuffer, pixelFormat: MTLPixelFormat, planeIndex: Int) -> CVMetalTexture? {
            let width = CVPixelBufferGetWidthOfPlane(pixelBuffer, planeIndex)
            let height = CVPixelBufferGetHeightOfPlane(pixelBuffer, planeIndex)

            var texture: CVMetalTexture? = nil
            let status = CVMetalTextureCacheCreateTextureFromImage(nil, capturedImageTextureCache, pixelBuffer, nil, pixelFormat, width, height, planeIndex, &texture)

            if status != kCVReturnSuccess {
                texture = nil
            }

            return texture
        }

        func updateCapturedImageTextures(frame: ARFrame) {
            // Create two textures (Y and CbCr) from the provided frame's captured image
            let pixelBuffer = frame.capturedImage

            if CVPixelBufferGetPlaneCount(pixelBuffer) < 2 {
                return
            }

            capturedImageTextureY = createTexture(fromPixelBuffer: pixelBuffer, pixelFormat: .r8Unorm, planeIndex: 0)
            capturedImageTextureCbCr = createTexture(fromPixelBuffer: pixelBuffer, pixelFormat: .rg8Unorm, planeIndex: 1)
        }

        func updateImagePlane(frame: ARFrame) {
            // Update the texture coordinates of our image plane to aspect fill the viewport
            let vpSize = CGSize(width: CGFloat(renderInfo.viewPort.x), height: CGFloat(renderInfo.viewPort.y))
            let displayToCameraTransform = frame.displayTransform(for: .landscapeRight, viewportSize: vpSize).inverted()

            let vertexData = imagePlaneVertexBuffer.contents().assumingMemoryBound(to: Float.self)
            for index in 0 ... 3 {
                let textureCoordIndex = 4 * index + 2
                let textureCoord = CGPoint(x: CGFloat(kImagePlaneVertexData[textureCoordIndex]), y: CGFloat(kImagePlaneVertexData[textureCoordIndex + 1]))
                let transformedCoord = textureCoord.applying(displayToCameraTransform)
                vertexData[textureCoordIndex] = Float(transformedCoord.x)
                vertexData[textureCoordIndex + 1] = Float(transformedCoord.y)
            }
        }

        func drawCapturedImage(commandBuffer: MTLCommandBuffer) {
            guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderInfo.environmentRenderPassDescriptor)
            else {
                handleError(.renderPassCreationFailed, "AR Pass")
                return
            }

            guard let textureY = capturedImageTextureY, let textureCbCr = capturedImageTextureCbCr else {
                return
            }

            // Push a debug group allowing us to identify render commands in the GPU Frame Capture tool
            renderEncoder.pushDebugGroup("DrawCapturedImage")

            // Set render command encoder state
            renderEncoder.setCullMode(.none)
            renderEncoder.setRenderPipelineState(capturedImagePipelineState)
            renderEncoder.setDepthStencilState(capturedImageDepthState)

            // Set mesh's vertex buffers
            renderEncoder.setVertexBuffer(imagePlaneVertexBuffer, offset: 0, index: Int(imagePlaneARPositions.rawValue))

            // Set any textures read/sampled from our render pipeline
            renderEncoder.setFragmentTexture(CVMetalTextureGetTexture(textureY), index: Int(textureARIndexY.rawValue))
            renderEncoder.setFragmentTexture(CVMetalTextureGetTexture(textureCbCr), index: Int(textureARIndexCbCr.rawValue))

            // Draw each submesh of our mesh
            renderEncoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)

            renderEncoder.popDebugGroup()

            renderEncoder.endEncoding()
        }
    }

#endif
