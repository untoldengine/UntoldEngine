
//
//  RenderPasses.swift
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
import MetalKit

public enum RenderPasses {
    /// Count of unbatched shadow-caster entities from the most recent frame.
    /// Updated by shadowCasters(for:in:) (main thread); read by the streaming heartbeat (main thread).
    public nonisolated(unsafe) static var lastShadowCasterCount: Int = 0
    public typealias RenderPassExecution = @Sendable (MTLCommandBuffer) -> Void

    /// Maximum distance from the camera at which an entity is considered for shadow casting.
    /// Entities whose closest AABB point exceeds this distance are skipped across all cascade passes.
    /// Set to 0 to disable distance culling. Default: 40 world units.
    public nonisolated(unsafe) static var maxShadowCastingDistance: Float = 40.0

    /// What the most recent opaque pass drew instanced, and what the cascades of the most
    /// recent shadow pass did together. Written by the passes (render thread).
    nonisolated(unsafe) static var lastOpaqueInstancedDrawCounts = InstancedDrawCounts()
    nonisolated(unsafe) static var lastShadowInstancedDrawCounts = InstancedDrawCounts()

    private static let runtimeState = RuntimeState()
    private static let lodDebugPalette: [simd_float3] = [
        simd_float3(1.0, 0.0, 0.0), // LOD0 = red
        simd_float3(0.0, 1.0, 0.0), // LOD1 = green
        simd_float3(0.0, 0.0, 1.0), // LOD2 = blue
        simd_float3(1.0, 1.0, 0.0), // LOD3 = yellow
        simd_float3(1.0, 0.0, 1.0), // LOD4 = magenta
        simd_float3(0.0, 1.0, 1.0), // LOD5+ = cyan (palette wraps)
    ]

    /// Streaming tier debug colors.
    /// Blue = full resolution, Orange = medium (capped), Red = minimum, Yellow = in-flight.
    private static let streamingTierDebugColors: [simd_float3] = [
        simd_float3(0.1, 0.4, 1.0), // [0] full     = blue
        simd_float3(1.0, 0.55, 0.0), // [1] capped    = orange
        simd_float3(1.0, 0.2, 0.1), // [2] minimum   = red
        simd_float3(1.0, 0.85, 0.0), // [3] in-flight = yellow
    ]
    private static let defaultWireframeColor = simd_float4(0.2, 0.85, 1.0, 1.0)
    private struct SpatialDebugColorKey: Hashable {
        let r: UInt32
        let g: UInt32
        let b: UInt32
        let a: UInt32
    }

    private struct SpatialDebugLineBatch {
        let color: simd_float4
        let vertexStart: Int
        let vertexCount: Int
    }

    private struct LODDitherDraw {
        let meshes: [Mesh]
        let threshold: Float
        let mode: Float
    }

    private final class RuntimeState: @unchecked Sendable {
        let lock = NSLock()
        var transparencyXRDepthWriteState: MTLDepthStencilState?
        var wireframeXRDepthWriteState: MTLDepthStencilState?
        var alwaysDepthState: MTLDepthStencilState?
        var spatialDebugLineBuffer: MTLBuffer?
        var spatialDebugLineBufferCapacityVertices: Int = 0
        var spatialDebugLastLogTime: TimeInterval = 0
        var spatialDebugLastLogSignature: String = ""
        var visibleBatchIdsFrame: Int = -1
        var visibleBatchIdsCache: Set<UUID> = []
        /// Cache for cluster-level frustum-culled batch groups (replaces entity-derived path).
        var visibleBatchGroupsFrame: Int = -1
        var visibleBatchGroupsCache: [BatchGroup] = []
        /// Cached Set<EntityID> built from visibleEntityIds — avoids O(n) rebuild on each use.
        var visibleEntitySetFrame: Int = -1
        var visibleEntitySetCache: Set<EntityID> = []
        /// Pre-screened shadow-caster candidates. Excludes cameras, lights, gizmos, and
        /// batch-eligible entities. Rebuilt only when dirty (residency/LOD events),
        /// not on every cascade call.
        var shadowEntityCandidates: [EntityID] = []
        var shadowCacheDirty: Bool = true
        /// The instanced draws of the opaque pass and of the shadow cascades, kept
        /// between frames for their storage. A pass takes its list out and puts it back
        /// empty: see `takeInstancedDrawList`.
        var opaqueInstancedDraws = InstancedDrawList()
        var shadowInstancedDraws = InstancedDrawList()
    }

    /// Takes the instanced draw list a pass fills, leaving an empty one in its place so
    /// that the pass is the only owner of the storage while it works on it.
    private static func takeInstancedDrawList(_ list: ReferenceWritableKeyPath<RuntimeState, InstancedDrawList>) -> InstancedDrawList {
        runtimeState.lock.lock()
        defer { runtimeState.lock.unlock() }
        let taken = runtimeState[keyPath: list]
        runtimeState[keyPath: list] = InstancedDrawList()
        return taken
    }

    /// Puts a pass's instanced draw list back, emptied: its storage serves the next
    /// frame, and it lets go of the components it grouped.
    private static func putBackInstancedDrawList(_ draws: inout InstancedDrawList, _ list: ReferenceWritableKeyPath<RuntimeState, InstancedDrawList>) {
        draws.removeAll()
        runtimeState.lock.lock()
        defer { runtimeState.lock.unlock() }
        runtimeState[keyPath: list] = draws
    }

    @inline(__always)
    private static func updateSpatialDebugLogState(now: TimeInterval, signature: String) -> Bool {
        runtimeState.lock.lock()
        let shouldLog =
            (now - runtimeState.spatialDebugLastLogTime) >= 1.0
                || signature != runtimeState.spatialDebugLastLogSignature
        if shouldLog {
            runtimeState.spatialDebugLastLogTime = now
            runtimeState.spatialDebugLastLogSignature = signature
        }
        runtimeState.lock.unlock()
        return shouldLog
    }

    /// The depth bias of a glass draw. A pane modelled into its frame shares a plane with
    /// the frame and fights it for depth along its edges at every move of the camera, so
    /// glass draws a few units of depth resolution behind where it is, and two more per
    /// unit of slope, and the frame wins wherever the two coincide. The sign follows the
    /// depth convention: with reverse Z the near plane is 1 and away is down.
    private static let glassDepthBias: Float = 4
    private static let glassDepthSlopeScale: Float = 2

    @inline(__always)

    private static func getOrCreateTransparencyXRDepthWriteState(device: MTLDevice) -> MTLDepthStencilState? {
        runtimeState.lock.lock()
        if let cached = runtimeState.transparencyXRDepthWriteState {
            runtimeState.lock.unlock()
            return cached
        }
        runtimeState.lock.unlock()

        let depthStateDescriptor = MTLDepthStencilDescriptor()
        depthStateDescriptor.depthCompareFunction = sceneDepthCompareFunction(.lessEqual)
        depthStateDescriptor.isDepthWriteEnabled = true
        let created = device.makeDepthStencilState(descriptor: depthStateDescriptor)

        runtimeState.lock.lock()
        if runtimeState.transparencyXRDepthWriteState == nil {
            runtimeState.transparencyXRDepthWriteState = created
        }
        let result = runtimeState.transparencyXRDepthWriteState
        runtimeState.lock.unlock()
        return result
    }

    @inline(__always)
    private static func getOrCreateWireframeXRDepthWriteState(device: MTLDevice) -> MTLDepthStencilState? {
        runtimeState.lock.lock()
        if let cached = runtimeState.wireframeXRDepthWriteState {
            runtimeState.lock.unlock()
            return cached
        }
        runtimeState.lock.unlock()

        let depthStateDescriptor = MTLDepthStencilDescriptor()
        depthStateDescriptor.depthCompareFunction = sceneDepthCompareFunction(.lessEqual)
        depthStateDescriptor.isDepthWriteEnabled = true
        let created = device.makeDepthStencilState(descriptor: depthStateDescriptor)

        runtimeState.lock.lock()
        if runtimeState.wireframeXRDepthWriteState == nil {
            runtimeState.wireframeXRDepthWriteState = created
        }
        let result = runtimeState.wireframeXRDepthWriteState
        runtimeState.lock.unlock()
        return result
    }

    @inline(__always)
    private static func getOrCreateAlwaysDepthState(device: MTLDevice) -> MTLDepthStencilState? {
        runtimeState.lock.lock()
        if let cached = runtimeState.alwaysDepthState {
            runtimeState.lock.unlock()
            return cached
        }
        runtimeState.lock.unlock()

        let descriptor = MTLDepthStencilDescriptor()
        descriptor.depthCompareFunction = .always
        descriptor.isDepthWriteEnabled = false
        let created = device.makeDepthStencilState(descriptor: descriptor)

        runtimeState.lock.lock()
        if runtimeState.alwaysDepthState == nil {
            runtimeState.alwaysDepthState = created
        }
        let result = runtimeState.alwaysDepthState
        runtimeState.lock.unlock()
        return result
    }

    @inline(__always)
    private static func ensureSpatialDebugLineBuffer(
        device: MTLDevice,
        requiredVertexCount: Int,
        vertexStride: Int
    ) -> MTLBuffer? {
        runtimeState.lock.lock()
        if runtimeState.spatialDebugLineBuffer == nil
            || runtimeState.spatialDebugLineBufferCapacityVertices < requiredVertexCount
        {
            let grownCapacity = max(
                requiredVertexCount,
                max(runtimeState.spatialDebugLineBufferCapacityVertices * 2, 1024)
            )
            runtimeState.spatialDebugLineBuffer = device.makeBuffer(
                length: grownCapacity * vertexStride,
                options: .storageModeShared
            )
            runtimeState.spatialDebugLineBuffer?.label = "Spatial Debug Leaf Bounds Buffer"
            runtimeState.spatialDebugLineBufferCapacityVertices = grownCapacity
        }
        let buffer = runtimeState.spatialDebugLineBuffer
        runtimeState.lock.unlock()
        return buffer
    }

    @inline(__always)
    private static func appendAABBLineVertices(_ bounds: AABB, to vertices: inout [SIMD4<Float>]) {
        let min = bounds.min
        let max = bounds.max

        vertices.append(contentsOf: [
            // Bottom face
            SIMD4(min.x, min.y, min.z, 1.0), SIMD4(max.x, min.y, min.z, 1.0),
            SIMD4(max.x, min.y, min.z, 1.0), SIMD4(max.x, min.y, max.z, 1.0),
            SIMD4(max.x, min.y, max.z, 1.0), SIMD4(min.x, min.y, max.z, 1.0),
            SIMD4(min.x, min.y, max.z, 1.0), SIMD4(min.x, min.y, min.z, 1.0),

            // Top face
            SIMD4(min.x, max.y, min.z, 1.0), SIMD4(max.x, max.y, min.z, 1.0),
            SIMD4(max.x, max.y, min.z, 1.0), SIMD4(max.x, max.y, max.z, 1.0),
            SIMD4(max.x, max.y, max.z, 1.0), SIMD4(min.x, max.y, max.z, 1.0),
            SIMD4(min.x, max.y, max.z, 1.0), SIMD4(min.x, max.y, min.z, 1.0),

            // Vertical edges
            SIMD4(min.x, min.y, min.z, 1.0), SIMD4(min.x, max.y, min.z, 1.0),
            SIMD4(max.x, min.y, min.z, 1.0), SIMD4(max.x, max.y, min.z, 1.0),
            SIMD4(max.x, min.y, max.z, 1.0), SIMD4(max.x, max.y, max.z, 1.0),
            SIMD4(min.x, min.y, max.z, 1.0), SIMD4(min.x, max.y, max.z, 1.0),
        ])
    }

    @inline(__always)
    private static func shouldCullWireframeByDistanceFade(
        bounds: AABB,
        cameraPosition: simd_float3,
        settings: WireframeRenderState
    ) -> Bool {
        guard settings.distanceFadeEnabled else { return false }

        let fadeEnd = max(settings.fadeEndDistance, settings.fadeStartDistance + 0.001)
        // Closest-point AABB distance: camera inside the AABB gives distance 0
        // (always renders), so a room the user is standing in is never culled.
        let closest = simd_clamp(cameraPosition, bounds.min, bounds.max)
        return simd_length(cameraPosition - closest) > fadeEnd
    }

    @inline(__always)
    private static func spatialDebugColorKey(_ color: simd_float4) -> SpatialDebugColorKey {
        SpatialDebugColorKey(
            r: color.x.bitPattern,
            g: color.y.bitPattern,
            b: color.z.bitPattern,
            a: color.w.bitPattern
        )
    }

    @inline(__always)
    private static func logSpatialDebugStatus(totalLeaves: Int, drawnLeaves: Int, cap: Int) {
        let now = Date().timeIntervalSince1970
        let signature = "\(totalLeaves)|\(drawnLeaves)|\(cap)"
        let shouldLog = updateSpatialDebugLogState(now: now, signature: signature)
        guard shouldLog else { return }
//        Logger.log(
//            message: "[SpatialDebug] enabled=true leaves=\(totalLeaves) drawn=\(drawnLeaves) cap=\(cap)",
//            category: "SpatialDebug"
//        )
    }

    @inline(__always)
    static func lodDebugColor(for lodIndex: Int) -> simd_float3 {
        let clamped = max(0, lodIndex)
        return lodDebugPalette[clamped % lodDebugPalette.count]
    }

    @inline(__always)
    private static func passthroughGhostAlpha(for batchGroup: BatchGroup) -> Float {
        guard renderInfo.immersionStyle == .mixed,
              let opacity = passthroughGhostOpacity(for: batchGroup.sceneChannels)
        else {
            return 1.0
        }
        return opacity
    }

    /// What the draws of an opaque geometry pass share, read once when the pass starts.
    private struct OpaquePassState {
        let sceneSnapshot = RenderSceneSnapshot()
        let viewMatrix: simd_float4x4
        let cameraPosition: simd_float3
        let projectionMatrix = renderInfo.perspectiveSpace
        /// For the velocity each draw writes: this frame's view-projection without the jitter
        /// and the previous frame's, of the eye being drawn.
        let unjitteredViewProjection: simd_float4x4
        let prevViewProjection: simd_float4x4
        let pomQuality = RenderPasses.currentPOMQualityUniform()
        let batchingEnabled = BatchingSystem.shared.isEnabled()
        let lodFadesEnabled = LODConfig.shared.enableFadeTransitions
        /// Ghost channels are drawn see-through only where the real world shows behind.
        let ghostsInPassthrough = renderInfo.immersionStyle == .mixed
        let colorsByLOD = SpatialDebugVisualization.shared.colorRenderablesByLOD
        let colorsByStreamingTier = SpatialDebugVisualization.shared.colorRenderablesByStreamingTier

        init(cameraComponent: CameraComponent) {
            viewMatrix = SceneRootTransform.shared.effectiveViewMatrix(cameraComponent.viewSpace)
            cameraPosition = shadingCameraPosition(cameraComponent)
            unjitteredViewProjection = simd_mul(TemporalAntiAliasing.shared.unjitteredProjection, viewMatrix)
            prevViewProjection = TemporalAntiAliasing.shared.previousViewProjection(fallback: unjitteredViewProjection)
        }

        /// The entity's LOD component while LOD fades are on; nil otherwise, and for an
        /// entity without levels.
        @inline(__always)
        func fadingLOD(of entity: RenderSceneSnapshot.Entity) -> LODComponent? {
            lodFadesEnabled ? sceneSnapshot.lod(of: entity) : nil
        }

        /// The opacity of an entity on a ghost channel, 1 for any other.
        @inline(__always)
        func passthroughAlpha(for renderMode: SceneChannelRenderMode) -> Float {
            if ghostsInPassthrough, case let .passthroughGhost(opacity) = renderMode {
                return opacity
            }
            return 1.0
        }
    }

    /// The outgoing and the incoming level of an entity whose LOD fade is running, or nil
    /// when the entity just draws its meshes. `lod` is `OpaquePassState.fadingLOD(of:)`.
    private static func lodFadeDraws(lod: LODComponent?, renderComponent: RenderComponent) -> [LODDitherDraw]? {
        guard let lod,
              let previousLOD = lod.previousLOD,
              previousLOD >= 0,
              previousLOD < lod.lodLevels.count
        else {
            return nil
        }

        let previousMeshes = lod.lodLevels[previousLOD].mesh
        guard !previousMeshes.isEmpty else {
            return nil
        }

        let threshold = simd_clamp(lod.transitionProgress, 0.0, 1.0)
        return [
            LODDitherDraw(meshes: previousMeshes, threshold: threshold, mode: 2.0),
            LODDitherDraw(meshes: renderComponent.mesh, threshold: threshold, mode: 1.0),
        ]
    }

    /// Whether a draw with these material parameters can never discard a fragment — an opaque
    /// material, neither masked nor blended, with no dither fade running — and so goes through
    /// the model pipeline compiled without discards.
    @inline(__always)
    static func modelDrawNeverDiscards(_ parameters: MaterialParametersUniform) -> Bool {
        parameters.alphaMode == 0 && parameters.lodDither.y <= 0.5
    }

    @inline(__always)
    private static func applyLODDither(
        draw: LODDitherDraw,
        materialParameters: inout MaterialParametersUniform
    ) {
        materialParameters.lodDither = simd_float4(draw.threshold, draw.mode, 0.0, 0.0)
    }

    @inline(__always)
    private static func applyTileRepresentationDither(
        fade: TileRepresentationFadeComponent?,
        materialParameters: inout MaterialParametersUniform
    ) {
        guard let fade else { return }
        materialParameters.lodDither = simd_float4(
            simd_clamp(fade.progress, 0.0, 1.0),
            fade.mode,
            0.0,
            0.0
        )
    }

    // MARK: - Mesh occluder shells and fades (MeshOccluderComponent, MeshFadeComponent)

    /// An entity with an occluder shell or a running fade draws through the per-entity path even
    /// while its batch group still contains it (the group is rebuilt without it a few frames
    /// later), like an entity in a LOD or tile fade.
    private static let meshOccluderOrFade: RenderEntityTraits = [.meshOccluder, .meshFade]

    /// A mesh whose occluder shell has taken over draws no colour: depth comes from the shell
    /// (`meshOccluderShellExecution`); shadows, physics and picking stay on because
    /// `RenderComponent.isVisible` is untouched.
    @inline(__always)
    private static func meshSkipsColor(_ entity: RenderSceneSnapshot.Entity, in sceneSnapshot: RenderSceneSnapshot) -> Bool {
        sceneSnapshot.meshOccluder(of: entity)?.drawsColor == false
    }

    /// The app-driven cross-fade dither: outgoing (mode 2) or incoming (mode 1). Applied last so
    /// it wins over a LOD or tile fade on the same entity.
    @inline(__always)
    private static func applyMeshFadeDither(
        fade: MeshFadeComponent?,
        materialParameters: inout MaterialParametersUniform
    ) {
        guard let fade else { return }
        let threshold = simd_clamp(fade.progress, 0.0, 1.0)
        let mode: Float = fade.direction == .fadeOut ? 2.0 : 1.0
        materialParameters.lodDither = simd_float4(threshold, mode, 0.0, 0.0)
    }

    @inline(__always)
    private static func extractLODIndex(from batchKey: String) -> Int? {
        guard let markerRange = batchKey.range(of: "_LOD", options: .backwards) else {
            return nil
        }

        let suffix = batchKey[markerRange.upperBound...]
        let digits = suffix.prefix { $0.isNumber }
        guard !digits.isEmpty else { return nil }
        return Int(digits)
    }

    static func collectVisibleBatchIds(from entityIds: [EntityID]) -> Set<UUID> {
        var visibleBatchIds: Set<UUID> = []
        visibleBatchIds.reserveCapacity(entityIds.count)

        for entityId in entityIds {
            guard let batchInfo = BatchingSystem.shared.getBatchInfo(for: entityId) else { continue }
            visibleBatchIds.insert(batchInfo.batchId)
        }

        return visibleBatchIds
    }

    /// Per-frame cached Set<EntityID> built from visibleEntityIds.
    /// Avoids O(n) allocation + hashing on every caller within the same frame.
    static func visibleEntitySetSnapshot() -> Set<EntityID> {
        let frame = cullFrameIndex

        runtimeState.lock.lock()
        if runtimeState.visibleEntitySetFrame == frame {
            let cached = runtimeState.visibleEntitySetCache
            runtimeState.lock.unlock()
            return cached
        }
        runtimeState.lock.unlock()

        let ids = visibleEntityIds
        var computed = Set<EntityID>()
        computed.reserveCapacity(ids.count)
        for id in ids {
            computed.insert(id)
        }

        runtimeState.lock.lock()
        runtimeState.visibleEntitySetFrame = frame
        runtimeState.visibleEntitySetCache = computed
        runtimeState.lock.unlock()
        return computed
    }

    private static func visibleBatchIdsSnapshot() -> Set<UUID> {
        let frame = cullFrameIndex

        runtimeState.lock.lock()
        if runtimeState.visibleBatchIdsFrame == frame {
            let cached = runtimeState.visibleBatchIdsCache
            runtimeState.lock.unlock()
            return cached
        }
        runtimeState.lock.unlock()

        let computed = collectVisibleBatchIds(from: visibleEntityIds)

        runtimeState.lock.lock()
        runtimeState.visibleBatchIdsFrame = frame
        runtimeState.visibleBatchIdsCache = computed
        runtimeState.lock.unlock()
        return computed
    }

    /// Tests each live BatchGroup's world-space AABB against the current-frame frustum.
    /// This is the cluster-level culling path: one AABB test per batch group rather than
    /// one test per entity, then a lookup to derive which groups are visible.
    ///
    /// Falls back to the entity-derived path when `currentFrameFrustum` is nil (no
    /// camera yet, or called before the first culling pass).
    private static func collectVisibleBatchGroupsDirect() -> [BatchGroup] {
        let groups = BatchingSystem.shared.batchGroups
        guard !groups.isEmpty else { return [] }
        let channelVisibleGroups = groups.filter { shouldRenderSceneChannelsOpaque($0.sceneChannels) }
        guard !channelVisibleGroups.isEmpty else { return [] }

        guard let frustum = currentFrameFrustum else {
            // Frustum not yet available — derive from visible entities (safe fallback).
            let ids = collectVisibleBatchIds(from: visibleEntityIds)
            return channelVisibleGroups.filter { ids.contains($0.id) }
        }

        // Phase 1: frustum cull — drop groups whose AABB is outside the view frustum.
        let frustumPassed = channelVisibleGroups.filter {
            isAABBInFrustum(frustum, min: $0.boundingBox.min, max: $0.boundingBox.max)
        }

        guard !frustumPassed.isEmpty else { return [] }

        // Phase 2: HZB occlusion cull — reuse the entity-level GPU HZB result.
        // Batched entities go through the same GPU frustum+HZB pipeline and appear
        // in visibleEntityIds when not occluded.  A batch group whose every member
        // entity was occluded by the HZB is itself fully occluded and can be skipped.
        // One-frame latency matches the entity-level rendering path.
        guard renderInfo.hzbIsValid else {
            return frustumPassed
        }

        let visibleSet = visibleEntitySetSnapshot()
        return frustumPassed.filter { group in
            group.entityIds.contains { visibleSet.contains($0) }
        }
    }

    /// A shadow caster chosen for a light, with the components its draws read.
    private struct ShadowCaster {
        let entity: RenderSceneSnapshot.Entity
        let components: RenderSceneSnapshot.DrawComponents
    }

    private static func shadowFrustum(for cascadeIdx: Int) -> Frustum? {
        guard cascadeIdx >= 0, cascadeIdx < shadowSystem.cascadeLightSpaceMatrices.count else {
            return nil
        }
        let effectiveLightMatrix = SceneRootTransform.shared.effectiveLightMatrix(
            shadowSystem.cascadeLightSpaceMatrices[cascadeIdx]
        )
        return buildFrustum(from: effectiveLightMatrix)
    }

