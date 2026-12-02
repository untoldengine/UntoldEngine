//
//  GizmoRenderPass.swift
//  UntoldEngine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// Rendering for the gizmo system (Systems/GizmoSystem.swift, GizmoGroup.swift,
// GizmoPalette.swift). The gizmo's drag/pick logic lives there; this file is the
// GPU side: a dedicated unlit pipeline and a render pass drawn into its own,
// every-frame-cleared depth buffer (renderInfo.gizmoRenderPassDescriptor) so the
// gizmo is never occluded by scene geometry. It is opt-in — register
// `GizmoRenderExtension` (via `registerGizmoRenderExtension()`) to enable it; apps
// that don't call it pay nothing and draw nothing into the gizmo layer.

import CShaderTypes
import Metal
import MetalKit

// MARK: Gizmo Vertex Descriptor

func createGizmoVertexDescriptor() -> MTLVertexDescriptor? {
    // tell the gpu how data is organized
    vertexDescriptor.gizmo = MDLVertexDescriptor()

    vertexDescriptor.gizmo.attributes[Int(modelPassVerticesIndex.rawValue)] = MDLVertexAttribute(
        name: MDLVertexAttributePosition,
        format: .float4,
        offset: 0,
        bufferIndex: Int(modelPassVerticesIndex.rawValue)
    )

    vertexDescriptor.gizmo.layouts[Int(modelPassVerticesIndex.rawValue)] = MDLVertexBufferLayout(
        stride: MemoryLayout<simd_float4>.stride
    )

    guard let vertexDescriptor = MTKMetalVertexDescriptorFromModelIO(vertexDescriptor.gizmo) else {
        return nil
    }

    return vertexDescriptor
}

// MARK: Gizmo Pipeline

func InitGizmoPipeline() -> RenderPipeline? {
    CreatePipeline(
        vertexShader: "vertexGizmoShader",
        fragmentShader: "fragmentGizmoShader",
        vertexDescriptor: createGizmoVertexDescriptor(),
        colorFormats: [renderInfo.colorPixelFormat],
        depthFormat: renderInfo.depthPixelFormat,
        name: "Gizmo Pipeline"
    )
}

public extension RenderPipelineType {
    static let gizmo: RenderPipelineType = "gizmo"
}

/// Registers the `.gizmo` pipeline with the given registry.
///
/// Exposed on its own (not only through `GizmoRenderExtension.registerPipelines`) so
/// a host that already owns a `RenderExtension` registering its own gizmo render pass
/// (as the Untold Editor does, with its own selection/play-mode gating) can pull in
/// just the pipeline without also getting `GizmoRenderExtension`'s pass.
public func registerGizmoPipeline(_ registry: RenderPipelineRegistry) {
    registry.registerRenderPipeline(.gizmo, initBlock: InitGizmoPipeline)
}

// MARK: Gizmo Pass Execution

public extension RenderPasses {
    /// Draws every entity tagged `GizmoComponent` (skipping hit-proxy-only handles)
    /// into the dedicated gizmo render target with its own cleared depth buffer, so
    /// the gizmo is never occluded by scene geometry. No-op if no gizmo is active.
    static let gizmoExecution: RenderPassExecution = { commandBuffer in
        if activeEntity == .invalid {
            return
        }

        guard let gizmoPipeline = PipelineManager.shared.renderPipelinesByType[.gizmo] else {
            handleError(.pipelineStateNulled, "gizmoPipeline is nil")
            return
        }

        if gizmoPipeline.success == false {
            handleError(.pipelineStateNulled, gizmoPipeline.name!)
            return
        }
        guard let camera = CameraSystem.shared.activeCamera, let cameraComponent = scene.get(component: CameraComponent.self, for: camera) else {
            handleError(.noActiveCamera)
            return
        }
        // The pass below fully redraws every gizmo handle from scratch each time it
        // runs, so the color attachment must be cleared first — loading the previous
        // frame's content here would leave every prior frame's gizmo pixels on
        // screen, smearing a trail across the drag instead of showing only the
        // current position.
        renderInfo.gizmoRenderPassDescriptor.colorAttachments[Int(colorTarget.rawValue)]
            .loadAction = .clear

        renderInfo.gizmoRenderPassDescriptor.depthAttachment.loadAction = .clear

        let encoderDescriptor = renderInfo.gizmoRenderPassDescriptor!

        guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: encoderDescriptor)
        else {
            handleError(.renderPassCreationFailed, "Gizmo Pass")
            return
        }

        defer {
            // Make sure no matter what we end the encoding at the end of the function
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }

