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
    /// entities are pinned at a fixed pixel offset from one of the nine anchor points on the
    /// current viewport (a HUD/UI label) with no camera dependency at all -- skipped under XR
    /// stereo rendering, where no single screen exists for a pixel position to mean anything.
    static let textExecution: RenderPassExecution = { commandBuffer in
        let entities = queryEntities(with: [TextComponent.self])
        guard !entities.isEmpty else { return }

        struct WorldDraw {
            let entityPosition: simd_float3
            let localPointOffset: simd_float2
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

            let pointOffset = localPointOffset(for: textComponent)

            switch textComponent.placementMode {
            case .worldSpace:
                worldDraws.append(WorldDraw(
                    entityPosition: getPosition(entityId: entityId), localPointOffset: pointOffset, texture: fontAtlas.texture,
                    instanceBuffer: instanceBuffer, instanceCount: instanceCount
                ))
            case .screenSpace:
                guard !renderInfo.isXRStereoMode else { continue }
                let anchorPixelPosition = textComponent.screenPoint.normalizedPoint * renderInfo.viewPort + textComponent.screenOffset
                // Matches vertexTextScreenShader's pixelPos = anchor + (local.x, -local.y): the
                // localPoint's local contribution to screen pixels is (local.x, -local.y), so
                // shift the anchor back by that to land localPoint exactly on it.
                let screenPosition = anchorPixelPosition - simd_float2(pointOffset.x, -pointOffset.y)
                screenDraws.append(ScreenDraw(
                    screenPosition: screenPosition, texture: fontAtlas.texture,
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
            renderEncoder.setDepthStencilState(pipeline.depthState)

            var viewMatrix = SceneRootTransform.shared.effectiveViewMatrix(cameraComponent.viewSpace)
            var projectionMatrix = renderInfo.perspectiveSpace
            renderEncoder.setVertexBytes(&viewMatrix, length: MemoryLayout<simd_float4x4>.stride, index: Int(textPassViewMatrixIndex.rawValue))
            renderEncoder.setVertexBytes(&projectionMatrix, length: MemoryLayout<simd_float4x4>.stride, index: Int(textPassProjMatrixIndex.rawValue))

            // Look-at billboard: face each label toward the camera's *position*, not its
            // current look direction, so rotating your head in place (camera position
            // unchanged) doesn't reorient the text -- only actually moving does.
            let cameraTranslation = simd_inverse(viewMatrix).columns.3
            let cameraWorldPosition = simd_float3(cameraTranslation.x, cameraTranslation.y, cameraTranslation.z)

            for draw in worldDraws {
                let (right, up) = billboardAxes(cameraPosition: cameraWorldPosition, entityPosition: draw.entityPosition)
                // Shifts the billboard origin back by localPoint's world-space contribution
                // (projected through the same billboard axes each glyph's own local offset
                // uses), so that point -- not always the baseline-left start -- lands exactly
                // on the entity's world position.
                var entityPosition = draw.entityPosition - right * draw.localPointOffset.x - up * draw.localPointOffset.y
                var billboardRight = right
                var billboardUp = up
                renderEncoder.setVertexBuffer(draw.instanceBuffer, offset: 0, index: Int(textPassGlyphInstanceIndex.rawValue))
                renderEncoder.setVertexBytes(&entityPosition, length: MemoryLayout<simd_float3>.stride, index: Int(textPassEntityPositionIndex.rawValue))
                renderEncoder.setVertexBytes(&billboardRight, length: MemoryLayout<simd_float3>.stride, index: Int(textPassBillboardRightIndex.rawValue))
                renderEncoder.setVertexBytes(&billboardUp, length: MemoryLayout<simd_float3>.stride, index: Int(textPassBillboardUpIndex.rawValue))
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
            // Explicit, not inherited: the world-space block above may have just bound a
            // depth-write-enabled state, and this HUD pipeline must stay always-on-top
            // (no depth test) regardless of draw order within this encoder.
            renderEncoder.setDepthStencilState(pipeline.depthState)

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
    ///
    /// Internal (not private), not public -- exercised directly by tests, never exposed as API.
    static func instanceBuffer(for textComponent: TextComponent, fontAtlas: FontAtlasAsset) -> (buffer: MTLBuffer, count: Int)? {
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
        // The UV rect baked per glyph spans its whole square atlas cell (uniform grid packer),
        // not just the tight ink bounding box -- the quad must match that same square shape, or
        // narrow glyphs ("l", "i", ".") get a square chunk of atlas squeezed into a thin
        // rectangle and come out badly distorted. The cell's ink starts at (padding, padding)
        // within it, so shifting the quad's origin back by padding keeps the ink lined up at the
        // correct bearing/advance position; the padding margin itself is transparent (outside
        // every glyph's SDF) and simply discards in the fragment shader.
        let cellSize = Float(fontAtlas.metrics.cellSize) * scale
        let padding = Float(fontAtlas.metrics.padding) * scale
        // Cells are packed edge to edge with no gutter between them, so bilinear filtering
        // sampled exactly at a cell's boundary blends in a texel from the *next* glyph's cell --
        // visible as a seam right at the cell edge (a vertical line, since atlas U maps to
        // screen-space X). Insetting the sampled UV rect by half a texel keeps every sample
        // inside the glyph's own cell; it only trims into the already-transparent padding
        // margin, never the ink.
        let halfTexelU = 0.5 / Float(fontAtlas.metrics.atlasWidthPx)
        let halfTexelV = 0.5 / Float(fontAtlas.metrics.atlasHeightPx)
        var cursorX: Float = 0
        var instances: [TextGlyphInstance] = []
        instances.reserveCapacity(textComponent.text.unicodeScalars.count)
        for scalar in textComponent.text.unicodeScalars {
            guard let glyph = fontAtlas.glyphsByCodepoint[scalar.value] else { continue }

            let originX = cursorX + glyph.bearingX * scale - padding
            let originY = glyph.bearingY * scale - padding
            instances.append(TextGlyphInstance(
                localOffsetAndSize: simd_float4(originX, originY, cellSize, cellSize),
                uvRect: simd_float4(
                    glyph.uvOriginX + halfTexelU, glyph.uvOriginY + halfTexelV,
                    glyph.uvWidth - 2 * halfTexelU, glyph.uvHeight - 2 * halfTexelV
                ),
                color: textComponent.color
            ))
            cursorX += glyph.advanceWidth * scale
        }
        // Cached for pivot resolution (screen- and world-space alike) -- ascent/descent are
        // both positive magnitudes (CTFontGetDescent's convention, baked as-is by the font
        // cooker), so total line height is simply their sum.
        textComponent.cachedBoundsWidth = cursorX
        textComponent.cachedBoundsAscent = fontAtlas.metrics.ascent * scale
        textComponent.cachedBoundsDescent = fontAtlas.metrics.descent * scale
        return instances
    }

    /// localPoint's position in the same baseline-relative, y-up local units as each glyph's
    /// `localOffsetAndSize` -- localPoint.normalizedPoint is (0,0)=visual top-left, (1,1)=visual
    /// bottom-right, which maps to local y=+ascent at the top and y=-descent at the bottom.
    ///
    /// Internal (not private), not public -- exercised directly by tests, never exposed as API.
    static func localPointOffset(for textComponent: TextComponent) -> simd_float2 {
        let point = textComponent.localPoint.normalizedPoint
        let x = point.x * textComponent.cachedBoundsWidth
        let y = textComponent.cachedBoundsAscent - point.y * (textComponent.cachedBoundsAscent + textComponent.cachedBoundsDescent)
        return simd_float2(x, y)
    }

    /// A look-at billboard's right/up axes: derived from the camera's *position* relative to
    /// the entity, not from the camera's current orientation. This is the part that must not
    /// change when the viewer simply rotates in place -- only when they actually move.
    private static func billboardAxes(cameraPosition: simd_float3, entityPosition: simd_float3) -> (right: simd_float3, up: simd_float3) {
        let worldUp = simd_float3(0, 1, 0)
        var forward = cameraPosition - entityPosition
        let lengthSquared = simd_length_squared(forward)
        forward = lengthSquared > 1e-10 ? forward / sqrt(lengthSquared) : simd_float3(0, 0, 1)

        // Looking straight up/down at the entity: worldUp and forward are parallel, so their
        // cross product degenerates. Fall back to a different reference axis in that case.
        let referenceUp = abs(simd_dot(forward, worldUp)) > 0.999 ? simd_float3(0, 0, 1) : worldUp
        let right = simd_normalize(simd_cross(referenceUp, forward))
        let up = simd_cross(forward, right)
        return (right, up)
    }
}