    public static let copyOpaqueDepthForHZBExecution: RenderPassExecution = { commandBuffer in
        // The copy feeds the depth pyramid alone; no pyramid, no copy.
        guard HZBOcclusionCulling.pyramidWanted() else { return }
        guard let sourceDepth = textureResources.depthMap,
              let hzbSourceDepth = textureResources.hzbSourceDepthMap
        else { return }

        let width = min(sourceDepth.width, hzbSourceDepth.width)
        let height = min(sourceDepth.height, hzbSourceDepth.height)
        guard width > 0, height > 0 else { return }

        guard let blitEncoder = GPUPassTiming.shared.makeBlitEncoder(commandBuffer, "DepthCopy") else { return }
        blitEncoder.label = "Copy Opaque Depth for HZB"
        blitEncoder.copy(
            from: sourceDepth,
            sourceSlice: 0, sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: width, height: height, depth: 1),
            to: hzbSourceDepth,
            destinationSlice: 0, destinationLevel: 0,
            destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
        )
        blitEncoder.endEncoding()
    }

    // MARK: - Tile light stage

    /// Pipeline states Metal refused a pass for (their imageblock did not fit the GPU's tile
    /// memory at the pass's sample count); the quad lights those from then on.
    private nonisolated(unsafe) static var refusedTileLightStates: [ObjectIdentifier] = []
    private nonisolated(unsafe) static var loggedTileLightStage: ObjectIdentifier?

    /// The smallest tile Metal lays a pass with an imageblock out in, in pixels (16×16; the
    /// pass's tile is whatever larger size Metal picks). An imageblock that does not fit the
    /// GPU's tile memory even at this size cannot be asked for: Metal refuses the encoder, and
    /// under API validation it asserts instead.
    private static let smallestTilePixels = 16 * 16

    /// The tile light stage's pipeline for a combined pass, when it runs, with the descriptor
    /// told the imageblock's bytes per sample; the tile size is left to Metal, which picks one
    /// the imageblock fits (the encoder reports it). Nil runs the quad: the stage is off, has
    /// no pipeline (the simulator, a GPU without tile shading), its imageblock at the pass's
    /// sample count exceeds the tile memory, or Metal refused it before.
    static func tileLightStage(for descriptor: MTLRenderPassDescriptor) -> MTLRenderPipelineState? {
        descriptor.tileWidth = 0
        descriptor.tileHeight = 0
        descriptor.imageblockSampleLength = 0
        #if targetEnvironment(simulator)
            return nil
        #else
            guard renderInfo.tileLightStageEnabled,
                  !renderInfo.perFragmentIndirectLightingBuilt, // the stage would light the indirect part again
                  !renderInfo.perFragmentLightingBuilt, // the geometry lit itself; nothing for a stage to do
                  let pipeline = PipelineManager.shared.renderPipelinesByType[.lightTile],
                  pipeline.success,
                  let state = pipeline.pipelineState,
                  !refusedTileLightStates.contains(ObjectIdentifier(state))
            else {
                return nil
            }
            // Metal lays the imageblock out in 16-byte strides per sample.
            let bytesPerSample = (state.imageblockSampleLength + 15) / 16 * 16
            let tileMemoryNeeded = bytesPerSample * max(1, renderInfo.opaqueSampleCount) * smallestTilePixels
            guard tileMemoryNeeded <= renderInfo.device.maxThreadgroupMemoryLength else {
                refuseTileLightStage(state, reason: "the stage's imageblock needs \(tileMemoryNeeded) bytes in a 16×16 tile, the GPU's tile memory holds \(renderInfo.device.maxThreadgroupMemoryLength)")
                return nil
            }
            // Left at 0×0 (auto), Metal sometimes picks a tile whose thread count
            // (dispatchThreadsPerTile covers it one thread per pixel) exceeds this very
            // pipeline's own maxTotalThreadsPerThreadgroup -- seen under ARKit camera
            // capture, where the GPU's tile budget is squeezed by the capture pipeline.
            // Request the largest square tile that fits both the memory budget above and
            // the pipeline's thread budget, so the dispatch below can never overrun it.
            var tileSide = 16
            while tileSide * 2 * (tileSide * 2) <= state.maxTotalThreadsPerThreadgroup,
                  bytesPerSample * max(1, renderInfo.opaqueSampleCount) * (tileSide * 2) * (tileSide * 2)
                  <= renderInfo.device.maxThreadgroupMemoryLength
            {
                tileSide *= 2
            }
            guard tileSide * tileSide <= state.maxTotalThreadsPerThreadgroup else {
                refuseTileLightStage(state, reason: "the smallest 16×16 tile needs \(tileSide * tileSide) threads, the pipeline's budget is \(state.maxTotalThreadsPerThreadgroup)")
                return nil
            }
            descriptor.tileWidth = tileSide
            descriptor.tileHeight = tileSide
            descriptor.imageblockSampleLength = state.imageblockSampleLength
            return state
        #endif
    }

    /// Records that a pass with this pipeline's imageblock cannot run, once.
    static func refuseTileLightStage(_ state: MTLRenderPipelineState, reason: String = "Metal refused the pass with the stage's imageblock") {
        refusedTileLightStates.append(ObjectIdentifier(state))
        Logger.logWarning(message: "Tile light stage: \(reason) (\(state.imageblockSampleLength) bytes per sample, \(renderInfo.opaqueSampleCount) sample(s)); lighting with the quad")
    }

    /// Logs the tile size Metal chose, once per pipeline state.
    static func logTileLightStage(_ state: MTLRenderPipelineState, encoder: MTLRenderCommandEncoder) {
        guard loggedTileLightStage != ObjectIdentifier(state) else { return }
        loggedTileLightStage = ObjectIdentifier(state)
        print("✓ Tile light stage: \(encoder.tileWidth)×\(encoder.tileHeight) tiles, \(state.imageblockSampleLength) bytes per sample, \(renderInfo.opaqueSampleCount) sample(s)")
    }

    // MARK: - Shadow entity cache

    /// Guards one-time subscription setup for the shadow entity cache.
    private nonisolated(unsafe) static var shadowCacheConfigured = false

    /// Registers residency and LOD event subscribers that mark the shadow entity cache dirty.
    /// Called once, lazily, on the first shadow pass invocation.
    private static func ensureShadowCacheConfigured() {
        guard !shadowCacheConfigured else { return }
        shadowCacheConfigured = true
        SystemEventBus.shared.subscribeToResidencyChanges { _ in
            runtimeState.lock.lock()
            runtimeState.shadowCacheDirty = true
            runtimeState.lock.unlock()
        }
        SystemEventBus.shared.subscribeToLODChanges { _ in
            runtimeState.lock.lock()
            runtimeState.shadowCacheDirty = true
            runtimeState.lock.unlock()
        }
    }

    /// Rebuilds the shadow entity candidate list from the current ECS state.
    ///
    /// Only filters by stable properties (component presence). Per-frame culls — isVisible,
    /// scene-channel visibility, distance, cascade frustum — are applied per-cascade in
    /// shadowCasters(for:in:) so this scan runs at most once per dirty event, not every frame.
    private static func rebuildShadowEntityCache() {
        let sceneSnapshot = RenderSceneSnapshot()

        var candidates: [EntityID] = []
        candidates.reserveCapacity(sceneSnapshot.entityCapacity / 4)

        let batchingEnabled = BatchingSystem.shared.isEnabled()
        sceneSnapshot.forEachEntity(with: .drawable) { entity in
            if !entity.traits.isDisjoint(with: [.sceneCamera, .camera, .light, .gizmo]) { return }
            guard let renderComponent = sceneSnapshot.render(of: entity),
                  renderComponent.castsShadow
            else { return }
            // Batch-eligible entities always cast shadows via shadowCasterBatchGroups.
            // Excluding them here prevents O(n_loaded_tiles) individual shadow draw calls.
            // A mesh carrying an occluder shell or fade is out of its batch and casts on its
            // own (the system that adds or removes those components invalidates this cache).
            if batchingEnabled,
               entity.traits.contains(.staticBatch),
               entity.traits.isDisjoint(with: meshOccluderOrFade)
            { return }
            candidates.append(entity.entityId)
        }

        runtimeState.lock.lock()
        runtimeState.shadowEntityCandidates = candidates
        runtimeState.shadowCacheDirty = false
        runtimeState.lock.unlock()
    }

    /// Marks the shadow entity candidate cache dirty so it is rebuilt on the next shadow pass.
    /// Call this after creating or destroying non-streamed renderable entities; streamed entities
    /// are handled automatically via residency events.
    public static func invalidateShadowEntityCache() {
        runtimeState.lock.lock()
        runtimeState.shadowCacheDirty = true
        runtimeState.lock.unlock()
    }

    /// Returns the current shadow entity candidate cache, rebuilding first if dirty.
    /// Internal — exposed for testing via @testable import. Lets tests pin the exact
    /// staleness bug this cache has had before: a non-streaming load that skips
    /// invalidateShadowEntityCache() is silently absent from shadow candidates.
    static func shadowEntityCandidatesForTesting() -> [EntityID] {
        runtimeState.lock.lock()
        let dirty = runtimeState.shadowCacheDirty
        runtimeState.lock.unlock()
        if dirty {
            rebuildShadowEntityCache()
        }
        runtimeState.lock.lock()
        defer { runtimeState.lock.unlock() }
        return runtimeState.shadowEntityCandidates
    }

    private static func shadowCasters(for cascadeIdx: Int, in sceneSnapshot: RenderSceneSnapshot) -> [ShadowCaster] {
        ensureShadowCacheConfigured()
        guard let frustum = shadowFrustum(for: cascadeIdx) else { return [] }

        // Conservative, direction-agnostic pre-reject: a caster farther than the engine's
        // own shadow-distance horizon (maxShadowCastingDistance) from anything this cascade's
        // camera-frustum slice could see cannot matter to this cascade, regardless of light
        // direction — unlike a camera-depth cutoff, this never excludes the far/shallow-angle
        // casters that motivated removing the old per-cascade distance cull, since it is
        // measured from the cascade's own world-space bounding sphere, not the camera.
        let cascadeCenter = shadowSystem.cascadeWorldCenters[cascadeIdx]
        let cascadeReach = shadowSystem.cascadeWorldRadii[cascadeIdx] + RenderPasses.maxShadowCastingDistance

        // Rebuild candidate list if dirty. At most one rebuild per dirty event, shared
        // across all cascade invocations in the same frame.
        runtimeState.lock.lock()
        let dirty = runtimeState.shadowCacheDirty
        runtimeState.lock.unlock()
        if dirty {
            rebuildShadowEntityCache()
        }

        runtimeState.lock.lock()
        let candidates = runtimeState.shadowEntityCandidates
        runtimeState.lock.unlock()

        var result: [ShadowCaster] = []
        result.reserveCapacity(candidates.count / 4)

        // An object too small to be drawn casts a shadow about as small.
        let smallObjectCulling = SmallObjectCulling.forCurrentFrame()
        let batchingEnabled = BatchingSystem.shared.isEnabled()
        let sceneRootMatrix = SceneRootTransform.shared.matrix
        var renderModes = SceneChannelRenderModeMemo()

        for entityId in candidates {
            guard let entity = sceneSnapshot.entity(entityId) else { continue }
            let renderMode = renderModes.mode(of: sceneSnapshot.sceneChannels(of: entity))
            if renderMode == .hidden || renderMode == .wireframe { continue }
            if batchingEnabled {
                // Batch-eligible entities (StaticBatchComponent present) are always drawn
                // via shadowCasterBatchGroups — whether or not the batch rebuild has landed
                // yet.  Skipping them here prevents O(n_loaded_tiles) shadow draw calls that
                // scale with the scene and eventually overflow the GPU command buffer budget.
                // During the brief batch-rebuild window their shadow is absent; this is
                // preferable to the alternative of the app freezing at ~300+ loaded tiles.
                // The exception is a mesh carrying an occluder shell or fade: it stays out of
                // its batch for as long as the component is there, so it casts on its own.
                if entity.traits.contains(.staticBatch),
                   entity.traits.isDisjoint(with: meshOccluderOrFade)
                { continue }
                if BatchingSystem.shared.isBatched(entityId: entityId) { continue }
            }

            guard let components = sceneSnapshot.drawComponents(of: entity),
                  components.render.isVisible
            else { continue }
            let worldTransformComponent = components.world
            let localTransformComponent = components.local

            let (worldMin, worldMax) = worldAABB_MinMax(
                localMin: localTransformComponent.boundingBox.min,
                localMax: localTransformComponent.boundingBox.max,
                worldMatrix: worldTransformComponent.space
            )
            if let smallObjectCulling, smallObjectCulling.culls(worldMin: worldMin, worldMax: worldMax) { continue }
            // Directional-light caster relevance cannot be determined from camera
            // distance or the cascade receiver split — a caster outside a cascade's
            // camera-depth interval can still project a shadow into that interval.
            // The world-space distance reject above stays correct for any light
            // direction; the fitted light-space cascade frustum below is the
            // correctness-preserving cull for what actually lands in the map.
            //
            // cascadeCenter/cascadeReach are in visual-world space (they come from the
            // camera-frustum-derived cascade bounds), while worldMin/worldMax above are
            // scene-local (needed as-is for the frustum test below, since `frustum` is built
            // from a matrix that folds the scene-root transform back in). Fold the root
            // transform into a second, visual-world copy of the bounds just for this check.
            let (visualWorldMin, visualWorldMax) = worldAABB_MinMax(
                localMin: localTransformComponent.boundingBox.min,
                localMax: localTransformComponent.boundingBox.max,
                worldMatrix: simd_mul(sceneRootMatrix, worldTransformComponent.space)
            )
            if shadowEntityBeyondMaxDistance(
                worldMin: visualWorldMin, worldMax: visualWorldMax,
                cameraPosition: cascadeCenter,
                maxDistance: cascadeReach
            ) { continue }
            if isAABBInFrustum(frustum, min: worldMin, max: worldMax) {
                result.append(ShadowCaster(entity: entity, components: components))
            }
        }

        lastShadowCasterCount = result.count
        return result
    }

    private static func shadowCasterBatchGroups(for cascadeIdx: Int) -> [BatchGroup] {
        let groups = BatchingSystem.shared.batchGroups.filter { shouldRenderSceneChannelsOpaque($0.sceneChannels) }
        guard !groups.isEmpty, let frustum = shadowFrustum(for: cascadeIdx) else { return [] }

        return groups.filter {
            isAABBInFrustum(frustum, min: $0.boundingBox.min, max: $0.boundingBox.max)
        }
    }

    private static func spotShadowCasters(in sceneSnapshot: RenderSceneSnapshot) -> [ShadowCaster] {
        ensureShadowCacheConfigured()
        guard spotShadowState.isActive,
              let shadowLight = spotShadowState.light,
              let frustum = spotShadowState.frustum
        else { return [] }

        runtimeState.lock.lock()
        let dirty = runtimeState.shadowCacheDirty
        runtimeState.lock.unlock()
        if dirty {
            rebuildShadowEntityCache()
        }

        runtimeState.lock.lock()
        let candidates = runtimeState.shadowEntityCandidates
        runtimeState.lock.unlock()

        let lightPosition = shadowLight.light.position
        let maxDistance = max(shadowLight.light.attenuation.w, minimumSpotShadowDistance)
        let smallObjectCulling = SmallObjectCulling.forCurrentFrame()
        var result: [ShadowCaster] = []
        result.reserveCapacity(candidates.count / 4)

        let batchingEnabled = BatchingSystem.shared.isEnabled()
        var renderModes = SceneChannelRenderModeMemo()

        for entityId in candidates {
            guard let entity = sceneSnapshot.entity(entityId) else { continue }
            let renderMode = renderModes.mode(of: sceneSnapshot.sceneChannels(of: entity))
            if renderMode == .hidden || renderMode == .wireframe { continue }
            if batchingEnabled {
                if entity.traits.contains(.staticBatch) { continue }
                if BatchingSystem.shared.isBatched(entityId: entityId) { continue }
            }

            guard let components = sceneSnapshot.drawComponents(of: entity),
                  components.render.isVisible
            else { continue }

            let (worldMin, worldMax) = worldAABB_MinMax(
                localMin: components.local.boundingBox.min,
                localMax: components.local.boundingBox.max,
                worldMatrix: components.world.space
            )
            if let smallObjectCulling, smallObjectCulling.culls(worldMin: worldMin, worldMax: worldMax) { continue }
            if shadowEntityBeyondMaxDistance(
                worldMin: worldMin,
                worldMax: worldMax,
                cameraPosition: lightPosition,
                maxDistance: maxDistance
            ) { continue }
            if isAABBInFrustum(frustum, min: worldMin, max: worldMax) {
                result.append(ShadowCaster(entity: entity, components: components))
            }
        }

        return result
    }

    private static func pointShadowCasters(in sceneSnapshot: RenderSceneSnapshot) -> [ShadowCaster] {
        ensureShadowCacheConfigured()
        guard pointShadowState.isActive,
              let shadowLight = pointShadowState.light
        else { return [] }

        runtimeState.lock.lock()
        let dirty = runtimeState.shadowCacheDirty
        runtimeState.lock.unlock()
        if dirty {
            rebuildShadowEntityCache()
        }

        runtimeState.lock.lock()
        let candidates = runtimeState.shadowEntityCandidates
        runtimeState.lock.unlock()

        let lightPosition = shadowLight.light.position
        let maxDistance = max(shadowLight.light.radius, minimumPointShadowDistance)
        let smallObjectCulling = SmallObjectCulling.forCurrentFrame()
        var result: [ShadowCaster] = []
        result.reserveCapacity(candidates.count / 4)

        let batchingEnabled = BatchingSystem.shared.isEnabled()
        var renderModes = SceneChannelRenderModeMemo()

        for entityId in candidates {
            if entityId == shadowLight.entityId { continue }
            guard let entity = sceneSnapshot.entity(entityId) else { continue }
            let renderMode = renderModes.mode(of: sceneSnapshot.sceneChannels(of: entity))
            if renderMode == .hidden || renderMode == .wireframe { continue }
            if batchingEnabled {
                if entity.traits.contains(.staticBatch) { continue }
                if BatchingSystem.shared.isBatched(entityId: entityId) { continue }
            }

            guard let components = sceneSnapshot.drawComponents(of: entity),
                  components.render.isVisible
            else { continue }

            let (worldMin, worldMax) = worldAABB_MinMax(
                localMin: components.local.boundingBox.min,
                localMax: components.local.boundingBox.max,
                worldMatrix: components.world.space
            )
            if let smallObjectCulling, smallObjectCulling.culls(worldMin: worldMin, worldMax: worldMax) { continue }
            if shadowEntityBeyondMaxDistance(
                worldMin: worldMin,
                worldMax: worldMax,
                cameraPosition: lightPosition,
                maxDistance: maxDistance
            ) { continue }

            result.append(ShadowCaster(entity: entity, components: components))
        }

        return result
    }

    private static func pointShadowCasterBatchGroups() -> [BatchGroup] {
        let groups = BatchingSystem.shared.batchGroups.filter { shouldRenderSceneChannelsOpaque($0.sceneChannels) }
        guard !groups.isEmpty,
              pointShadowState.isActive
        else { return [] }

        let maxDistance = max(pointShadowState.farDistance, minimumPointShadowDistance)
        let lightPosition = pointShadowState.light?.light.position ?? .zero
        return groups.filter {
            !shadowEntityBeyondMaxDistance(
                worldMin: $0.boundingBox.min,
                worldMax: $0.boundingBox.max,
                cameraPosition: lightPosition,
                maxDistance: maxDistance
            )
        }
    }

    private static func spotShadowCasterBatchGroups() -> [BatchGroup] {
        let groups = BatchingSystem.shared.batchGroups.filter { shouldRenderSceneChannelsOpaque($0.sceneChannels) }
        guard !groups.isEmpty,
              spotShadowState.isActive,
              let frustum = spotShadowState.frustum
        else { return [] }

        return groups.filter {
            isAABBInFrustum(frustum, min: $0.boundingBox.min, max: $0.boundingBox.max)
        }
    }

    /// Per-frame cached cluster-level visibility.  Both batch render passes (shadow +
    /// model) call this; the result is computed once and reused for the same frame index.
    private static func visibleBatchGroupsSnapshot() -> [BatchGroup] {
        let frame = cullFrameIndex

        runtimeState.lock.lock()
        if runtimeState.visibleBatchGroupsFrame == frame {
            let cached = runtimeState.visibleBatchGroupsCache
            runtimeState.lock.unlock()
            return cached
        }
        runtimeState.lock.unlock()

        let computed = collectVisibleBatchGroupsDirect()

        runtimeState.lock.lock()
        runtimeState.visibleBatchGroupsFrame = frame
        runtimeState.visibleBatchGroupsCache = computed
        runtimeState.lock.unlock()
        return computed
    }

    /// The parameter block of `material` for a draw of the opaque pass: what the material
    /// says, before anything the entity adds to it (the opacity of a ghost channel, a
    /// dither, a debug colour). An instanced draw sends exactly this, so a value added to
    /// `MaterialParametersUniform` and filled here reaches both ways of drawing; add it to
    /// `MeshListDescription` too, which decides whether two materials are the same.
    /// (`RenderInstanceKeyTests` fails until it is.)
    @inline(__always)
    static func opaqueMaterialParameters(of material: borrowing Material) -> MaterialParametersUniform {
        var materialParameters = MaterialParametersUniform()
        materialParameters.specular = material.specular
        materialParameters.specularTint = material.specularTint
        materialParameters.subsurface = material.subsurface
        materialParameters.anisotropic = material.anisotropic
        materialParameters.sheen = material.sheen
        materialParameters.sheenTint = material.sheenTint
        materialParameters.clearCoat = material.clearCoat
        materialParameters.clearCoatGloss = material.clearCoatGloss
        materialParameters.baseColor = material.baseColorValue
        materialParameters.roughness = material.roughnessValue
        materialParameters.metallic = material.metallicValue
        materialParameters.ior = material.ior
        materialParameters.edgeTint = material.edgeTint
        materialParameters.alphaCutoff = material.alphaCutoff
        materialParameters.alphaMode = Int32(material.alphaMode.rawValue)
        materialParameters.interactWithLight = material.interactWithLight
        materialParameters.emmissive = material.emissiveValue
        applyMaterialTextureState(material: material, materialParameters: &materialParameters)
        return materialParameters
    }

    @inline(__always)
    private static func applyMaterialTextureState(
        material: borrowing Material,
        materialParameters: inout MaterialParametersUniform
    ) {
        // Read apart: `&&` would capture the borrowed material in its closure.
        let hasHeightMap = material.hasHeightMap
        let heightEnabled = material.heightEnabled
        materialParameters.hasTexture = simd_int4(
            Int32(material.hasBaseMap ? 1 : 0),
            Int32(material.hasRoughMap ? 1 : 0),
            Int32(material.hasMetalMap ? 1 : 0),
            Int32((hasHeightMap && heightEnabled) ? 1 : 0)
        )
        materialParameters.textureChannels = simd_int4(
            Int32(material.roughnessChannel.rawValue),
            Int32(material.metallicChannel.rawValue),
            0,
            0
        )
        materialParameters.heightScale = material.heightScale
        materialParameters.heightMidlevel = material.heightMidlevel
        materialParameters.heightRemapMin = material.heightRemapMin
        materialParameters.heightRemapMax = material.heightRemapMax
        materialParameters.normalScale = material.normalScale
        materialParameters.hasEmissiveTexture = material.hasEmissiveMap ? 1 : 0
        materialParameters.transmission = material.transmission
    }

    /// Builds the GPU-side POM quality uniform from the current global `POMQualitySettings`
    /// (a renderer-level setting, not per-material — see docs on `setPOMQuality`).
    @inline(__always)
    private static func currentPOMQualityUniform() -> POMQualityUniform {
        let settings = getPOMQuality()
        var uniform = POMQualityUniform()
        uniform.minSteps = settings.minSteps
        uniform.maxSteps = settings.maxSteps
        uniform.maxDistance = settings.maxDistance
        uniform.fadeStartDistance = settings.fadeStartDistance
        return uniform
    }

    @inline(__always)
    private static func applyLODDebugColorOverride(
        entityId: EntityID? = nil,
        batchGroup: BatchGroup? = nil,
        materialParameters: inout MaterialParametersUniform
    ) {
        guard SpatialDebugVisualization.shared.colorRenderablesByLOD else { return }

        let lodIndex: Int?
        if let entityId,
           let lod = scene.get(component: LODComponent.self, for: entityId)
        {
            // Non-batched path: entity-level LOD — read live currentLOD.
            lodIndex = lod.currentLOD
        } else if let entityId,
                  let tag = scene.get(component: TileLODTagComponent.self, for: entityId)
        {
            // Non-batched path: per-tile LOD / HLOD child mesh.
            lodIndex = tag.levelIndex
        } else if let batchGroup, batchGroup.isLODBatch {
            // Batched path: only color batches that actually contain LOD entities.
            // Non-LOD batches also have _LOD0 in their key but should not be tinted.
            lodIndex = extractLODIndex(from: batchGroup.batchKey)
        } else {
            lodIndex = nil
        }

        guard let lodIndex else { return }

        let color = lodDebugColor(for: lodIndex)
        materialParameters.baseColor = simd_float4(color.x, color.y, color.z, materialParameters.baseColor.w)
        materialParameters.hasTexture.x = 0
    }

    @inline(__always)
    private static func applyStreamingTierDebugColorOverride(
        entityId: EntityID? = nil,
        batchMaterial: Material? = nil,
        materialParameters: inout MaterialParametersUniform
    ) {
        guard SpatialDebugVisualization.shared.colorRenderablesByStreamingTier else { return }

        let streamingLevel: TextureStreamingLevel
        let inFlight: Bool

        if let entityId {
            guard let render = scene.get(component: RenderComponent.self, for: entityId),
                  let material = render.mesh.first?.submeshes.first?.material
            else { return }
            streamingLevel = material.baseColorStreamingLevel
            inFlight = TextureStreamingSystem.shared.isStreaming(entityId: entityId)
        } else if let batchMaterial {
            streamingLevel = batchMaterial.baseColorStreamingLevel
            inFlight = false
        } else {
            return
        }

        let color: simd_float3
        if inFlight {
            color = streamingTierDebugColors[3]
        } else {
            switch streamingLevel {
            case .full: color = streamingTierDebugColors[0]
            case .capped: color = streamingTierDebugColors[1]
            case .minimum: color = streamingTierDebugColors[2]
            }
        }

        materialParameters.baseColor = simd_float4(color.x, color.y, color.z, materialParameters.baseColor.w)
        materialParameters.hasTexture.x = 0
    }

    /// loadAction controls whether this draw clears the target (grid used as the sole background)
    /// or loads over whatever a prior pass already wrote (grid overlaid on top of the sky pass).
    private static func encodeGridPass(_ commandBuffer: MTLCommandBuffer, loadAction: MTLLoadAction) {
        guard let gridPipeline = PipelineManager.shared.renderPipelinesByType[.grid] else {
            handleError(.pipelineStateNulled, "gridPipeline is nil")
            return
        }

        if gridPipeline.success == false {
            handleError(.pipelineStateNulled, gridPipeline.name!)
            return
        }

        // update uniforms
        var gridUniforms = Uniforms()

        guard let camera = CameraSystem.shared.activeCamera, let cameraComponent = scene.get(component: CameraComponent.self, for: camera) else {
            handleError(.noActiveCamera)
            return
        }

        // viewMatrix (inverted) and projectionMatrix (inverted) are used by the vertex shader
        // to unproject NDC corners into world-space rays for the infinite grid.
        let invView = cameraComponent.viewSpace.inverse
        gridUniforms.viewMatrix = invView
        gridUniforms.projectionMatrix = renderInfo.perspectiveSpace.inverse

        // modelViewMatrix repurposed: stores the forward P*V matrix so the fragment shader
        // can compute correct clip-space depth regardless of Z convention.
        gridUniforms.modelViewMatrix = simd_mul(renderInfo.perspectiveSpace, cameraComponent.viewSpace)

        if let gridUniformBuffer = bufferResources.gridUniforms {
            gridUniformBuffer.contents().copyMemory(
                from: &gridUniforms, byteCount: MemoryLayout<Uniforms>.stride
            )
        } else {
            handleError(.bufferAllocationFailed, bufferResources.gridUniforms!.label!)
            return
        }

        // create the encoder

        guard let encoderDescriptor = renderInfo.environmentRenderPassDescriptor else {
            handleError(.renderPassCreationFailed, "Environment render pass descriptor not initialized")
            return
        }
        encoderDescriptor.colorAttachments[0].clearColor = mtkBackgroundColor
        encoderDescriptor.colorAttachments[0].storeAction = MTLStoreAction.store
        encoderDescriptor.colorAttachments[0].loadAction = loadAction

        GPUPassTiming.shared.attach(encoderDescriptor, "Grid")
        guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: encoderDescriptor)
        else {
            handleError(.renderPassCreationFailed, "Grid Pass")
            return
        }

        defer {
            // Make sure no matter what we end the encoding at the end of the function
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }

        renderEncoder.label = "Grid Pass"
        applyXRFoveationViewport(renderEncoder)

        renderEncoder.pushDebugGroup("Grid Pass")

        renderEncoder.setRenderPipelineState(gridPipeline.pipelineState!)
        renderEncoder.setDepthStencilState(gridPipeline.depthState)

        // send the uniforms
        renderEncoder.setVertexBuffer(
            bufferResources.gridVertexBuffer, offset: 0, index: Int(gridPassPositionIndex.rawValue)
        )

        renderEncoder.setVertexBuffer(
            bufferResources.gridUniforms, offset: 0, index: Int(gridPassUniformIndex.rawValue)
        )

        renderEncoder.setFragmentBuffer(
            bufferResources.gridUniforms, offset: 0, index: Int(gridPassUniformIndex.rawValue)
        )

        // send buffer data

        renderEncoder.drawPrimitivesTracked(type: MTLPrimitiveType.triangle, vertexStart: 0, vertexCount: 6)

        renderEncoder.updateFence(renderInfo.fence, after: .fragment)
    }

    public static let gridExecution: RenderPassExecution = { commandBuffer in
        encodeGridPass(commandBuffer, loadAction: .clear)
    }

    public static let skyExecution: RenderPassExecution = { commandBuffer in
        guard let skyPipeline = PipelineManager.shared.renderPipelinesByType[.sky] else {
            handleError(.pipelineStateNulled, "skyPipeline is nil")
            return
        }

        if skyPipeline.success == false {
            handleError(.pipelineStateNulled, skyPipeline.name!)
            return
        }

        guard let camera = CameraSystem.shared.activeCamera, let cameraComponent = scene.get(component: CameraComponent.self, for: camera) else {
            handleError(.noActiveCamera)
            return
        }

        // update uniforms
        var skyUniforms = SkyUniforms()

        let viewMatrix = SceneRootTransform.shared.effectiveViewMatrix(cameraComponent.viewSpace)
        skyUniforms.invViewMatrix = viewMatrix.inverse
        skyUniforms.invProjectionMatrix = renderInfo.perspectiveSpace.inverse
        skyUniforms.cameraPosition = shadingCameraPosition(cameraComponent)

        let sunParameters = getDirectionalLightParameters()
        skyUniforms.sunDirection = sunParameters.direction
        skyUniforms.sunColor = sunParameters.color
        skyUniforms.sunIntensity = sunParameters.intensity

        if let skyUniformBuffer = bufferResources.skyUniforms {
            skyUniformBuffer.contents().copyMemory(
                from: &skyUniforms, byteCount: MemoryLayout<SkyUniforms>.stride
            )
        } else {
            handleError(.bufferAllocationFailed, bufferResources.skyUniforms!.label!)
            return
        }

        // create the encoder

        guard let encoderDescriptor = renderInfo.environmentRenderPassDescriptor else {
            handleError(.renderPassCreationFailed, "Environment render pass descriptor not initialized")
            return
        }
        encoderDescriptor.colorAttachments[0].clearColor = mtkBackgroundColor
        encoderDescriptor.colorAttachments[0].storeAction = MTLStoreAction.store
        encoderDescriptor.colorAttachments[0].loadAction = MTLLoadAction.clear

        GPUPassTiming.shared.attach(encoderDescriptor, "Sky")
        guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: encoderDescriptor)
        else {
            handleError(.renderPassCreationFailed, "Sky Pass")
            return
        }

        defer {
            // Make sure no matter what we end the encoding at the end of the function
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }

        renderEncoder.label = "Sky Pass"
        applyXRFoveationViewport(renderEncoder)

        renderEncoder.pushDebugGroup("Sky Pass")

        renderEncoder.setRenderPipelineState(skyPipeline.pipelineState!)
        renderEncoder.setDepthStencilState(skyPipeline.depthState)

        // send the uniforms
        renderEncoder.setVertexBuffer(
            bufferResources.skyVertexBuffer, offset: 0, index: Int(skyPassPositionIndex.rawValue)
        )

        renderEncoder.setVertexBuffer(
            bufferResources.skyUniforms, offset: 0, index: Int(skyPassUniformIndex.rawValue)
        )

        renderEncoder.setFragmentBuffer(
            bufferResources.skyUniforms, offset: 0, index: Int(skyPassUniformIndex.rawValue)
        )

        renderEncoder.drawPrimitivesTracked(type: MTLPrimitiveType.triangle, vertexStart: 0, vertexCount: 6)

        renderEncoder.updateFence(renderInfo.fence, after: .fragment)
    }

    /// Sky pass followed by the grid overlaid on top (loaded, not cleared), so the reference grid
    /// reads over the sky's flat ground fill the same way Unity's Scene view overlays its grid on
    /// top of the sky/horizon background.
    public static let skyGridExecution: RenderPassExecution = { commandBuffer in
        skyExecution(commandBuffer)
        encodeGridPass(commandBuffer, loadAction: .load)
    }

    public static let executeEnvironmentPass: RenderPassExecution = { commandBuffer in
        guard let environmentPipeline = PipelineManager.shared.renderPipelinesByType[.environment] else {
            handleError(.pipelineStateNulled, "environmentPipeline is nil")
            return
        }

        if environmentPipeline.success == false {
            handleError(.pipelineStateNulled, environmentPipeline.name!)
            return
        }

        guard let camera = CameraSystem.shared.activeCamera, let cameraComponent = scene.get(component: CameraComponent.self, for: camera) else {
            handleError(.noActiveCamera)
            return
        }

        guard let encoderDescriptor = renderInfo.environmentRenderPassDescriptor else {
            handleError(.renderPassCreationFailed, "Environment render pass descriptor not initialized")
            return
        }

        encoderDescriptor.colorAttachments[0].clearColor = MTLClearColorMake(0.0, 0.0, 0.0, 1)
        encoderDescriptor.colorAttachments[0].storeAction = MTLStoreAction.store
        encoderDescriptor.colorAttachments[0].loadAction = MTLLoadAction.clear

        GPUPassTiming.shared.attach(encoderDescriptor, "Environment")
        guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: encoderDescriptor)
        else {
            handleError(.renderPassCreationFailed, "Environment Pass")
            return
        }

        defer {
            // Make sure no matter what we end the encoding at the end of the function
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }

        renderEncoder.label = "Environment Pass"
        applyXRFoveationViewport(renderEncoder)

        renderEncoder.pushDebugGroup("Environment Pass")

        renderEncoder.setCullMode(.back)

        renderEncoder.setFrontFacing(.clockwise)

        renderEncoder.setRenderPipelineState(environmentPipeline.pipelineState!)

        var environmentConstants = EnvironmentConstants()
        environmentConstants.modelMatrix = matrix4x4Identity()
        environmentConstants.environmentRotation = matrix4x4Identity()
        environmentConstants.projectionMatrix = renderInfo.perspectiveSpace
        environmentConstants.viewMatrix = cameraComponent.viewSpace

        // remove the translational part of the view matrix to make the environment stay "infinitely" far away
        environmentConstants.viewMatrix.columns.3 = simd_float4(0.0, 0.0, 0.0, 1.0)

        //    let viewports = drawable.views.map { $0.textureMap.viewport }
        //
        //    renderEncoder.setViewports(viewports)
        //
        //    if drawable.views.count > 1 {
        //        var viewMappings = (0..<drawable.views.count).map {
        //            MTLVertexAmplificationViewMapping(viewportArrayIndexOffset: UInt32($0),
        //                                              renderTargetArrayIndexOffset: UInt32($0))
        //        }
        //        renderEncoder.setVertexAmplificationCount(viewports.count, viewMappings: &viewMappings)
        //    }
        //
        for (index, element) in environmentMesh.vertexDescriptor.layouts.enumerated() {
            guard let layout = element as? MDLVertexBufferLayout else {
                return
            }

            if layout.stride != 0 {
                let buffer = environmentMesh.vertexBuffers[index]
                renderEncoder.setVertexBuffer(buffer.buffer, offset: buffer.offset, index: index)
            }
        }

        renderEncoder.setVertexBytes(
            &environmentConstants, length: MemoryLayout<EnvironmentConstants>.stride,
            index: Int(envPassConstantIndex.rawValue)
        )

        var environmentRotationAngle = envRotationAngle
        renderEncoder.setVertexBytes(
            &environmentRotationAngle, length: MemoryLayout<Float>.stride,
            index: Int(envPassRotationAngleIndex.rawValue)
        )

        renderEncoder.setFragmentTexture(textureResources.environmentTexture, index: 0)

        for submesh in environmentMesh.submeshes {
            renderEncoder.drawIndexedPrimitivesTracked(
                type: submesh.primitiveType,
                indexCount: submesh.indexCount,
                indexType: submesh.indexType,
                indexBuffer: submesh.indexBuffer.buffer,
                indexBufferOffset: submesh.indexBuffer.offset
            )
        }
    }

    public static let shadowExecution: RenderPassExecution = { commandBuffer in
        // XR: shadow map is shared; only render cascades on eye 0.
        if renderInfo.isXRStereoMode, renderInfo.currentEye > 0 { return }

        guard let shadowPipeline = PipelineManager.shared.renderPipelinesByType[.shadow] else {
            handleError(.pipelineStateNulled, "shadowPipeline is nil")
            return
        }
        if shadowPipeline.success == false {
            handleError(.pipelineStateNulled, shadowPipeline.name!)
            return
        }

        shadowSystem.updateCascades()
        guard shadowSystem.isActive else { return }
        guard !renderInfo.csmRenderPassDescriptors.isEmpty else { return }

        guard let camera = CameraSystem.shared.activeCamera,
              let cameraComponent = scene.get(component: CameraComponent.self, for: camera)
        else {
            handleError(.noActiveCamera)
            return
        }

        let viewMatrix = SceneRootTransform.shared.effectiveViewMatrix(cameraComponent.viewSpace)
        // What every draw of the pass shares, read once.
        let sceneSnapshot = RenderSceneSnapshot()
        let cameraPosition = shadingCameraPosition(cameraComponent)
        let projectionMatrix = renderInfo.perspectiveSpace

        // The casters whose vertices are not their own (no skeleton, no deformation) are
        // gathered per cascade and encoded together, one draw for all those that share
        // their meshes.
        let instancedPipeline = instancedPipeline(.shadowInstanced, beside: shadowPipeline)
        let instanceKeyGeneration = instancedPipeline == nil ? 0 : RenderInstanceKeyTable.shared.beginPass()
        var instancedDraws = takeInstancedDrawList(\.shadowInstancedDraws)
        defer { putBackInstancedDrawList(&instancedDraws, \.shadowInstancedDraws) }
        var instancedCounts = InstancedDrawCounts()
        defer { lastShadowInstancedDrawCounts = instancedCounts }

        // Render each cascade into its own depth array slice.
        for cascadeIdx in 0 ..< csmCascadeCount {
            guard cascadeIdx < renderInfo.csmRenderPassDescriptors.count else { break }
            let descriptor = renderInfo.csmRenderPassDescriptors[cascadeIdx]
            descriptor.depthAttachment.loadAction = .clear
            descriptor.depthAttachment.storeAction = .store
            descriptor.depthAttachment.clearDepth = 1.0

            GPUPassTiming.shared.attach(descriptor, "Shadows")
            guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
                handleError(.renderPassCreationFailed, "Shadow Cascade \(cascadeIdx)")
                continue
            }

            renderEncoder.label = "Shadow Cascade \(cascadeIdx)"
            renderEncoder.pushDebugGroup("Shadow Cascade \(cascadeIdx)")
            renderEncoder.setRenderPipelineState(shadowPipeline.pipelineState!)
            renderEncoder.setDepthStencilState(shadowPipeline.depthState!)
            renderEncoder.waitForFence(renderInfo.fence, before: .vertex)
            renderEncoder.setDepthBias(0.0015, slopeScale: 0.75, clamp: 0.02)
            renderEncoder.setViewport(
                MTLViewport(originX: 0, originY: 0,
                            width: Double(shadowResolution.x), height: Double(shadowResolution.y),
                            znear: 0, zfar: 1)
            )

            var effectiveLightMatrix = SceneRootTransform.shared.effectiveLightMatrix(
                shadowSystem.cascadeLightSpaceMatrices[cascadeIdx]
            )
            renderEncoder.setVertexBytes(
                &effectiveLightMatrix, length: MemoryLayout<simd_float4x4>.stride,
                index: Int(shadowPassLightMatrixUniform.rawValue)
            )

            for caster in shadowCasters(for: cascadeIdx, in: sceneSnapshot) {
                let transformComponent = caster.components.world
                let deformation = sceneSnapshot.deformation(of: caster.entity)
                let hasSkeleton = caster.entity.traits.contains(.skeleton)

                if instancedPipeline != nil, deformation == nil, !hasSkeleton {
                    let keyID = instanceKeyID(of: caster.components.render, generation: instanceKeyGeneration)
                    if keyID >= 0 {
                        instancedDraws.add(keyID: keyID, component: caster.components.render, space: transformComponent.space)
                        continue
                    }
                }

                for mesh in caster.components.render.mesh {
                    var modelUniforms = Uniforms()
                    var modelMatrix = simd_mul(transformComponent.space, mesh.localSpace)
                    let modelViewMatrix = simd_mul(viewMatrix, modelMatrix)
                    let upperModelMatrix = matrix3x3_upper_left(modelMatrix)
                    let normalMatrix = upperModelMatrix.inverse.transpose

                    modelUniforms.modelViewMatrix = modelViewMatrix
                    modelUniforms.normalMatrix = normalMatrix
                    modelUniforms.viewMatrix = viewMatrix
                    modelUniforms.modelMatrix = modelMatrix
                    modelUniforms.cameraPosition = cameraPosition
                    modelUniforms.projectionMatrix = projectionMatrix

                    renderEncoder.setVertexBytes(
                        &modelUniforms, length: MemoryLayout<Uniforms>.stride,
                        index: Int(shadowPassModelUniform.rawValue)
                    )
                    renderEncoder.bindShadowVertexStreams(mesh: mesh, deformation: deformation, hasSkeleton: hasSkeleton)

                    // Glass casts no shadow: the light crosses it.
                    for subMesh in mesh.submeshes where subMesh.material?.transmitsLight != true {
                        renderEncoder.drawIndexedPrimitivesTracked(
                            type: subMesh.primitiveType,
                            indexCount: subMesh.indexCount,
                            indexType: subMesh.indexType,
                            indexBuffer: subMesh.indexBuffer,
                            indexBufferOffset: subMesh.indexBufferOffset,
                            category: .shadow
                        )
                    }
                }
            }

            if let instancedPipeline {
                let counts = encodeInstancedShadowDraws(
                    &instancedDraws,
                    pipeline: instancedPipeline,
                    renderEncoder: renderEncoder,
                    commandBuffer: commandBuffer
                )
                instancedCounts.groups += counts.groups
                instancedCounts.instances += counts.instances
                instancedCounts.draws += counts.draws
                instancedDraws.removeAll()
            }

            renderEncoder.updateFence(renderInfo.fence, after: .fragment)
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }
    }

    public static let batchedShadowExecution: RenderPassExecution = { commandBuffer in
        guard BatchingSystem.shared.isEnabled() else { return }

        // XR: shadow map shared; skip on eye 1.
        if renderInfo.isXRStereoMode, renderInfo.currentEye > 0 { return }

        guard let shadowPipeline = PipelineManager.shared.renderPipelinesByType[.shadow] else {
            handleError(.pipelineStateNulled, "shadowPipeline is nil")
            return
        }
        if shadowPipeline.success == false {
            handleError(.pipelineStateNulled, shadowPipeline.name!)
            return
        }

        // Cascades were already computed by shadowExecution.
        guard shadowSystem.isActive else { return }
        guard !renderInfo.csmRenderPassDescriptors.isEmpty else { return }

        guard let camera = CameraSystem.shared.activeCamera,
              let cameraComponent = scene.get(component: CameraComponent.self, for: camera)
        else {
            handleError(.noActiveCamera)
            return
        }

        let viewMatrix = SceneRootTransform.shared.effectiveViewMatrix(cameraComponent.viewSpace)
        var batchUniforms = Uniforms()
        batchUniforms.modelMatrix = matrix_identity_float4x4
        batchUniforms.viewMatrix = viewMatrix
        batchUniforms.modelViewMatrix = viewMatrix
        batchUniforms.normalMatrix = matrix_identity_float3x3
        batchUniforms.cameraPosition = shadingCameraPosition(cameraComponent)
        batchUniforms.projectionMatrix = renderInfo.perspectiveSpace

        for cascadeIdx in 0 ..< csmCascadeCount {
            guard cascadeIdx < renderInfo.csmRenderPassDescriptors.count else { break }

            // Batched geometry adds into the existing cascade depth slice (already written by shadowExecution).
            let descriptor = renderInfo.csmRenderPassDescriptors[cascadeIdx]
            descriptor.depthAttachment.loadAction = .load

            GPUPassTiming.shared.attach(descriptor, "Shadows")
            guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
                handleError(.renderPassCreationFailed, "Batched Shadow Cascade \(cascadeIdx)")
                continue
            }

            renderEncoder.label = "Batched Shadow Cascade \(cascadeIdx)"
            renderEncoder.pushDebugGroup("Batched Shadow Cascade \(cascadeIdx)")
            renderEncoder.setRenderPipelineState(shadowPipeline.pipelineState!)
            renderEncoder.setDepthStencilState(shadowPipeline.depthState!)
            renderEncoder.waitForFence(renderInfo.fence, before: .vertex)
            renderEncoder.setDepthBias(0.0015, slopeScale: 0.75, clamp: 0.02)
            renderEncoder.setViewport(
                MTLViewport(originX: 0, originY: 0,
                            width: Double(shadowResolution.x), height: Double(shadowResolution.y),
                            znear: 0, zfar: 1)
            )

            var effectiveLightMatrix = SceneRootTransform.shared.effectiveLightMatrix(
                shadowSystem.cascadeLightSpaceMatrices[cascadeIdx]
            )
            renderEncoder.setVertexBytes(
                &effectiveLightMatrix, length: MemoryLayout<simd_float4x4>.stride,
                index: Int(shadowPassLightMatrixUniform.rawValue)
            )

            let shadowBatchGroups = shadowCasterBatchGroups(for: cascadeIdx)
            for batchGroup in shadowBatchGroups {
                guard let positionBuffer = batchGroup.positionBuffer,
                      let indexBuffer = batchGroup.indexBuffer
                else { continue }

                renderEncoder.setVertexBytes(&batchUniforms, length: MemoryLayout<Uniforms>.stride, index: Int(shadowPassModelUniform.rawValue))
                renderEncoder.setVertexBuffer(positionBuffer, offset: 0, index: Int(shadowPassModelPositionIndex.rawValue))

                var hasArmature = false
                renderEncoder.setVertexBytes(&hasArmature, length: MemoryLayout<Bool>.stride, index: Int(shadowPassHasArmature.rawValue))
                renderEncoder.setVertexBuffer(positionBuffer, offset: 0, index: Int(shadowPassJointIdIndex.rawValue))
                renderEncoder.setVertexBuffer(positionBuffer, offset: 0, index: Int(shadowPassJointWeightsIndex.rawValue))
                var identity = matrix_identity_float4x4
                renderEncoder.setVertexBytes(&identity, length: MemoryLayout<simd_float4x4>.stride, index: Int(shadowPassJointTransformIndex.rawValue))

                renderEncoder.drawIndexedPrimitivesTracked(
                    type: .triangle,
                    indexCount: batchGroup.indexCount,
                    indexType: .uint32,
                    indexBuffer: indexBuffer,
                    indexBufferOffset: 0,
                    category: .shadow,
                    batched: true
                )
            }

            renderEncoder.updateFence(renderInfo.fence, after: .fragment)
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }
    }

    public static let spotShadowExecution: RenderPassExecution = { commandBuffer in
        if renderInfo.isXRStereoMode, renderInfo.currentEye > 0 { return }

        spotShadowState.update()
        guard spotShadowState.isActive else { return }

        guard let shadowPipeline = PipelineManager.shared.renderPipelinesByType[.shadow] else {
            handleError(.pipelineStateNulled, "shadowPipeline is nil")
            return
        }
        if shadowPipeline.success == false {
            handleError(.pipelineStateNulled, shadowPipeline.name!)
            return
        }

        guard let descriptor = renderInfo.spotShadowRenderPassDescriptor else {
            handleError(.renderPassCreationFailed, "Spot Shadow descriptor not initialized")
            return
        }
        descriptor.depthAttachment.loadAction = .clear
        descriptor.depthAttachment.storeAction = .store
        descriptor.depthAttachment.clearDepth = 1.0

        guard let camera = CameraSystem.shared.activeCamera,
              let cameraComponent = scene.get(component: CameraComponent.self, for: camera)
        else {
            handleError(.noActiveCamera)
            return
        }

        GPUPassTiming.shared.attach(descriptor, "SpotShadow")
        guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
            handleError(.renderPassCreationFailed, "Spot Shadow")
            return
        }

        renderEncoder.label = "Spot Shadow"
        renderEncoder.pushDebugGroup("Spot Shadow")
        renderEncoder.setRenderPipelineState(shadowPipeline.pipelineState!)
        renderEncoder.setDepthStencilState(shadowPipeline.depthState!)
        renderEncoder.waitForFence(renderInfo.fence, before: .vertex)
        renderEncoder.setDepthBias(0.0015, slopeScale: 0.75, clamp: 0.02)
        renderEncoder.setViewport(
            MTLViewport(originX: 0, originY: 0,
                        width: Double(shadowResolution.x), height: Double(shadowResolution.y),
                        znear: 0, zfar: 1)
        )

        var effectiveLightMatrix = SceneRootTransform.shared.effectiveLightMatrix(spotShadowState.lightSpaceMatrix)
        renderEncoder.setVertexBytes(
            &effectiveLightMatrix,
            length: MemoryLayout<simd_float4x4>.stride,
            index: Int(shadowPassLightMatrixUniform.rawValue)
        )

        let viewMatrix = SceneRootTransform.shared.effectiveViewMatrix(cameraComponent.viewSpace)
        // What every draw of the pass shares, read once.
        let sceneSnapshot = RenderSceneSnapshot()
        let cameraPosition = shadingCameraPosition(cameraComponent)
        let projectionMatrix = renderInfo.perspectiveSpace
        for caster in spotShadowCasters(in: sceneSnapshot) {
            let transformComponent = caster.components.world
            let deformation = sceneSnapshot.deformation(of: caster.entity)
            let hasSkeleton = caster.entity.traits.contains(.skeleton)

            for mesh in caster.components.render.mesh {
                var modelUniforms = Uniforms()
                let modelMatrix = simd_mul(transformComponent.space, mesh.localSpace)
                modelUniforms.modelViewMatrix = simd_mul(viewMatrix, modelMatrix)
                modelUniforms.normalMatrix = matrix3x3_upper_left(modelMatrix).inverse.transpose
                modelUniforms.viewMatrix = viewMatrix
                modelUniforms.modelMatrix = modelMatrix
                modelUniforms.cameraPosition = cameraPosition
                modelUniforms.projectionMatrix = projectionMatrix

                renderEncoder.setVertexBytes(&modelUniforms, length: MemoryLayout<Uniforms>.stride, index: Int(shadowPassModelUniform.rawValue))
                renderEncoder.bindShadowVertexStreams(mesh: mesh, deformation: deformation, hasSkeleton: hasSkeleton)

                // Glass casts no shadow: the light crosses it.
                for subMesh in mesh.submeshes where subMesh.material?.transmitsLight != true {
                    renderEncoder.drawIndexedPrimitivesTracked(
                        type: subMesh.primitiveType,
                        indexCount: subMesh.indexCount,
                        indexType: subMesh.indexType,
                        indexBuffer: subMesh.indexBuffer,
                        indexBufferOffset: subMesh.indexBufferOffset,
                        category: .shadow
                    )
                }
            }
        }

        if BatchingSystem.shared.isEnabled() {
            var batchUniforms = Uniforms()
            batchUniforms.modelMatrix = matrix_identity_float4x4
            batchUniforms.viewMatrix = viewMatrix
            batchUniforms.modelViewMatrix = viewMatrix
            batchUniforms.normalMatrix = matrix_identity_float3x3
            batchUniforms.cameraPosition = shadingCameraPosition(cameraComponent)
            batchUniforms.projectionMatrix = renderInfo.perspectiveSpace

            for batchGroup in spotShadowCasterBatchGroups() {
                guard let positionBuffer = batchGroup.positionBuffer,
                      let indexBuffer = batchGroup.indexBuffer
                else { continue }

                renderEncoder.setVertexBytes(&batchUniforms, length: MemoryLayout<Uniforms>.stride, index: Int(shadowPassModelUniform.rawValue))
                renderEncoder.setVertexBuffer(positionBuffer, offset: 0, index: Int(shadowPassModelPositionIndex.rawValue))

                var hasArmature = false
                renderEncoder.setVertexBytes(&hasArmature, length: MemoryLayout<Bool>.stride, index: Int(shadowPassHasArmature.rawValue))
                renderEncoder.setVertexBuffer(positionBuffer, offset: 0, index: Int(shadowPassJointIdIndex.rawValue))
                renderEncoder.setVertexBuffer(positionBuffer, offset: 0, index: Int(shadowPassJointWeightsIndex.rawValue))
                var identity = matrix_identity_float4x4
                renderEncoder.setVertexBytes(&identity, length: MemoryLayout<simd_float4x4>.stride, index: Int(shadowPassJointTransformIndex.rawValue))

                renderEncoder.drawIndexedPrimitivesTracked(
                    type: .triangle,
                    indexCount: batchGroup.indexCount,
                    indexType: .uint32,
                    indexBuffer: indexBuffer,
                    indexBufferOffset: 0,
                    category: .shadow,
                    batched: true
                )
            }
        }

        renderEncoder.updateFence(renderInfo.fence, after: .fragment)
        renderEncoder.popDebugGroup()
        renderEncoder.endEncoding()
    }

    public static let pointShadowExecution: RenderPassExecution = { commandBuffer in
        if renderInfo.isXRStereoMode, renderInfo.currentEye > 0 { return }

        pointShadowState.update()
        guard pointShadowState.isActive else { return }

        guard let shadowPipeline = PipelineManager.shared.renderPipelinesByType[.shadow] else {
            handleError(.pipelineStateNulled, "shadowPipeline is nil")
            return
        }
        if shadowPipeline.success == false {
            handleError(.pipelineStateNulled, shadowPipeline.name!)
            return
        }

        guard let camera = CameraSystem.shared.activeCamera,
              let cameraComponent = scene.get(component: CameraComponent.self, for: camera)
        else {
            handleError(.noActiveCamera)
            return
        }

        let viewMatrix = SceneRootTransform.shared.effectiveViewMatrix(cameraComponent.viewSpace)
        // What every draw of the pass shares, read once.
        let sceneSnapshot = RenderSceneSnapshot()
        let cameraPosition = shadingCameraPosition(cameraComponent)
        let projectionMatrix = renderInfo.perspectiveSpace
        let casters = pointShadowCasters(in: sceneSnapshot)
        let batchGroups = BatchingSystem.shared.isEnabled() ? pointShadowCasterBatchGroups() : []

        for face in 0 ..< min(renderInfo.pointShadowRenderPassDescriptors.count, pointShadowState.lightSpaceMatrices.count) {
            let descriptor = renderInfo.pointShadowRenderPassDescriptors[face]
            descriptor.depthAttachment.loadAction = .clear
            descriptor.depthAttachment.storeAction = .store
            descriptor.depthAttachment.clearDepth = 1.0
            descriptor.depthAttachment.slice = face

            GPUPassTiming.shared.attach(descriptor, "PointShadow")
            guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
                handleError(.renderPassCreationFailed, "Point Shadow")
                return
            }

            renderEncoder.label = "Point Shadow Face \(face)"
            renderEncoder.pushDebugGroup("Point Shadow Face \(face)")
            renderEncoder.setRenderPipelineState(shadowPipeline.pipelineState!)
            renderEncoder.setDepthStencilState(shadowPipeline.depthState!)
            renderEncoder.waitForFence(renderInfo.fence, before: .vertex)
            renderEncoder.setDepthBias(0.002, slopeScale: 0.9, clamp: 0.03)
            renderEncoder.setViewport(
                MTLViewport(originX: 0, originY: 0,
                            width: Double(shadowResolution.x), height: Double(shadowResolution.y),
                            znear: 0, zfar: 1)
            )

            var effectiveLightMatrix = SceneRootTransform.shared.effectiveLightMatrix(pointShadowState.lightSpaceMatrices[face])
            renderEncoder.setVertexBytes(
                &effectiveLightMatrix,
                length: MemoryLayout<simd_float4x4>.stride,
                index: Int(shadowPassLightMatrixUniform.rawValue)
            )

            for caster in casters {
                let transformComponent = caster.components.world
                let deformation = sceneSnapshot.deformation(of: caster.entity)
                let hasSkeleton = caster.entity.traits.contains(.skeleton)

                for mesh in caster.components.render.mesh {
                    var modelUniforms = Uniforms()
                    let modelMatrix = simd_mul(transformComponent.space, mesh.localSpace)
                    modelUniforms.modelViewMatrix = simd_mul(viewMatrix, modelMatrix)
                    modelUniforms.normalMatrix = matrix3x3_upper_left(modelMatrix).inverse.transpose
                    modelUniforms.viewMatrix = viewMatrix
                    modelUniforms.modelMatrix = modelMatrix
                    modelUniforms.cameraPosition = cameraPosition
                    modelUniforms.projectionMatrix = projectionMatrix

                    renderEncoder.setVertexBytes(&modelUniforms, length: MemoryLayout<Uniforms>.stride, index: Int(shadowPassModelUniform.rawValue))
                    renderEncoder.bindShadowVertexStreams(mesh: mesh, deformation: deformation, hasSkeleton: hasSkeleton)

                    // Glass casts no shadow: the light crosses it.
                    for subMesh in mesh.submeshes where subMesh.material?.transmitsLight != true {
                        renderEncoder.drawIndexedPrimitivesTracked(
                            type: subMesh.primitiveType,
                            indexCount: subMesh.indexCount,
                            indexType: subMesh.indexType,
                            indexBuffer: subMesh.indexBuffer,
                            indexBufferOffset: subMesh.indexBufferOffset,
                            category: .shadow
                        )
                    }
                }
            }

            if BatchingSystem.shared.isEnabled() {
                var batchUniforms = Uniforms()
                batchUniforms.modelMatrix = matrix_identity_float4x4
                batchUniforms.viewMatrix = viewMatrix
                batchUniforms.modelViewMatrix = viewMatrix
                batchUniforms.normalMatrix = matrix_identity_float3x3
                batchUniforms.cameraPosition = shadingCameraPosition(cameraComponent)
                batchUniforms.projectionMatrix = renderInfo.perspectiveSpace

                for batchGroup in batchGroups {
                    guard let positionBuffer = batchGroup.positionBuffer,
                          let indexBuffer = batchGroup.indexBuffer
                    else { continue }

                    renderEncoder.setVertexBytes(&batchUniforms, length: MemoryLayout<Uniforms>.stride, index: Int(shadowPassModelUniform.rawValue))
                    renderEncoder.setVertexBuffer(positionBuffer, offset: 0, index: Int(shadowPassModelPositionIndex.rawValue))

                    var hasArmature = false
                    renderEncoder.setVertexBytes(&hasArmature, length: MemoryLayout<Bool>.stride, index: Int(shadowPassHasArmature.rawValue))
                    renderEncoder.setVertexBuffer(positionBuffer, offset: 0, index: Int(shadowPassJointIdIndex.rawValue))
                    renderEncoder.setVertexBuffer(positionBuffer, offset: 0, index: Int(shadowPassJointWeightsIndex.rawValue))
                    var identity = matrix_identity_float4x4
                    renderEncoder.setVertexBytes(&identity, length: MemoryLayout<simd_float4x4>.stride, index: Int(shadowPassJointTransformIndex.rawValue))

                    renderEncoder.drawIndexedPrimitivesTracked(
                        type: .triangle,
                        indexCount: batchGroup.indexCount,
                        indexType: .uint32,
                        indexBuffer: indexBuffer,
                        indexBufferOffset: 0,
                        category: .shadow,
                        batched: true
                    )
                }
            }

            renderEncoder.updateFence(renderInfo.fence, after: .fragment)
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }
    }

    public static let modelExecution: RenderPassExecution = { commandBuffer in
        guard let modelPipeline = PipelineManager.shared.renderPipelinesByType[.model] else {
            handleError(.pipelineStateNulled, "modelPipeline is nil")
            return
        }

        if modelPipeline.success == false {
            handleError(.pipelineStateNulled, modelPipeline.name!)
            return
        }
        guard let camera = CameraSystem.shared.activeCamera, let cameraComponent = scene.get(component: CameraComponent.self, for: camera) else {
            handleError(.noActiveCamera)
            return
        }

        guard let encoderDescriptor = renderInfo.opaquePassDescriptor else {
            handleError(.renderPassCreationFailed, "Offscreen render pass descriptor not initialized")
            return
        }

        if !renderInfo.perFragmentLightingBuilt {
            encoderDescriptor.colorAttachments[Int(colorTarget.rawValue)]
                .loadAction = .clear
            encoderDescriptor.colorAttachments[Int(normalTarget.rawValue)]
                .loadAction = .clear
            encoderDescriptor.colorAttachments[Int(positionTarget.rawValue)]
                .loadAction = .clear
            encoderDescriptor.colorAttachments[Int(materialTarget.rawValue)].loadAction = .clear
            encoderDescriptor.colorAttachments[Int(emissiveTarget.rawValue)].loadAction = .clear

            encoderDescriptor.colorAttachments[Int(colorTarget.rawValue)]
                .storeAction = .store

            encoderDescriptor.colorAttachments[Int(normalTarget.rawValue)]
                .storeAction = .store
            encoderDescriptor.colorAttachments[Int(positionTarget.rawValue)]
                .storeAction = .store
            encoderDescriptor.colorAttachments[Int(materialTarget.rawValue)]
                .storeAction = .store
            encoderDescriptor.colorAttachments[Int(emissiveTarget.rawValue)]
                .storeAction = .store
        }

        encoderDescriptor.depthAttachment.storeAction = .store
        encoderDescriptor.depthAttachment.loadAction = .clear
        encoderDescriptor.depthAttachment.clearDepth = sceneDepthClearValue()

        GPUPassTiming.shared.attach(encoderDescriptor, "Model")
        guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: encoderDescriptor)
        else {
            handleError(.renderPassCreationFailed, "Model Pass")
            return
        }

        defer {
            // Make sure no matter what we end the encoding at the end of the function
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }

        renderEncoder.label = "Model Pass"
        applyXRFoveationViewport(renderEncoder)

        renderEncoder.pushDebugGroup("Model Pass")

        renderEncoder.setRenderPipelineState(modelPipeline.pipelineState!)
        renderEncoder.setDepthStencilState(modelPipeline.depthState)

        renderEncoder.waitForFence(renderInfo.fence, before: .vertex)

        // What every draw of the pass shares, read once.
        let pass = OpaquePassState(cameraComponent: cameraComponent)
        let sceneSnapshot = pass.sceneSnapshot
        let viewMatrix = pass.viewMatrix
        var renderModes = SceneChannelRenderModeMemo()

        // Iterate over the visible entities
        for entityId in visibleEntityIds {
            // Skip entities that are gone or pending destroy
            guard let entity = sceneSnapshot.entity(entityId) else { continue }
            let traits = entity.traits
            let renderMode = renderModes.mode(of: sceneSnapshot.sceneChannels(of: entity))
            if renderMode == .hidden || renderMode == .wireframe { continue }

            // Skip batched entities if batching is enabled
            let fadingLOD = pass.fadingLOD(of: entity)
            if pass.batchingEnabled,
               BatchingSystem.shared.isBatched(entityId: entityId),
               fadingLOD?.previousLOD == nil,
               !traits.contains(.tileRepresentationFade),
               traits.isDisjoint(with: meshOccluderOrFade)
            {
                continue
            }

            if !traits.isDisjoint(with: [.sceneCamera, .camera]) { continue }
            if meshSkipsColor(entity, in: sceneSnapshot) { continue }

            guard let components = sceneSnapshot.drawComponents(of: entity) else {
                if !traits.contains(.render) {
                    handleError(.noRenderComponent, entityId)
                } else if !traits.contains(.worldTransform) {
                    handleError(.noWorldTransformComponent, entityId)
                } else {
                    handleError(.noLocalTransformComponent, entityId)
                }
                continue
            }
            let renderComponent = components.render
            let worldTransformComponent = components.world

            if !traits.isDisjoint(with: [.gizmo, .light]) {
                continue
            }

            // What every draw of the entity shares.
            let deformation = sceneSnapshot.deformation(of: entity)
            let hasSkeleton = traits.contains(.skeleton)
            let passthroughAlpha = pass.passthroughAlpha(for: renderMode)
            let tileRepresentationFade = sceneSnapshot.tileRepresentationFade(of: entity)
            let meshFade = sceneSnapshot.meshFade(of: entity)

            // The entity's meshes, or its outgoing and incoming levels while a LOD fade runs.
            let fadeDraws = lodFadeDraws(lod: fadingLOD, renderComponent: renderComponent)
            for drawIndex in 0 ..< (fadeDraws?.count ?? 1) {
                let lodDraw = fadeDraws?[drawIndex] ?? LODDitherDraw(meshes: renderComponent.mesh, threshold: 1.0, mode: 0.0)
                for mesh in lodDraw.meshes {
                    // update uniforms
                    var modelUniforms = Uniforms()

                    let rootMatrix = worldTransformComponent.space
                    var modelMatrix = simd_mul(rootMatrix, mesh.localSpace)

                    let modelViewMatrix = simd_mul(viewMatrix, modelMatrix)

                    let upperModelMatrix: matrix_float3x3 = matrix3x3_upper_left(modelMatrix)

                    let inverseUpperModelMatrix: matrix_float3x3 = upperModelMatrix.inverse

                    let normalMatrix: matrix_float3x3 = inverseUpperModelMatrix.transpose

                    modelUniforms.modelViewMatrix = modelViewMatrix

                    modelUniforms.normalMatrix = normalMatrix

                    modelUniforms.viewMatrix = viewMatrix

                    modelUniforms.modelMatrix = modelMatrix

                    modelUniforms.cameraPosition = pass.cameraPosition

                    modelUniforms.projectionMatrix = pass.projectionMatrix

                    renderEncoder.setVertexBytes(
                        &modelUniforms, length: MemoryLayout<Uniforms>.stride, index: Int(modelPassUniformIndex.rawValue)
                    )

                    renderEncoder.bindModelVertexStreams(mesh: mesh, deformation: deformation, hasSkeleton: hasSkeleton)

                    renderEncoder.setFragmentBytes(
                        &modelUniforms, length: MemoryLayout<Uniforms>.stride, index: Int(modelPassFragmentUniformIndex.rawValue)
                    )

                    for subMesh in mesh.submeshes {
                        guard let material = subMesh.material else { continue }

                        // Blended and transmissive submeshes are rendered in the transparency pass.
                        if material.hasTransparency {
                            continue
                        }

                        var stScale: Float = material.stScale

                        renderEncoder.setFragmentBytes(&stScale, length: MemoryLayout<Float>.stride, index: Int(modelPassFragmentSTScaleIndex.rawValue))

                        var pomQuality = pass.pomQuality
                        renderEncoder.setFragmentBytes(&pomQuality, length: MemoryLayout<POMQualityUniform>.stride, index: Int(modelPassFragmentPOMQualityIndex.rawValue))

                        // set base texture
                        renderEncoder.setFragmentTexture(
                            material.baseColor.texture, index: Int(modelPassBaseTextureIndex.rawValue)
                        )

                        renderEncoder.setFragmentSamplerState(material.baseColor.sampler, index: Int(modelPassBaseSamplerIndex.rawValue))

                        // set roughness
                        renderEncoder.setFragmentTexture(
                            material.roughness.texture, index: Int(modelPassRoughnessTextureIndex.rawValue)
                        )

                        renderEncoder.setFragmentSamplerState(material.roughness.sampler, index: Int(modelPassMaterialSamplerIndex.rawValue))

                        // set metallic
                        renderEncoder.setFragmentTexture(
                            material.metallic.texture, index: Int(modelPassMetallicTextureIndex.rawValue)
                        )

                        // set normal
                        var hasNormal: Bool = (material.normal.texture != nil)
                        renderEncoder.setFragmentBytes(
                            &hasNormal, length: MemoryLayout<Bool>.stride,
                            index: Int(modelPassFragmentHasNormalTextureIndex.rawValue)
                        )
                        var normalIsPackedXY = material.normalIsPackedXY
                        renderEncoder.setFragmentBytes(
                            &normalIsPackedXY, length: MemoryLayout<Bool>.stride,
                            index: Int(modelPassFragmentNormalIsPackedXYIndex.rawValue)
                        )

                        var materialParameters = MaterialParametersUniform()
                        materialParameters.specular = material.specular
                        materialParameters.specularTint = material.specularTint
                        materialParameters.subsurface = material.subsurface
                        materialParameters.anisotropic = material.anisotropic
                        materialParameters.sheen = material.sheen
                        materialParameters.sheenTint = material.sheenTint
                        materialParameters.clearCoat = material.clearCoat
                        materialParameters.clearCoatGloss = material.clearCoatGloss
                        materialParameters.baseColor = material.baseColorValue
                        materialParameters.roughness = material.roughnessValue
                        materialParameters.metallic = material.metallicValue
                        materialParameters.ior = material.ior
                        materialParameters.edgeTint = material.edgeTint
                        materialParameters.alphaCutoff = material.alphaCutoff
                        materialParameters.passthroughAlpha = passthroughAlpha
                        materialParameters.alphaMode = Int32(material.alphaMode.rawValue)
                        materialParameters.interactWithLight = material.interactWithLight
                        materialParameters.emmissive = material.emissiveValue

                        applyMaterialTextureState(material: material, materialParameters: &materialParameters)
                        if pass.colorsByLOD {
                            applyLODDebugColorOverride(entityId: entityId, materialParameters: &materialParameters)
                        }
                        if pass.colorsByStreamingTier {
                            applyStreamingTierDebugColorOverride(entityId: entityId, materialParameters: &materialParameters)
                        }
                        applyLODDither(draw: lodDraw, materialParameters: &materialParameters)
                        applyTileRepresentationDither(fade: tileRepresentationFade, materialParameters: &materialParameters)
                        applyMeshFadeDither(fade: meshFade, materialParameters: &materialParameters)

                        renderEncoder.setFragmentBytes(
                            &materialParameters, length: MemoryLayout<MaterialParametersUniform>.stride,
                            index: Int(modelPassFragmentMaterialParameterIndex.rawValue)
                        )

                        renderEncoder.setFragmentTexture(
                            material.normal.texture, index: Int(modelPassNormalTextureIndex.rawValue)
                        )

                        renderEncoder.setFragmentSamplerState(material.normal.sampler, index: Int(modelPassNormalSamplerIndex.rawValue))

                        renderEncoder.setFragmentTexture(
                            material.height.texture, index: Int(modelPassHeightTextureIndex.rawValue)
                        )

                        renderEncoder.setFragmentSamplerState(material.height.sampler, index: Int(modelPassHeightSamplerIndex.rawValue))
                        renderEncoder.setFragmentTexture(material.emissive.texture, index: Int(modelPassEmissiveTextureIndex.rawValue))

                        renderEncoder.drawIndexedPrimitivesTracked(
                            type: subMesh.primitiveType,
                            indexCount: subMesh.indexCount,
                            indexType: subMesh.indexType,
                            indexBuffer: subMesh.indexBuffer,
                            indexBufferOffset: subMesh.indexBufferOffset,
                            category: .opaque
                        )
                    }
                }
            }
        }

        renderEncoder.updateFence(renderInfo.fence, after: .fragment)
    }

    public static let batchedModelExecution: RenderPassExecution = { commandBuffer in
        // Skip if batching is disabled
        guard BatchingSystem.shared.isEnabled() else { return }

        // The standalone batched pass reopens the G-buffer with .load. MSAA G-buffer
        // attachments are memoryless, so batched geometry must be drawn in the
        // combined TBDR model/light pass when multisampling is active.
        guard renderInfo.opaqueSampleCount == 1 else { return }

        // Cluster-level frustum cull: test each batch group's precomputed world-space
        // AABB against the current-frame frustum.  One AABB test per batch group instead
        // of one per entity — avoids the entity→batchId lookup entirely.
        let visibleBatchGroups = visibleBatchGroupsSnapshot()
        guard !visibleBatchGroups.isEmpty else { return }

        guard let modelPipeline = PipelineManager.shared.renderPipelinesByType[.model] else {
            handleError(.pipelineStateNulled, "modelPipeline is nil")
            return
        }

        if modelPipeline.success == false {
            handleError(.pipelineStateNulled, modelPipeline.name!)
            return
        }

        guard let camera = CameraSystem.shared.activeCamera, let cameraComponent = scene.get(component: CameraComponent.self, for: camera) else {
            handleError(.noActiveCamera)
            return
        }

        guard let encoderDescriptor = renderInfo.opaquePassDescriptor else {
            handleError(.renderPassCreationFailed, "Offscreen render pass descriptor not initialized")
            return
        }

        // Reuse existing offscreen descriptor (already configured by modelExecution)
        if !renderInfo.perFragmentLightingBuilt {
            encoderDescriptor.colorAttachments[Int(colorTarget.rawValue)].loadAction = .load
            encoderDescriptor.colorAttachments[Int(normalTarget.rawValue)].loadAction = .load
            encoderDescriptor.colorAttachments[Int(positionTarget.rawValue)].loadAction = .load
            encoderDescriptor.colorAttachments[Int(materialTarget.rawValue)].loadAction = .load
            encoderDescriptor.colorAttachments[Int(emissiveTarget.rawValue)].loadAction = .load
        }
        encoderDescriptor.depthAttachment.loadAction = .load

        GPUPassTiming.shared.attach(encoderDescriptor, "Model")
        guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: encoderDescriptor)
        else {
            handleError(.renderPassCreationFailed, "Batched Model Pass")
            return
        }

        defer {
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }

        renderEncoder.label = "Batched Model Pass"
        applyXRFoveationViewport(renderEncoder)
        renderEncoder.pushDebugGroup("Batched Model Pass")

        renderEncoder.setRenderPipelineState(modelPipeline.pipelineState!)
        renderEncoder.setDepthStencilState(modelPipeline.depthState)
        renderEncoder.waitForFence(renderInfo.fence, before: .vertex)

        // Create identity uniform (batched vertices are already in world space)
        var batchUniforms = Uniforms()
        let viewMatrix = SceneRootTransform.shared.effectiveViewMatrix(cameraComponent.viewSpace)
        let modelMatrix = matrix_identity_float4x4
        let modelViewMatrix = simd_mul(viewMatrix, modelMatrix) // Same calculation as modelExecution
        let upperModelMatrix: matrix_float3x3 = matrix3x3_upper_left(modelMatrix)

        let inverseUpperModelMatrix: matrix_float3x3 = upperModelMatrix.inverse

        let normalMatrix: matrix_float3x3 = inverseUpperModelMatrix.transpose
        /*
         // update uniforms
         var modelUniforms = Uniforms()

         var modelMatrix = simd_mul(worldTransformComponent.space, mesh.localSpace)

         let viewMatrix: simd_float4x4 = cameraComponent.viewSpace

         let modelViewMatrix = simd_mul(viewMatrix, modelMatrix)

         let upperModelMatrix: matrix_float3x3 = matrix3x3_upper_left(modelMatrix)

         let inverseUpperModelMatrix: matrix_float3x3 = upperModelMatrix.inverse

         let normalMatrix: matrix_float3x3 = inverseUpperModelMatrix.transpose
         */

        batchUniforms.modelMatrix = modelMatrix
        batchUniforms.viewMatrix = viewMatrix
        batchUniforms.modelViewMatrix = modelViewMatrix
        batchUniforms.normalMatrix = normalMatrix
        batchUniforms.cameraPosition = shadingCameraPosition(cameraComponent)
        batchUniforms.projectionMatrix = renderInfo.perspectiveSpace

        // Render only batch groups that contain at least one visible entity.
        for batchGroup in visibleBatchGroups {
            guard let positionBuffer = batchGroup.positionBuffer,
                  let normalBuffer = batchGroup.normalBuffer,
                  let uvBuffer = batchGroup.uvBuffer,
                  let tangentBuffer = batchGroup.tangentBuffer,
                  let indexBuffer = batchGroup.indexBuffer
            else { continue }

            // Use the material captured when this batch was built.
            // This guarantees batched shading matches the grouped submesh material.
            let material = batchGroup.material

            if shouldRenderSceneChannelsAsWireframe(batchGroup.sceneChannels) {
                continue
            }

            // Blend-mode materials are rendered in the transparency pass.
            if material.hasTransparency {
                continue
            }

            // Set uniforms
            renderEncoder.setVertexBytes(
                &batchUniforms,
                length: MemoryLayout<Uniforms>.stride,
                index: Int(modelPassUniformIndex.rawValue)
            )

            // Set vertex buffers - now using separate buffers for each attribute
            renderEncoder.setVertexBuffer(positionBuffer, offset: 0, index: Int(modelPassVerticesIndex.rawValue))
            renderEncoder.setVertexBuffer(normalBuffer, offset: 0, index: Int(modelPassNormalIndex.rawValue))
            renderEncoder.setVertexBuffer(uvBuffer, offset: 0, index: Int(modelPassUVIndex.rawValue))
            renderEncoder.setVertexBuffer(tangentBuffer, offset: 0, index: Int(modelPassTangentIndex.rawValue))

            // Static batched objects don't have armature, but shader expects these buffers
            // Set dummy buffers for joint data to avoid validation errors
            renderEncoder.setVertexBuffer(positionBuffer, offset: 0, index: Int(modelPassJointIdIndex.rawValue)) // Dummy buffer
            renderEncoder.setVertexBuffer(positionBuffer, offset: 0, index: Int(modelPassJointWeightsIndex.rawValue)) // Dummy buffer

            // Create a minimal dummy joint transform buffer (single identity matrix)
            // This is required because Metal validation doesn't allow nil buffers
            var identityMatrix = matrix_identity_float4x4
            renderEncoder.setVertexBytes(&identityMatrix, length: MemoryLayout<simd_float4x4>.stride, index: Int(modelPassJointTransformIndex.rawValue))

            // No armature for static batched objects
            var hasArmature = false
            renderEncoder.setVertexBytes(&hasArmature, length: MemoryLayout<Bool>.stride, index: Int(modelPassHasArmature.rawValue))

            // Set fragment uniforms
            renderEncoder.setFragmentBytes(
                &batchUniforms,
                length: MemoryLayout<Uniforms>.stride,
                index: Int(modelPassFragmentUniformIndex.rawValue)
            )

            // Set material properties (same as normal rendering)
            var stScale: Float = material.stScale
            renderEncoder.setFragmentBytes(&stScale, length: MemoryLayout<Float>.stride, index: Int(modelPassFragmentSTScaleIndex.rawValue))

            var pomQuality = Self.currentPOMQualityUniform()
            renderEncoder.setFragmentBytes(&pomQuality, length: MemoryLayout<POMQualityUniform>.stride, index: Int(modelPassFragmentPOMQualityIndex.rawValue))

            renderEncoder.setFragmentTexture(material.baseColor.texture, index: Int(modelPassBaseTextureIndex.rawValue))
            renderEncoder.setFragmentSamplerState(material.baseColor.sampler, index: Int(modelPassBaseSamplerIndex.rawValue))

            renderEncoder.setFragmentTexture(material.roughness.texture, index: Int(modelPassRoughnessTextureIndex.rawValue))
            renderEncoder.setFragmentSamplerState(material.roughness.sampler, index: Int(modelPassMaterialSamplerIndex.rawValue))

            // Set metallic texture
            renderEncoder.setFragmentTexture(material.metallic.texture, index: Int(modelPassMetallicTextureIndex.rawValue))

            var hasNormal: Bool = (material.normal.texture != nil)
            renderEncoder.setFragmentBytes(&hasNormal, length: MemoryLayout<Bool>.stride, index: Int(modelPassFragmentHasNormalTextureIndex.rawValue))
            var normalIsPackedXY = material.normalIsPackedXY
            renderEncoder.setFragmentBytes(&normalIsPackedXY, length: MemoryLayout<Bool>.stride, index: Int(modelPassFragmentNormalIsPackedXYIndex.rawValue))
            // Logger.log(message: "  🎨 Material baseColor: \(material.baseColorValue)")
            var materialParameters = MaterialParametersUniform()
            materialParameters.specular = material.specular
            materialParameters.specularTint = material.specularTint
            materialParameters.subsurface = material.subsurface
            materialParameters.anisotropic = material.anisotropic
            materialParameters.sheen = material.sheen
            materialParameters.sheenTint = material.sheenTint
            materialParameters.clearCoat = material.clearCoat
            materialParameters.clearCoatGloss = material.clearCoatGloss
            materialParameters.baseColor = material.baseColorValue
            materialParameters.roughness = material.roughnessValue
            materialParameters.metallic = material.metallicValue
            materialParameters.ior = material.ior
            materialParameters.edgeTint = material.edgeTint
            materialParameters.alphaCutoff = material.alphaCutoff
            materialParameters.passthroughAlpha = passthroughGhostAlpha(for: batchGroup)
            materialParameters.alphaMode = Int32(material.alphaMode.rawValue)
            materialParameters.interactWithLight = material.interactWithLight
            materialParameters.emmissive = material.emissiveValue

            applyMaterialTextureState(material: material, materialParameters: &materialParameters)
            applyLODDebugColorOverride(
                batchGroup: batchGroup,
                materialParameters: &materialParameters
            )
            applyStreamingTierDebugColorOverride(batchMaterial: material, materialParameters: &materialParameters)

            renderEncoder.setFragmentBytes(
                &materialParameters,
                length: MemoryLayout<MaterialParametersUniform>.stride,
                index: Int(modelPassFragmentMaterialParameterIndex.rawValue)
            )

            renderEncoder.setFragmentTexture(material.normal.texture, index: Int(modelPassNormalTextureIndex.rawValue))
            renderEncoder.setFragmentSamplerState(material.normal.sampler, index: Int(modelPassNormalSamplerIndex.rawValue))
            renderEncoder.setFragmentTexture(material.height.texture, index: Int(modelPassHeightTextureIndex.rawValue))
            renderEncoder.setFragmentSamplerState(material.height.sampler, index: Int(modelPassHeightSamplerIndex.rawValue))
            renderEncoder.setFragmentTexture(material.emissive.texture, index: Int(modelPassEmissiveTextureIndex.rawValue))

            // SINGLE DRAW CALL FOR ENTIRE BATCH
            // Logger.log(message: "✅ Drawing batch \(batchGroup.id): \(batchGroup.indexCount) indices, \(batchGroup.vertexCount) vertices")
            renderEncoder.drawIndexedPrimitivesTracked(
                type: .triangle,
                indexCount: batchGroup.indexCount,
                indexType: .uint32,
                indexBuffer: indexBuffer,
                indexBufferOffset: 0,
                category: .opaque,
                batched: true
            )
        }

        renderEncoder.updateFence(renderInfo.fence, after: .fragment)
    }

    // MARK: - Combined G-buffer + lighting pass (TBDR)

    ///
    /// Merges model geometry, batched geometry, and the lighting quad into a single
    /// MTLRenderCommandEncoder. Because all three sub-passes share one encoder, the
    /// five G-buffer attachments (albedo, normal, position, material, emissive)
    /// normally live only in GPU tile memory and never hit main memory. G-buffer
    /// debug views temporarily store them so a later fullscreen pass can sample
    /// the selected channel. The lit result is written to attachment 5
    /// (deferredColorMap), which is always stored for downstream passes.
    public static let combinedModelLightExecution: RenderPassExecution = { commandBuffer in
        guard let modelPipeline = PipelineManager.shared.renderPipelinesByType[.model],
              modelPipeline.success,
              let lightPipeline = PipelineManager.shared.renderPipelinesByType[.light],
              lightPipeline.success
        else { return }

        guard let camera = CameraSystem.shared.activeCamera,
              let cameraComponent = scene.get(component: CameraComponent.self, for: camera)
        else {
            handleError(.noActiveCamera)
            return
        }

        // The forward descriptor when the geometry lights itself per fragment (the lit colour
        // and the depth alone), the G-buffer's otherwise: whichever the pipelines were built for.
        let forwardPass = renderInfo.perFragmentLightingBuilt
        guard let encoderDescriptor = renderInfo.opaquePassDescriptor else {
            handleError(.renderPassCreationFailed, "Combined G-buffer + Light Pass descriptor not initialized")
            return
        }

        // The model pipeline compiled without discards, for the draws that never need them (an
        // opaque material, no fade running): the GPU resolves their visibility before shading.
        // Nil runs every draw through the general pipeline.
        let plainModelPipeline: RenderPipeline? = renderInfo.opaqueHiddenSurfaceRemovalEnabled
            ? PipelineManager.shared.renderPipelinesByType[.modelOpaque].flatMap { $0.success && $0.pipelineState != nil ? $0 : nil }
            : nil
        renderInfo.opaqueDrawsPlain = 0
        renderInfo.opaqueDrawsDiscarding = 0
        // Which of the two the encoder holds; the general one is bound first below.
        var plainBound = false

        // G-buffer slots (0-4): cleared at start, normally discarded at end.
        // Lit output (5): cleared at start, stored for downstream passes.
        // The simulator always stores the G-buffer: its light pass samples it as
        // textures because framebuffer fetch is unsupported there.
        #if targetEnvironment(simulator)
            let gBufferStoreAction: MTLStoreAction = .store
        #else
            let gBufferStoreAction: MTLStoreAction = renderInfo.gBufferDebugStorageEnabled ? .store : .dontCare
        #endif
        if !forwardPass {
            for i in 0 ..< 5 {
                encoderDescriptor.colorAttachments[i].loadAction = .clear
                encoderDescriptor.colorAttachments[i].storeAction = gBufferStoreAction
            }
        }
        encoderDescriptor.colorAttachments[5].loadAction = .clear
        encoderDescriptor.colorAttachments[5].storeAction = renderInfo.opaqueSampleCount > 1 ? .multisampleResolve : .store
        encoderDescriptor.depthAttachment.loadAction = .clear
        encoderDescriptor.depthAttachment.storeAction = renderInfo.opaqueSampleCount > 1 ? .multisampleResolve : .store
        encoderDescriptor.depthAttachment.clearDepth = sceneDepthClearValue()

        // The light pass as a tile stage, when it runs: its pipeline, with the descriptor told
        // the imageblock's size before the encoder exists. A pass Metal refuses with it (the
        // imageblock does not fit the GPU's tile memory at this sample count) runs the quad,
        // this frame and after.
        var tileLightState = forwardPass ? nil : tileLightStage(for: encoderDescriptor)
        GPUPassTiming.shared.attach(encoderDescriptor, forwardPass ? "Forward" : "G-Buffer")
        var encoder = commandBuffer.makeRenderCommandEncoder(descriptor: encoderDescriptor)
        if encoder == nil, let refused = tileLightState {
            refuseTileLightStage(refused)
            tileLightState = nil
            encoderDescriptor.imageblockSampleLength = 0
            encoder = commandBuffer.makeRenderCommandEncoder(descriptor: encoderDescriptor)
        }
        guard let renderEncoder = encoder else {
            renderInfo.tileLightStageUsed = false
            handleError(.renderPassCreationFailed, "Combined G-buffer + Light Pass")
            return
        }
        renderInfo.tileLightStageUsed = tileLightState != nil
        if let tileLightState {
            logTileLightStage(tileLightState, encoder: renderEncoder)
        }

        // Both paths end this encoder explicitly (the simulator path ends it
        // mid-function and continues in a second one), so the defer is a
        // safety net only: it fires solely if a future early return leaves
        // the encoder open. Note the device path's final close is this same
        // encoder via lightQuadEncoder, so the flag must be set there too.
        var combinedEncoderClosed = false
        defer {
            if !combinedEncoderClosed {
                renderEncoder.popDebugGroup()
                renderEncoder.endEncoding()
            }
        }

        renderEncoder.label = forwardPass ? "Forward Pass" : "G-Buffer + Light Pass (TBDR)"
        renderEncoder.pushDebugGroup(forwardPass ? "Forward Pass" : "G-Buffer + Light Pass (TBDR)")
        // Through the eye's rasterization rate map when there is one (XR foveation): the
        // geometry in the map's screen space, the light quad over the whole of it, the
        // G-buffer read back from the tile under each fragment either way.
        applyXRFoveationViewport(renderEncoder)

        // What every draw of the pass shares, read once.
        let pass = OpaquePassState(cameraComponent: cameraComponent)
        let sceneSnapshot = pass.sceneSnapshot
        let viewMatrix = pass.viewMatrix
        var renderModes = SceneChannelRenderModeMemo()

        // The light pass's inputs, which the geometry shares when it lights per fragment: the
        // indirect light and the sun's shadow then go into the G-buffer once per fragment and
        // the quad adds them from there instead of computing them once per sample.
        var csmUniforms = shadowSystem.makeUniforms()
        csmUniforms.cameraViewMatrix = viewMatrix
        csmUniforms.lightSpaceMatrices.0 = SceneRootTransform.shared.effectiveLightMatrix(csmUniforms.lightSpaceMatrices.0)
        csmUniforms.lightSpaceMatrices.1 = SceneRootTransform.shared.effectiveLightMatrix(csmUniforms.lightSpaceMatrices.1)
        csmUniforms.lightSpaceMatrices.2 = SceneRootTransform.shared.effectiveLightMatrix(csmUniforms.lightSpaceMatrices.2)
        let environmentLighting = resolveCurrentEnvironmentLighting()
        var lightParams = getDirectionalLightParameters()
        var brdfParameters = IBLParamsUniform()
        brdfParameters.applyIBL = environmentLighting.applyIBL
        brdfParameters.ambientIntensity = environmentLighting.ambientIntensity
        var lightPassRotationAngle = envRotationAngle
        if renderInfo.perFragmentIndirectLightingBuilt {
            renderEncoder.setFragmentTexture(environmentLighting.irradianceMap, index: Int(modelPassIBLIrradianceTextureIndex.rawValue))
            renderEncoder.setFragmentTexture(environmentLighting.specularMap, index: Int(modelPassIBLSpecularTextureIndex.rawValue))
            renderEncoder.setFragmentTexture(environmentLighting.brdfMap, index: Int(modelPassIBLBRDFTextureIndex.rawValue))
            renderEncoder.setFragmentTexture(textureResources.csmShadowMap, index: Int(modelPassCSMShadowTextureIndex.rawValue))
            renderEncoder.setFragmentBytes(&csmUniforms, length: MemoryLayout<CSMUniforms>.stride, index: Int(modelPassFragmentCSMUniformsIndex.rawValue))
            renderEncoder.setFragmentBytes(&lightParams, length: MemoryLayout<LightParameters>.stride, index: Int(modelPassFragmentLightParamsIndex.rawValue))
            renderEncoder.setFragmentBytes(&brdfParameters, length: MemoryLayout<IBLParamsUniform>.stride, index: Int(modelPassFragmentIBLParamIndex.rawValue))
            renderEncoder.setFragmentBytes(&lightPassRotationAngle, length: MemoryLayout<Float>.stride, index: Int(modelPassFragmentIBLRotationAngleIndex.rawValue))
        }
        // The light pass's other inputs — the point, spot and area lights and their shadows —
        // uploaded once for whichever lights with them: the geometry, when it lights itself
        // whole per fragment and the quad stands down, or the quad.
        let headerSize = 16
        let pointLights = uploadLights(buffer: bufferResources.pointLightBuffer, lights: getPointLights(), maxCount: 1024, headerSize: headerSize, labelForErrors: "Point Lights")
        let spotLights = uploadLights(buffer: bufferResources.spotLightBuffer, lights: getSpotLights(), maxCount: 1024, headerSize: headerSize, labelForErrors: "Spot Lights")
        let areaLights = uploadLights(buffer: bufferResources.areaLightBuffer, lights: getAreaLights(), maxCount: 1024, headerSize: headerSize, labelForErrors: "Area Lights")
        var pointShadowUniforms = pointShadowState.makeUniforms()
        var spotShadowUniforms = spotShadowState.makeUniforms()
        if renderInfo.perFragmentLightingBuilt {
            if let pointLights {
                renderEncoder.setFragmentBuffer(pointLights, offset: 0, index: Int(modelPassFragmentPointLightsIndex.rawValue))
            }
            if let spotLights {
                renderEncoder.setFragmentBuffer(spotLights, offset: 0, index: Int(modelPassFragmentSpotLightsIndex.rawValue))
            }
            if let areaLights {
                renderEncoder.setFragmentBuffer(areaLights, offset: 0, index: Int(modelPassFragmentAreaLightsIndex.rawValue))
            }
            renderEncoder.setFragmentBytes(&pointShadowUniforms, length: MemoryLayout<PointShadowUniforms>.stride, index: Int(modelPassFragmentPointShadowUniformIndex.rawValue))
            renderEncoder.setFragmentBytes(&spotShadowUniforms, length: MemoryLayout<SpotShadowUniforms>.stride, index: Int(modelPassFragmentSpotShadowUniformIndex.rawValue))
            renderEncoder.setFragmentTexture(textureResources.areaTextureLTCMag, index: Int(modelPassAreaLTCMagTextureIndex.rawValue))
            renderEncoder.setFragmentTexture(textureResources.areaTextureLTCMat, index: Int(modelPassAreaLTCMatTextureIndex.rawValue))
            renderEncoder.setFragmentTexture(textureResources.pointShadowCubeMap, index: Int(modelPassPointShadowTextureIndex.rawValue))
            renderEncoder.setFragmentTexture(textureResources.spotShadowMap, index: Int(modelPassSpotShadowTextureIndex.rawValue))
        }

        // The entities that draw nothing of their own are gathered and encoded together
        // in sub-pass 1c, one draw for all those that share their meshes and materials.
        // A debug colouring gives every entity its own colour, so it draws them one by one.
        let instancedPipeline = (pass.colorsByLOD || pass.colorsByStreamingTier)
            ? nil
            : instancedPipeline(.modelInstanced, beside: modelPipeline)
        // Its counterpart without the discards, for the groups whose material never needs
        // them, when the single draws have theirs.
        let plainInstancedPipeline: RenderPipeline? = (instancedPipeline == nil || plainModelPipeline == nil)
            ? nil
            : Self.instancedPipeline(.modelInstancedOpaque, beside: modelPipeline)
        let instanceKeyGeneration = instancedPipeline == nil ? 0 : RenderInstanceKeyTable.shared.beginPass()
        var instancedDraws = takeInstancedDrawList(\.opaqueInstancedDraws)
        defer { putBackInstancedDrawList(&instancedDraws, \.opaqueInstancedDraws) }

        // ── Sub-pass 1: Unbatched geometry ──────────────────────────────────────
        renderEncoder.setRenderPipelineState(modelPipeline.pipelineState!)
        renderEncoder.setDepthStencilState(modelPipeline.depthState)
        renderEncoder.waitForFence(renderInfo.fence, before: .vertex)

        for entityId in visibleEntityIds {
            guard let entity = sceneSnapshot.entity(entityId) else { continue }
            let traits = entity.traits
            let renderMode = renderModes.mode(of: sceneSnapshot.sceneChannels(of: entity))
            if renderMode == .hidden || renderMode == .wireframe { continue }
            let fadingLOD = pass.fadingLOD(of: entity)
            if pass.batchingEnabled,
               BatchingSystem.shared.isBatched(entityId: entityId),
               fadingLOD?.previousLOD == nil,
               !traits.contains(.tileRepresentationFade),
               traits.isDisjoint(with: meshOccluderOrFade)
            { continue }
            if !traits.isDisjoint(with: [.sceneCamera, .camera, .gizmo, .light]) { continue }
            if meshSkipsColor(entity, in: sceneSnapshot) { continue }

            guard let components = sceneSnapshot.drawComponents(of: entity) else { continue }
            let renderComponent = components.render
            let worldTransformComponent = components.world

            // What every draw of the entity shares.
            let deformation = sceneSnapshot.deformation(of: entity)
            let hasSkeleton = traits.contains(.skeleton)
            let passthroughAlpha = pass.passthroughAlpha(for: renderMode)
            let tileRepresentationFade = sceneSnapshot.tileRepresentationFade(of: entity)
            let meshFade = sceneSnapshot.meshFade(of: entity)

            // The entity's meshes, or its outgoing and incoming levels while a LOD fade runs.
            let fadeDraws = lodFadeDraws(lod: fadingLOD, renderComponent: renderComponent)

            // Nothing of this draw is the entity's own but its transform: it joins the
            // entities that draw the same meshes (sub-pass 1c).
            if instancedPipeline != nil,
               fadeDraws == nil,
               deformation == nil,
               !hasSkeleton,
               tileRepresentationFade == nil,
               meshFade == nil
            {
                let keyID = instanceKeyID(of: renderComponent, generation: instanceKeyGeneration)
                if keyID >= 0 {
                    instancedDraws.add(
                        keyID: keyID,
                        component: renderComponent,
                        space: worldTransformComponent.space,
                        // Where the entity was the previous frame, for the velocity.
                        previousSpace: ObjectMotion.shared.previousWorldTransform(of: entityId, current: worldTransformComponent.space),
                        passthroughAlpha: passthroughAlpha
                    )
                    continue
                }
            }

            for drawIndex in 0 ..< (fadeDraws?.count ?? 1) {
                let lodDraw = fadeDraws?[drawIndex] ?? LODDitherDraw(meshes: renderComponent.mesh, threshold: 1.0, mode: 0.0)
                for mesh in lodDraw.meshes {
                    var modelUniforms = Uniforms()
                    let modelMatrix = simd_mul(worldTransformComponent.space, mesh.localSpace)
                    let modelViewMatrix = simd_mul(viewMatrix, modelMatrix)
                    let normalMatrix = matrix3x3_upper_left(modelMatrix).inverse.transpose

                    modelUniforms.modelViewMatrix = modelViewMatrix
                    modelUniforms.normalMatrix = normalMatrix
                    modelUniforms.viewMatrix = viewMatrix
                    modelUniforms.modelMatrix = modelMatrix
                    modelUniforms.cameraPosition = pass.cameraPosition
                    modelUniforms.projectionMatrix = pass.projectionMatrix
                    // Where the entity was the previous frame, for the velocity.
                    modelUniforms.unjitteredViewProjectionMatrix = pass.unjitteredViewProjection
                    modelUniforms.prevViewProjectionMatrix = pass.prevViewProjection
                    modelUniforms.prevModelMatrix = simd_mul(
                        ObjectMotion.shared.previousWorldTransform(of: entityId, current: worldTransformComponent.space), mesh.localSpace
                    )

                    renderEncoder.setVertexBytes(&modelUniforms, length: MemoryLayout<Uniforms>.stride, index: Int(modelPassUniformIndex.rawValue))

                    renderEncoder.bindModelVertexStreams(mesh: mesh, deformation: deformation, hasSkeleton: hasSkeleton)

                    renderEncoder.setFragmentBytes(&modelUniforms, length: MemoryLayout<Uniforms>.stride, index: Int(modelPassFragmentUniformIndex.rawValue))

                    for subMesh in mesh.submeshes {
                        guard let material = subMesh.material else { continue }
                        if material.hasTransparency { continue }

                        var stScale: Float = material.stScale
                        renderEncoder.setFragmentBytes(&stScale, length: MemoryLayout<Float>.stride, index: Int(modelPassFragmentSTScaleIndex.rawValue))
                        var pomQuality = pass.pomQuality
                        renderEncoder.setFragmentBytes(&pomQuality, length: MemoryLayout<POMQualityUniform>.stride, index: Int(modelPassFragmentPOMQualityIndex.rawValue))
                        renderEncoder.setFragmentTexture(material.baseColor.texture, index: Int(modelPassBaseTextureIndex.rawValue))
                        renderEncoder.setFragmentSamplerState(material.baseColor.sampler, index: Int(modelPassBaseSamplerIndex.rawValue))
                        renderEncoder.setFragmentTexture(material.roughness.texture, index: Int(modelPassRoughnessTextureIndex.rawValue))
                        renderEncoder.setFragmentSamplerState(material.roughness.sampler, index: Int(modelPassMaterialSamplerIndex.rawValue))
                        renderEncoder.setFragmentTexture(material.metallic.texture, index: Int(modelPassMetallicTextureIndex.rawValue))

                        var hasNormal = (material.normal.texture != nil)
                        renderEncoder.setFragmentBytes(&hasNormal, length: MemoryLayout<Bool>.stride, index: Int(modelPassFragmentHasNormalTextureIndex.rawValue))
                        var normalIsPackedXY = material.normalIsPackedXY
                        renderEncoder.setFragmentBytes(&normalIsPackedXY, length: MemoryLayout<Bool>.stride, index: Int(modelPassFragmentNormalIsPackedXYIndex.rawValue))

                        var materialParameters = opaqueMaterialParameters(of: material)
                        materialParameters.passthroughAlpha = passthroughAlpha
                        if pass.colorsByLOD {
                            applyLODDebugColorOverride(entityId: entityId, materialParameters: &materialParameters)
                        }
                        if pass.colorsByStreamingTier {
                            applyStreamingTierDebugColorOverride(entityId: entityId, materialParameters: &materialParameters)
                        }
                        applyLODDither(draw: lodDraw, materialParameters: &materialParameters)
                        applyTileRepresentationDither(fade: tileRepresentationFade, materialParameters: &materialParameters)
                        applyMeshFadeDither(fade: meshFade, materialParameters: &materialParameters)

                        let plain = plainModelPipeline != nil && modelDrawNeverDiscards(materialParameters)
                        if plain != plainBound {
                            renderEncoder.setRenderPipelineState((plain ? plainModelPipeline! : modelPipeline).pipelineState!)
                            plainBound = plain
                        }
                        if plain { renderInfo.opaqueDrawsPlain += 1 } else { renderInfo.opaqueDrawsDiscarding += 1 }

                        renderEncoder.setFragmentBytes(&materialParameters, length: MemoryLayout<MaterialParametersUniform>.stride, index: Int(modelPassFragmentMaterialParameterIndex.rawValue))
                        renderEncoder.setFragmentTexture(material.normal.texture, index: Int(modelPassNormalTextureIndex.rawValue))
                        renderEncoder.setFragmentSamplerState(material.normal.sampler, index: Int(modelPassNormalSamplerIndex.rawValue))
                        renderEncoder.setFragmentTexture(material.height.texture, index: Int(modelPassHeightTextureIndex.rawValue))
                        renderEncoder.setFragmentSamplerState(material.height.sampler, index: Int(modelPassHeightSamplerIndex.rawValue))
                        renderEncoder.setFragmentTexture(material.emissive.texture, index: Int(modelPassEmissiveTextureIndex.rawValue))

                        renderEncoder.drawIndexedPrimitivesTracked(
                            type: subMesh.primitiveType,
                            indexCount: subMesh.indexCount,
                            indexType: subMesh.indexType,
                            indexBuffer: subMesh.indexBuffer,
                            indexBufferOffset: subMesh.indexBufferOffset,
                            category: .opaque
                        )
                    }
                }
            }
        }

        // ── Sub-pass 1b: Batched geometry ───────────────────────────────────────
        if BatchingSystem.shared.isEnabled() {
            let visibleBatchGroups = visibleBatchGroupsSnapshot()
            if !visibleBatchGroups.isEmpty {
                var batchUniforms = Uniforms()
                let modelMatrix = matrix_identity_float4x4
                batchUniforms.modelMatrix = modelMatrix
                batchUniforms.viewMatrix = viewMatrix
                batchUniforms.modelViewMatrix = simd_mul(viewMatrix, modelMatrix)
                batchUniforms.normalMatrix = matrix3x3_upper_left(modelMatrix).inverse.transpose
                batchUniforms.cameraPosition = shadingCameraPosition(cameraComponent)
                batchUniforms.projectionMatrix = renderInfo.perspectiveSpace
                // A static batch moves with the camera alone.
                batchUniforms.unjitteredViewProjectionMatrix = pass.unjitteredViewProjection
                batchUniforms.prevViewProjectionMatrix = pass.prevViewProjection
                batchUniforms.prevModelMatrix = matrix_identity_float4x4

                for batchGroup in visibleBatchGroups {
                    guard let positionBuffer = batchGroup.positionBuffer,
                          let normalBuffer = batchGroup.normalBuffer,
                          let uvBuffer = batchGroup.uvBuffer,
                          let tangentBuffer = batchGroup.tangentBuffer,
                          let indexBuffer = batchGroup.indexBuffer
                    else { continue }

                    if shouldRenderSceneChannelsAsWireframe(batchGroup.sceneChannels) { continue }
                    let material = batchGroup.material
                    if material.hasTransparency { continue }

                    renderEncoder.setVertexBytes(&batchUniforms, length: MemoryLayout<Uniforms>.stride, index: Int(modelPassUniformIndex.rawValue))
                    renderEncoder.setVertexBuffer(positionBuffer, offset: 0, index: Int(modelPassVerticesIndex.rawValue))
                    renderEncoder.setVertexBuffer(normalBuffer, offset: 0, index: Int(modelPassNormalIndex.rawValue))
                    renderEncoder.setVertexBuffer(uvBuffer, offset: 0, index: Int(modelPassUVIndex.rawValue))
                    renderEncoder.setVertexBuffer(tangentBuffer, offset: 0, index: Int(modelPassTangentIndex.rawValue))
                    renderEncoder.setVertexBuffer(positionBuffer, offset: 0, index: Int(modelPassJointIdIndex.rawValue))
                    renderEncoder.setVertexBuffer(positionBuffer, offset: 0, index: Int(modelPassJointWeightsIndex.rawValue))

                    var hasArmature = false
                    renderEncoder.setVertexBytes(&hasArmature, length: MemoryLayout<Bool>.stride, index: Int(modelPassHasArmature.rawValue))
                    var identity = matrix_identity_float4x4
                    renderEncoder.setVertexBytes(&identity, length: MemoryLayout<simd_float4x4>.stride, index: Int(modelPassJointTransformIndex.rawValue))

                    renderEncoder.setFragmentBytes(&batchUniforms, length: MemoryLayout<Uniforms>.stride, index: Int(modelPassFragmentUniformIndex.rawValue))

                    var stScale: Float = material.stScale
                    renderEncoder.setFragmentBytes(&stScale, length: MemoryLayout<Float>.stride, index: Int(modelPassFragmentSTScaleIndex.rawValue))
                    var pomQuality = Self.currentPOMQualityUniform()
                    renderEncoder.setFragmentBytes(&pomQuality, length: MemoryLayout<POMQualityUniform>.stride, index: Int(modelPassFragmentPOMQualityIndex.rawValue))
                    renderEncoder.setFragmentTexture(material.baseColor.texture, index: Int(modelPassBaseTextureIndex.rawValue))
                    renderEncoder.setFragmentSamplerState(material.baseColor.sampler, index: Int(modelPassBaseSamplerIndex.rawValue))
                    renderEncoder.setFragmentTexture(material.roughness.texture, index: Int(modelPassRoughnessTextureIndex.rawValue))
                    renderEncoder.setFragmentSamplerState(material.roughness.sampler, index: Int(modelPassMaterialSamplerIndex.rawValue))
                    renderEncoder.setFragmentTexture(material.metallic.texture, index: Int(modelPassMetallicTextureIndex.rawValue))

                    var hasNormal = (material.normal.texture != nil)
                    renderEncoder.setFragmentBytes(&hasNormal, length: MemoryLayout<Bool>.stride, index: Int(modelPassFragmentHasNormalTextureIndex.rawValue))
                    var normalIsPackedXY = material.normalIsPackedXY
                    renderEncoder.setFragmentBytes(&normalIsPackedXY, length: MemoryLayout<Bool>.stride, index: Int(modelPassFragmentNormalIsPackedXYIndex.rawValue))

                    var materialParameters = MaterialParametersUniform()
                    materialParameters.specular = material.specular
                    materialParameters.specularTint = material.specularTint
                    materialParameters.subsurface = material.subsurface
                    materialParameters.anisotropic = material.anisotropic
                    materialParameters.sheen = material.sheen
                    materialParameters.sheenTint = material.sheenTint
                    materialParameters.clearCoat = material.clearCoat
                    materialParameters.clearCoatGloss = material.clearCoatGloss
                    materialParameters.baseColor = material.baseColorValue
                    materialParameters.roughness = material.roughnessValue
                    materialParameters.metallic = material.metallicValue
                    materialParameters.ior = material.ior
                    materialParameters.edgeTint = material.edgeTint
                    materialParameters.alphaCutoff = material.alphaCutoff
                    materialParameters.passthroughAlpha = passthroughGhostAlpha(for: batchGroup)
                    materialParameters.alphaMode = Int32(material.alphaMode.rawValue)
                    materialParameters.interactWithLight = material.interactWithLight
                    materialParameters.emmissive = material.emissiveValue
                    applyMaterialTextureState(material: material, materialParameters: &materialParameters)
                    applyLODDebugColorOverride(batchGroup: batchGroup, materialParameters: &materialParameters)
                    applyStreamingTierDebugColorOverride(batchMaterial: material, materialParameters: &materialParameters)

                    let plain = plainModelPipeline != nil && modelDrawNeverDiscards(materialParameters)
                    if plain != plainBound {
                        renderEncoder.setRenderPipelineState((plain ? plainModelPipeline! : modelPipeline).pipelineState!)
                        plainBound = plain
                    }
                    if plain { renderInfo.opaqueDrawsPlain += 1 } else { renderInfo.opaqueDrawsDiscarding += 1 }

                    renderEncoder.setFragmentBytes(&materialParameters, length: MemoryLayout<MaterialParametersUniform>.stride, index: Int(modelPassFragmentMaterialParameterIndex.rawValue))
                    renderEncoder.setFragmentTexture(material.normal.texture, index: Int(modelPassNormalTextureIndex.rawValue))
                    renderEncoder.setFragmentSamplerState(material.normal.sampler, index: Int(modelPassNormalSamplerIndex.rawValue))
                    renderEncoder.setFragmentTexture(material.height.texture, index: Int(modelPassHeightTextureIndex.rawValue))
                    renderEncoder.setFragmentSamplerState(material.height.sampler, index: Int(modelPassHeightSamplerIndex.rawValue))
                    renderEncoder.setFragmentTexture(material.emissive.texture, index: Int(modelPassEmissiveTextureIndex.rawValue))

                    renderEncoder.drawIndexedPrimitivesTracked(
                        type: .triangle,
                        indexCount: batchGroup.indexCount,
                        indexType: .uint32,
                        indexBuffer: indexBuffer,
                        indexBufferOffset: 0,
                        category: .opaque,
                        batched: true
                    )
                }
            }
        }

        // ── Sub-pass 1c: Instanced geometry ─────────────────────────────────────
        if let instancedPipeline {
            lastOpaqueInstancedDrawCounts = encodeInstancedOpaqueDraws(
                &instancedDraws,
                pipeline: instancedPipeline,
                plainPipeline: plainInstancedPipeline,
                renderEncoder: renderEncoder,
                commandBuffer: commandBuffer,
                viewMatrix: viewMatrix,
                projectionMatrix: pass.projectionMatrix,
                cameraPosition: pass.cameraPosition,
                unjitteredViewProjection: pass.unjitteredViewProjection,
                prevViewProjection: pass.prevViewProjection,
                pomQuality: pass.pomQuality
            )
        } else {
            lastOpaqueInstancedDrawCounts = InstancedDrawCounts()
        }

        // ── Sub-pass 2: Lighting quad ────────────────────────────────────────────
        // When the geometry lit itself whole per fragment, the lit attachment holds the frame
        // already and the quad stands down: the pass ends here, on device and in the simulator.
        if renderInfo.perFragmentLightingBuilt {
            renderEncoder.updateFence(renderInfo.fence, after: .fragment)
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
            combinedEncoderClosed = true
            return
        }
        // Device: reads G-buffer from tile memory via [[color(N)]] framebuffer fetch
        // in the same encoder — no G-buffer textures are bound.
        // Simulator: framebuffer fetch is unsupported, so end the G-buffer encoder
        // (attachments were stored) and light in a second encoder that samples the
        // G-buffer textures with the texture-based fragmentLightShader.
        #if targetEnvironment(simulator)
            renderEncoder.updateFence(renderInfo.fence, after: .fragment)
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
            combinedEncoderClosed = true

            guard let lightPassDescriptor = renderInfo.deferredRenderPassDescriptor else {
                handleError(.renderPassCreationFailed, "Deferred render pass descriptor not initialized")
                return
            }
            // deferredColorMap was cleared by the G-buffer pass (attachment 5); the
            // fullscreen quad overwrites every pixel. Preserve opaque depth for
            // transparency and post-process consumers.
            lightPassDescriptor.colorAttachments[0].loadAction = .load
            lightPassDescriptor.colorAttachments[0].storeAction = .store
            lightPassDescriptor.depthAttachment.loadAction = .load
            lightPassDescriptor.depthAttachment.storeAction = .store

            GPUPassTiming.shared.attach(lightPassDescriptor, "Light")
            guard let lightEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: lightPassDescriptor) else {
                handleError(.renderPassCreationFailed, "Light Pass (Simulator)")
                return
            }
            lightEncoder.label = "Light Pass (Simulator)"
            lightEncoder.pushDebugGroup("Light Pass (Simulator)")
            lightEncoder.waitForFence(renderInfo.fence, before: .fragment)

            // G-buffer textures (stored by the previous encoder).
            lightEncoder.setFragmentTexture(textureResources.colorMap, index: Int(lightPassAlbedoTextureIndex.rawValue))
            lightEncoder.setFragmentTexture(textureResources.normalMap, index: Int(lightPassNormalTextureIndex.rawValue))
            lightEncoder.setFragmentTexture(textureResources.positionMap, index: Int(lightPassPositionTextureIndex.rawValue))
            lightEncoder.setFragmentTexture(textureResources.materialMap, index: Int(lightPassMaterialTextureIndex.rawValue))

            // SSAO runs after this pass in the graph (same as the TBDR path, where
            // ambient occlusion is fixed at 1.0), so disable it here too.
            lightEncoder.setFragmentTexture(textureResources.ssaoBlurTexture, index: Int(lightPassSSAOTextureIndex.rawValue))
            var ssaoEnabledForLightPass = false
            lightEncoder.setFragmentBytes(&ssaoEnabledForLightPass, length: MemoryLayout<Bool>.size, index: Int(lightPassSSAOEnabledIndex.rawValue))

            let lightQuadEncoder: MTLRenderCommandEncoder = lightEncoder
        #else
            let lightQuadEncoder: MTLRenderCommandEncoder = renderEncoder
        #endif

        // The tile stage lights each pixel once per colour it holds; the quad lights every
        // sample. Same encoder and the same inputs either way; only the binding differs.
        let lights = LightStageBinder(encoder: lightQuadEncoder, tile: tileLightState != nil)
        if let tileLightState {
            lightQuadEncoder.setRenderPipelineState(tileLightState)
        } else {
            lightQuadEncoder.setRenderPipelineState(lightPipeline.pipelineState!)
            if let depthState = lightPipeline.depthState {
                lightQuadEncoder.setDepthStencilState(depthState)
            }
            lightQuadEncoder.setVertexBuffer(bufferResources.quadVerticesBuffer, offset: 0, index: 0)
            lightQuadEncoder.setVertexBuffer(bufferResources.quadTexCoordsBuffer, offset: 0, index: 1)
        }

        var effectiveCamPos = shadingCameraPosition(cameraComponent)
        lights.setBytes(&effectiveCamPos, length: MemoryLayout<simd_float3>.stride, index: Int(lightPassCameraPositionIndex.rawValue))

        lights.setBytes(&csmUniforms, length: MemoryLayout<CSMUniforms>.stride, index: Int(lightPassLightOrthoViewMatrixIndex.rawValue))

        lights.setTexture(textureResources.csmShadowMap, index: Int(lightPassShadowTextureIndex.rawValue))
        lights.setTexture(textureResources.pointShadowCubeMap, index: Int(lightPassPointShadowTextureIndex.rawValue))
        lights.setBytes(&pointShadowUniforms, length: MemoryLayout<PointShadowUniforms>.stride, index: Int(lightPassPointShadowUniformIndex.rawValue))
        lights.setTexture(textureResources.spotShadowMap, index: Int(lightPassSpotShadowTextureIndex.rawValue))
        lights.setBytes(&spotShadowUniforms, length: MemoryLayout<SpotShadowUniforms>.stride, index: Int(lightPassSpotShadowUniformIndex.rawValue))
        lights.setTexture(environmentLighting.irradianceMap, index: Int(lightPassIBLIrradianceTextureIndex.rawValue))
        lights.setTexture(environmentLighting.specularMap, index: Int(lightPassIBLSpecularTextureIndex.rawValue))
        lights.setTexture(environmentLighting.brdfMap, index: Int(lightPassIBLBRDFMapTextureIndex.rawValue))
        lights.setTexture(textureResources.areaTextureLTCMag, index: Int(lightPassAreaLTCMagTextureIndex.rawValue))
        lights.setTexture(textureResources.areaTextureLTCMat, index: Int(lightPassAreaLTCMatTextureIndex.rawValue))

        lights.setBytes(&lightParams, length: MemoryLayout<LightParameters>.stride, index: Int(lightPassLightParamsIndex.rawValue))

        if let pointLights {
            lights.setBuffer(pointLights, offset: 0, index: Int(lightPassPointLightsIndex.rawValue))
        }
        if let spotLights {
            lights.setBuffer(spotLights, offset: 0, index: Int(lightPassSpotLightsIndex.rawValue))
        }
        if let areaLights {
            lights.setBuffer(areaLights, offset: 0, index: Int(lightPassAreaLightsIndex.rawValue))
        }

        lights.setBytes(&brdfParameters, length: MemoryLayout<IBLParamsUniform>.stride, index: Int(lightPassIBLParamIndex.rawValue))
        lights.setBytes(&lightPassRotationAngle, length: MemoryLayout<Float>.stride, index: Int(lightPassIBLRotationAngleIndex.rawValue))

        var isGameMode = gameMode
        lights.setBytes(&isGameMode, length: MemoryLayout<Bool>.size, index: Int(lightPassGameModeIndex.rawValue))

        if tileLightState != nil {
            // One thread per pixel of the tile Metal chose for this pass.
            lightQuadEncoder.dispatchThreadsPerTile(MTLSize(width: lightQuadEncoder.tileWidth, height: lightQuadEncoder.tileHeight, depth: 1))
        } else {
            lightQuadEncoder.drawIndexedPrimitivesTracked(
                type: .triangle,
                indexCount: 6,
                indexType: .uint16,
                indexBuffer: bufferResources.quadIndexBuffer!,
                indexBufferOffset: 0
            )
        }

        lightQuadEncoder.updateFence(renderInfo.fence, after: .fragment)
        // Ends the shared TBDR encoder on device, the standalone light encoder
        // in the simulator (its G-buffer encoder was ended above).
        lightQuadEncoder.popDebugGroup()
        lightQuadEncoder.endEncoding()
        // On device lightQuadEncoder is renderEncoder itself — this close is
        // the one the safety-net defer is watching.
        combinedEncoderClosed = true
    }

    static let ssaoExecution: RenderPassExecution = { commandBuffer in
        guard let camera = CameraSystem.shared.activeCamera, let cameraComponent = scene.get(component: CameraComponent.self, for: camera) else {
            handleError(.noActiveCamera)
            return
        }

        guard let ssaoPipeline = PipelineManager.shared.renderPipelinesByType[.ssao] else {
            handleError(.pipelineStateNulled, "ssaoPipeline is nil")
            return
        }

        if !ssaoPipeline.success {
            handleError(.pipelineStateNulled, ssaoPipeline.name!)
            return
        }

        guard let renderPassDescriptor = renderInfo.ssaoRenderPassDescriptor else {
            handleError(.renderPassCreationFailed, "SSAO render pass descriptor not initialized")
            return
        }

        // set the states for the pipeline
        renderPassDescriptor.colorAttachments[0].loadAction = MTLLoadAction.clear
        renderPassDescriptor.colorAttachments[0].clearColor = MTLClearColorMake(1.0, 1.0, 1.0, 1.0)
        renderPassDescriptor.colorAttachments[0].storeAction = MTLStoreAction.store

        // set your encoder here
        GPUPassTiming.shared.attach(renderPassDescriptor, "SSAO")
        guard
            let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor)
        else {
            handleError(.renderPassCreationFailed, "SSAO Pass")
            return
        }

        defer {
            // Make sure no matter what we end the encoding at the end of the function
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }

        renderEncoder.label = "SSAO Pass"

        renderEncoder.pushDebugGroup("SSAO Pass")

        renderEncoder.setRenderPipelineState(ssaoPipeline.pipelineState!)
        // renderEncoder.setDepthStencilState(ssaoPipeline.depthState)
        renderEncoder.waitForFence(renderInfo.fence, before: .vertex)

        renderEncoder.setVertexBuffer(bufferResources.quadVerticesBuffer, offset: 0, index: 0)
        renderEncoder.setVertexBuffer(bufferResources.quadTexCoordsBuffer, offset: 0, index: 1)

        renderEncoder.setFragmentTexture(textureResources.depthMap, index: Int(ssaoDepthTextureIndex.rawValue))

        // ssao properties
        renderEncoder.setFragmentBytes(
            &SSAOParams.shared.radius,
            length: MemoryLayout<Float>.stride,
            index: Int(ssaoPassRadiusIndex.rawValue)
        )

        renderEncoder.setFragmentBytes(
            &SSAOParams.shared.bias,
            length: MemoryLayout<Float>.stride,
            index: Int(ssaoPassBiasIndex.rawValue)
        )

        renderEncoder.setFragmentBytes(
            &SSAOParams.shared.intensity,
            length: MemoryLayout<Float>.stride,
            index: Int(ssaoPassIntensityIndex.rawValue)
        )

        renderEncoder.setFragmentBytes(
            &SSAOParams.shared.enabled,
            length: MemoryLayout<Bool>.stride,
            index: Int(ssaoPassEnabledIndex.rawValue)
        )

        renderEncoder.setFragmentBytes(&renderInfo.viewPort, length: MemoryLayout<simd_float2>.stride, index: Int(ssaoPassViewPortIndex.rawValue))

        var frustumPlanes = simd_float2(near, far)
        renderEncoder.setFragmentBytes(&frustumPlanes, length: MemoryLayout<simd_float2>.stride, index: Int(ssaoPassFrustumIndex.rawValue))

        var reverseZ = renderInfo.reverseZEnabled
        renderEncoder.setFragmentBytes(&reverseZ, length: MemoryLayout<Bool>.stride, index: Int(ssaoPassReverseZIndex.rawValue))

        var projScale = simd_float2(renderInfo.perspectiveSpace.columns.0.x, renderInfo.perspectiveSpace.columns.1.y)
        renderEncoder.setFragmentBytes(&projScale, length: MemoryLayout<simd_float2>.stride, index: Int(ssaoPassProjScaleIndex.rawValue))
        // The eye's rasterization rate map (XR foveation): the depth was drawn through it, so
        // the view positions are rebuilt from where its texels sit on screen, not in the texture.
        bindRateMap(
            renderInfo.xrFoveation?.rateMapData,
            toFragmentsOf: renderEncoder,
            dataIndex: Int(ssaoPassRateMapDataIndex.rawValue),
            sizesIndex: Int(ssaoPassRateMapSizesIndex.rawValue)
        )
        // set the draw command

        renderEncoder.drawIndexedPrimitivesTracked(
            type: .triangle,
            indexCount: 6,
            indexType: .uint16,
            indexBuffer: bufferResources.quadIndexBuffer!,
            indexBufferOffset: 0
        )

        renderEncoder.updateFence(renderInfo.fence, after: .fragment)
    }

    static let ssaoBlurExecution: RenderPassExecution = { commandBuffer in
        guard let ssaoBlurPipeline = PipelineManager.shared.renderPipelinesByType[.ssaoBlur] else {
            handleError(.pipelineStateNulled, "ssaoBlurPipeline is nil")
            return
        }

        if !ssaoBlurPipeline.success {
            handleError(.pipelineStateNulled, ssaoBlurPipeline.name!)
            return
        }

        guard let renderPassDescriptor = renderInfo.ssaoBlurRenderPassDescriptor else {
            handleError(.renderPassCreationFailed, "SSAO Blur render pass descriptor not initialized")
            return
        }

        // set the states for the pipeline
        renderPassDescriptor.colorAttachments[0].loadAction = MTLLoadAction.load
        renderPassDescriptor.colorAttachments[0].clearColor = MTLClearColorMake(1.0, 1.0, 1.0, 1.0)
        renderPassDescriptor.colorAttachments[0].storeAction = MTLStoreAction.store

        // clear it so that it doesn't have any effect on the final output
        renderInfo.ssaoBlurRenderPassDescriptor.depthAttachment.loadAction = .clear
        renderInfo.ssaoRenderPassDescriptor.colorAttachments[Int(colorTarget.rawValue)].loadAction = .load

        // set your encoder here
        GPUPassTiming.shared.attach(renderPassDescriptor, "SSAO")
        guard
            let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor)
        else {
            handleError(.renderPassCreationFailed, "SSAO Blur Pass")
            return
        }

        defer {
            // Make sure no matter what we end the encoding at the end of the function
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }

        renderEncoder.label = "SSAO Blur Pass"

        renderEncoder.pushDebugGroup("SSAO Blur Pass")

        renderEncoder.setRenderPipelineState(ssaoBlurPipeline.pipelineState!)
        // renderEncoder.setDepthStencilState(ssaoBlurPipeline.depthState)
        renderEncoder.waitForFence(renderInfo.fence, before: .vertex)

        renderEncoder.setVertexBuffer(bufferResources.quadVerticesBuffer, offset: 0, index: 0)
        renderEncoder.setVertexBuffer(bufferResources.quadTexCoordsBuffer, offset: 0, index: 1)

        // pass ssao resources
        renderEncoder.setFragmentTexture(textureResources.ssaoTexture, index: 0)

        renderEncoder.setFragmentBytes(
            &SSAOParams.shared.enabled,
            length: MemoryLayout<Bool>.stride,
            index: 0
        )
        // set the draw command

        renderEncoder.drawIndexedPrimitivesTracked(
            type: .triangle,
            indexCount: 6,
            indexType: .uint16,
            indexBuffer: bufferResources.quadIndexBuffer!,
            indexBufferOffset: 0
        )

        renderEncoder.updateFence(renderInfo.fence, after: .fragment)
    }

    // MARK: - Optimized SSAO Execution with Quality Tiers

    public static let ssaoOptimizedExecution: RenderPassExecution = { commandBuffer in
        // Skip SSAO entirely if disabled
        if !SSAOParams.shared.enabled {
            return
        }

        let quality = SSAOParams.shared.quality
        let startTime = CACurrentMediaTime()

        // Execute based on quality tier
        if quality.resolutionScale < 1.0 {
            // Low-res path: SSAO -> Blur (bilateral or simple) -> Upsample
            ssaoLowResExecution(commandBuffer)

            if quality.useBilateralBlur {
                ssaoBilateralBlurExecution(commandBuffer)
            } else {
                ssaoSimpleBlurExecution(commandBuffer)
            }

            ssaoUpsampleExecution(commandBuffer)
        } else {
            // Full-res path: SSAO -> Blur
            ssaoExecution(commandBuffer)

            if quality.useBilateralBlur {
                ssaoBilateralBlurFullResExecution(commandBuffer)
            } else {
                ssaoBlurExecution(commandBuffer)
            }
        }

        // Record timing
        commandBuffer.addCompletedHandler { _ in
            /*
             let endTime = CACurrentMediaTime()
             let elapsed = (endTime - startTime) * 1000.0 // ms

             SSAOParams.shared.lastSSAOTime = elapsed
             SSAOParams.shared.frameCount += 1

             // Rolling average over 60 frames
             let alpha = 1.0 / min(Double(SSAOParams.shared.frameCount), 60.0)
             SSAOParams.shared.avgSSAOTime = SSAOParams.shared.avgSSAOTime * (1.0 - alpha) + elapsed * alpha

             // Log periodically
             if SSAOParams.shared.frameCount % 60 == 0 {
                 print("🔍 SSAO Performance:")
                 print("   Quality: \(quality)")
                 print("   Resolution: \(quality.resolutionScale)x")
                 print("   Samples: \(quality.sampleCount)")
                 print("   Avg Time: \(String(format: "%.2f", SSAOParams.shared.avgSSAOTime)) ms")
             }
              */
        }
    }

    // MARK: - Low-Resolution SSAO Pass

    private static let ssaoLowResExecution: RenderPassExecution = { commandBuffer in
        guard let camera = CameraSystem.shared.activeCamera, let cameraComponent = scene.get(component: CameraComponent.self, for: camera) else {
            handleError(.noActiveCamera)
            return
        }

        guard let ssaoPipeline = PipelineManager.shared.renderPipelinesByType[.ssao] else {
            handleError(.pipelineStateNulled, "ssaoPipeline is nil")
            return
        }

        if !ssaoPipeline.success {
            handleError(.pipelineStateNulled, ssaoPipeline.name!)
            return
        }

        guard let renderPassDescriptor = renderInfo.ssaoLowResRenderPassDescriptor else {
            handleError(.renderPassCreationFailed, "SSAO low-res render pass descriptor not initialized")
            return
        }

        GPUPassTiming.shared.attach(renderPassDescriptor, "SSAO")
        guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor) else {
            handleError(.renderPassCreationFailed, "SSAO Low-Res Pass")
            return
        }

        defer {
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }

        renderEncoder.label = "SSAO Low-Res Pass"
        renderEncoder.pushDebugGroup("SSAO Low-Res Pass")

        renderEncoder.setRenderPipelineState(ssaoPipeline.pipelineState!)
        renderEncoder.waitForFence(renderInfo.fence, before: .vertex)

        renderEncoder.setVertexBuffer(bufferResources.quadVerticesBuffer, offset: 0, index: 0)
        renderEncoder.setVertexBuffer(bufferResources.quadTexCoordsBuffer, offset: 0, index: 1)

        renderEncoder.setFragmentTexture(textureResources.depthMap, index: Int(ssaoDepthTextureIndex.rawValue))

        // Use low-res viewport for sampling calculations
        let quality = SSAOParams.shared.quality
        var lowResViewPort = renderInfo.viewPort * quality.resolutionScale
        renderEncoder.setFragmentBytes(&lowResViewPort, length: MemoryLayout<simd_float2>.stride, index: Int(ssaoPassViewPortIndex.rawValue))

        var frustumPlanes = simd_float2(near, far)
        renderEncoder.setFragmentBytes(&frustumPlanes, length: MemoryLayout<simd_float2>.stride, index: Int(ssaoPassFrustumIndex.rawValue))

        var reverseZ = renderInfo.reverseZEnabled
        renderEncoder.setFragmentBytes(&reverseZ, length: MemoryLayout<Bool>.stride, index: Int(ssaoPassReverseZIndex.rawValue))

        var projScale = simd_float2(renderInfo.perspectiveSpace.columns.0.x, renderInfo.perspectiveSpace.columns.1.y)
        renderEncoder.setFragmentBytes(&projScale, length: MemoryLayout<simd_float2>.stride, index: Int(ssaoPassProjScaleIndex.rawValue))
        // The eye's rasterization rate map (XR foveation): the depth was drawn through it, so
        // the view positions are rebuilt from where its texels sit on screen, not in the texture.
        bindRateMap(
            renderInfo.xrFoveation?.rateMapData,
            toFragmentsOf: renderEncoder,
            dataIndex: Int(ssaoPassRateMapDataIndex.rawValue),
            sizesIndex: Int(ssaoPassRateMapSizesIndex.rawValue)
        )

        // SSAO properties
        renderEncoder.setFragmentBytes(&SSAOParams.shared.radius, length: MemoryLayout<Float>.stride, index: Int(ssaoPassRadiusIndex.rawValue))
        renderEncoder.setFragmentBytes(&SSAOParams.shared.bias, length: MemoryLayout<Float>.stride, index: Int(ssaoPassBiasIndex.rawValue))
        renderEncoder.setFragmentBytes(&SSAOParams.shared.intensity, length: MemoryLayout<Float>.stride, index: Int(ssaoPassIntensityIndex.rawValue))
        renderEncoder.setFragmentBytes(&SSAOParams.shared.enabled, length: MemoryLayout<Bool>.stride, index: Int(ssaoPassEnabledIndex.rawValue))

        renderEncoder.drawIndexedPrimitivesTracked(
            type: .triangle,
            indexCount: 6,
            indexType: .uint16,
            indexBuffer: bufferResources.quadIndexBuffer!,
            indexBufferOffset: 0
        )

        renderEncoder.updateFence(renderInfo.fence, after: .fragment)
    }

    // MARK: - Bilateral Blur (Separable, Two-Pass)

    private static let ssaoBilateralBlurExecution: RenderPassExecution = { commandBuffer in
        guard let bilateralPipeline = PipelineManager.shared.renderPipelinesByType[.ssaoBilateralBlur] else {
            handleError(.pipelineStateNulled, "ssaoBilateralBlur is nil")
            return
        }

        if !bilateralPipeline.success {
            handleError(.pipelineStateNulled, bilateralPipeline.name!)
            return
        }

        // Horizontal pass
        ssaoBilateralBlurPass(
            commandBuffer: commandBuffer,
            pipeline: bilateralPipeline,
            sourceTexture: textureResources.ssaoTextureLowRes!,
            destinationDescriptor: renderInfo.ssaoBlurHorizontalRenderPassDescriptor!,
            direction: simd_float2(1.0, 0.0),
            label: "SSAO Bilateral Blur Horizontal"
        )

        // Vertical pass
        ssaoBilateralBlurPass(
            commandBuffer: commandBuffer,
            pipeline: bilateralPipeline,
            sourceTexture: textureResources.ssaoBlurHorizontal!,
            destinationDescriptor: renderInfo.ssaoBlurVerticalRenderPassDescriptor!,
            direction: simd_float2(0.0, 1.0),
            label: "SSAO Bilateral Blur Vertical"
        )
    }

    private static func ssaoBilateralBlurPass(
        commandBuffer: MTLCommandBuffer,
        pipeline: RenderPipeline,
        sourceTexture: MTLTexture,
        destinationDescriptor: MTLRenderPassDescriptor,
        direction: simd_float2,
        label: String
    ) {
        GPUPassTiming.shared.attach(destinationDescriptor, "SSAO")
        guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: destinationDescriptor) else {
            handleError(.renderPassCreationFailed, label)
            return
        }

        defer {
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }

        renderEncoder.label = label
        renderEncoder.pushDebugGroup(label)

        renderEncoder.setRenderPipelineState(pipeline.pipelineState!)
        // renderEncoder.setDepthStencilState(pipeline.depthState)
        renderEncoder.waitForFence(renderInfo.fence, before: .vertex)

        renderEncoder.setVertexBuffer(bufferResources.quadVerticesBuffer, offset: 0, index: 0)
        renderEncoder.setVertexBuffer(bufferResources.quadTexCoordsBuffer, offset: 0, index: 1)

        // Bind source SSAO texture and depth
        renderEncoder.setFragmentTexture(sourceTexture, index: 0)
        renderEncoder.setFragmentTexture(textureResources.depthMap, index: 1)

        var blurDirection = direction
        renderEncoder.setFragmentBytes(&blurDirection, length: MemoryLayout<simd_float2>.stride, index: 0)

        var enabled = SSAOParams.shared.enabled
        renderEncoder.setFragmentBytes(&enabled, length: MemoryLayout<Bool>.stride, index: 1)

        var frustumPlanes = simd_float2(near, far)
        renderEncoder.setFragmentBytes(&frustumPlanes, length: MemoryLayout<simd_float2>.stride, index: 2)

        var reverseZ = renderInfo.reverseZEnabled
        renderEncoder.setFragmentBytes(&reverseZ, length: MemoryLayout<Bool>.stride, index: 3)

        renderEncoder.drawIndexedPrimitivesTracked(
            type: .triangle,
            indexCount: 6,
            indexType: .uint16,
            indexBuffer: bufferResources.quadIndexBuffer!,
            indexBufferOffset: 0
        )

        renderEncoder.updateFence(renderInfo.fence, after: .fragment)
    }

    // MARK: - Simple Blur (Fast Path)

    private static let ssaoSimpleBlurExecution: RenderPassExecution = { commandBuffer in
        guard let ssaoBlurPipeline = PipelineManager.shared.renderPipelinesByType[.ssaoBlur] else {
            handleError(.pipelineStateNulled, "ssaoBlurPipeline is nil")
            return
        }

        if !ssaoBlurPipeline.success {
            handleError(.pipelineStateNulled, ssaoBlurPipeline.name!)
            return
        }

        guard let renderPassDescriptor = renderInfo.ssaoBlurVerticalRenderPassDescriptor else {
            handleError(.renderPassCreationFailed, "SSAO Blur render pass descriptor not initialized")
            return
        }

        GPUPassTiming.shared.attach(renderPassDescriptor, "SSAO")
        guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor) else {
            handleError(.renderPassCreationFailed, "SSAO Blur Pass")
            return
        }

        defer {
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }

        renderEncoder.label = "SSAO Simple Blur Pass"
        renderEncoder.pushDebugGroup("SSAO Simple Blur Pass")

        renderEncoder.setRenderPipelineState(ssaoBlurPipeline.pipelineState!)
        renderEncoder.waitForFence(renderInfo.fence, before: .vertex)

        renderEncoder.setVertexBuffer(bufferResources.quadVerticesBuffer, offset: 0, index: 0)
        renderEncoder.setVertexBuffer(bufferResources.quadTexCoordsBuffer, offset: 0, index: 1)

        renderEncoder.setFragmentTexture(textureResources.ssaoTextureLowRes, index: 0)
        renderEncoder.setFragmentBytes(&SSAOParams.shared.enabled, length: MemoryLayout<Bool>.stride, index: 0)

        renderEncoder.drawIndexedPrimitivesTracked(
            type: .triangle,
            indexCount: 6,
            indexType: .uint16,
            indexBuffer: bufferResources.quadIndexBuffer!,
            indexBufferOffset: 0
        )

        renderEncoder.updateFence(renderInfo.fence, after: .fragment)
    }

    // MARK: - Upsample Pass

    private static let ssaoUpsampleExecution: RenderPassExecution = { commandBuffer in
        guard let upsamplePipeline = PipelineManager.shared.renderPipelinesByType[.ssaoUpsample] else {
            handleError(.pipelineStateNulled, "ssaoUpsample is nil")
            return
        }

        if !upsamplePipeline.success {
            handleError(.pipelineStateNulled, upsamplePipeline.name!)
            return
        }

        guard let renderPassDescriptor = renderInfo.ssaoUpsampleRenderPassDescriptor else {
            handleError(.renderPassCreationFailed, "SSAO Upsample render pass descriptor not initialized")
            return
        }

        GPUPassTiming.shared.attach(renderPassDescriptor, "SSAO")
        guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor) else {
            handleError(.renderPassCreationFailed, "SSAO Upsample Pass")
            return
        }

        defer {
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }

        renderEncoder.label = "SSAO Upsample Pass"
        renderEncoder.pushDebugGroup("SSAO Upsample Pass")

        renderEncoder.setRenderPipelineState(upsamplePipeline.pipelineState!)
        renderEncoder.waitForFence(renderInfo.fence, before: .vertex)

        renderEncoder.setVertexBuffer(bufferResources.quadVerticesBuffer, offset: 0, index: 0)
        renderEncoder.setVertexBuffer(bufferResources.quadTexCoordsBuffer, offset: 0, index: 1)

        // Source: low-res blurred SSAO
        renderEncoder.setFragmentTexture(textureResources.ssaoBlurTextureLowRes, index: 0)

        // Reference: full-res depth for edge-aware upsampling
        renderEncoder.setFragmentTexture(textureResources.depthMap, index: 1)

        var useDepthAware = SSAOParams.shared.quality.useDepthAwareUpsample
        renderEncoder.setFragmentBytes(&useDepthAware, length: MemoryLayout<Bool>.stride, index: 0)

        renderEncoder.drawIndexedPrimitivesTracked(
            type: .triangle,
            indexCount: 6,
            indexType: .uint16,
            indexBuffer: bufferResources.quadIndexBuffer!,
            indexBufferOffset: 0
        )

        renderEncoder.updateFence(renderInfo.fence, after: .fragment)
    }

    // MARK: - Full-Res Bilateral Blur

    private static let ssaoBilateralBlurFullResExecution: RenderPassExecution = { commandBuffer in
        // For now, use existing box blur for full-res
        // TODO: Implement dedicated full-res bilateral blur if needed
        ssaoBlurExecution(commandBuffer)
    }

    // lightExecution has been removed. Lighting now runs inside combinedModelLightExecution
    // as the third sub-pass of the TBDR G-buffer + lighting encoder. The .light pipeline
    // is the 6-attachment TBDR pipeline; using it with the old single-attachment
    // deferredRenderPassDescriptor would fail Metal validation immediately.

    @available(*, unavailable, renamed: "combinedModelLightExecution")
    public static var lightExecution: RenderPassExecution {
        fatalError()
    }

    /// Kept below for reference during SSAO tile-kernel restructure — remove after.
    private static let _legacyLightExecution_DEAD: RenderPassExecution = { commandBuffer in
        guard let lightPipeline = PipelineManager.shared.renderPipelinesByType[.light] else {
            handleError(.pipelineStateNulled, "lightPipeline is nil")
            return
        }

        if !lightPipeline.success {
            handleError(.pipelineStateNulled, lightPipeline.name!)
            return
        }

        guard let camera = CameraSystem.shared.activeCamera, let cameraComponent = scene.get(component: CameraComponent.self, for: camera) else {
            handleError(.noActiveCamera)
            return
        }

        guard let renderPassDescriptor = renderInfo.deferredRenderPassDescriptor else {
            handleError(.renderPassCreationFailed, "Deferred render pass descriptor not initialized")
            return
        }
        renderInfo.offscreenRenderPassDescriptor.depthAttachment.loadAction = .load
        // set the states for the pipeline
        renderPassDescriptor.colorAttachments[0].loadAction = MTLLoadAction.load
        renderPassDescriptor.colorAttachments[0].clearColor = MTLClearColorMake(1.0, 1.0, 1.0, 1.0)
        renderPassDescriptor.colorAttachments[0].storeAction = MTLStoreAction.store

        // Preserve opaque depth for transparency and post-process depth consumers.
        renderPassDescriptor.depthAttachment.loadAction = .load
        renderPassDescriptor.depthAttachment.storeAction = .store

        // set your encoder here
        GPUPassTiming.shared.attach(renderPassDescriptor, "Light")
        guard
            let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor)
        else {
            handleError(.renderPassCreationFailed, "Light Pass")
            return
        }

        defer {
            // Make sure no matter what we end the encoding at the end of the function
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }

        renderEncoder.label = "Light Pass"

        renderEncoder.pushDebugGroup("Light Pass")

        renderEncoder.setRenderPipelineState(lightPipeline.pipelineState!)
        renderEncoder.waitForFence(renderInfo.fence, before: .vertex)

        renderEncoder.setVertexBuffer(bufferResources.quadVerticesBuffer, offset: 0, index: 0)
        renderEncoder.setVertexBuffer(bufferResources.quadTexCoordsBuffer, offset: 0, index: 1)

        var effectiveCamPos = shadingCameraPosition(cameraComponent)
        renderEncoder.setFragmentBytes(&effectiveCamPos, length: MemoryLayout<simd_float3>.stride, index: Int(lightPassCameraPositionIndex.rawValue))

        // CSM uniforms: pack all cascade matrices + split distances into one struct.
        var csmUniforms = shadowSystem.makeUniforms()
        csmUniforms.cameraViewMatrix = SceneRootTransform.shared.effectiveViewMatrix(cameraComponent.viewSpace)
        // Apply SceneRootTransform to each cascade matrix.
        csmUniforms.lightSpaceMatrices.0 = SceneRootTransform.shared.effectiveLightMatrix(csmUniforms.lightSpaceMatrices.0)
        csmUniforms.lightSpaceMatrices.1 = SceneRootTransform.shared.effectiveLightMatrix(csmUniforms.lightSpaceMatrices.1)
        csmUniforms.lightSpaceMatrices.2 = SceneRootTransform.shared.effectiveLightMatrix(csmUniforms.lightSpaceMatrices.2)
        renderEncoder.setFragmentBytes(
            &csmUniforms, length: MemoryLayout<CSMUniforms>.stride,
            index: Int(lightPassLightOrthoViewMatrixIndex.rawValue)
        )

        // G-Buffer data
        renderEncoder.setFragmentTexture(
            renderInfo.offscreenRenderPassDescriptor.colorAttachments[Int(colorTarget.rawValue)].texture, index: Int(lightPassAlbedoTextureIndex.rawValue)
        )

        renderEncoder.setFragmentTexture(
            renderInfo.offscreenRenderPassDescriptor.colorAttachments[Int(normalTarget.rawValue)].texture, index: Int(lightPassNormalTextureIndex.rawValue)
        )

        renderEncoder.setFragmentTexture(
            renderInfo.offscreenRenderPassDescriptor.colorAttachments[Int(positionTarget.rawValue)].texture, index: Int(lightPassPositionTextureIndex.rawValue)
        )

        renderEncoder.setFragmentTexture(
            renderInfo.offscreenRenderPassDescriptor.colorAttachments[Int(materialTarget.rawValue)].texture, index: Int(lightPassMaterialTextureIndex.rawValue)
        )

        // SSAO Blur texture
        renderEncoder.setFragmentTexture(textureResources.ssaoBlurTexture, index: Int(lightPassSSAOTextureIndex.rawValue))

        // Compute Lighting
        var lightParams = getDirectionalLightParameters()

        renderEncoder.setFragmentBytes(&lightParams, length: MemoryLayout<LightParameters>.stride, index: Int(lightPassLightParamsIndex.rawValue))

        // CSM shadow array texture
        renderEncoder.setFragmentTexture(
            textureResources.csmShadowMap, index: Int(lightPassShadowTextureIndex.rawValue)
        )
        renderEncoder.setFragmentTexture(
            textureResources.pointShadowCubeMap, index: Int(lightPassPointShadowTextureIndex.rawValue)
        )
        var pointShadowUniforms = pointShadowState.makeUniforms()
        renderEncoder.setFragmentBytes(
            &pointShadowUniforms,
            length: MemoryLayout<PointShadowUniforms>.stride,
            index: Int(lightPassPointShadowUniformIndex.rawValue)
        )
        renderEncoder.setFragmentTexture(
            textureResources.spotShadowMap, index: Int(lightPassSpotShadowTextureIndex.rawValue)
        )
        var spotShadowUniforms = spotShadowState.makeUniforms()
        renderEncoder.setFragmentBytes(
            &spotShadowUniforms,
            length: MemoryLayout<SpotShadowUniforms>.stride,
            index: Int(lightPassSpotShadowUniformIndex.rawValue)
        )

        let MAX_POINT_LIGHTS = 1024
        let headerSize = 16
        // Point
        _ = uploadAndBindLights(
            buffer: bufferResources.pointLightBuffer,
            lights: getPointLights(), // [PointLight]
            maxCount: MAX_POINT_LIGHTS,
            headerSize: headerSize,
            encoder: renderEncoder,
            bufferIndex: Int(lightPassPointLightsIndex.rawValue),
            labelForErrors: "Point Lights"
        )

        // Spot
        _ = uploadAndBindLights(
            buffer: bufferResources.spotLightBuffer,
            lights: getSpotLights(), // [SpotLightUniform] or [SpotLight]
            maxCount: 1024,
            headerSize: headerSize,
            encoder: renderEncoder,
            bufferIndex: Int(lightPassSpotLightsIndex.rawValue),
            labelForErrors: "Spot Lights"
        )

        // Area
        _ = uploadAndBindLights(
            buffer: bufferResources.areaLightBuffer,
            lights: getAreaLights(), // [AreaLightUniform] or [AreaLight]
            maxCount: 1024,
            headerSize: headerSize,
            encoder: renderEncoder,
            bufferIndex: Int(lightPassAreaLightsIndex.rawValue),
            labelForErrors: "Area Lights"
        )

        // LTC Maps for Area Lights
        renderEncoder.setFragmentTexture(textureResources.areaTextureLTCMat, index: Int(lightPassAreaLTCMatTextureIndex.rawValue))

        renderEncoder.setFragmentTexture(textureResources.areaTextureLTCMag, index: Int(lightPassAreaLTCMagTextureIndex.rawValue))

        let environmentLighting = resolveCurrentEnvironmentLighting()

        // ibl
        renderEncoder.setFragmentTexture(
            environmentLighting.irradianceMap, index: Int(lightPassIBLIrradianceTextureIndex.rawValue)
        )
        renderEncoder.setFragmentTexture(
            environmentLighting.specularMap, index: Int(lightPassIBLSpecularTextureIndex.rawValue)
        )
        renderEncoder.setFragmentTexture(
            environmentLighting.brdfMap, index: Int(lightPassIBLBRDFMapTextureIndex.rawValue)
        )

        var brdfParameters = IBLParamsUniform()
        brdfParameters.applyIBL = environmentLighting.applyIBL
        brdfParameters.ambientIntensity = environmentLighting.ambientIntensity

        renderEncoder.setFragmentBytes(
            &brdfParameters, length: MemoryLayout<IBLParamsUniform>.stride,
            index: Int(lightPassIBLParamIndex.rawValue)
        )

        var lightPassRotationAngle = envRotationAngle
        renderEncoder.setFragmentBytes(
            &lightPassRotationAngle, length: MemoryLayout<Float>.stride,
            index: Int(lightPassIBLRotationAngleIndex.rawValue)
        )

        var isGameMode = gameMode
        renderEncoder.setFragmentBytes(&isGameMode, length: MemoryLayout<Bool>.size, index: Int(lightPassGameModeIndex.rawValue))

        var ssaoEnabled = SSAOParams.shared.enabled
        renderEncoder.setFragmentBytes(&ssaoEnabled, length: MemoryLayout<Bool>.size, index: Int(lightPassSSAOEnabledIndex.rawValue))

        // set the draw command

        renderEncoder.drawIndexedPrimitivesTracked(
            type: .triangle,
            indexCount: 6,
            indexType: .uint16,
            indexBuffer: bufferResources.quadIndexBuffer!,
            indexBufferOffset: 0
        )

        renderEncoder.updateFence(renderInfo.fence, after: .fragment)
    } // end _legacyLightExecution_DEAD

    /// Whether the first skipped pre-composite frame has been logged.
    private nonisolated(unsafe) static var loggedPreCompositeBypass = false

    public static let preCompositeExecution: RenderPassExecution = { commandBuffer in
        guard let preCompositePipeline = PipelineManager.shared.renderPipelinesByType[.preComposite] else {
            handleError(.pipelineStateNulled, "preCompositePipeline is nil")
            return
        }

        if !preCompositePipeline.success {
            handleError(.pipelineStateNulled, preCompositePipeline.name!)
            return
        }

        guard let renderPassDescriptor = renderInfo.sceneCompositeRenderPassDescriptor else {
            handleError(.renderPassCreationFailed, "Main render pass descriptor not initialized")
            return
        }

        // set the states for the pipeline
        renderPassDescriptor.colorAttachments[0].texture = textureResources.sceneCompositeTexture
        renderPassDescriptor.colorAttachments[0].loadAction = MTLLoadAction.clear
        renderPassDescriptor.colorAttachments[0].storeAction = MTLStoreAction.store

        if renderInfo.immersionStyle == .none || renderInfo.immersionStyle == .ar {
            renderPassDescriptor.colorAttachments[0].clearColor = MTLClearColorMake(0.0, 0.0, 0.0, 0.0)
        } else {
            renderPassDescriptor.colorAttachments[0].clearColor = MTLClearColorMake(0.0, 0.0, 0.0, Double(getAlphaForImmersionMode()))
        }

        // clear it so that it doesn't have any effect on the final output
        if gameMode == false {
            renderInfo.offscreenRenderPassDescriptor?.depthAttachment.loadAction = .clear
            renderInfo.offscreenRenderPassDescriptor?.depthAttachment.clearDepth = sceneDepthClearValue()
            renderInfo.deferredRenderPassDescriptor?.colorAttachments[0]
                .loadAction = .load

            renderInfo.gizmoRenderPassDescriptor?.colorAttachments[0].loadAction = .load
        } else {
            renderInfo.postProcessRenderPassDescriptor?.depthAttachment.loadAction = .clear
            renderInfo.postProcessRenderPassDescriptor?.depthAttachment.clearDepth = sceneDepthClearValue()
            renderInfo.offscreenRenderPassDescriptor?.depthAttachment.loadAction = .clear
            renderInfo.offscreenRenderPassDescriptor?.depthAttachment.clearDepth = sceneDepthClearValue()
            renderInfo.postProcessRenderPassDescriptor?.colorAttachments[0]
                .loadAction = .load

            renderInfo.gizmoRenderPassDescriptor?.colorAttachments[0].loadAction = .clear
        }

        // Load Gaussian texture so it isn't cleared
        renderInfo.gaussianRenderPassDescriptor?.colorAttachments[0].loadAction = .load

        // In XR passthrough nothing lies behind the scene, so with no splat, ambient-occlusion
        // or gizmo layer to join and the lit view wanted, the composite is the lit scene itself
        // and this full-screen pass would copy one texture into another (two frames' worth of
        // bandwidth per eye at the headset's resolution). The look pass reads the lit scene
        // directly instead. A registered render extension may draw into the composite, which
        // keeps the pass.
        let gameFrame = gameMode
        let finalColorTexture: MTLTexture? = gameFrame
            ? (bypassPostProcessing
                ? (renderInfo.deferredRenderPassDescriptor?.colorAttachments[0].texture
                    ?? renderInfo.postProcessRenderPassDescriptor?.colorAttachments[0].texture)
                : renderInfo.postProcessRenderPassDescriptor?.colorAttachments[0].texture)
            : renderInfo.deferredRenderPassDescriptor?.colorAttachments[0].texture
        // The splat layer holds something only on a frame the Gaussian pass drew for splat
        // entities: the pass draws the working set's entities, none when its order is empty.
        let gaussianFrameSlot = min(renderInfo.currentInFlightFrameSlot, maxInFlightCommandBuffers - 1)
        let splatLayerPresent = renderInfo.gaussianCoverageWritten
            && textureResources.gaussianColorMap != nil
            && !GaussianSharedWorkingSet.shared.entityOrder(slot: gaussianFrameSlot).isEmpty
        let copyOnly = renderInfo.preCompositeBypassEnabled
            && gameFrame
            && renderInfo.immersionStyle == .mixed
            && !SSAOParams.shared.enabled
            && !splatLayerPresent
            && renderDebugViewMode == .lit
            && !RenderExtensionRegistry.shared.hasRegisteredExtensions
        if copyOnly, let finalColorTexture {
            renderInfo.preCompositeBypassSource = finalColorTexture
            if !RenderPasses.loggedPreCompositeBypass {
                RenderPasses.loggedPreCompositeBypass = true
                print("✓ Pre-composite pass skipped: a passthrough frame with no layer to join; the look pass reads the lit scene")
            }
            return
        }
        renderInfo.preCompositeBypassSource = nil

        // set your encoder here
        GPUPassTiming.shared.attach(renderPassDescriptor, "PreComposite")
        guard
            let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor)
        else {
            handleError(.renderPassCreationFailed, "Pre Composite Pass")
            return
        }

        defer {
            // Make sure no matter what we end the encoding at the end of the function
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }

        renderEncoder.label = "Pre Composite Pass"

        renderEncoder.pushDebugGroup("Pre Composite Pass")

        renderEncoder.setRenderPipelineState(preCompositePipeline.pipelineState!)

        renderEncoder.waitForFence(renderInfo.fence, before: .vertex)

        renderEncoder.setVertexBuffer(bufferResources.quadVerticesBuffer, offset: 0, index: 0)
        renderEncoder.setVertexBuffer(bufferResources.quadTexCoordsBuffer, offset: 0, index: 1)

        renderEncoder.setFragmentTexture(
            renderInfo.environmentRenderPassDescriptor?.colorAttachments[0].texture, index: Int(prePassEnvTextureIndex.rawValue)
        )

        if gameMode == false {
            renderEncoder.setFragmentTexture(
                renderInfo.deferredRenderPassDescriptor?.colorAttachments[0].texture,
                index: Int(prePassFinalTextureIndex.rawValue)
            )

            renderEncoder.setFragmentTexture(
                textureResources.depthMap ?? renderInfo.offscreenRenderPassDescriptor?.depthAttachment.texture,
                index: Int(prePassDepthTextureIndex.rawValue)
            )
        } else {
            renderEncoder.setFragmentTexture(
                finalColorTexture,
                index: Int(prePassFinalTextureIndex.rawValue)
            )

            renderEncoder.setFragmentTexture(
                renderInfo.postProcessRenderPassDescriptor?.depthAttachment.texture, index: Int(prePassDepthTextureIndex.rawValue)
            )
        }

        renderEncoder.setFragmentTexture(renderInfo.gizmoRenderPassDescriptor?.colorAttachments[0].texture, index: Int(prePassGizmoTextureIndex.rawValue))

        // Pass the Gaussian texture
        renderEncoder.setFragmentTexture(
            renderInfo.gaussianRenderPassDescriptor?.colorAttachments[0].texture,
            index: Int(prePassGaussianTextureIndex.rawValue)
        )

        renderEncoder.setFragmentTexture(
            textureResources.ssaoBlurTexture,
            index: Int(prePassSSAOTextureIndex.rawValue)
        )

        var isGameMode = gameMode
        renderEncoder.setFragmentBytes(&isGameMode, length: MemoryLayout<Bool>.stride, index: Int(prePassGizmoBufferIndex.rawValue))

        var isPassthrough = (renderInfo.immersionStyle == UntoldImmersionMode.mixed) ? true : false

        renderEncoder.setFragmentBytes(&isPassthrough, length: MemoryLayout<Bool>.stride, index: Int(prePassPassthroughBufferIndex.rawValue))

        var ssaoEnabled = SSAOParams.shared.enabled
        renderEncoder.setFragmentBytes(&ssaoEnabled, length: MemoryLayout<Bool>.stride, index: Int(prePassSSAOEnabledIndex.rawValue))

        // The splat layer is read only on a frame the Gaussian pass drew it (see
        // gaussianExecution): on any other it holds an earlier frame, or nothing at all.
        var gaussianLayerPresent = renderInfo.gaussianCoverageWritten && textureResources.gaussianColorMap != nil
        renderEncoder.setFragmentBytes(&gaussianLayerPresent, length: MemoryLayout<Bool>.stride, index: Int(prePassGaussianLayerIndex.rawValue))

        // set the draw command

        renderEncoder.drawIndexedPrimitivesTracked(
            type: .triangle,
            indexCount: 6,
            indexType: .uint16,
            indexBuffer: bufferResources.quadIndexBuffer!,
            indexBufferOffset: 0
        )

        renderEncoder.updateFence(renderInfo.fence, after: .fragment)
    }

    public static let transparencyExecution: RenderPassExecution = { commandBuffer in
        guard let transparencyPipeline = PipelineManager.shared.renderPipelinesByType[.transparency] else {
            handleError(.pipelineStateNulled, "transparencyPipeline is nil")
            return
        }

        if transparencyPipeline.success == false {
            handleError(.pipelineStateNulled, transparencyPipeline.name!)
            return
        }

        guard let camera = CameraSystem.shared.activeCamera, let cameraComponent = scene.get(component: CameraComponent.self, for: camera) else {
            handleError(.noActiveCamera)
            return
        }

        guard let encoderDescriptor = renderInfo.deferredRenderPassDescriptor else {
            handleError(.renderPassCreationFailed, "Deferred render pass descriptor not initialized")
            return
        }

        // Load the lit opaque scene and blend transparent surfaces on top.
        encoderDescriptor.colorAttachments[0].loadAction = .load
        encoderDescriptor.colorAttachments[0].storeAction = .store

        // Preserve depth for transparency depth-testing and downstream post-process consumers.
        encoderDescriptor.depthAttachment.loadAction = .load
        encoderDescriptor.depthAttachment.storeAction = .store

        GPUPassTiming.shared.attach(encoderDescriptor, "Transparency")
        guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: encoderDescriptor)
        else {
            handleError(.renderPassCreationFailed, "Transparency Pass")
            return
        }

        defer {
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }

        renderEncoder.label = "Transparency Pass"
        applyXRFoveationViewport(renderEncoder)
        renderEncoder.pushDebugGroup("Transparency Pass")

        renderEncoder.setRenderPipelineState(transparencyPipeline.pipelineState!)

        // Which panes write their own depth is decided per material below (see the
        // isGlass/paneShowsItself check ahead of each draw) — passthrough is not an
        // exception: a clear pane over nothing still has no real depth to offer the
        // compositor, so it must not stamp the glass plane's own near depth over it.
        renderEncoder.setDepthStencilState(transparencyPipeline.depthState)
        renderEncoder.waitForFence(renderInfo.fence, before: .vertex)

        var transpCSM = shadowSystem.makeUniforms()
        transpCSM.cameraViewMatrix = SceneRootTransform.shared.effectiveViewMatrix(cameraComponent.viewSpace)
        transpCSM.lightSpaceMatrices.0 = SceneRootTransform.shared.effectiveLightMatrix(transpCSM.lightSpaceMatrices.0)
        transpCSM.lightSpaceMatrices.1 = SceneRootTransform.shared.effectiveLightMatrix(transpCSM.lightSpaceMatrices.1)
        transpCSM.lightSpaceMatrices.2 = SceneRootTransform.shared.effectiveLightMatrix(transpCSM.lightSpaceMatrices.2)
        renderEncoder.setFragmentBytes(
            &transpCSM,
            length: MemoryLayout<CSMUniforms>.stride,
            index: Int(transparencyPassLightOrthoViewMatrixIndex.rawValue)
        )

        var effectiveCamPos = shadingCameraPosition(cameraComponent)
        renderEncoder.setFragmentBytes(
            &effectiveCamPos,
            length: MemoryLayout<simd_float3>.stride,
            index: Int(transparencyPassCameraPositionIndex.rawValue)
        )

        var lightParams = getDirectionalLightParameters()
        renderEncoder.setFragmentBytes(
            &lightParams,
            length: MemoryLayout<LightParameters>.stride,
            index: Int(transparencyPassLightParamsIndex.rawValue)
        )

        let headerSize = 16
        _ = uploadAndBindLights(
            buffer: bufferResources.pointLightBuffer,
            lights: getPointLights(),
            maxCount: 1024,
            headerSize: headerSize,
            encoder: renderEncoder,
            bufferIndex: Int(transparencyPassPointLightsIndex.rawValue),
            labelForErrors: "Transparency Point Lights"
        )

        _ = uploadAndBindLights(
            buffer: bufferResources.spotLightBuffer,
            lights: getSpotLights(),
            maxCount: 1024,
            headerSize: headerSize,
            encoder: renderEncoder,
            bufferIndex: Int(transparencyPassSpotLightsIndex.rawValue),
            labelForErrors: "Transparency Spot Lights"
        )

        _ = uploadAndBindLights(
            buffer: bufferResources.areaLightBuffer,
            lights: getAreaLights(),
            maxCount: 1024,
            headerSize: headerSize,
            encoder: renderEncoder,
            bufferIndex: Int(transparencyPassAreaLightsIndex.rawValue),
            labelForErrors: "Transparency Area Lights"
        )

        renderEncoder.setFragmentTexture(
            textureResources.areaTextureLTCMat,
            index: Int(transparencyPassAreaLTCMatTextureIndex.rawValue)
        )
        renderEncoder.setFragmentTexture(
            textureResources.areaTextureLTCMag,
            index: Int(transparencyPassAreaLTCMagTextureIndex.rawValue)
        )
        let environmentLighting = resolveCurrentEnvironmentLighting()
        renderEncoder.setFragmentTexture(
            environmentLighting.irradianceMap,
            index: Int(transparencyPassIBLIrradianceTextureIndex.rawValue)
        )
        renderEncoder.setFragmentTexture(
            environmentLighting.specularMap,
            index: Int(transparencyPassIBLSpecularTextureIndex.rawValue)
        )
        renderEncoder.setFragmentTexture(
            environmentLighting.brdfMap,
            index: Int(transparencyPassIBLBRDFMapTextureIndex.rawValue)
        )
        renderEncoder.setFragmentTexture(
            textureResources.csmShadowMap,
            index: Int(transparencyPassShadowTextureIndex.rawValue)
        )

        var iblParameters = IBLParamsUniform()
        iblParameters.applyIBL = environmentLighting.applyIBL
        iblParameters.ambientIntensity = environmentLighting.ambientIntensity
        renderEncoder.setFragmentBytes(
            &iblParameters,
            length: MemoryLayout<IBLParamsUniform>.stride,
            index: Int(transparencyPassIBLParamIndex.rawValue)
        )

        var transparencyPassRotationAngle = envRotationAngle
        renderEncoder.setFragmentBytes(
            &transparencyPassRotationAngle,
            length: MemoryLayout<Float>.stride,
            index: Int(transparencyPassIBLRotationAngleIndex.rawValue)
        )

        let effectiveCameraPosition = shadingCameraPosition(cameraComponent)

        // What every draw of the pass shares, read once.
        let sceneSnapshot = RenderSceneSnapshot()
        let viewMatrix = SceneRootTransform.shared.effectiveViewMatrix(cameraComponent.viewSpace)
        let projectionMatrix = renderInfo.perspectiveSpace
        let batchingEnabled = BatchingSystem.shared.isEnabled()
        let colorsByLOD = SpatialDebugVisualization.shared.colorRenderablesByLOD
        let colorsByStreamingTier = SpatialDebugVisualization.shared.colorRenderablesByStreamingTier
        var renderModes = SceneChannelRenderModeMemo()

        // Build and sort transparent draw items back-to-front for correct alpha blending.
        var transparentEntities: [(
            entityId: EntityID,
            render: RenderComponent,
            world: WorldTransformComponent,
            deformation: DeformationComponent?,
            hasSkeleton: Bool,
            distanceSq: Float
        )] = []

        for entityId in visibleEntityIds {
            guard let entity = sceneSnapshot.entity(entityId) else { continue }
            let renderMode = renderModes.mode(of: sceneSnapshot.sceneChannels(of: entity))
            if renderMode == .hidden || renderMode == .wireframe { continue }

            if batchingEnabled, BatchingSystem.shared.isBatched(entityId: entityId) {
                continue
            }

            if !entity.traits.isDisjoint(with: [.sceneCamera, .camera, .gizmo, .light]) { continue }
            // Blend submeshes go with the colour (there is no dither path here).
            if meshSkipsColor(entity, in: sceneSnapshot) { continue }

            guard let renderComponent = sceneSnapshot.render(of: entity) else {
                continue
            }
            guard let worldTransformComponent = sceneSnapshot.worldTransform(of: entity) else {
                continue
            }

            let hasTransparentSubmesh = renderComponent.mesh.contains { mesh in
                mesh.submeshes.contains { submesh in
                    submesh.material?.hasTransparency ?? false
                }
            }

            if !hasTransparentSubmesh {
                continue
            }

            let worldPosition = simd_float3(
                worldTransformComponent.space.columns.3.x,
                worldTransformComponent.space.columns.3.y,
                worldTransformComponent.space.columns.3.z
            )
            let distanceSq = simd_length_squared(effectiveCameraPosition - worldPosition)
            transparentEntities.append((
                entityId: entityId,
                render: renderComponent,
                world: worldTransformComponent,
                deformation: sceneSnapshot.deformation(of: entity),
                hasSkeleton: entity.traits.contains(.skeleton),
                distanceSq: distanceSq
            ))
        }

        transparentEntities.sort { $0.distanceSq > $1.distanceSq }

        for entry in transparentEntities {
            let entityId = entry.entityId
            let renderComponent = entry.render
            let worldTransformComponent = entry.world

            for mesh in renderComponent.mesh {
                var modelUniforms = Uniforms()
                let rootMatrix = worldTransformComponent.space
                let modelMatrix = simd_mul(rootMatrix, mesh.localSpace)
                let modelViewMatrix = simd_mul(viewMatrix, modelMatrix)
                let upperModelMatrix: matrix_float3x3 = matrix3x3_upper_left(modelMatrix)
                let inverseUpperModelMatrix: matrix_float3x3 = upperModelMatrix.inverse
                let normalMatrix: matrix_float3x3 = inverseUpperModelMatrix.transpose

                modelUniforms.modelViewMatrix = modelViewMatrix
                modelUniforms.normalMatrix = normalMatrix
                modelUniforms.viewMatrix = viewMatrix
                modelUniforms.modelMatrix = modelMatrix
                modelUniforms.cameraPosition = effectiveCameraPosition
                modelUniforms.projectionMatrix = projectionMatrix

                renderEncoder.setVertexBytes(
                    &modelUniforms,
                    length: MemoryLayout<Uniforms>.stride,
                    index: Int(modelPassUniformIndex.rawValue)
                )

                renderEncoder.bindModelVertexStreams(mesh: mesh, deformation: entry.deformation, hasSkeleton: entry.hasSkeleton)

                renderEncoder.setFragmentBytes(
                    &modelUniforms,
                    length: MemoryLayout<Uniforms>.stride,
                    index: Int(transparencyPassFragmentUniformIndex.rawValue)
                )

                for subMesh in mesh.submeshes {
                    guard let material = subMesh.material else { continue }
                    if !material.hasTransparency { continue }

                    var stScale: Float = material.stScale
                    renderEncoder.setFragmentBytes(
                        &stScale,
                        length: MemoryLayout<Float>.stride,
                        index: Int(transparencyPassFragmentSTScaleIndex.rawValue)
                    )

                    renderEncoder.setFragmentTexture(
                        material.baseColor.texture,
                        index: Int(transparencyPassBaseTextureIndex.rawValue)
                    )
                    renderEncoder.setFragmentSamplerState(
                        material.baseColor.sampler,
                        index: Int(transparencyPassBaseSamplerIndex.rawValue)
                    )

                    renderEncoder.setFragmentTexture(
                        material.roughness.texture,
                        index: Int(transparencyPassRoughnessTextureIndex.rawValue)
                    )
                    renderEncoder.setFragmentSamplerState(
                        material.roughness.sampler,
                        index: Int(transparencyPassMaterialSamplerIndex.rawValue)
                    )

                    renderEncoder.setFragmentTexture(
                        material.metallic.texture,
                        index: Int(transparencyPassMetallicTextureIndex.rawValue)
                    )

                    var hasNormal: Bool = (material.normal.texture != nil)
                    renderEncoder.setFragmentBytes(
                        &hasNormal,
                        length: MemoryLayout<Bool>.stride,
                        index: Int(transparencyPassFragmentHasNormalTextureIndex.rawValue)
                    )
                    var normalIsPackedXY = material.normalIsPackedXY
                    renderEncoder.setFragmentBytes(
                        &normalIsPackedXY,
                        length: MemoryLayout<Bool>.stride,
                        index: Int(transparencyPassFragmentNormalIsPackedXYIndex.rawValue)
                    )

                    var materialParameters = MaterialParametersUniform()
                    materialParameters.specular = material.specular
                    materialParameters.specularTint = material.specularTint
                    materialParameters.subsurface = material.subsurface
                    materialParameters.anisotropic = material.anisotropic
                    materialParameters.sheen = material.sheen
                    materialParameters.sheenTint = material.sheenTint
                    materialParameters.clearCoat = material.clearCoat
                    materialParameters.clearCoatGloss = material.clearCoatGloss
                    materialParameters.baseColor = material.baseColorValue
                    materialParameters.roughness = material.roughnessValue
                    materialParameters.metallic = material.metallicValue
                    materialParameters.ior = material.ior
                    materialParameters.edgeTint = material.edgeTint
                    materialParameters.alphaCutoff = material.alphaCutoff
                    materialParameters.passthroughAlpha = 1.0
                    materialParameters.alphaMode = Int32(material.alphaMode.rawValue)
                    materialParameters.interactWithLight = material.interactWithLight
                    materialParameters.emmissive = material.emissiveValue
                    applyMaterialTextureState(material: material, materialParameters: &materialParameters)
                    if colorsByLOD {
                        applyLODDebugColorOverride(entityId: entityId, materialParameters: &materialParameters)
                    }
                    if colorsByStreamingTier {
                        applyStreamingTierDebugColorOverride(entityId: entityId, materialParameters: &materialParameters)
                    }

                    renderEncoder.setFragmentBytes(
                        &materialParameters,
                        length: MemoryLayout<MaterialParametersUniform>.stride,
                        index: Int(transparencyPassFragmentMaterialParameterIndex.rawValue)
                    )

                    renderEncoder.setFragmentTexture(
                        material.normal.texture,
                        index: Int(transparencyPassNormalTextureIndex.rawValue)
                    )
                    renderEncoder.setFragmentSamplerState(
                        material.normal.sampler,
                        index: Int(transparencyPassNormalSamplerIndex.rawValue)
                    )
                    renderEncoder.setFragmentTexture(
                        material.emissive.texture,
                        index: Int(transparencyPassEmissiveTextureIndex.rawValue)
                    )

                    // Glass is drawn in two goes, its faces turned away from the viewer and then
                    // the ones turned towards the viewer over them: the triangles of a mesh come
                    // in no order, and the far side of a pane must not come out over its near
                    // side. The other materials are drawn in one go, as before.
                    let isGlass = material.transmitsLight
                    // Glass draws a hair behind where it is (glassDepthBias): a pane modelled
                    // into its frame shares a plane with the frame, and the frame must win
                    // wherever the two coincide, or the edge flickers at every move of the camera.
                    if isGlass {
                        let away: Float = renderInfo.reverseZEnabled ? -1 : 1
                        renderEncoder.setDepthBias(away * glassDepthBias, slopeScale: away * glassDepthSlopeScale, clamp: 0)
                    } else {
                        renderEncoder.setDepthBias(0, slopeScale: 0, clamp: 0)
                    }
                    // A headset's compositor reprojects every pixel by the depth it finds. A pane
                    // that mostly shows itself (dark, frosted) writes its depth, so its tint and
                    // reflections stay on the pane; a clear pane leaves the depth of what is seen
                    // through it, which is what the eye follows — in passthrough that is the real
                    // world behind it, whose depth the glass plane's own distance cannot stand in
                    // for without mismatching the compositor's reprojection of it on head motion.
                    // The other blended materials keep the pass's state.
                    if renderInfo.isXRStereoMode {
                        if isGlass, material.paneShowsItself, let writeState = getOrCreateTransparencyXRDepthWriteState(device: renderInfo.device) {
                            renderEncoder.setDepthStencilState(writeState)
                        } else {
                            renderEncoder.setDepthStencilState(transparencyPipeline.depthState)
                        }
                    }
                    let firstGo = isGlass ? transparencyPassFarFaces : transparencyPassEveryFace
                    for go in 0 ..< (isGlass ? 2 : 1) {
                        var faces = Int32((go == 0 ? firstGo : transparencyPassNearFaces).rawValue)
                        renderEncoder.setFragmentBytes(
                            &faces,
                            length: MemoryLayout<Int32>.stride,
                            index: Int(transparencyPassFacesIndex.rawValue)
                        )

                        renderEncoder.drawIndexedPrimitivesTracked(
                            type: subMesh.primitiveType,
                            indexCount: subMesh.indexCount,
                            indexType: subMesh.indexType,
                            indexBuffer: subMesh.indexBuffer,
                            indexBufferOffset: subMesh.indexBufferOffset,
                            category: .transparent
                        )
                    }
                }
            }
        }

        renderEncoder.updateFence(renderInfo.fence, after: .fragment)
    }

    /// Depth-only occluder shells of the meshes that carry a `MeshOccluderComponent`. Each mesh is
    /// drawn again with depth only, pushed along its normals away from the camera by the
    /// component's margin (`vertexMeshOccluderShellShader`), into the resolved opaque depth after
    /// the colour geometry and before the HZB copy, SSAO and the splat pass's depth snapshot: a
    /// stand-in shown in the mesh's place (a captured splat twin) is hidden only behind the
    /// object's far side, never by the surface it sits on. Blend submeshes are left out (their
    /// stand-in shows through them), and the unshrunk mesh keeps casting shadows as before.
    public static let meshOccluderShellExecution: RenderPassExecution = { commandBuffer in
        guard !GaussianDebugOptions.shared.disableOccluderShell else { return }
        guard let depthTexture = textureResources.depthMap else { return }
        guard let pipeline = PipelineManager.shared.renderPipelinesByType[.meshOccluderShell] else {
            handleError(.pipelineStateNulled, "meshOccluderShellPipeline is nil")
            return
        }
        guard pipeline.success, let pipelineState = pipeline.pipelineState else {
            handleError(.pipelineStateNulled, pipeline.name ?? "Mesh Occluder Shell Pipeline")
            return
        }
        guard let camera = CameraSystem.shared.activeCamera,
              let cameraComponent = scene.get(component: CameraComponent.self, for: camera)
        else {
            handleError(.noActiveCamera)
            return
        }

        let sceneSnapshot = RenderSceneSnapshot()
        let shellEntityIds = visibleEntityIds.filter { entityId in
            guard let entity = sceneSnapshot.entity(entityId),
                  entity.traits.contains(.meshOccluder)
            else { return false }
            let renderMode = getSceneChannelRenderMode(sceneSnapshot.sceneChannels(of: entity))
            if renderMode == .hidden || renderMode == .wireframe {
                return false
            }
            guard let renderComponent = sceneSnapshot.render(of: entity),
                  renderComponent.isVisible,
                  !renderComponent.mesh.isEmpty,
                  entity.traits.contains(.worldTransform)
            else { return false }
            return true
        }
        guard !shellEntityIds.isEmpty else { return }

        let viewMatrix = SceneRootTransform.shared.effectiveViewMatrix(cameraComponent.viewSpace)
        let effectiveCameraPosition = shadingCameraPosition(cameraComponent)

        let descriptor = MTLRenderPassDescriptor()
        descriptor.renderTargetWidth = depthTexture.width
        descriptor.renderTargetHeight = depthTexture.height
        descriptor.depthAttachment.texture = depthTexture
        descriptor.depthAttachment.loadAction = .load
        descriptor.depthAttachment.storeAction = .store
        // The depth was drawn through the eye's rasterization rate map when there is one
        // (XR foveation); so is what this pass adds to it.
        attachXRFoveation(renderInfo.xrFoveation?.rateMap, to: descriptor)

        GPUPassTiming.shared.attach(descriptor, "Occluders")
        guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
            handleError(.renderPassCreationFailed, "Mesh Occluder Shell Pass")
            return
        }

        defer {
            renderEncoder.updateFence(renderInfo.fence, after: .fragment)
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }

        renderEncoder.label = "Mesh Occluder Shell Pass"
        applyXRFoveationViewport(renderEncoder)
        renderEncoder.pushDebugGroup("Mesh Occluder Shell Pass")
        renderEncoder.setRenderPipelineState(pipelineState)
        renderEncoder.setDepthStencilState(pipeline.depthState)
        renderEncoder.waitForFence(renderInfo.fence, before: .vertex)
        renderEncoder.setCullMode(.none)
        renderEncoder.setTriangleFillMode(.fill)

        for entityId in shellEntityIds {
            guard let occluder = scene.get(component: MeshOccluderComponent.self, for: entityId),
                  let renderComponent = scene.get(component: RenderComponent.self, for: entityId),
                  let worldTransformComponent = scene.get(component: WorldTransformComponent.self, for: entityId)
            else { continue }

            var shrinkMeters = max(0, occluder.shrinkMeters)
            renderEncoder.setVertexBytes(
                &shrinkMeters,
                length: MemoryLayout<Float>.stride,
                index: Int(modelPassOccluderShrinkIndex.rawValue)
            )

            for mesh in renderComponent.mesh {
                var modelUniforms = Uniforms()
                let modelMatrix = simd_mul(worldTransformComponent.space, mesh.localSpace)
                let modelViewMatrix = simd_mul(viewMatrix, modelMatrix)
                let normalMatrix = matrix3x3_upper_left(modelMatrix).inverse.transpose

                modelUniforms.modelViewMatrix = modelViewMatrix
                modelUniforms.normalMatrix = normalMatrix
                modelUniforms.viewMatrix = viewMatrix
                modelUniforms.modelMatrix = modelMatrix
                modelUniforms.cameraPosition = effectiveCameraPosition
                modelUniforms.projectionMatrix = renderInfo.perspectiveSpace

                renderEncoder.setVertexBytes(
                    &modelUniforms,
                    length: MemoryLayout<Uniforms>.stride,
                    index: Int(modelPassUniformIndex.rawValue)
                )

                renderEncoder.bindModelVertexStreams(mesh: mesh, entityId: entityId)

                for subMesh in mesh.submeshes where subMesh.material?.hasTransparency != true {
                    renderEncoder.drawIndexedPrimitivesTracked(
                        type: subMesh.primitiveType,
                        indexCount: subMesh.indexCount,
                        indexType: subMesh.indexType,
                        indexBuffer: subMesh.indexBuffer,
                        indexBufferOffset: subMesh.indexBufferOffset,
                        category: .opaque
                    )
                }
            }
        }
    }

    public static let wireframeOcclusionDepthExecution: RenderPassExecution = { commandBuffer in
        guard let depthTexture = textureResources.hzbSourceDepthMap else { return }
        guard let pipeline = PipelineManager.shared.renderPipelinesByType[.wireframeOcclusionDepth] else {
            handleError(.pipelineStateNulled, "wireframeOcclusionDepthPipeline is nil")
            return
        }
        guard pipeline.success, let pipelineState = pipeline.pipelineState else {
            handleError(.pipelineStateNulled, pipeline.name ?? "Wireframe Occlusion Depth Pipeline")
            return
        }
        guard let camera = CameraSystem.shared.activeCamera,
              let cameraComponent = scene.get(component: CameraComponent.self, for: camera)
        else {
            handleError(.noActiveCamera)
            return
        }
        let viewMatrix = SceneRootTransform.shared.effectiveViewMatrix(cameraComponent.viewSpace)
        let effectiveCameraPosition = shadingCameraPosition(cameraComponent)
        wireframeRenderStateLock.lock()
        let wireframeSettings = wireframeRenderState
        wireframeRenderStateLock.unlock()

        let sceneSnapshot = RenderSceneSnapshot()
        let batchingEnabled = BatchingSystem.shared.isEnabled()
        let frustum = currentFrameFrustum
        var renderModes = SceneChannelRenderModeMemo()
        var wireframeEntityIds: [EntityID] = []
        sceneSnapshot.forEachEntity(with: .drawable) { entity in
            // A hidden channel wins over a wireframe one, so the mode alone tells both.
            guard renderModes.mode(of: sceneSnapshot.sceneChannels(of: entity)) == .wireframe else { return }
            let entityId = entity.entityId
            if batchingEnabled, BatchingSystem.shared.isBatched(entityId: entityId) { return }
            if !entity.traits.isDisjoint(with: [.sceneCamera, .camera, .gizmo, .light]) { return }
            guard let components = sceneSnapshot.drawComponents(of: entity),
                  components.render.isVisible
            else { return }

            let (worldMin, worldMax) = worldAABB_MinMax(
                localMin: components.local.boundingBox.min,
                localMax: components.local.boundingBox.max,
                worldMatrix: components.world.space
            )
            if shouldCullWireframeByDistanceFade(
                bounds: AABB(min: worldMin, max: worldMax),
                cameraPosition: effectiveCameraPosition,
                settings: wireframeSettings
            ) { return }
            if let frustum, !isAABBInFrustum(frustum, min: worldMin, max: worldMax) { return }
            wireframeEntityIds.append(entityId)
        }
        let wireframeBatchGroups = BatchingSystem.shared.isEnabled()
            ? BatchingSystem.shared.batchGroups.filter { batchGroup in
                guard shouldRenderSceneChannelsAsWireframe(batchGroup.sceneChannels) else { return false }
                if shouldCullWireframeByDistanceFade(
                    bounds: AABB(min: batchGroup.boundingBox.min, max: batchGroup.boundingBox.max),
                    cameraPosition: effectiveCameraPosition,
                    settings: wireframeSettings
                ) { return false }
                guard let frustum = currentFrameFrustum else { return true }
                return isAABBInFrustum(frustum, min: batchGroup.boundingBox.min, max: batchGroup.boundingBox.max)
            }
            : []
        guard !wireframeEntityIds.isEmpty || !wireframeBatchGroups.isEmpty else { return }

        let descriptor = MTLRenderPassDescriptor()
        descriptor.renderTargetWidth = depthTexture.width
        descriptor.renderTargetHeight = depthTexture.height
        descriptor.depthAttachment.texture = depthTexture
        descriptor.depthAttachment.loadAction = .load
        descriptor.depthAttachment.storeAction = .store
        // The depth was drawn through the eye's rasterization rate map when there is one
        // (XR foveation); so is what this pass adds to it.
        attachXRFoveation(renderInfo.xrFoveation?.rateMap, to: descriptor)

        GPUPassTiming.shared.attach(descriptor, "Occluders")
        guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
            handleError(.renderPassCreationFailed, "Wireframe Occlusion Depth Pass")
            return
        }

        defer {
            renderEncoder.updateFence(renderInfo.fence, after: .fragment)
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }

        renderEncoder.label = "Wireframe Occlusion Depth Pass"
        applyXRFoveationViewport(renderEncoder)
        renderEncoder.pushDebugGroup("Wireframe Occlusion Depth Pass")
        renderEncoder.setRenderPipelineState(pipelineState)
        renderEncoder.setDepthStencilState(pipeline.depthState)
        renderEncoder.waitForFence(renderInfo.fence, before: .vertex)
        renderEncoder.setCullMode(.none)
        renderEncoder.setTriangleFillMode(.fill)

        for entityId in wireframeEntityIds {
            guard let renderComponent = scene.get(component: RenderComponent.self, for: entityId),
                  let worldTransformComponent = scene.get(component: WorldTransformComponent.self, for: entityId)
            else { continue }

            for mesh in renderComponent.mesh {
                var modelUniforms = Uniforms()
                let modelMatrix = simd_mul(worldTransformComponent.space, mesh.localSpace)
                let modelViewMatrix = simd_mul(viewMatrix, modelMatrix)
                let upperModelMatrix = matrix3x3_upper_left(modelMatrix)
                let normalMatrix = upperModelMatrix.inverse.transpose

                modelUniforms.modelViewMatrix = modelViewMatrix
                modelUniforms.normalMatrix = normalMatrix
                modelUniforms.viewMatrix = viewMatrix
                modelUniforms.modelMatrix = modelMatrix
                modelUniforms.cameraPosition = effectiveCameraPosition
                modelUniforms.projectionMatrix = renderInfo.perspectiveSpace

                renderEncoder.setVertexBytes(
                    &modelUniforms,
                    length: MemoryLayout<Uniforms>.stride,
                    index: Int(modelPassUniformIndex.rawValue)
                )

                renderEncoder.bindModelVertexStreams(mesh: mesh, entityId: entityId)

                for subMesh in mesh.submeshes {
                    renderEncoder.drawIndexedPrimitives(
                        type: subMesh.primitiveType,
                        indexCount: subMesh.indexCount,
                        indexType: subMesh.indexType,
                        indexBuffer: subMesh.indexBuffer,
                        indexBufferOffset: subMesh.indexBufferOffset
                    )
                }
            }
        }

        if BatchingSystem.shared.isEnabled() {
            var batchUniforms = Uniforms()
            let modelMatrix = matrix_identity_float4x4
            let modelViewMatrix = simd_mul(viewMatrix, modelMatrix)
            let upperModelMatrix = matrix3x3_upper_left(modelMatrix)
            let normalMatrix = upperModelMatrix.inverse.transpose

            batchUniforms.modelMatrix = modelMatrix
            batchUniforms.viewMatrix = viewMatrix
            batchUniforms.modelViewMatrix = modelViewMatrix
            batchUniforms.normalMatrix = normalMatrix
            batchUniforms.cameraPosition = effectiveCameraPosition
            batchUniforms.projectionMatrix = renderInfo.perspectiveSpace

            for batchGroup in wireframeBatchGroups {
                guard let positionBuffer = batchGroup.positionBuffer,
                      let normalBuffer = batchGroup.normalBuffer,
                      let uvBuffer = batchGroup.uvBuffer,
                      let tangentBuffer = batchGroup.tangentBuffer,
                      let indexBuffer = batchGroup.indexBuffer
                else { continue }

                renderEncoder.setVertexBytes(
                    &batchUniforms,
                    length: MemoryLayout<Uniforms>.stride,
                    index: Int(modelPassUniformIndex.rawValue)
                )
                renderEncoder.setVertexBuffer(positionBuffer, offset: 0, index: Int(modelPassVerticesIndex.rawValue))
                renderEncoder.setVertexBuffer(normalBuffer, offset: 0, index: Int(modelPassNormalIndex.rawValue))
                renderEncoder.setVertexBuffer(uvBuffer, offset: 0, index: Int(modelPassUVIndex.rawValue))
                renderEncoder.setVertexBuffer(tangentBuffer, offset: 0, index: Int(modelPassTangentIndex.rawValue))
                renderEncoder.setVertexBuffer(positionBuffer, offset: 0, index: Int(modelPassJointIdIndex.rawValue))
                renderEncoder.setVertexBuffer(positionBuffer, offset: 0, index: Int(modelPassJointWeightsIndex.rawValue))

                var identityMatrix = matrix_identity_float4x4
                renderEncoder.setVertexBytes(
                    &identityMatrix,
                    length: MemoryLayout<simd_float4x4>.stride,
                    index: Int(modelPassJointTransformIndex.rawValue)
                )
                var hasArmature = false
                renderEncoder.setVertexBytes(
                    &hasArmature,
                    length: MemoryLayout<Bool>.stride,
                    index: Int(modelPassHasArmature.rawValue)
                )

                renderEncoder.drawIndexedPrimitives(
                    type: .triangle,
                    indexCount: batchGroup.indexCount,
                    indexType: .uint32,
                    indexBuffer: indexBuffer,
                    indexBufferOffset: 0
                )
            }
        }
    }

    public static let wireframeExecution: RenderPassExecution = { commandBuffer in
        guard let wireframePipeline = PipelineManager.shared.renderPipelinesByType[.wireframe] else {
            handleError(.pipelineStateNulled, "wireframePipeline is nil")
            return
        }

        guard wireframePipeline.success, let wireframePipelineState = wireframePipeline.pipelineState else {
            handleError(.pipelineStateNulled, wireframePipeline.name ?? "Wireframe Pipeline")
            return
        }
        wireframeRenderStateLock.lock()
        let wireframeSettings = wireframeRenderState
        wireframeRenderStateLock.unlock()

        guard let camera = CameraSystem.shared.activeCamera, let cameraComponent = scene.get(component: CameraComponent.self, for: camera) else {
            handleError(.noActiveCamera)
            return
        }
        let viewMatrix = SceneRootTransform.shared.effectiveViewMatrix(cameraComponent.viewSpace)
        let effectiveCameraPosition = shadingCameraPosition(cameraComponent)

        let sceneSnapshot = RenderSceneSnapshot()
        let batchingEnabled = BatchingSystem.shared.isEnabled()
        var renderModes = SceneChannelRenderModeMemo()
        let wireframeEntityIds = visibleEntityIds.filter { entityId in
            // A hidden channel wins over a wireframe one, so the mode alone tells both.
            guard let entity = sceneSnapshot.entity(entityId),
                  renderModes.mode(of: sceneSnapshot.sceneChannels(of: entity)) == .wireframe
            else { return false }
            if batchingEnabled, BatchingSystem.shared.isBatched(entityId: entityId) { return false }
            if !entity.traits.isDisjoint(with: [.sceneCamera, .camera, .gizmo, .light]) { return false }
            guard let components = sceneSnapshot.drawComponents(of: entity) else { return false }

            let (worldMin, worldMax) = worldAABB_MinMax(
                localMin: components.local.boundingBox.min,
                localMax: components.local.boundingBox.max,
                worldMatrix: components.world.space
            )
            return !shouldCullWireframeByDistanceFade(
                bounds: AABB(min: worldMin, max: worldMax),
                cameraPosition: effectiveCameraPosition,
                settings: wireframeSettings
            )
        }
        let wireframeBatchGroups = BatchingSystem.shared.isEnabled()
            ? visibleBatchGroupsSnapshot().filter { batchGroup in
                guard shouldRenderSceneChannelsAsWireframe(batchGroup.sceneChannels) else { return false }
                return !shouldCullWireframeByDistanceFade(
                    bounds: AABB(min: batchGroup.boundingBox.min, max: batchGroup.boundingBox.max),
                    cameraPosition: effectiveCameraPosition,
                    settings: wireframeSettings
                )
            }
            : []
        guard !wireframeEntityIds.isEmpty || !wireframeBatchGroups.isEmpty else {
            return
        }

        guard let encoderDescriptor = renderInfo.deferredRenderPassDescriptor else {
            handleError(.renderPassCreationFailed, "Deferred render pass descriptor not initialized")
            return
        }

        encoderDescriptor.colorAttachments[0].loadAction = .load
        encoderDescriptor.colorAttachments[0].storeAction = .store
        encoderDescriptor.depthAttachment.loadAction = .load
        encoderDescriptor.depthAttachment.storeAction = .store

        GPUPassTiming.shared.attach(encoderDescriptor, "Wireframe")
        guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: encoderDescriptor)
        else {
            handleError(.renderPassCreationFailed, "Wireframe Pass")
            return
        }

        defer {
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }

        renderEncoder.label = "Wireframe Pass"
        applyXRFoveationViewport(renderEncoder)
        renderEncoder.pushDebugGroup("Wireframe Pass")

        renderEncoder.setRenderPipelineState(wireframePipelineState)
        // In visionOS mixed mode the compositor consumes the drawable depth written
        // by the output transform pass. Wireframe-only context geometry skips the
        // opaque pass, so it must contribute scene depth here or the final drawable
        // depth remains at the cleared far value for line pixels.
        if renderInfo.immersionStyle == .mixed {
            if let xrDepthWriteState = getOrCreateWireframeXRDepthWriteState(device: renderInfo.device) {
                renderEncoder.setDepthStencilState(xrDepthWriteState)
            } else {
                renderEncoder.setDepthStencilState(wireframePipeline.depthState)
            }
        } else {
            renderEncoder.setDepthStencilState(wireframePipeline.depthState)
        }
        renderEncoder.waitForFence(renderInfo.fence, before: .vertex)
        renderEncoder.setCullMode(.none)

        var wireframeColor = wireframeSettings.color
        var fadeParams = simd_float4(
            wireframeSettings.fadeStartDistance,
            wireframeSettings.fadeEndDistance,
            wireframeSettings.minimumAlpha,
            wireframeSettings.distanceFadeEnabled ? 1.0 : 0.0
        )
        renderEncoder.setFragmentBytes(
            &wireframeColor,
            length: MemoryLayout<simd_float4>.stride,
            index: 0
        )
        renderEncoder.setFragmentBytes(
            &fadeParams,
            length: MemoryLayout<simd_float4>.stride,
            index: 1
        )

        for entityId in wireframeEntityIds {
            guard let renderComponent = scene.get(component: RenderComponent.self, for: entityId),
                  let worldTransformComponent = scene.get(component: WorldTransformComponent.self, for: entityId)
            else { continue }

            for mesh in renderComponent.mesh {
                var modelUniforms = Uniforms()
                let modelMatrix = simd_mul(worldTransformComponent.space, mesh.localSpace)
                let modelViewMatrix = simd_mul(viewMatrix, modelMatrix)
                let upperModelMatrix = matrix3x3_upper_left(modelMatrix)
                let normalMatrix = upperModelMatrix.inverse.transpose

                modelUniforms.modelViewMatrix = modelViewMatrix
                modelUniforms.normalMatrix = normalMatrix
                modelUniforms.viewMatrix = viewMatrix
                modelUniforms.modelMatrix = modelMatrix
                modelUniforms.cameraPosition = effectiveCameraPosition
                modelUniforms.projectionMatrix = renderInfo.perspectiveSpace

                renderEncoder.setVertexBytes(
                    &modelUniforms,
                    length: MemoryLayout<Uniforms>.stride,
                    index: Int(modelPassUniformIndex.rawValue)
                )

                renderEncoder.bindModelVertexStreams(mesh: mesh, entityId: entityId)

                if let edgeIndexBuffer = mesh.featureEdgeIndexBuffer, mesh.featureEdgeIndexCount > 0 {
                    renderEncoder.setTriangleFillMode(.fill)
                    renderEncoder.drawIndexedPrimitivesTracked(
                        type: .line,
                        indexCount: mesh.featureEdgeIndexCount,
                        indexType: mesh.featureEdgeIndexType,
                        indexBuffer: edgeIndexBuffer,
                        indexBufferOffset: 0,
                        category: .other
                    )
                } else {
                    renderEncoder.setTriangleFillMode(.lines)
                    for subMesh in mesh.submeshes {
                        renderEncoder.drawIndexedPrimitivesTracked(
                            type: subMesh.primitiveType,
                            indexCount: subMesh.indexCount,
                            indexType: subMesh.indexType,
                            indexBuffer: subMesh.indexBuffer,
                            indexBufferOffset: subMesh.indexBufferOffset,
                            category: .other
                        )
                    }
                }
            }
        }

        if BatchingSystem.shared.isEnabled() {
            var batchUniforms = Uniforms()
            let modelMatrix = matrix_identity_float4x4
            let modelViewMatrix = simd_mul(viewMatrix, modelMatrix)
            let upperModelMatrix = matrix3x3_upper_left(modelMatrix)
            let normalMatrix = upperModelMatrix.inverse.transpose

            batchUniforms.modelMatrix = modelMatrix
            batchUniforms.viewMatrix = viewMatrix
            batchUniforms.modelViewMatrix = modelViewMatrix
            batchUniforms.normalMatrix = normalMatrix
            batchUniforms.cameraPosition = effectiveCameraPosition
            batchUniforms.projectionMatrix = renderInfo.perspectiveSpace

            for batchGroup in wireframeBatchGroups {
                guard let positionBuffer = batchGroup.positionBuffer,
                      let normalBuffer = batchGroup.normalBuffer,
                      let uvBuffer = batchGroup.uvBuffer,
                      let tangentBuffer = batchGroup.tangentBuffer
                else { continue }

                renderEncoder.setVertexBytes(
                    &batchUniforms,
                    length: MemoryLayout<Uniforms>.stride,
                    index: Int(modelPassUniformIndex.rawValue)
                )
                renderEncoder.setVertexBuffer(positionBuffer, offset: 0, index: Int(modelPassVerticesIndex.rawValue))
                renderEncoder.setVertexBuffer(normalBuffer, offset: 0, index: Int(modelPassNormalIndex.rawValue))
                renderEncoder.setVertexBuffer(uvBuffer, offset: 0, index: Int(modelPassUVIndex.rawValue))
                renderEncoder.setVertexBuffer(tangentBuffer, offset: 0, index: Int(modelPassTangentIndex.rawValue))
                renderEncoder.setVertexBuffer(positionBuffer, offset: 0, index: Int(modelPassJointIdIndex.rawValue))
                renderEncoder.setVertexBuffer(positionBuffer, offset: 0, index: Int(modelPassJointWeightsIndex.rawValue))

                var identityMatrix = matrix_identity_float4x4
                renderEncoder.setVertexBytes(
                    &identityMatrix,
                    length: MemoryLayout<simd_float4x4>.stride,
                    index: Int(modelPassJointTransformIndex.rawValue)
                )
                var hasArmature = false
                renderEncoder.setVertexBytes(
                    &hasArmature,
                    length: MemoryLayout<Bool>.stride,
                    index: Int(modelPassHasArmature.rawValue)
                )

                if let edgeIndexBuffer = batchGroup.featureEdgeIndexBuffer,
                   batchGroup.featureEdgeIndexCount > 0
                {
                    renderEncoder.setTriangleFillMode(.fill)
                    renderEncoder.drawIndexedPrimitivesTracked(
                        type: .line,
                        indexCount: batchGroup.featureEdgeIndexCount,
                        indexType: .uint32,
                        indexBuffer: edgeIndexBuffer,
                        indexBufferOffset: 0,
                        category: .other,
                        batched: true
                    )
                } else if let indexBuffer = batchGroup.indexBuffer {
                    renderEncoder.setTriangleFillMode(.lines)
                    renderEncoder.drawIndexedPrimitivesTracked(
                        type: .triangle,
                        indexCount: batchGroup.indexCount,
                        indexType: .uint32,
                        indexBuffer: indexBuffer,
                        indexBufferOffset: 0,
                        category: .other,
                        batched: true
                    )
                }
            }
        }

        renderEncoder.updateFence(renderInfo.fence, after: .fragment)
    }

    public static let spatialDebugBoundsExecution: RenderPassExecution = { commandBuffer in
        let settings = SpatialDebugVisualization.shared
        let isOcclusionDebugMode = renderDebugViewMode == .occlusionDebug
        let shouldDrawOctreeBounds = settings.showOctreeLeafBounds
        let shouldDrawStaticBatchCells = settings.showStaticBatchCellBounds
        let shouldDrawTileBounds = settings.showTileBounds
        let shouldDrawOccludedBounds = isOcclusionDebugMode
        let shouldDrawGaussianChunkBounds = settings.showGaussianChunkBounds
        guard settings.enabled || isOcclusionDebugMode,
              shouldDrawOctreeBounds || shouldDrawStaticBatchCells || shouldDrawTileBounds || shouldDrawOccludedBounds
              || shouldDrawGaussianChunkBounds
        else {
            return
        }

        guard let spatialDebugPipeline = PipelineManager.shared.renderPipelinesByType[.spatialDebug] else {
            handleError(.pipelineStateNulled, "spatialDebugPipeline is nil")
            return
        }

        if !spatialDebugPipeline.success {
            handleError(.pipelineStateNulled, spatialDebugPipeline.name ?? "Spatial Debug Pipeline")
            return
        }

        guard let camera = CameraSystem.shared.activeCamera, let cameraComponent = scene.get(component: CameraComponent.self, for: camera) else {
            handleError(.noActiveCamera)
            return
        }

        guard let encoderDescriptor = renderInfo.deferredRenderPassDescriptor else {
            handleError(.renderPassCreationFailed, "Deferred render pass descriptor not initialized")
            return
        }

        let snapshot = SpatialDebugBoundsCollector.shared.collectSnapshot()
        let leafBounds = shouldDrawOctreeBounds ? snapshot.octreeLeafBounds : []
        let staticBatchCellBounds = shouldDrawStaticBatchCells ? snapshot.staticBatchCellBounds : []
        let tileBounds = shouldDrawTileBounds ? snapshot.tileBounds : []
        let occludedBounds = shouldDrawOccludedBounds ? snapshot.occludedEntityBounds : []
        let gaussianChunkBounds = shouldDrawGaussianChunkBounds ? snapshot.gaussianChunkBounds : []

        let maxLeafNodeCount = settings.maxLeafNodeCount
        let drawLeafCount = maxLeafNodeCount > 0 ? min(maxLeafNodeCount, leafBounds.count) : leafBounds.count
        if shouldDrawOctreeBounds {
            logSpatialDebugStatus(totalLeaves: leafBounds.count, drawnLeaves: drawLeafCount, cap: maxLeafNodeCount)
        }

        let maxStaticBatchCellCount = settings.maxStaticBatchCellCount
        let drawStaticBatchCellCount = maxStaticBatchCellCount > 0
            ? min(maxStaticBatchCellCount, staticBatchCellBounds.count)
            : staticBatchCellBounds.count
        let maxTileNodeCount = settings.maxTileNodeCount
        let drawTileCount = maxTileNodeCount > 0 ? min(maxTileNodeCount, tileBounds.count) : tileBounds.count
        let drawOccludedCount = occludedBounds.count
        // Already capped to settings.maxGaussianChunkCount by the collector.
        let drawGaussianChunkCount = gaussianChunkBounds.count

        guard drawLeafCount > 0 || drawStaticBatchCellCount > 0 || drawTileCount > 0 || drawOccludedCount > 0
            || drawGaussianChunkCount > 0
        else {
            return
        }

        var groupedBounds: [SpatialDebugColorKey: (color: simd_float4, bounds: [AABB])] = [:]
        var groupOrder: [SpatialDebugColorKey] = []
        groupOrder.reserveCapacity(4)

        for i in 0 ..< drawLeafCount {
            let item = leafBounds[i]
            let key = spatialDebugColorKey(item.color)
            if groupedBounds[key] == nil {
                groupedBounds[key] = (color: item.color, bounds: [])
                groupOrder.append(key)
            }
            groupedBounds[key]?.bounds.append(item.bounds)
        }

        for i in 0 ..< drawStaticBatchCellCount {
            let item = staticBatchCellBounds[i]
            let key = spatialDebugColorKey(item.color)
            if groupedBounds[key] == nil {
                groupedBounds[key] = (color: item.color, bounds: [])
                groupOrder.append(key)
            }
            groupedBounds[key]?.bounds.append(item.bounds)
        }

        for i in 0 ..< drawTileCount {
            let item = tileBounds[i]
            let key = spatialDebugColorKey(item.color)
            if groupedBounds[key] == nil {
                groupedBounds[key] = (color: item.color, bounds: [])
                groupOrder.append(key)
            }
            groupedBounds[key]?.bounds.append(item.bounds)
        }

        // Regular depth-tested group, like octree/tile/batch-cell bounds above: a chunk box is
        // co-located with the splats it bounds, so it should respect depth like they do, unlike
        // the occluded-entity case below where the whole point is showing something otherwise
        // hidden.
        for i in 0 ..< drawGaussianChunkCount {
            let item = gaussianChunkBounds[i]
            let key = spatialDebugColorKey(item.color)
            if groupedBounds[key] == nil {
                groupedBounds[key] = (color: item.color, bounds: [])
                groupOrder.append(key)
            }
            groupedBounds[key]?.bounds.append(item.bounds)
        }

        // Occluded entity bounds are kept separate — they need an always-pass depth
        // state so the lines are visible even though the mesh is behind an occluder.
        var occludedGroupedBounds: [SpatialDebugColorKey: (color: simd_float4, bounds: [AABB])] = [:]
        var occludedGroupOrder: [SpatialDebugColorKey] = []
        for i in 0 ..< drawOccludedCount {
            let item = occludedBounds[i]
            let key = spatialDebugColorKey(item.color)
            if occludedGroupedBounds[key] == nil {
                occludedGroupedBounds[key] = (color: item.color, bounds: [])
                occludedGroupOrder.append(key)
            }
            occludedGroupedBounds[key]?.bounds.append(item.bounds)
        }

        var lineVertices: [SIMD4<Float>] = []
        let drawBoundsCount = drawLeafCount + drawStaticBatchCellCount + drawTileCount + drawOccludedCount + drawGaussianChunkCount
        lineVertices.reserveCapacity(drawBoundsCount * 24)
        var batches: [SpatialDebugLineBatch] = []
        batches.reserveCapacity(groupOrder.count)

        for key in groupOrder {
            guard let group = groupedBounds[key] else { continue }
            let vertexStart = lineVertices.count

            for bounds in group.bounds {
                appendAABBLineVertices(bounds, to: &lineVertices)
            }

            let vertexCount = lineVertices.count - vertexStart
            if vertexCount > 0 {
                batches.append(
                    SpatialDebugLineBatch(
                        color: group.color,
                        vertexStart: vertexStart,
                        vertexCount: vertexCount
                    )
                )
            }
        }

        var occludedBatches: [SpatialDebugLineBatch] = []
        occludedBatches.reserveCapacity(occludedGroupOrder.count)
        for key in occludedGroupOrder {
            guard let group = occludedGroupedBounds[key] else { continue }
            let vertexStart = lineVertices.count

            for bounds in group.bounds {
                appendAABBLineVertices(bounds, to: &lineVertices)
            }

            let vertexCount = lineVertices.count - vertexStart
            if vertexCount > 0 {
                occludedBatches.append(
                    SpatialDebugLineBatch(
                        color: group.color,
                        vertexStart: vertexStart,
                        vertexCount: vertexCount
                    )
                )
            }
        }

        let requiredVertexCount = lineVertices.count
        guard requiredVertexCount > 0 else {
            return
        }

        let vertexStride = MemoryLayout<SIMD4<Float>>.stride
        let requiredLength = requiredVertexCount * vertexStride

        guard let lineBuffer = ensureSpatialDebugLineBuffer(
            device: renderInfo.device,
            requiredVertexCount: requiredVertexCount,
            vertexStride: vertexStride
        ) else {
            handleError(.bufferAllocationFailed, "Spatial Debug Leaf Bounds Buffer")
            return
        }

        lineVertices.withUnsafeBytes { rawBuffer in
            guard let src = rawBuffer.baseAddress else { return }
            lineBuffer.contents().copyMemory(from: src, byteCount: requiredLength)
        }

        // Render as overlay on top of lit scene while preserving depth testing.
        encoderDescriptor.colorAttachments[0].loadAction = .load
        encoderDescriptor.colorAttachments[0].storeAction = .store
        encoderDescriptor.depthAttachment.loadAction = .load
        encoderDescriptor.depthAttachment.storeAction = .store

        GPUPassTiming.shared.attach(encoderDescriptor, "DebugBounds")
        guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: encoderDescriptor) else {
            handleError(.renderPassCreationFailed, "Spatial Debug Bounds Pass")
            return
        }

        defer {
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
        }

        renderEncoder.label = "Spatial Debug Bounds Pass"
        applyXRFoveationViewport(renderEncoder)
        renderEncoder.pushDebugGroup("Spatial Debug Bounds Pass")

        renderEncoder.setRenderPipelineState(spatialDebugPipeline.pipelineState!)
        if let depthState = spatialDebugPipeline.depthState {
            renderEncoder.setDepthStencilState(depthState)
        }
        renderEncoder.waitForFence(renderInfo.fence, before: .vertex)
        renderEncoder.setCullMode(.none)

        var viewMatrix = SceneRootTransform.shared.effectiveViewMatrix(cameraComponent.viewSpace)
        var projectionMatrix = renderInfo.perspectiveSpace
        var modelMatrix = matrix_identity_float4x4
        var scale = simd_float3(repeating: 1.0)

        renderEncoder.setVertexBuffer(lineBuffer, offset: 0, index: 0)
        renderEncoder.setVertexBytes(&viewMatrix, length: MemoryLayout<simd_float4x4>.stride, index: 1)
        renderEncoder.setVertexBytes(&projectionMatrix, length: MemoryLayout<simd_float4x4>.stride, index: 2)
        renderEncoder.setVertexBytes(&modelMatrix, length: MemoryLayout<simd_float4x4>.stride, index: 3)
        renderEncoder.setVertexBytes(&scale, length: MemoryLayout<simd_float3>.stride, index: 4)

        for batch in batches {
            var debugColor = batch.color
            renderEncoder.setFragmentBytes(
                &debugColor,
                length: MemoryLayout<simd_float4>.stride,
                index: 0
            )
            renderEncoder.drawPrimitivesTracked(
                type: .line,
                vertexStart: batch.vertexStart,
                vertexCount: batch.vertexCount,
                category: .other
            )
        }

        // Occluded entity bounds must draw on top of occluding geometry, so switch to
        // an always-pass depth state before drawing them.
        if !occludedBatches.isEmpty {
            let alwaysState = getOrCreateAlwaysDepthState(device: renderInfo.device)
            if let alwaysState {
                renderEncoder.setDepthStencilState(alwaysState)
            }
            for batch in occludedBatches {
                var debugColor = batch.color
                renderEncoder.setFragmentBytes(
                    &debugColor,
                    length: MemoryLayout<simd_float4>.stride,
                    index: 0
                )
                renderEncoder.drawPrimitivesTracked(
                    type: .line,
                    vertexStart: batch.vertexStart,
                    vertexCount: batch.vertexCount,
                    category: .other
                )
            }
        }

        renderEncoder.updateFence(renderInfo.fence, after: .fragment)
    }

    public static let gaussianExecution: RenderPassExecution = { commandBuffer in
        renderInfo.gaussianCoverageWritten = false
        #if targetEnvironment(simulator)
            // Gaussian splatting needs tile shaders, which the simulator doesn't
            // support — the pipelines were never created, so skip quietly.
            _ = commandBuffer
            return
        #else
            // A frame without a splat entity has nothing to draw. The pass is skipped whole —
            // the depth snapshot, the tile initialise, the empty draw, the resolve — and its
            // layer is left as it is: the composite, the look and the anti-aliasing passes read
            // it only when `gaussianCoverageWritten` says this frame drew it. The order is the
            // preprocess's (an empty one when the scene has no splat entity), stale only while
            // the asset-loading gate skips the preprocess, when the draw below handles it.
            let workingSet = GaussianSharedWorkingSet.shared
            let gaussianFrameSlot = min(renderInfo.currentInFlightFrameSlot, maxInFlightCommandBuffers - 1)
            let entities = workingSet.entityOrder(slot: gaussianFrameSlot)
            guard !entities.isEmpty else { return }

            EngineProfiler.shared.beginScope(.gaussianDraw)
            defer { EngineProfiler.shared.endScope(.gaussianDraw) }

            let profileStart = gaussianProfilingStartTime()
            var profileTotals = GaussianProfileTotals()
            var activeSplatTotal = 0

            let pipelines = PipelineManager.shared.renderPipelinesByType
            guard let initializePipeline = pipelines[.gaussianTBDRInitialize],
                  let drawPipeline = pipelines[.gaussianTBDRDraw],
                  let postprocessPipeline = pipelines[.gaussianTBDRPostprocess]
            else {
                handleError(.pipelineStateNulled, "Gaussian TBDR pipelines are nil")
                return
            }

            if !initializePipeline.success || !drawPipeline.success || !postprocessPipeline.success {
                handleError(.pipelineStateNulled, "Gaussian TBDR pipeline creation failed")
                return
            }

            guard let camera = CameraSystem.shared.activeCamera, let cameraComponent = scene.get(component: CameraComponent.self, for: camera) else {
                handleError(.noActiveCamera)
                return
            }

            guard let renderPassDescriptor = renderInfo.gaussianRenderPassDescriptor else {
                handleError(.renderPassCreationFailed, "Gaussian render pass descriptor not initialized")
                return
            }

            guard let initializePipelineState = initializePipeline.pipelineState,
                  let drawPipelineState = drawPipeline.pipelineState,
                  let postprocessPipelineState = postprocessPipeline.pipelineState
            else {
                handleError(.pipelineStateNulled, "Gaussian TBDR pipeline state is nil")
                return
            }

            renderPassDescriptor.colorAttachments[0].loadAction = MTLLoadAction.clear
            renderPassDescriptor.colorAttachments[0].clearColor = MTLClearColorMake(0.0, 0.0, 0.0, 0.0)
            renderPassDescriptor.colorAttachments[0].storeAction = MTLStoreAction.store
            renderPassDescriptor.depthAttachment.loadAction = MTLLoadAction.load
            renderPassDescriptor.depthAttachment.storeAction = MTLStoreAction.store

            // A fixed 32x32 tile dispatches 1024 threads (dispatchThreadsPerTile below covers
            // the tile one thread per pixel); on a GPU whose tile budget for this pipeline is
            // squeezed below that (seen under ARKit camera capture — see the identical fix for
            // the light-tile stage above), that overruns initializePipelineState's own
            // maxTotalThreadsPerThreadgroup, which hangs or kills the app with no Metal
            // validation message to explain why. Pick the largest square tile, up to 32x32,
            // that fits both this pipeline's thread budget and its imageblock's memory budget.
            let gaussianBytesPerSample = (initializePipelineState.imageblockSampleLength + 15) / 16 * 16
            var gaussianTileSide = 16
            while gaussianTileSide < 32,
                  gaussianTileSide * 2 * (gaussianTileSide * 2) <= initializePipelineState.maxTotalThreadsPerThreadgroup,
                  gaussianBytesPerSample * (gaussianTileSide * 2) * (gaussianTileSide * 2)
                  <= renderInfo.device.maxThreadgroupMemoryLength
            {
                gaussianTileSide *= 2
            }
            guard gaussianTileSide * gaussianTileSide <= initializePipelineState.maxTotalThreadsPerThreadgroup else {
                handleError(.pipelineStateNulled, "Gaussian TBDR initialize pipeline's thread budget (\(initializePipelineState.maxTotalThreadsPerThreadgroup)) is too small even for a 16x16 tile")
                return
            }
            renderPassDescriptor.tileWidth = gaussianTileSide
            renderPassDescriptor.tileHeight = gaussianTileSide
            renderPassDescriptor.imageblockSampleLength = initializePipelineState.imageblockSampleLength

            // Snapshot the opaque depth before the pass so splats can be occluded by it.
            // depthMap is also this pass's own .load'ed depth attachment below, and this
            // engine never binds the same texture as both an attachment and a
            // separately-sampled argument in one encoder (see copyOpaqueDepthForHZBExecution
            // for the same precaution) — so the draw stage reads this copy instead.
            if let sourceDepth = textureResources.depthMap,
               let opaqueDepthSnapshot = textureResources.gaussianOpaqueDepthSnapshot
            {
                let width = min(sourceDepth.width, opaqueDepthSnapshot.width)
                let height = min(sourceDepth.height, opaqueDepthSnapshot.height)
                if width > 0, height > 0, let blitEncoder = commandBuffer.makeBlitCommandEncoder() {
                    blitEncoder.label = "Copy Opaque Depth for Gaussian Occlusion"
                    blitEncoder.copy(
                        from: sourceDepth,
                        sourceSlice: 0, sourceLevel: 0,
                        sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                        sourceSize: MTLSize(width: width, height: height, depth: 1),
                        to: opaqueDepthSnapshot,
                        destinationSlice: 0, destinationLevel: 0,
                        destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
                    )
                    blitEncoder.endEncoding()
                }
            }

            GPUPassTiming.shared.attach(renderPassDescriptor, "Gaussian")
            guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor) else {
                handleError(.renderPassCreationFailed, "Gaussian Pass")
                return
            }

            renderEncoder.label = "Gaussian Pass"
            applyXRFoveationViewport(renderEncoder)
            renderInfo.gaussianCoverageWritten = true

            renderEncoder.pushDebugGroup("Gaussian Pass")

            renderEncoder.pushDebugGroup("Initialize")
            renderEncoder.setRenderPipelineState(initializePipelineState)
            renderEncoder.dispatchThreadsPerTile(MTLSize(width: renderEncoder.tileWidth, height: renderEncoder.tileHeight, depth: 1))
            profileTotals.dispatchCount += 1
            renderEncoder.popDebugGroup()

            renderEncoder.pushDebugGroup("Draw Splats")
            renderEncoder.setRenderPipelineState(drawPipelineState)
            renderEncoder.setDepthStencilState(drawPipeline.depthState)

            renderEncoder.setFragmentTexture(
                textureResources.gaussianOpaqueDepthSnapshot,
                index: Int(gaussianTBDRDrawOpaqueDepthTextureIndex.rawValue)
            )
            var gaussianDrawReverseZ = renderInfo.reverseZEnabled
            renderEncoder.setFragmentBytes(
                &gaussianDrawReverseZ,
                length: MemoryLayout<Bool>.stride,
                index: Int(gaussianTBDRRenderReverseZIndex.rawValue)
            )
            var gaussianDrawDebug = GaussianDebugOptions.shared.drawConstants
            renderEncoder.setFragmentBytes(
                &gaussianDrawDebug,
                length: MemoryLayout<GaussianTBDRDrawDebug>.stride,
                index: Int(gaussianTBDRRenderDrawDebugIndex.rawValue)
            )

            let effectiveViewMatrix = SceneRootTransform.shared.effectiveViewMatrix(cameraComponent.viewSpace)

            // One instanced draw over the frame's shared, depth-sorted working set: every
            // entity's splats in one list, so overlapping entities blend in true depth order.
            // Each record names its entity by index into the enumeration the preprocess stamped
            // into this slot (GaussianSharedWorkingSet.entityOrder) — not a fresh query, which
            // could differ when an entity was added or removed since, or when the preprocess
            // was skipped this frame behind the asset-loading gate and the slot is stale. This
            // eye's projection and model-view matrices for those entities go into a table the
            // vertex stage indexes, written per uniform ring index so the two eyes of a stereo
            // frame keep their own matrices; an entity that has gone gets zero matrices, which
            // makes its stale records fail the vertex stage's w test and draw nothing.
            let uniformIndex = min(currentUniformBufferIndex(), totalPerMeshUniformBuffers() - 1)
            if let sortedKeys = workingSet.keys(slot: gaussianFrameSlot),
               let sharedRecords = workingSet.records(slot: gaussianFrameSlot),
               let sharedVisibleSet = workingSet.visibleSet(slot: gaussianFrameSlot),
               let entityConstants = workingSet.entityConstants(uniformIndex: uniformIndex)
            {
                let constants = entityConstants.contents().bindMemory(
                    to: GaussianEntityDrawConstants.self, capacity: Int(gaussianMaxEntitiesPerFrame)
                )
                let rejected = GaussianEntityDrawConstants(projectionMatrix: simd_float4x4(0), modelViewMatrix: simd_float4x4(0))
                for (entityIndex, entityId) in entities.prefix(Int(gaussianMaxEntitiesPerFrame)).enumerated() {
                    guard scene.exists(entityId),
                          let gaussianComponent = scene.get(component: GaussianComponent.self, for: entityId),
                          let worldTransformComponent = scene.get(component: WorldTransformComponent.self, for: entityId)
                    else {
                        // Removed since the slot was written: its records must not borrow another
                        // entity's matrices.
                        constants[entityIndex] = rejected
                        continue
                    }
                    profileTotals.include(component: gaussianComponent)
                    // Profiling estimate only: a stale readback (see activeGaussianSortCount in
                    // GaussianSystem.swift). The instance count the draw uses is the shared count
                    // this frame's preprocess wrote, read by the indirect draw.
                    activeSplatTotal += min(Int(gaussianComponent.visibleSplatCountForRendering), Int(gaussianComponent.splatCount))

                    // The same product the cull and preprocess used (GaussianEntityFrameMatrices):
                    // the entity's world transform with the splat's placement inside it.
                    let modelMatrix = simd_mul(worldTransformComponent.space, gaussianComponent.splatToEntity)
                    constants[entityIndex] = GaussianEntityDrawConstants(
                        projectionMatrix: renderInfo.perspectiveSpace,
                        modelViewMatrix: simd_mul(effectiveViewMatrix, modelMatrix)
                    )
                }
                profileTotals.sharedWorkingSetBytes = workingSet.residentBytes

                renderEncoder.setVertexBuffer(sortedKeys, offset: 0, index: Int(gaussianTBDRRenderIndicesIndex.rawValue))
                renderEncoder.setVertexBuffer(sharedRecords, offset: 0, index: Int(gaussianTBDRRenderWorkingSetIndex.rawValue))
                renderEncoder.setVertexBuffer(entityConstants, offset: 0, index: Int(gaussianTBDRRenderEntityConstantsIndex.rawValue))
                renderEncoder.setVertexBytes(&renderInfo.viewPort, length: MemoryLayout<simd_float2>.stride, index: Int(gaussianTBDRRenderViewPortIndex.rawValue))

                renderEncoder.drawPrimitivesTracked(
                    type: .triangleStrip,
                    indirectBuffer: sharedVisibleSet,
                    indirectBufferOffset: Int(gaussianVisibleSetDrawArgumentsOffset),
                    estimatedVertexCount: 4,
                    estimatedInstanceCount: workingSet.lastVisibleCount
                )
                profileTotals.drawCallCount += 1
            }

            renderEncoder.popDebugGroup()

            renderEncoder.pushDebugGroup("Postprocess")
            renderEncoder.setRenderPipelineState(postprocessPipelineState)
            renderEncoder.setDepthStencilState(postprocessPipeline.depthState)
            var reverseZ = renderInfo.reverseZEnabled
            renderEncoder.setFragmentBytes(&reverseZ, length: MemoryLayout<Bool>.stride, index: Int(gaussianTBDRRenderReverseZIndex.rawValue))
            renderEncoder.drawPrimitivesTracked(type: .triangle, vertexStart: 0, vertexCount: 3)
            profileTotals.drawCallCount += 1
            renderEncoder.popDebugGroup()

            renderEncoder.updateFence(renderInfo.fence, after: .fragment)
            renderEncoder.popDebugGroup()
            renderEncoder.endEncoding()
            logGaussianProfile(
                stage: "Render",
                startTime: profileStart,
                totals: profileTotals,
                extra: String(format: "activeSplats=%d viewport=%.0fx%.0f tile=32x32", activeSplatTotal, renderInfo.viewPort.x, renderInfo.viewPort.y)
            )
        #endif
    }

    static func executePostProcess(
        _ pipeline: RenderPipeline,
        source: MTLTexture,
        destination: MTLTexture,
        customization: @escaping (_ encoder: MTLRenderCommandEncoder) -> Void
    ) -> (MTLCommandBuffer) -> Void {
        { commandBuffer in
            if !pipeline.success {
                handleError(.pipelineStateNulled, "Post Process Pipeline")
                return
            }

            renderInfo.postProcessRenderPassDescriptor.colorAttachments[0].texture = destination

            renderInfo.postProcessRenderPassDescriptor.colorAttachments[0].loadAction = .clear
            renderInfo.postProcessRenderPassDescriptor.colorAttachments[0].storeAction = .store
            renderInfo.postProcessRenderPassDescriptor.depthAttachment.loadAction = .load

            guard let renderPassDescriptor = renderInfo.postProcessRenderPassDescriptor else {
                handleError(.renderPassCreationFailed, "Post-process render pass descriptor not initialized")
                return
            }

            // set your encoder here
            GPUPassTiming.shared.attach(renderPassDescriptor, "Post")
            guard
                let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor)
            else {
                handleError(.renderPassCreationFailed, "Post Process \(pipeline.name!) Pass")
                return
            }

            defer {
                // Make sure no matter what we end the encoding at the end of the function
                renderEncoder.popDebugGroup()
                renderEncoder.endEncoding()
            }

            renderEncoder.label = "Post-Processing Pass"

            renderEncoder.pushDebugGroup("Post-Processing")

            renderEncoder.setRenderPipelineState(pipeline.pipelineState!)

            renderEncoder.waitForFence(renderInfo.fence, before: .vertex)

            renderEncoder.setVertexBuffer(bufferResources.quadVerticesBuffer, offset: 0, index: 0)
            renderEncoder.setVertexBuffer(bufferResources.quadTexCoordsBuffer, offset: 0, index: 1)

            renderEncoder.setFragmentTexture(source, index: 0)

            // Pass in individual post-process values
            customization(renderEncoder)
            // set the draw command
            renderEncoder.drawIndexedPrimitivesTracked(
                type: .triangle,
                indexCount: 6,
                indexType: .uint16,
                indexBuffer: bufferResources.quadIndexBuffer!,
                indexBufferOffset: 0
            )

            renderEncoder.updateFence(renderInfo.fence, after: .fragment)
        }
    }
}