        renderEncoder.label = "Gizmo Pass"

        renderEncoder.pushDebugGroup("Gizmo Pass")

        renderEncoder.setRenderPipelineState(gizmoPipeline.pipelineState!)
        renderEncoder.setDepthStencilState(gizmoPipeline.depthState)
        renderEncoder.setDepthBias(0.01, slopeScale: 1.0, clamp: 0.0)
        renderEncoder.waitForFence(renderInfo.fence, before: .vertex)

        // Create a component query for entities with both Transform and Render components

        let transformId = getComponentId(for: WorldTransformComponent.self)
        let renderId = getComponentId(for: RenderComponent.self)
        let gizmoId = getComponentId(for: GizmoComponent.self)

        let entities = queryEntitiesWithComponentIds([transformId, renderId, gizmoId], in: scene)

        guard gizmoActive, parentEntityIdGizmo != .invalid else {
            return
        }

        guard scene.get(component: WorldTransformComponent.self, for: parentEntityIdGizmo) != nil,
              scene.get(component: LocalTransformComponent.self, for: parentEntityIdGizmo) != nil
        else {
            return
        }

        // Keep gizmo size approximately constant in screen space by scaling the root only.
        // Child handles keep fixed local offsets, so cones/cubes stay attached to shafts.
        updateGizmoScreenSpaceScale(cameraEntityId: camera)

        // Iterate over the entities found by the component query
        for entityId in entities {
            if hasComponent(entityId: entityId, componentType: GizmoHitProxyComponent.self) {
                continue
            }

            guard let renderComponent = scene.get(component: RenderComponent.self, for: entityId) else {
                handleError(.noRenderComponent, entityId)
                continue
            }

            guard let worldTransformComponent = scene.get(component: WorldTransformComponent.self, for: entityId) else {
                handleError(.noWorldTransformComponent, entityId)
                continue
            }
            for mesh in renderComponent.mesh {
                // update uniforms
                var modelUniforms = Uniforms()

                var modelMatrix = simd_mul(worldTransformComponent.space, mesh.localSpace)

                let viewMatrix: simd_float4x4 = cameraComponent.viewSpace

                let modelViewMatrix = simd_mul(viewMatrix, modelMatrix)

                let upperModelMatrix: matrix_float3x3 = matrix3x3_upper_left(modelMatrix)

                let inverseUpperModelMatrix: matrix_float3x3 = upperModelMatrix.inverse

                let normalMatrix: matrix_float3x3 = inverseUpperModelMatrix.transpose

                modelUniforms.modelViewMatrix = modelViewMatrix

                modelUniforms.normalMatrix = normalMatrix

                modelUniforms.viewMatrix = viewMatrix

                modelUniforms.modelMatrix = modelMatrix

                modelUniforms.cameraPosition = cameraComponent.localPosition

                modelUniforms.projectionMatrix = renderInfo.perspectiveSpace

                renderEncoder.setVertexBytes(
                    &modelUniforms, length: MemoryLayout<Uniforms>.stride, index: Int(modelPassUniformIndex.rawValue)
                )

                renderEncoder.setFragmentBytes(
                    &modelUniforms, length: MemoryLayout<Uniforms>.stride, index: Int(modelPassUniformIndex.rawValue)
                )

                renderEncoder.setVertexBuffer(
                    mesh.metalKitMesh.vertexBuffers[Int(modelPassVerticesIndex.rawValue)].buffer,
                    offset: 0, index: Int(modelPassVerticesIndex.rawValue)
                )

                for subMesh in mesh.submeshes {
                    var materialParameters = MaterialParametersUniform()
                    materialParameters.specular = subMesh.material!.specular
                    materialParameters.specularTint = subMesh.material!.specularTint
                    materialParameters.subsurface = subMesh.material!.subsurface
                    materialParameters.anisotropic = subMesh.material!.anisotropic
                    materialParameters.sheen = subMesh.material!.sheen
                    materialParameters.sheenTint = subMesh.material!.sheenTint
                    materialParameters.clearCoat = subMesh.material!.clearCoat
                    materialParameters.clearCoatGloss = subMesh.material!.clearCoatGloss
                    materialParameters.baseColor = subMesh.material!.baseColorValue
                    materialParameters.roughness = subMesh.material!.roughnessValue
                    materialParameters.metallic = subMesh.material!.metallicValue
                    materialParameters.ior = subMesh.material!.ior
                    materialParameters.edgeTint = subMesh.material!.edgeTint
                    materialParameters.interactWithLight = subMesh.material!.interactWithLight
                    materialParameters.emmissive = subMesh.material!.emissiveValue

                    renderEncoder.setFragmentBytes(
                        &materialParameters, length: MemoryLayout<MaterialParametersUniform>.stride,
                        index: Int(modelPassFragmentMaterialParameterIndex.rawValue)
                    )

                    renderEncoder.drawIndexedPrimitives(
                        type: subMesh.metalKitSubmesh.primitiveType,
                        indexCount: subMesh.metalKitSubmesh.indexCount,
                        indexType: subMesh.metalKitSubmesh.indexType,
                        indexBuffer: subMesh.metalKitSubmesh.indexBuffer.buffer,
                        indexBufferOffset: subMesh.metalKitSubmesh.indexBuffer.offset
                    )
                }
            }
        }

