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
    /// Draws every entity's Text component as camera-facing (billboarded) SDF glyph quads,
    /// composited on top of the already-lit scene. World-space only -- all of one entity's
    /// glyphs share a single world-space anchor and billboard axes, laid out left to right in
    /// that local billboard plane by cursor-advance.
    static let textExecution: RenderPassExecution = { commandBuffer in
        let entities = queryEntities(with: [TextComponent.self])
        guard !entities.isEmpty else { return }
        guard let pipeline = PipelineManager.shared.renderPipelinesByType[.text],
              pipeline.success, let pipelineState = pipeline.pipelineState
        else { return }
        guard let camera = CameraSystem.shared.activeCamera,
              let cameraComponent = scene.get(component: CameraComponent.self, for: camera),
              let encoderDescriptor = renderInfo.deferredRenderPassDescriptor
        else { return }

        struct Draw {
            let entityPosition: simd_float3
            let texture: MTLTexture
            let instances: [TextGlyphInstance]
        }
        var draws: [Draw] = []

        for entityId in entities {
            guard let textComponent = scene.get(component: TextComponent.self, for: entityId),
                  let fontAtlas = textComponent.fontAtlas,
                  !textComponent.text.isEmpty
            else { continue }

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
            guard !instances.isEmpty else { continue }

            draws.append(Draw(entityPosition: getPosition(entityId: entityId), texture: fontAtlas.texture, instances: instances))
        }
        guard !draws.isEmpty else { return }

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
        renderEncoder.setRenderPipelineState(pipelineState)
        renderEncoder.setCullMode(.none)
        renderEncoder.waitForFence(renderInfo.fence, before: .vertex)

        var viewMatrix = SceneRootTransform.shared.effectiveViewMatrix(cameraComponent.viewSpace)
        var projectionMatrix = renderInfo.perspectiveSpace
        renderEncoder.setVertexBytes(&viewMatrix, length: MemoryLayout<simd_float4x4>.stride, index: Int(textPassViewMatrixIndex.rawValue))
        renderEncoder.setVertexBytes(&projectionMatrix, length: MemoryLayout<simd_float4x4>.stride, index: Int(textPassProjMatrixIndex.rawValue))

        for draw in draws {
            guard let instanceBuffer = renderInfo.device.makeBuffer(
                bytes: draw.instances,
                length: draw.instances.count * MemoryLayout<TextGlyphInstance>.stride,
                options: .storageModeShared
            ) else { continue }

            var entityPosition = draw.entityPosition
            renderEncoder.setVertexBuffer(instanceBuffer, offset: 0, index: Int(textPassGlyphInstanceIndex.rawValue))
            renderEncoder.setVertexBytes(&entityPosition, length: MemoryLayout<simd_float3>.stride, index: Int(textPassEntityPositionIndex.rawValue))
            renderEncoder.setFragmentTexture(draw.texture, index: 0)
            renderEncoder.drawPrimitivesTracked(
                type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: draw.instances.count, category: .other
            )
        }
        renderEncoder.updateFence(renderInfo.fence, after: .fragment)
    }
}
