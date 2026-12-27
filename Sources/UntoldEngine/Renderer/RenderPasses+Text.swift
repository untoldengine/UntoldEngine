//
//  RenderPasses+Text.swift
//  UntoldEngine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CShaderTypes
import Foundation
import Metal
import simd

public extension RenderPasses {
    /// Draws every entity's Text component as SDF glyph quads, composited on top of the
    /// already-lit scene. World-space entities billboard to face the camera; screen-space
    /// entities are pinned at a fixed pixel position (a HUD/UI label) with no camera
    /// dependency at all -- skipped under XR stereo rendering, where no single screen exists
    /// for a pixel position to mean anything.
    static let textExecution: RenderPassExecution = { commandBuffer in
        let entities = queryEntities(with: [TextComponent.self])
        guard !entities.isEmpty else { return }

        struct WorldDraw {
            let entityPosition: simd_float3
            let texture: MTLTexture
            let instanceBuffer: MTLBuffer
            let instanceCount: Int
        }
        struct ScreenDraw {
            let screenPosition: simd_float2
            let texture: MTLTexture
            let instanceBuffer: MTLBuffer
            let instanceCount: Int
        }
        var worldDraws: [WorldDraw] = []
        var screenDraws: [ScreenDraw] = []

        for entityId in entities {
            guard let textComponent = scene.get(component: TextComponent.self, for: entityId),
                  let fontAtlas = textComponent.fontAtlas,
                  !textComponent.text.isEmpty,
                  let (instanceBuffer, instanceCount) = instanceBuffer(for: textComponent, fontAtlas: fontAtlas)
            else { continue }

            switch textComponent.placementMode {
            case .worldSpace:
                worldDraws.append(WorldDraw(
                    entityPosition: getPosition(entityId: entityId), texture: fontAtlas.texture,
                    instanceBuffer: instanceBuffer, instanceCount: instanceCount
                ))
            case .screenSpace:
                guard !renderInfo.isXRStereoMode else { continue }
                screenDraws.append(ScreenDraw(
                    screenPosition: textComponent.screenPosition, texture: fontAtlas.texture,
                    instanceBuffer: instanceBuffer, instanceCount: instanceCount
                ))
            }
        }
        guard !worldDraws.isEmpty || !screenDraws.isEmpty else { return }

        var cameraComponent: CameraComponent?
        if !worldDraws.isEmpty {
            guard let camera = CameraSystem.shared.activeCamera,
                  let component = scene.get(component: CameraComponent.self, for: camera)
            else { return }
            cameraComponent = component
        }
        guard let encoderDescriptor = renderInfo.deferredRenderPassDescriptor else { return }

        encoderDescriptor.colorAttachments[0].loadAction = .load
        encoderDescriptor.colorAttachments[0].storeAction = .store
        encoderDescriptor.depthAttachment.loadAction = .load
        encoderDescriptor.depthAttachment.storeAction = .store

        guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: encoderDescriptor) else {
            handleError(.renderPassCreationFailed, "Text Pass")
            return
        }
        defer {
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }
        renderEncoder.label = "Text Pass"
        renderEncoder.pushDebugGroup("Text Pass")
        applyXRFoveationViewport(renderEncoder)
        renderEncoder.setCullMode(.none)
        renderEncoder.waitForFence(renderInfo.fence, before: .vertex)

        if !worldDraws.isEmpty, let cameraComponent,
           let pipeline = PipelineManager.shared.renderPipelinesByType[.text],
           pipeline.success, let pipelineState = pipeline.pipelineState
        {
            renderEncoder.setRenderPipelineState(pipelineState)

            var viewMatrix = SceneRootTransform.shared.effectiveViewMatrix(cameraComponent.viewSpace)
            var projectionMatrix = renderInfo.perspectiveSpace
            renderEncoder.setVertexBytes(&viewMatrix, length: MemoryLayout<simd_float4x4>.stride, index: Int(textPassViewMatrixIndex.rawValue))
            renderEncoder.setVertexBytes(&projectionMatrix, length: MemoryLayout<simd_float4x4>.stride, index: Int(textPassProjMatrixIndex.rawValue))

            for draw in worldDraws {
                var entityPosition = draw.entityPosition
                renderEncoder.setVertexBuffer(draw.instanceBuffer, offset: 0, index: Int(textPassGlyphInstanceIndex.rawValue))
                renderEncoder.setVertexBytes(&entityPosition, length: MemoryLayout<simd_float3>.stride, index: Int(textPassEntityPositionIndex.rawValue))
                renderEncoder.setFragmentTexture(draw.texture, index: 0)
                renderEncoder.drawPrimitivesTracked(
                    type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: draw.instanceCount, category: .other
                )
            }
        }