        renderEncoder.updateFence(renderInfo.fence, after: .fragment)
    }

    /// Clears the gizmo render target without drawing anything into it.
    ///
    /// `gizmoExecution` leaves the texture untouched whenever there is nothing to
    /// draw (no active entity, or the gizmo isn't active): it returns before ever
    /// opening a render pass, so the GPU never gets a chance to clear the color
    /// attachment. Since the pre-composite pass samples this same texture whenever
    /// the engine isn't in game mode (`preCompShader.metal`, `fragmentPreCompositeShader`)
    /// and overrides the pixel wherever it is lit, a gizmo that was visible and then
    /// deselected would otherwise ghost on screen forever — the stale, previously
    /// rendered pixels never get cleared. `GizmoRenderExtension` calls this whenever
    /// no gizmo is active, closing that gap.
    static let clearGizmoLayerExecution: RenderPassExecution = { commandBuffer in
        renderInfo.gizmoRenderPassDescriptor.colorAttachments[Int(colorTarget.rawValue)]
            .loadAction = .clear

        renderInfo.gizmoRenderPassDescriptor.depthAttachment.loadAction = .clear

        let encoderDescriptor = renderInfo.gizmoRenderPassDescriptor!

        guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: encoderDescriptor)
        else {
            handleError(.renderPassCreationFailed, "Clear Gizmo Layer Pass")
            return
        }

        renderEncoder.label = "Clear Gizmo Layer Pass"

        renderEncoder.pushDebugGroup("Clear Gizmo Layer Pass")

        renderEncoder.waitForFence(renderInfo.fence, before: .vertex)

        renderEncoder.updateFence(renderInfo.fence, after: .fragment)
        renderEncoder.popDebugGroup()
        renderEncoder.endEncoding()
    }
}

// MARK: Gizmo Render Extension

/// Opt-in `RenderExtension` that draws the gizmo (see `Systems/GizmoSystem.swift`)
/// through its own pipeline and render target, every frame, clearing the layer
/// whenever no gizmo is active so a deselected gizmo never ghosts on screen.
///
/// Register once at startup with `registerGizmoRenderExtension()`. A host that
/// needs its own gating (for example an editor that only draws the gizmo outside
/// of play mode) should not register this extension — it would add a second,
/// differently-gated `"untold.gizmo"` pass alongside its own. Instead, call
/// `registerGizmoPipeline(_:)` directly from that host's own `registerPipelines(_:)`
/// to get just the `.gizmo` pipeline, and drive `RenderPasses.gizmoExecution`/
/// `RenderPasses.clearGizmoLayerExecution` from the host's own pass.
public final class GizmoRenderExtension: RenderExtension, @unchecked Sendable {
    public static let shared = GizmoRenderExtension()

    public let id = "untold.gizmo"

    private init() {}

    public func registerPipelines(_ registry: RenderPipelineRegistry) {
        registerGizmoPipeline(registry)
    }

    public func buildGraph(
        _ builder: inout RenderGraphBuilder,
        context _: RenderGraphBuildContext
    ) {
        builder.addPass(id: "untold.gizmo", stage: .beforeComposite) { context in
            if gizmoActive, parentEntityIdGizmo != .invalid {
                RenderPasses.gizmoExecution(context.commandBuffer)
            } else {
                RenderPasses.clearGizmoLayerExecution(context.commandBuffer)
            }
        }
    }
}

/// Registers `GizmoRenderExtension`, enabling the gizmo render pass. Call once at
/// startup, at the same point the app configures its renderer (the same timing
/// other `RenderExtension`s are registered at) and before the renderer finishes
/// initializing pipelines.
@discardableResult
public func registerGizmoRenderExtension() -> RenderExtensionRegistrationResult {
    RenderExtensionRegistry.shared.register(GizmoRenderExtension.shared)
}