extension float4x4 {
    init(scale s: SIMD3<Float>) {
        self.init(SIMD4<Float>(s.x, 0, 0, 0),
                  SIMD4<Float>(0, s.y, 0, 0),
                  SIMD4<Float>(0, 0, s.z, 0),
                  SIMD4<Float>(0, 0, 0, 1))
    }
}

/// Writes the lights into the buffer (a uint4 count header, then the records, capped to
/// `maxCount`) and returns it, or nil without a buffer.
@inline(__always)
private func uploadLights<T>(
    buffer: MTLBuffer?,
    lights: [T],
    maxCount: Int,
    headerSize: Int = 16, // uint4 header
    labelForErrors: String
) -> MTLBuffer? {
    guard let buf = buffer else {
        print("Missing buffer for \(labelForErrors)")
        return nil
    }

    // Cap to buffer capacity
    let capped = min(lights.count, maxCount)

    // Write count (UInt32) at offset 0; rest of uint4 padding can remain garbage
    buf.contents().storeBytes(of: UInt32(capped), toByteOffset: 0, as: UInt32.self)

    // Copy array right after header
    let dst = buf.contents().advanced(by: headerSize)
    let nBytes = capped * MemoryLayout<T>.stride

    lights.withUnsafeBytes { raw in
        dst.copyMemory(from: raw.baseAddress!, byteCount: nBytes)
    }
    return buf
}