        if !screenDraws.isEmpty,
           let pipeline = PipelineManager.shared.renderPipelinesByType[.textScreen],
           pipeline.success, let pipelineState = pipeline.pipelineState
        {
            renderEncoder.setRenderPipelineState(pipelineState)

            var viewportSize = renderInfo.viewPort
            renderEncoder.setVertexBytes(&viewportSize, length: MemoryLayout<simd_float2>.stride, index: Int(textScreenPassViewportIndex.rawValue))

            for draw in screenDraws {
                var screenPosition = draw.screenPosition
                renderEncoder.setVertexBuffer(draw.instanceBuffer, offset: 0, index: Int(textScreenPassGlyphInstanceIndex.rawValue))
                renderEncoder.setVertexBytes(&screenPosition, length: MemoryLayout<simd_float2>.stride, index: Int(textScreenPassAnchorIndex.rawValue))
                renderEncoder.setFragmentTexture(draw.texture, index: 0)
                renderEncoder.drawPrimitivesTracked(
                    type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: draw.instanceCount, category: .other
                )
            }
        }

        renderEncoder.updateFence(renderInfo.fence, after: .fragment)
    }

    /// The per-entity instance buffer, rebuilt only when `textComponent.isDirty` (text, color,
    /// size, or the font atlas changed since the last frame it was drawn) -- a static label
    /// costs one glyph-layout pass and one GPU upload total, not one per frame.
    private static func instanceBuffer(for textComponent: TextComponent, fontAtlas: FontAtlasAsset) -> (buffer: MTLBuffer, count: Int)? {
        if !textComponent.isDirty,
           let cachedBuffer = textComponent.cachedInstanceBuffer,
           textComponent.cachedInstanceCount > 0
        {
            return (cachedBuffer, textComponent.cachedInstanceCount)
        }

        let instances = glyphInstances(for: textComponent, fontAtlas: fontAtlas)
        guard !instances.isEmpty,
              let buffer = renderInfo.device.makeBuffer(
                  bytes: instances,
                  length: instances.count * MemoryLayout<TextGlyphInstance>.stride,
                  options: .storageModeShared
              )
        else { return nil }

        textComponent.cachedInstanceBuffer = buffer
        textComponent.cachedInstanceCount = instances.count
        textComponent.isDirty = false
        return (buffer, instances.count)
    }

    /// Lays glyphs out left to right by cursor-advance, in local billboard-space units
    /// (placement-agnostic: a world-space billboard and a screen-space HUD label both use
    /// this unchanged, the only difference is how the final position becomes NDC).
    private static func glyphInstances(for textComponent: TextComponent, fontAtlas: FontAtlasAsset) -> [TextGlyphInstance] {
        let scale = textComponent.size / fontAtlas.metrics.pointSize
        var cursorX: Float = 0
        var instances: [TextGlyphInstance] = []
        instances.reserveCapacity(textComponent.text.unicodeScalars.count)
        for scalar in textComponent.text.unicodeScalars {
            guard let glyph = fontAtlas.glyphsByCodepoint[scalar.value] else { continue }

            let originX = cursorX + glyph.bearingX * scale
            let originY = glyph.bearingY * scale
            let width = glyph.bboxWidth * scale
            let height = glyph.bboxHeight * scale
            instances.append(TextGlyphInstance(
                localOffsetAndSize: simd_float4(originX, originY, width, height),
                uvRect: simd_float4(glyph.uvOriginX, glyph.uvOriginY, glyph.uvWidth, glyph.uvHeight),
                color: textComponent.color
            ))
            cursorX += glyph.advanceWidth * scale
        }
        return instances
    }
}
