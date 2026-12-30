//
//  RenderPasses+Image.swift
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
    /// Draws every entity's Image component as a screen-space quad, composited on top of the
    /// final output frame -- unlike the text pass, this runs *after* post-processing/output so
    /// bloom/TAA/tonemap/AA never touch UI. Pinned at a fixed pixel offset from one of the nine
    /// anchor points on the current viewport (a HUD element), no camera dependency at all --
    /// skipped under XR stereo rendering, where no single screen exists for a pixel position to
    /// mean anything.
    static let imageExecution: RenderPassExecution = { commandBuffer in
        guard !renderInfo.isXRStereoMode else { return }

        struct ImageDraw {
            let screenPosition: simd_float2
            let size: simd_float2
            let uvRect: simd_float4
            let tint: simd_float4
            let texture: MTLTexture
        }

        let entities = queryEntities(with: [ImageComponent.self])
        guard !entities.isEmpty else { return }

        var draws: [ImageDraw] = []
        for entityId in entities {
            guard let imageComponent = scene.get(component: ImageComponent.self, for: entityId),
                  let texture = imageComponent.image?.texture
            else { continue }

            let anchorPixelPosition = imageComponent.screenAnchor.normalizedPoint * renderInfo.viewPort
            draws.append(ImageDraw(
                screenPosition: anchorPixelPosition + imageComponent.screenOffset,
                size: imageComponent.size,
                uvRect: imageComponent.uvRect,
                tint: imageComponent.tint,
                texture: texture
            ))
        }
        guard !draws.isEmpty else { return }

        guard let encoderDescriptor = renderInfo.renderPassDescriptor else { return }
        encoderDescriptor.colorAttachments[0].loadAction = .load
        encoderDescriptor.colorAttachments[0].storeAction = .store
        encoderDescriptor.depthAttachment.loadAction = .dontCare
        encoderDescriptor.depthAttachment.storeAction = .dontCare

        guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: encoderDescriptor) else {
            handleError(.renderPassCreationFailed, "Image Pass")
            return
        }
        defer {
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }
        renderEncoder.label = "Image Pass"
        renderEncoder.pushDebugGroup("Image Pass")
        renderEncoder.setCullMode(.none)
        renderEncoder.waitForFence(renderInfo.fence, before: .vertex)

        guard let pipeline = PipelineManager.shared.renderPipelinesByType[.imageScreen],
              pipeline.success, let pipelineState = pipeline.pipelineState
        else {
            renderEncoder.updateFence(renderInfo.fence, after: .fragment)
            return
        }
        renderEncoder.setRenderPipelineState(pipelineState)
        renderEncoder.setDepthStencilState(pipeline.depthState)

        var viewportSize = renderInfo.viewPort
        renderEncoder.setVertexBytes(&viewportSize, length: MemoryLayout<simd_float2>.stride, index: Int(imagePassViewportIndex.rawValue))

        for draw in draws {
            var size = draw.size
            var uvRect = draw.uvRect
            var screenPosition = draw.screenPosition
            var tint = draw.tint
            renderEncoder.setVertexBytes(&size, length: MemoryLayout<simd_float2>.stride, index: Int(imagePassSizeIndex.rawValue))
            renderEncoder.setVertexBytes(&uvRect, length: MemoryLayout<simd_float4>.stride, index: Int(imagePassUVRectIndex.rawValue))
            renderEncoder.setVertexBytes(&screenPosition, length: MemoryLayout<simd_float2>.stride, index: Int(imagePassAnchorIndex.rawValue))
            renderEncoder.setFragmentBytes(&tint, length: MemoryLayout<simd_float4>.stride, index: Int(imagePassTintIndex.rawValue))
            renderEncoder.setFragmentTexture(draw.texture, index: 0)
            renderEncoder.drawPrimitivesTracked(
                type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: 1, category: .other
            )
        }

        renderEncoder.updateFence(renderInfo.fence, after: .fragment)
    }
}