private func uploadAndBindLights(
    buffer: MTLBuffer?,
    lights: [some Any],
    maxCount: Int,
    headerSize: Int = 16, // uint4 header
    encoder: MTLRenderCommandEncoder,
    bufferIndex: Int,
    labelForErrors: String
) -> Bool {
    guard let buf = uploadLights(buffer: buffer, lights: lights, maxCount: maxCount, headerSize: headerSize, labelForErrors: labelForErrors) else {
        return false
    }
    encoder.setFragmentBuffer(buf, offset: 0, index: bufferIndex)
    return true
}

/// Binds the light pass's inputs to the stage that lights: the quad's fragment function or
/// the tile kernel. Both take the same indices.
struct LightStageBinder {
    let encoder: MTLRenderCommandEncoder
    let tile: Bool

    func setBytes(_ bytes: UnsafeRawPointer, length: Int, index: Int) {
        if tile {
            encoder.setTileBytes(bytes, length: length, index: index)
        } else {
            encoder.setFragmentBytes(bytes, length: length, index: index)
        }
    }

    func setTexture(_ texture: MTLTexture?, index: Int) {
        if tile {
            encoder.setTileTexture(texture, index: index)
        } else {
            encoder.setFragmentTexture(texture, index: index)
        }
    }

    func setBuffer(_ buffer: MTLBuffer?, offset: Int, index: Int) {
        if tile {
            encoder.setTileBuffer(buffer, offset: offset, index: index)
        } else {
            encoder.setFragmentBuffer(buffer, offset: offset, index: index)
        }
    }
}

/// Returns true when the entity's AABB is farther than maxDistance from the camera.
/// Uses closest-point-on-AABB distance so large meshes near the camera are never wrongly excluded.
/// maxDistance == 0 disables culling (always returns false).
func shadowEntityBeyondMaxDistance(
    worldMin: simd_float3,
    worldMax: simd_float3,
    cameraPosition: simd_float3,
    maxDistance: Float
) -> Bool {
    guard maxDistance > 0 else { return false }
    let closest = simd_clamp(cameraPosition, worldMin, worldMax)
    return simd_distance(cameraPosition, closest) > maxDistance
}
