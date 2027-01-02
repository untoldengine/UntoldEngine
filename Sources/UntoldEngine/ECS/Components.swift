//
//  Components.swift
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
import simd

// IMPORTANT:
// When adding a new Component Type in this file, register its cleanup handler
// in RegistrationSystem.registerComponentCleanupHandlers().

public class LocalTransformComponent: Component {
    public var position: simd_float3 = .zero
    // simd_quatf() is the zero quaternion, not identity: it rotates every vector
    // to zero, so entities created via registerComponent would silently zero out
    // any math done with their default rotation.
    public var rotation: simd_quatf = .init(ix: 0, iy: 0, iz: 0, r: 1)
    public var scale: simd_float3 = .one

    public var space: simd_float4x4 = .identity

    public var boundingBox: (min: simd_float3, max: simd_float3) = (min: simd_float3(-1.0, -1.0, -1.0), max: simd_float3(1.0, 1.0, 1.0))

    public var rotationX: Float = 0
    public var rotationY: Float = 0
    public var rotationZ: Float = 0

    /// Set to true when position/rotation/scale is mutated directly (camera, physics,
    /// or any path that bypasses the eager syncWorldTransformAndMarkOctreeDirty path).
    /// traverseSceneGraph skips entities where this is false, eliminating per-frame
    /// matrix recomputation for static tile stubs and other never-moving entities.
    public var transformDirty: Bool = true

    public required init() {}
}

public class WorldTransformComponent: Component {
    public var space: simd_float4x4 = .identity

    public required init() {}
}

public class RenderComponent: Component {
    public var mesh: [Mesh] {
        didSet {
            // Whatever changed (a material, a texture, the level of detail), the
            // renderer has to look again at what the component draws.
            instanceKey = .unresolved
            if instancedSubmeshDraws != nil {
                instancedSubmeshDraws = nil
            }
            if instancedShadowDraws != nil {
                instancedShadowDraws = nil
            }
        }
    }

    /// What `mesh` draws, as a number the renderer groups instanced draws by: see
    /// `RenderInstanceKeyTable`. Any change to `mesh` clears it.
    var instanceKey: RenderInstanceKey = .unresolved

    /// The draws of `mesh` in the opaque pass with everything they bind, prepared the
    /// first time the component stands for its group in an instanced draw. Any change
    /// to `mesh` clears them.
    var instancedSubmeshDraws: [InstancedSubmeshDraw]?

    /// The draws of `mesh` in a shadow pass, prepared the first time the component
    /// stands for its group there: every submesh but those of glass, which casts no
    /// shadow. Any change to `mesh` clears them.
    var instancedShadowDraws: [InstancedShadowDraw]?
    var assetURL: URL = .init(fileURLWithPath: "")
    var assetName: String = ""
    public var isVisible: Bool = true // Visibility flag for bulk loading
    public var castsShadow: Bool = true

    public required init() {
        mesh = []
    }

    func cleanUp() {
        for index in 0 ..< mesh.count {
            mesh[index].cleanUp()
        }

        mesh.removeAll()
    }

    deinit {
        cleanUp()
    }
}

public enum PickHitRepresentationMode: Int, Codable, Sendable, CaseIterable {
    case none
    case bounds
    case mesh
}

public class PickInteractionComponent: Component {
    public var participatesInPicking: Bool = true
    public var hitRepresentationMode: PickHitRepresentationMode = .mesh

    public required init() {}
}

public class EntitySceneChannelsComponent: Component {
    public var channels: SceneChannel = []
    public var usesDefaultChannels: Bool = false

    public required init() {}
}

public class GaussianComponent: Component {
    /// A whole-buffer (legacy) entity's splats — `.ply`, or a `.untoldgs` decoded on the CPU —
    /// as `EncodedGaussianSplat` records; nil for a chunked entity.
    var encodedSplatData: MTLBuffer?
    /// A chunked (`.untoldgs`) entity's splats as the file's 16-byte core records, decoded every
    /// frame by the fused per-chunk pass; nil for a whole-buffer entity.
    var packedSplatData: MTLBuffer?
    var sphericalHarmonicsData: MTLBuffer?
    var sphericalHarmonicsMetadata: GaussianSHMetadata?
    // Whole-buffer entities only: written every frame by the cull and read the same frame by the
    // preprocess, the indices of the splats that survived, and a GaussianVisibleSet record with
    // the count and the indirect arguments derived from it. Slotted per in-flight frame
    // (renderInfo.currentInFlightFrameSlot) so an overlapping newer frame cannot clobber data an
    // older frame is still reading. A chunked entity keeps its per-slot visible-chunk lists on
    // its chunk table instead. The per-frame sort keys and draw records live in the shared
    // GaussianSharedWorkingSet.
    var gaussianVisibleIndices: [MTLBuffer?] = Array(repeating: nil, count: maxInFlightCommandBuffers)
    var gaussianVisibleCount: [MTLBuffer?] = Array(repeating: nil, count: maxInFlightCommandBuffers)
    var visibleSplatCountForRendering: UInt = 0
    var splatCount: UInt = 0
    /// A chunked entity's most recent stale readback (two or three frames old, like
    /// `visibleSplatCountForRendering`) of which chunk indices passed `gaussianChunkCull`'s
    /// frustum/HZB test this frame. Debug-view only: populated only while
    /// `SpatialDebugVisualization.shared.showGaussianChunkBounds` is on, and read by
    /// `SpatialDebugBoundsCollector` to color each chunk's drawn wireframe box green (in this
    /// set) or red (not).
    var visibleChunkIndicesForRendering: Set<UInt32> = []
    /// A chunked entity with coarse levels' most recent stale readback of every chunk's drawn
    /// level (0 fine, 1, 2 — `GaussianChunkLevelState.level`), indexed by chunk index, one entry
    /// per chunk in the whole entity (not just the currently-visible subset). Debug-view only:
    /// populated only while `SpatialDebugVisualization.shared.showGaussianChunkBounds` is on and
    /// its `gaussianChunkColorMode` is `.level`. Empty for an entity with no coarse levels at all
    /// (`chunkTable.coarse == nil`) — every chunk is trivially fine then.
    var chunkLevelsForRendering: [UInt8] = []
    /// The `.untoldgs` chunk table (decode constants on the GPU, index on the CPU), kept from
    /// the load so the frame can cull whole chunks before it looks at their splats. nil for a
    /// `.ply` or a CPU-decoded asset, which keep the per-splat cull over the whole buffer.
    var chunkTable: GaussianChunkTable?
    /// The pager of a `.untoldgs` loaded above the paging threshold: `packedSplatData` is then
    /// its page pool and the pager fills it from the cull's demand every frame. nil when every
    /// record is resident. Shut down with the entity (`removeEntityGaussian`).
    var pager: GaussianPageManager?

    /// Whether the entity holds splat data on the GPU, on either path.
    var hasResidentSplats: Bool {
        encodedSplatData != nil || packedSplatData != nil
    }

    /// Whether the frame decodes this entity's splats from its chunk table (the fused per-chunk
    /// pass) rather than culling its encoded buffer whole.
    var isChunked: Bool {
        chunkTable != nil && packedSplatData != nil
    }

    /// Whether the records live in a page pool.
    var isPaged: Bool {
        pager != nil
    }

    /// The most splats the frame can ever draw of this entity: the pool's records for a paged
    /// entity, the whole asset otherwise, plus the coarse records of its per-chunk levels (a
    /// fading chunk draws its outgoing window beside the incoming one) — what the working set is
    /// sized against.
    var residentSplatCount: Int {
        let coarse = chunkTable?.coarse?.recordCount ?? 0
        guard let pager else { return Int(splatCount) + coarse }
        return min(Int(splatCount), pager.slotCount * pager.ranksPerPage) + coarse
    }

    /// Multiplier on every splat's opacity this frame: 1 draws the asset as captured, 0 hides
    /// it without unloading (nothing is compacted into the frame; its cull is skipped), values
    /// between cross-fade. An application system that swaps a mesh for its splat drives it.
    public var opacityScale: Float = 1
    /// Exposure the capture was recorded at, from the `.untoldgs` header (0 for `.ply`), and
    /// its white balance as an RGB multiplier (1 for none). Baked by the cook, read on load.
    public internal(set) var captureExposureEV: Float = 0
    public internal(set) var captureWhiteBalance = SIMD3<Float>(repeating: 1)
    /// Per-asset exposure offset in EV on top of the capture exposure (the editor's slider,
    /// `UntoldGaussianAssetRecordV1.exposureOffsetEV` in a scene).
    public var exposureOffsetEV: Float = 0
    /// In XR, multiply the colour by the real-world lighting estimate's tint
    /// (`RuntimeEnvironmentLightingStore`, while its mode is `.realWorldEstimate` and the
    /// latest estimate is valid), so a capture made under neutral light takes on the colour of
    /// the room it is shown in. Off by default.
    public var useRealWorldTint = false

    /// The gain in linear light the preprocess applies to this asset's colour: the capture white
    /// balance and 2^(offset − capture exposure), which brings a capture recorded at +1 EV back to
    /// the scene's neutral exposure and lets the per-asset offset push it either way. The
    /// real-world tint is applied on top by the preprocess when `useRealWorldTint` is set. A
    /// record's colour stays in the capture's display-referred space (the splats blend there), so
    /// the preprocess decodes it, applies the gain and re-encodes it per splat. Splats are unlit
    /// emissive surfaces the look pass's grade and tone map leave alone, so this is the only place
    /// the capture is calibrated to the scene (proposal §4.5, Lighting).
    public var colorGain: SIMD3<Float> {
        captureWhiteBalance * pow(2, exposureOffsetEV - captureExposureEV)
    }

    /// GPU bytes of the resident splat and its local-space box, set by every load path
    /// (single file, progressive tier, streamed). On an entity that also draws a mesh the splat
    /// is the secondary representation: its bytes ride beside the mesh's `MemoryBudgetManager`
    /// entry and the entity keeps the mesh's bounding box; this box is the splat's own.
    public internal(set) var estimatedGPUBytes = 0
    public internal(set) var localBoundingBox: (min: simd_float3, max: simd_float3)?
    /// Where the splat sits in the entity's local space: the splat is drawn with
    /// `worldTransform × splatToEntity`, so moving, turning or scaling this is the same as
    /// moving the entity, without touching the mesh a twin stands in for. Identity by default;
    /// `GaussianSplatAlignment.matrix` builds it from a scene link's alignment. Set through
    /// `setGaussianSplatToEntity(entityId:_:)`, which also carries a splat-only entity's
    /// bounding box through the new value. Survives tier swaps, reloads of the same entity and
    /// a streaming eviction (`StreamingComponent` keeps it while the splat is out).
    public internal(set) var splatToEntity: simd_float4x4 = matrix_identity_float4x4

    /// The file this splat was loaded from, when the load path knows it. Scene serialization
    /// uses this to save resident splats as asset references instead of embedding payload bytes.
    public internal(set) var sourceURL: URL?

    public required init() {}
}

/// Draws the mesh as a depth-only occluder shell as well: after the opaque colour geometry, the
/// `meshOccluderShell` pass draws it again with depth only, every vertex pushed `shrinkMeters`
/// along its normal away from the camera, into the opaque depth the HZB copy, SSAO,
/// transparency and the splat pass read. Whatever stands in for the mesh on screen (a captured
/// splat twin) is then hidden behind the object's far side but never by the surface it sits on.
/// With `drawsColor` off the mesh contributes nothing but that depth: shadows, physics and
/// picking keep using it because `RenderComponent.isVisible` is untouched. Blend-mode submeshes
/// are left out of the shell and stop drawing with the colour. The policy that drives this
/// (when, how fast, from what distance) belongs to the application system that owns the
/// component. Adding or removing it takes the entity out of, or back into, static batching the
/// next time the batcher evaluates it, and a batch-eligible mesh then casts its shadow on its
/// own: the owning system calls `BatchingSystem.notifyEntityMaterialChanged` and
/// `RenderPasses.invalidateShadowEntityCache()` when it adds or removes the component.
public class MeshOccluderComponent: Component {
    /// Metres the shell moves away from the camera along the normals.
    public var shrinkMeters: Float = 0.02
    /// Whether the mesh still draws its colour in the opaque pass (dithered when a
    /// `MeshFadeComponent` is present). Off once the stand-in is fully shown.
    public var drawsColor = true

    public required init() {}
}

/// Screen-door cross-fade of a mesh's colour, the 8x8 Bayer dither the LOD and tile fades use:
/// `.fadeOut` discards more pixels as `progress` rises, `.fadeIn` keeps more. Applied after the
/// LOD and tile fades, so the app system that owns the component wins over them. While present
/// the entity draws on its own, outside static batching, once the batcher re-evaluates it
/// (`BatchingSystem.notifyEntityMaterialChanged`; also `RenderPasses.invalidateShadowEntityCache()`
/// so a batch-eligible mesh keeps casting its shadow on its own meanwhile).
public class MeshFadeComponent: Component {
    public enum Direction: Sendable, Equatable {
        case fadeIn
        case fadeOut
    }

    /// 0...1 progress of the fade.
    public var progress: Float = 0
    public var direction: Direction = .fadeOut

    public required init() {}
}

/// The `gaussianAsset` record a `.untold` scene attached to this entity
/// (`UntoldGaussianAssetRecordV1`), carried as data by the loader and nothing more: an
/// application system decides what to do with it (a mesh twin swap, a window world, an
/// environment). The payload path is resolved next to the scene file when the scene loads.
public class GaussianAssetLinkComponent: Component {
    public var payloadURL: URL?
    /// See `UntoldGaussianAssetFlags`.
    public var flags: UInt32 = 0
    /// The record's LOD table: number of levels (0 means one), splat count per level coarsest
    /// first, and the screen height in pixels above which the next finer level is preferred.
    public var lodCount: Int = 0
    public var lodSplatCounts: [UInt32] = []
    public var lodSwitchScreenHeights: [Float] = []
    /// Metres the mesh twin's depth-only occluder shell is shrunk (`MeshOccluderComponent`).
    public var occluderShrinkMeters: Float = 0.02
    /// Editor exposure offset in EV (`GaussianComponent.exposureOffsetEV`).
    public var exposureOffsetEV: Float = 0
    /// Camera distance at which a twin swap arms; 0 means always.
    public var swapDistanceMeters: Float = 0
    /// How the splat sits in the entity's local space, to be applied as
    /// `GaussianComponent.splatToEntity` by whoever loads the payload; nil means identity.
    public var alignment: GaussianSplatAlignment?

    public var isMeshTwin: Bool {
        flags & UntoldGaussianAssetFlags.meshTwin != 0
    }

    public var isEnvironment: Bool {
        flags & UntoldGaussianAssetFlags.environment != 0
    }

    public var isWindowWorld: Bool {
        flags & UntoldGaussianAssetFlags.windowWorld != 0
    }

    public required init() {}
}

public class PhysicsComponents: Component {
    var mass: Float = 1.0
    var centerOfMass: simd_float3 = .zero
    var velocity: simd_float3 = .zero
    var angularVelocity: simd_float3 = .zero
    var acceleration: simd_float3 = .zero
    var angularAcceleration: simd_float3 = .zero
    var inertiaTensorType: InertiaTensorType = .spherical
    var momentOfInertiaTensor: simd_float3x3 = .init(diagonal: simd_float3(1.0, 1.0, 1.0))
    var inverseMomentOfInertiaTensor: simd_float3x3 = .init(diagonal: simd_float3(1.0, 1.0, 1.0))
    var linearDragCoefficients: simd_float2 = .zero
    var angularDragCoefficients: simd_float2 = .zero
    var pause: Bool = false
    var inertiaTensorComputed: Bool = false

    public required init() {}
}

public class KineticComponent: Component {
    var forces: [simd_float3] = []
    var moments: [simd_float3] = []

    var gravityScale: Float = 0.0

    public required init() {}

    public func addForce(_ force: simd_float3) {
        forces.append(force)
    }

    public func clearForces() {
        forces.removeAll()
    }

    public func addMoment(_ moment: simd_float3) {
        moments.append(moment)
    }

    public func clearMoments() {
        moments.removeAll()
    }
}

public class SkeletonComponent: Component {
    var skeleton: Skeleton!

    public required init() {}

    func cleanUp() {
        skeleton = nil
    }
}

/// How a `DeformationComponent` entity's skin vertices are deformed each frame.
/// - `lbs`: linear blend skinning (compute-pass port of the legacy path).
/// - `dqs`: dual-quaternion skinning — fixes candy-wrapper collapse and
///   volume loss at twisting joints.
/// - `ddm`: Direct Delta Mush — smoothed rigid fit per vertex; needs a
///   one-time per-mesh bake that runs in the background, falling back to
///   `lbs` until ready.
public enum SkinningMode: String, CaseIterable, Sendable {
    case lbs
    case dqs
    case ddm
}

/// GPU-written deformed vertex streams for one mesh, produced by the
/// deformation compute pass and consumed by the render passes in place of the
/// base position/normal/tangent streams.
final class MeshDeformationBuffers {
    let positions: MTLBuffer
    let normals: MTLBuffer
    let tangents: MTLBuffer
    let vertexCount: Int

    init?(device: MTLDevice, vertexCount: Int, label: String) {
        let length = vertexCount * MemoryLayout<simd_float4>.stride
        guard vertexCount > 0,
              let positions = device.makeBuffer(length: length, options: .storageModePrivate),
              let normals = device.makeBuffer(length: length, options: .storageModePrivate),
              let tangents = device.makeBuffer(length: length, options: .storageModePrivate)
        else {
            return nil
        }
        positions.label = "\(label) deformed positions"
        normals.label = "\(label) deformed normals"
        tangents.label = "\(label) deformed tangents"
        self.positions = positions
        self.normals = normals
        self.tangents = tangents
        self.vertexCount = vertexCount
    }
}

/// Externally supplied deformed positions and normals for some vertices of
/// a mesh (see `setEntityDeformationOverride`), triple-buffered so the CPU
/// writes never race the frame the GPU is reading. Safe from any thread:
/// `write` and `current` take the override's own lock.
final class MeshDeformationOverride {
    static let ringCount = 3
    let capacity: Int
    let indices: [MTLBuffer]
    let positions: [MTLBuffer]
    let normals: [MTLBuffer]
    private var count = 0
    private var slot = 0
    private let lock = NSLock()

    init?(device: MTLDevice, capacity: Int, label: String) {
        guard capacity > 0 else { return nil }
        var indices: [MTLBuffer] = []
        var positions: [MTLBuffer] = []
        var normals: [MTLBuffer] = []
        for ring in 0 ..< Self.ringCount {
            guard let i = device.makeBuffer(length: capacity * MemoryLayout<UInt32>.stride, options: .storageModeShared),
                  let p = device.makeBuffer(length: capacity * MemoryLayout<simd_float4>.stride, options: .storageModeShared),
                  let n = device.makeBuffer(length: capacity * MemoryLayout<simd_float4>.stride, options: .storageModeShared)
            else { return nil }
            i.label = "\(label) override indices \(ring)"
            p.label = "\(label) override positions \(ring)"
            n.label = "\(label) override normals \(ring)"
            indices.append(i)
            positions.append(p)
            normals.append(n)
        }
        self.capacity = capacity
        self.indices = indices
        self.positions = positions
        self.normals = normals
    }

    /// The slot written last and how many entries it holds.
    func current() -> (slot: Int, count: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (slot, count)
    }

    /// Writes the next slot; entries beyond the capacity are dropped.
    func write(indices newIndices: [UInt32], positions newPositions: [simd_float3], normals newNormals: [simd_float3]) {
        lock.lock()
        defer { lock.unlock() }
        let count = min(newIndices.count, newPositions.count, newNormals.count, capacity)
        let next = (slot + 1) % Self.ringCount
        let indexPointer = indices[next].contents().bindMemory(to: UInt32.self, capacity: capacity)
        let positionPointer = positions[next].contents().bindMemory(to: simd_float4.self, capacity: capacity)
        let normalPointer = normals[next].contents().bindMemory(to: simd_float4.self, capacity: capacity)
        for i in 0 ..< count {
            indexPointer[i] = newIndices[i]
            positionPointer[i] = simd_float4(newPositions[i], 1)
            normalPointer[i] = simd_float4(newNormals[i], 0)
        }
        slot = next
        self.count = count
    }
}

/// Opts an entity's skinned meshes into the deformation compute pass.
/// Entities without this component keep the legacy vertex-shader skinning path.
public class DeformationComponent: Component {
    public var skinningMode: SkinningMode = .lbs

    /// Active morph-target weights by target name (see
    /// `setEntityMorphTargetWeight`); zero-weight targets are removed.
    var morphWeights: [String: Float] = [:]

    /// Pose-space deformation: when enabled, morph targets authored with a
    /// driver get their weight from the current pose each frame (see
    /// `PoseDriverEvaluation`), overriding any manual weight for that target.
    public var poseDriversEnabled: Bool = true
    var drivenMorphWeights: [String: Float] = [:]

    /// Deformed streams per mesh, keyed by the mesh's MTKMesh identity and
    /// filled lazily by the deformation pass. Nil entries (pass not run yet,
    /// e.g. a graph without the deformation node) leave draws on the legacy
    /// vertex-shader path.
    var meshDeformations: [ObjectIdentifier: MeshDeformationBuffers] = [:]
    /// Per mesh (keyed like `meshDeformations`): vertices whose deformed
    /// position and normal come from outside the pass.
    var meshOverrides: [ObjectIdentifier: MeshDeformationOverride] = [:]
    let meshOverrideLock = NSLock()

    /// Volumetric muscle simulation (XPBD tet cages wrapped onto the skin);
    /// needs a muscle rig on the skeleton. See `setEntityMuscleSimulation`.
    public var musclesEnabled: Bool = false
    /// Manual per-muscle activations for muscles without a driver.
    var muscleActivations: [String: Float] = [:]
    /// When set, every muscle uses this activation.
    var muscleActivationOverride: Float?
    /// Muscles that keep simulating but no longer move the skin.
    var disabledMuscles: Set<String> = []
    /// Model-space gravity on free muscle particles.
    var muscleGravity = simd_float3(0, -2.0, 0)
    var muscleSim: MuscleSimState?
    var muscleResetRequested = false
    var muscleBakeFailed = false

    /// ML deformer: a trained network predicting the muscle skin deltas from
    /// the pose (see `setEntityMLDeformer`).
    public var mlDeformerEnabled: Bool = false
    var mlDeformerWeight: Float = 1
    var mlDeformerURL: URL?
    /// The deformation pass reads the load state and the background load
    /// writes it: both go through the accessors below, under one lock.
    private var mlDeformerState: MLDeformerLoadState?
    /// Counts the resets: a load that finishes after one is dropped.
    private var mlDeformerLoadID = 0
    private let mlDeformerLock = NSLock()

    public required init() {}

    var mlDeformerLoadState: MLDeformerLoadState? {
        mlDeformerLock.lock()
        defer { mlDeformerLock.unlock() }
        return mlDeformerState
    }

    /// Marks the load as started when none has been: the token to finish
    /// it with, or nil when a load is running, done or failed already.
    func beginMLDeformerLoad() -> Int? {
        mlDeformerLock.lock()
        defer { mlDeformerLock.unlock() }
        guard mlDeformerState == nil else { return nil }
        mlDeformerState = .loading
        return mlDeformerLoadID
    }

    /// Ends the load begun with `token`; false (and nothing kept) when the
    /// state was reset meanwhile.
    @discardableResult
    func finishMLDeformerLoad(_ token: Int, as state: MLDeformerLoadState) -> Bool {
        mlDeformerLock.lock()
        defer { mlDeformerLock.unlock() }
        guard token == mlDeformerLoadID else { return false }
        mlDeformerState = state
        return true
    }

    /// Forgets the model and any load under way (another payload, or the
    /// component going away).
    func resetMLDeformerLoad() {
        mlDeformerLock.lock()
        mlDeformerState = nil
        mlDeformerLoadID += 1
        mlDeformerLock.unlock()
    }

    func cleanUp() {
        meshDeformations.removeAll()
        morphWeights.removeAll()
        drivenMorphWeights.removeAll()
        muscleActivations.removeAll()
        muscleActivationOverride = nil
        disabledMuscles.removeAll()
        muscleSim = nil
        muscleBakeFailed = false
        resetMLDeformerLoad()
    }
}

/// Per-entity animation control policy.
///
/// Layered animation control (see upstream discussion #801): the global
/// `AnimationSystem.isEnabled` toggle has highest precedence — when it is
/// off, nothing animates regardless of policy. When it is on, each entity
/// resolves its own policy: `.inherit` follows the effective value from the
/// levels above (global today; per-view control when the editor adds it),
/// `.forceOn` always animates, and `.forceOff` never animates.
///
/// `.forceOff` freezes the entity's playback clock without touching its
/// `pause` state, so toggling the policy back restores whatever play/pause
/// state the entity had.
public enum AnimationPolicy: String, CaseIterable, Sendable {
    case inherit
    case forceOn
    case forceOff
}

public class AnimationComponent: Component {
    /// didSet prunes compiledClips whenever a clip is replaced or removed:
    /// registerRuntimeAnimationClips overwrites entries in this dictionary
    /// directly (not through removeAnimationClip), and CompiledAnimationClip
    /// holds no reference back to its source AnimationClip. Without pruning,
    /// a replaced clip's stale ObjectIdentifier key would linger in
    /// compiledClips and could later be reassigned to an unrelated clip if
    /// Swift reuses the freed address, silently serving the wrong pose data.
    var animationClips: [String: AnimationClip] = [:] {
        didSet {
            let live = Set(animationClips.values.map(ObjectIdentifier.init))
            compiledClips = compiledClips.filter { live.contains($0.key) }
            hiddenClipAliases = hiddenClipAliases.filter { animationClips[$0] != nil }
        }
    }

    /// Keys in `animationClips` that are internal aliases rather than
    /// logical/display clip names. registerRuntimeAnimationClips adds an
    /// alias when an asset's embedded clip name differs from the caller's
    /// preferred name, so both names keep working as lookup keys (e.g. for
    /// changeAnimation) while getAllAnimationClips() reports only the
    /// preferred name — otherwise one logical animation shows up twice.
    var hiddenClipAliases: Set<String> = []

    var currentAnimation: AnimationClip?
    public var animationsFilenames: [URL] = []
    var pause: Bool = false
    var playbackSpeed: Float = 1.0
    var currentTime: Float = 0.0
    var policy: AnimationPolicy = .inherit

    // Compiled sampling state (see docs/Architecture/animationPoseLayer.md):
    // clips resolved against this entity's skeleton, plus the per-entity
    // sampler cursors and local pose the frame update writes into. Keyed by
    // clip identity rather than AnimationClip.name: that name comes from the
    // asset file (e.g. the source Blender action) and independently exported
    // clips commonly share it, which previously made two distinct clips
    // collide on one cache slot and serve each other's compiled pose data.
    var compiledClips: [ObjectIdentifier: CompiledAnimationClip] = [:]
    var sampler = ClipSampler()
    var localPose = PoseBuffer()

    // Displayed-pose history for inertialized transitions: `localPose` holds
    // the pose shown last frame (post-transition offsets), `previousPose`
    // the frame before. The update loop ping-pongs the two buffers so
    // steady-state playback never allocates.
    var previousPose = PoseBuffer()
    var hasSampledPose = false
    var hasPreviousPose = false
    var lastSampleDeltaTime: Float = 0
    var transition = PoseTransition()
    var rootMotion = RootMotionState()
    var footIK = FootIKState()
    var motionMatching = MotionMatchingState()
    var poseLayer = PoseLayerState()
    /// Pose driven from outside the clip pipeline (see `setEntityExternalPose`).
    var externalPose = ExternalPoseState()
    var reachIK = ReachIKState()
    var physicsPose = PhysicsPoseState()

    public required init() {}

    func cleanUp() {
        animationClips.removeAll()
        hiddenClipAliases.removeAll()
        currentAnimation?.cleanUp()
        currentAnimation = nil
        compiledClips.removeAll()
        sampler = ClipSampler()
        localPose = PoseBuffer()
        previousPose = PoseBuffer()
        hasSampledPose = false
        hasPreviousPose = false
        lastSampleDeltaTime = 0
        transition = PoseTransition()
        rootMotion = RootMotionState()
        footIK = FootIKState()
        motionMatching = MotionMatchingState()
        poseLayer = PoseLayerState()
        externalPose = ExternalPoseState()
        reachIK = ReachIKState()
        physicsPose = PhysicsPoseState()
    }

    /// One display name per logical animation: hidden aliases (see
    /// `hiddenClipAliases`) are excluded so an asset whose embedded clip
    /// name differs from its preferred name is listed once, not twice.
    func getAllAnimationClips() -> [String] {
        Array(animationClips.keys.filter { hiddenClipAliases.contains($0) == false })
    }

    /// Removes the logical clip named `animationClip` along with every
    /// other key (aliases) referencing the same `AnimationClip` instance,
    /// so removing either the preferred name or the embedded-name alias
    /// removes the whole animation rather than leaving the other name
    /// dangling.
    func removeAnimationClip(animationClip: String) {
        guard let clip = animationClips[animationClip] else { return }
        let keysToRemove = animationClips.compactMap { key, value in value === clip ? key : nil }
        for key in keysToRemove {
            animationClips.removeValue(forKey: key)
        }
    }

    /// Returns the compiled form of `clip` resolved against `skeleton`,
    /// compiling and caching it on first use.
    func compiledClip(for clip: AnimationClip, skeleton: Skeleton) -> CompiledAnimationClip {
        let key = ObjectIdentifier(clip)
        if let cached = compiledClips[key], cached.jointCount == skeleton.jointPaths.count {
            return cached
        }
        let compiled = CompiledAnimationClip(clip: clip, skeleton: skeleton)
        compiledClips[key] = compiled
        return compiled
    }
}

public enum LightType: String, CaseIterable {
    case directional
    case point
    case area
    case spotlight
}

public class LightTexture {
    public var directional: MTLTexture?
    public var point: MTLTexture?
    public var spot: MTLTexture?
    public var area: MTLTexture?
}

public class LightComponent: Component {
    public var texture: LightTexture = .init()
    public var lightType: LightType?

    public var color: simd_float3 = .one
    public var intensity: Float = 1.0
    /// When true, local-light intensity is radiant power in watts and sun
    /// intensity is irradiance in W/m². False preserves legacy engine units.
    public var usesRadiometricUnits: Bool = false

    public required init() {}
}

/// When the shared `LightComponent.usesRadiometricUnits` is true, this
/// light's `intensity` is perpendicular irradiance in W/m² (Blender Sun
/// "Strength"), consumed directly by the Lambertian/specular BRDF with no
/// additional conversion — unlike point/spot/area, which divide watts by an
/// emitter shape factor (solid angle or area) before use.
public class DirectionalLightComponent: Component {
    public var castsShadow: Bool = true
    public required init() {}
}

public class PointLightComponent: Component {
    public var attenuation: simd_float4 = .init(1.0, 0.7, 1.8, 0.0) // (constant, linear, quadratic)->x,y,z
    /// Physical emitter radius. It does not define the light's influence range.
    public var radius: Float = 1.0
    /// Optional influence cutoff. Zero means no authored cutoff.
    public var range: Float = 0.0
    public var falloff: Float = 0.5
    public var castsShadow: Bool = false

    public required init() {}
}

public class SpotLightComponent: Component {
    public var attenuation: simd_float4 = .init(1.0, 0.7, 1.8, 0.0)
    /// Physical emitter radius. It does not define the light's influence range.
    public var radius: Float = 1.0
    /// Optional influence cutoff. Zero means no authored cutoff.
    public var range: Float = 0.0
    public var innerCone: Float = 5.0
    public var outerCone: Float = 10.0
    public var direction: simd_float3 = .init(0, -1, 0)
    public var falloff: Float = 0.5
    public var coneAngle: Float = 30.0
    public var castsShadow: Bool = false

    public required init() {}
}

public class AreaLightComponent: Component {
    public var bounds: simd_float2 = .init(1.0, 1.0)
    var forward: simd_float3 = .zero
    var right: simd_float3 = .zero
    var up: simd_float3 = .zero
    public var twoSided: Bool = false
    public var range: Float = 0.0
    public var castsShadow: Bool = false

    public required init() {}
}

/// Where a Text component's glyphs are anchored: a billboard in the 3D scene, or a fixed
/// pixel position on screen (a HUD/UI label, unaffected by camera movement).
public enum TextPlacementMode: CaseIterable, Sendable {
    case worldSpace
    case screenSpace
}

/// One of the nine standard points on a rect, expressed as a normalized (0...1, 0...1) point
/// with a top-left origin. Reused in two roles: `screenPoint` fields pick a reference point on
/// the *viewport*; `localPoint` fields pick a reference point on the *entity's own rect* that
/// gets placed on top of that reference -- the engine's two-part anchor+pivot placement model
/// (same split Unity/Unreal/Godot use), with self-descriptive names instead of "anchor"/"pivot"
/// jargon that reads backwards against Apple's own CALayer.anchorPoint (which actually means
/// what this engine calls `localPoint`, not `screenPoint`).
public enum ScreenPoint: CaseIterable, Equatable, Sendable {
    case topLeft, topCenter, topRight
    case centerLeft, center, centerRight
    case bottomLeft, bottomCenter, bottomRight

    /// This point's position in normalized rect space: (0,0) is the top-left corner,
    /// (1,1) is the bottom-right corner.
    public var normalizedPoint: simd_float2 {
        switch self {
        case .topLeft: simd_float2(0, 0)
        case .topCenter: simd_float2(0.5, 0)
        case .topRight: simd_float2(1, 0)
        case .centerLeft: simd_float2(0, 0.5)
        case .center: simd_float2(0.5, 0.5)
        case .centerRight: simd_float2(1, 0.5)
        case .bottomLeft: simd_float2(0, 1)
        case .bottomCenter: simd_float2(0.5, 1)
        case .bottomRight: simd_float2(1, 1)
        }
    }
}

public class TextComponent: Component {
    public var text: String = "" {
        didSet { isDirty = true }
    }

    public var fontAsset: String = ""
    public var color: simd_float4 = .init(1, 1, 1, 1) {
        didSet { isDirty = true }
    }

    public var size: Float = 1.0 {
        didSet { isDirty = true }
    }

    public var fontAtlas: FontAtlasAsset? {
        didSet { isDirty = true }
    }

    public var placementMode: TextPlacementMode = .worldSpace
    /// Which of the nine standard viewport points `screenOffset` is measured from. Ignored in
    /// .worldSpace (the entity's own world-space transform is used instead).
    public var screenPoint: ScreenPoint = .topLeft
    /// Pixel offset, y-down, from `screenPoint`'s resolved position -- the baseline position
    /// when placementMode is .screenSpace. Resolution/aspect independent: a label anchored
    /// .bottomRight with offset (-20, -20) stays 20px from that corner on any screen size.
    /// Ignored in .worldSpace (the entity's own world-space transform is used instead).
    public var screenOffset: simd_float2 = .zero
    /// Which point of this label's own bounding box (total advance width x ascent+descent)
    /// aligns to `screenPoint` -- e.g. `screenPoint: .center` + `localPoint: .center` truly
    /// centers the label, `.bottomRight`/`.bottomRight` keeps it flush in that corner.
    /// Applies in BOTH placement modes (unlike screenPoint/screenOffset, not screen-space-only):
    /// in .worldSpace it shifts the billboard the same way, relative to the entity position.
    /// Defaults to `.center`, matching Unity's RectTransform default pivot.
    public var localPoint: ScreenPoint = .center

    /// True when the cached layout (instance buffer + bounding box) no longer reflects
    /// text/color/size/fontAtlas and the text render pass needs to rebuild it. Placement
    /// (placementMode/screenPoint/screenOffset/localPoint) doesn't affect glyph layout, so
    /// changing those alone doesn't dirty the cache.
    var isDirty: Bool = true
    var cachedInstanceBuffer: MTLBuffer?
    var cachedInstanceCount: Int = 0
    /// Total glyph advance width, and the font's ascent/descent scaled to this label's size --
    /// all in the same baseline-relative local units as each glyph's `localOffsetAndSize`.
    /// Recomputed alongside `cachedInstanceBuffer` (same dirty-flag), used to resolve `localPoint`.
    var cachedBoundsWidth: Float = 0
    var cachedBoundsAscent: Float = 0
    var cachedBoundsDescent: Float = 0

    public required init() {}
}

/// A screen-space 2D image/sprite (a HUD element), anchored to a fixed pixel position on the
/// viewport like TextComponent's .screenSpace mode -- no world-space placement in this v1,
/// since the only need so far is UI, not 3D-scene decals/billboards.
public class ImageComponent: Component {
    public var imageAsset: String = ""
    public var image: ImageAsset?

    /// Pixel width/height of the quad.
    public var size: simd_float2 = .init(64, 64)
    /// Straight-alpha RGBA multiplier applied on top of the sampled texture.
    public var tint: simd_float4 = .init(1, 1, 1, 1)
    /// Normalized sub-region of the texture to sample (xy = origin, zw = size), reserved for a
    /// future sprite-sheet/atlas feature -- unused (full `(0,0,1,1)`) by anything built so far.
    public var uvRect: simd_float4 = .init(0, 0, 1, 1)

    /// Which of the nine standard viewport points `screenOffset` is measured from.
    public var screenPoint: ScreenPoint = .topLeft
    /// Pixel offset, y-down, from `screenPoint`'s resolved position. Resolution/aspect
    /// independent, same convention as TextComponent.screenOffset.
    public var screenOffset: simd_float2 = .zero
    /// Which point of this image's own rect aligns to `screenPoint` -- e.g. `screenPoint: .center`
    /// + `localPoint: .center` truly centers the image, `.bottomRight`/`.bottomRight` keeps it
    /// flush in that corner. Independent of `screenPoint`; defaults to `.center`, matching
    /// Unity's RectTransform default pivot.
    public var localPoint: ScreenPoint = .center

    /// Opt-in for `hitTestImage(at:)` to consider this image a click/tap target. Defaults to
    /// false: with no z-order between images (queryEntities has no stable paint order), a
    /// decorative/background image would otherwise be an equally-valid arbitrary hit as a real
    /// button occupying the same screen region. Only images a dev explicitly marks interactive
    /// are ever hit-test candidates.
    public var interactive: Bool = false

    public required init() {}

    /// The quad's top-left corner (resolved from screenPoint + screenOffset + localPoint) and
    /// its size, in the same top-left-origin/y-down viewport pixel space as renderInfo.viewPort
    /// -- the single source of truth both the render pass and hitTestImage(at:) read, so they
    /// can't drift apart on what "the rect" means.
    var resolvedScreenRect: (origin: simd_float2, size: simd_float2) {
        let anchorPixelPosition = screenPoint.normalizedPoint * renderInfo.viewPort + screenOffset
        let localOffset = localPoint.normalizedPoint * size
        return (anchorPixelPosition - localOffset, size)
    }
}

/// Layered onto an entity that already has an interactive ImageComponent (see
/// `setEntityButton`), giving it per-state tint feedback that `updateButtons(at:isPressed:)`
/// applies each frame -- hover and press are purely visual here; the click itself is just the
/// existing image hit-test's entity, reported back by `updateButtons`.
public class ButtonComponent: Component {
    /// Applied when the button is neither hovered nor pressed.
    public var normalTint: simd_float4 = .init(1, 1, 1, 1)
    /// Applied while the pointer is over the button but not pressed.
    public var hoverTint: simd_float4 = .init(1, 1, 1, 1)
    /// Applied while the pointer is over the button and pressed.
    public var pressedTint: simd_float4 = .init(1, 1, 1, 1)

    public required init() {}
}

/// Layered onto a "base" entity that already has an interactive ImageComponent (see
/// `setEntityJoystick`). The draggable "knob" is a second, separately created entity
/// (`knobEntityId`) -- its own ImageComponent is positioned relative to the base's screen
/// anchor each frame by `updateJoystick(at:isPressed:)`, clamped to `radius` pixels from
/// center, with `deadZone` (0...1, fraction of radius) before any output counts as non-zero.
public class JoystickComponent: Component {
    /// The knob's own entity, created internally by `setEntityJoystick`. Destroying the base
    /// entity must also destroy this one (see `removeEntityJoystick`) -- it is not reachable
    /// any other way.
    public var knobEntityId: EntityID = .invalid
    /// Maximum distance, in pixels, the knob can be dragged from the base's center.
    public var radius: Float = 32
    /// Fraction of `radius` (0...1) the knob must move before `updateJoystick` reports a
    /// non-zero direction, to absorb small/noisy touches near center.
    public var deadZone: Float = 0.1
    /// Applied to the knob when not being dragged.
    public var normalTint: simd_float4 = .init(1, 1, 1, 1)
    /// Applied to the knob while actively dragged.
    public var activeTint: simd_float4 = .init(1, 1, 1, 1)

    public required init() {}
}

public class ScenegraphComponent: Component {
    var parent: EntityID = .invalid
    var level: Int = 0 // level 0 means no parent
    var children: [EntityID] = []

    public required init() {}
}

public class CameraComponent: Component {
    public var viewSpace = simd_float4x4.init(1.0)
    public var xAxis: simd_float3 = .init(0.0, 0.0, 0.0)
    public var yAxis: simd_float3 = .init(0.0, 0.0, 0.0)
    public var zAxis: simd_float3 = .init(0.0, 0.0, 0.0)

    // quaternion (identity; simd_quatf() would be the zero quaternion)
    public var rotation: simd_quatf = .init(ix: 0, iy: 0, iz: 0, r: 1)
    var localOrientation: simd_float3 = .init(0.0, 0.0, 0.0)
    public var localPosition: simd_float3 = .init(0.0, 0.0, 0.0)
    var orbitTarget: simd_float3 = .init(0.0, 0.0, 0.0)

    var eye: simd_float3 = .zero
    var up: simd_float3 = .zero
    var target: simd_float3 = .zero

    public required init() {}
}

public class SceneCameraComponent: Component {
    public required init() {}
}

public class GizmoComponent: Component {
    public required init() {}
}

public class GizmoHandleComponent: Component {
    public var mode: TransformManipulationMode = .none
    public var axis: TransformAxis = .none

    public required init() {}
}

public class GizmoHitProxyComponent: Component {
    public required init() {}
}

/// Marks the dot at the gizmo's centre, which is drawn and never picked.
public class GizmoCenterComponent: Component {
    public required init() {}
}

// MARK: - Asset Instance Components

/// Attached to the root entity of an imported USDZ asset instance.
/// Marks this entity as an asset instance root, not a derived node.
public class AssetInstanceComponent: Component {
    public var assetURL: URL
    public var assetName: String
    public var importMode: String // "preserveHierarchy" | "combineMeshes"
    public var rootPrimPath: String?

    public required init() {
        assetURL = URL(fileURLWithPath: "")
        assetName = ""
        importMode = "preserveHierarchy"
        rootPrimPath = nil
    }

    public init(assetURL: URL, assetName: String, importMode: String = "preserveHierarchy", rootPrimPath: String? = nil) {
        self.assetURL = assetURL
        self.assetName = assetName
        self.importMode = importMode
        self.rootPrimPath = rootPrimPath
    }
}

/// Attached to entities automatically created by USDZ importer (derived nodes).
/// These entities are NOT authored and should NOT be serialized as separate entities.
public class DerivedAssetNodeComponent: Component {
    public var assetRootEntityId: EntityID // Reference to the asset root entity
    public var nodePath: String // Stable path to this node within the asset hierarchy

    public required init() {
        assetRootEntityId = .invalid
        nodePath = ""
    }

    public init(assetRootEntityId: EntityID, nodePath: String) {
        self.assetRootEntityId = assetRootEntityId
        self.nodePath = nodePath
    }
}

// MARK: - LOD Component

/// Residency state for a LOD level's mesh
public enum LODResidencyState {
    case unknown // Not yet checked
    case resident // Mesh is loaded in memory
    case notResident // Mesh not loaded
    case loading // Mesh is being loaded
}

/// Shared by `LODLevel` and `GaussianLODLevel` so `isLODLevelResident`/`findFallbackLODLevel`
/// (`LODSystem.swift`) can implement residency/fallback selection once for both mesh and
/// Gaussian LOD instead of each component re-declaring the same algorithm.
protocol LODResidencyLevel {
    var residencyState: LODResidencyState { get }
    /// Whether this level actually has a usable payload — `residencyState` alone isn't
    /// trusted, mirroring the double-check both components already made before this was shared.
    var isPopulated: Bool { get }
}

/// Shared by `LODLevel` and `GaussianLODLevel` so `selectLODIndex` (`LODSystem.swift`) can pick
/// a distance-based tier once for both mesh and Gaussian LOD instead of each system
/// re-declaring the same threshold/hysteresis algorithm.
protocol LODDistanceLevel {
    var maxDistance: Float { get }
}

public struct LODLevel {
    public var mesh: [Mesh] // Meshes for this lod
    public var maxDistance: Float // Switch to next LOD beyond this
    /// The size on screen at which this level is detailed enough to take over from the
    /// one before it: the share of the viewport height (1 is the whole height) that
    /// the sphere around the entity covers. Read when the component selects by screen
    /// size (`LODComponent.selectsByScreenSize`); 0 leaves the switch to `maxDistance`.
    public var screenPercentage: Float
    public var url: URL? // URL to the LOD file (for streaming reload)
    public var assetName: String? // Mesh name within the file (for streaming reload)
    public var residencyState: LODResidencyState = .unknown // Streaming state

    public init(mesh: [Mesh], maxDistance: Float, screenPercentage: Float = 0.0, url: URL? = nil, assetName: String? = nil) {
        self.mesh = mesh
        self.maxDistance = maxDistance
        self.screenPercentage = screenPercentage
        self.url = url
        // Auto-extract assetName from mesh if not provided
        self.assetName = assetName ?? mesh.first?.assetName
        residencyState = mesh.isEmpty ? .notResident : .resident
    }
}

extension LODLevel: LODResidencyLevel {
    var isPopulated: Bool {
        !mesh.isEmpty
    }
}

extension LODLevel: LODDistanceLevel {}

public class LODComponent: Component {
    public var lodLevels: [LODLevel] = [] // Sorted by distance (LOD0 first)
    public var currentLOD: Int = 0 // Active LOD index (what's actually rendering)
    public var desiredLOD: Int = 0 // What LOD we want based on distance
    public var fadeTransition: Bool = false // Enable cross-fade
    public var transitionDuration: Float = 0.3 // Fade time in seconds
    public var transitionProgress: Float = 0.0 // Current fade (0-1)
    public var previousLOD: Int? // For blending
    public var forcedLOD: Int? // Manual override (-1 = auto)

    /// True if currentLOD != desiredLOD due to missing mesh
    public var isUsingFallback: Bool = false

    /// Mesh asset identifier for batching (material hash + LOD)
    public var activeMeshAssetID: String = ""

    /// True when every level is the same surface at a different detail, mesh for mesh
    /// (an automatic LOD chain): the materials then belong to the entity, not to a
    /// level, and a switch carries them over, so a material edited or streamed while
    /// one level is drawn stays when another takes its place.
    public var levelsShareMaterials: Bool = false

    /// True when the levels are chosen by the size of the entity on screen instead of
    /// by distances fixed beforehand: a level takes over when the sphere around the
    /// entity covers no more than the level's `screenPercentage`. The size follows the
    /// entity's scale and the field of view, so the switch stays where the entity looks
    /// as large as when the level was made for it. A level without a screen size, and
    /// any view without perspective, falls back to `maxDistance`.
    public var selectsByScreenSize: Bool = false

    /// The radius of that sphere in the entity's own space. 0 measures the entity's
    /// bounding box. A part of a larger model carries the radius of the whole model, so
    /// that all its parts change level together.
    public var screenSizeRadius: Float = 0

    public required init() {}

    /// Check if the desired LOD level has a resident mesh
    public func isLODResident(_ lodIndex: Int) -> Bool {
        isLODLevelResident(lodLevels, lodIndex)
    }

    /// Find the best available fallback LOD (coarser than desired)
    public func findFallbackLOD(from desiredIndex: Int) -> Int? {
        findFallbackLODLevel(lodLevels, from: desiredIndex)
    }
}

// MARK: - Progressive Gaussian LOD Component

/// One pre-baked quality tier for a progressive Gaussian splat asset.
/// LOD0 is expected to be the full-resolution tier; later indices are progressively coarser.
public struct GaussianLODLevel {
    /// The tier's resident buffers, or nil while it is not loaded. A whole-resident tier
    /// (below the paging threshold) stays here after the LOD system switches away from it, so
    /// the switch back is instant and reads nothing; a paged tier (`buffers.pager` set) does
    /// not — `GaussianLODSystem.applyLOD` releases every paged tier the selection just left
    /// (`GaussianLODComponent.releaseLevelResources(at:)`), since each holds a fixed pool of
    /// tens to hundreds of MiB, and the normal request path loads it again, with a fresh pool
    /// that warms before the next switch, when the selection returns to it.
    public var buffers: GaussianComponent?
    public var maxDistance: Float
    public var url: URL?
    public var residencyState: LODResidencyState = .unknown
    var loadTask: Task<Void, Never>?
    /// Bake-time mean of this tier's kept splats' squared major-axis extent — see
    /// `estimatedGaussianOverdraw`. Baked into the `.untoldgs` file itself
    /// (`UntoldGSFormat`/`bakeGaussianSplatProgressiveTiers`) and populated automatically by
    /// `loadGaussianLODLevel` once this tier's file is actually read. `nil` only before that —
    /// i.e. this tier hasn't loaded yet — in which case `clampGaussianLODForOverdraw` falls
    /// back to distance-only LOD selection for it.
    public var meanSquaredSplatExtent: Float?
    /// This tier's splat count, read from the file the first time the tier loads and kept —
    /// like `meanSquaredSplatExtent` — when `GaussianLODComponent.releaseLevelResources(at:)`
    /// lets its buffers go, so `clampGaussianLODForOverdraw` still walks past a released tier
    /// rather than bailing out at it. `nil` only before the tier has ever loaded.
    public var splatCount: Int?

    public init(maxDistance: Float, url: URL? = nil) {
        self.maxDistance = maxDistance
        self.url = url
    }
}

extension GaussianLODLevel: LODResidencyLevel {
    var isPopulated: Bool {
        buffers != nil
    }
}

extension GaussianLODLevel: LODDistanceLevel {}

/// Runtime state for a progressively streamed Gaussian splat prop.
/// The renderer still consumes a normal `GaussianComponent`; this component owns the
/// per-tier residency and `GaussianLODSystem` copies the selected tier onto the live
/// `GaussianComponent`.
public class GaussianLODComponent: Component {
    public var lodLevels: [GaussianLODLevel] = []
    public var currentLOD: Int = -1
    public var desiredLOD: Int = 0
    public var forcedLOD: Int?
    public var isUsingFallback: Bool = false

    /// The LOD index pure distance+hysteresis selection last landed on, before the
    /// overdraw-aware clamp is applied — see `GaussianLODSystem.selectDesiredLOD`. Kept
    /// separate from `desiredLOD` (the final, possibly overdraw-forced-coarser target used for
    /// residency/streaming/`applyLOD`) so an overdraw-forced tier doesn't retroactively bias
    /// the hysteresis anchor `selectLODIndex` uses next frame — otherwise a frame where overdraw
    /// forces LOD 3 would make LOD 3 "the tier we're logically at" for the *next* frame's
    /// distance-only hysteresis math too, even though distance alone would have picked LOD 1.
    var distanceSelectedLOD: Int = 0

    /// Distance to camera the last time this entity's LOD was fully re-evaluated — see
    /// `GaussianLODSystem.update`'s per-entity fast path, which forces a refresh when this
    /// entity (not just the camera) has moved enough to plausibly cross a LOD threshold,
    /// independent of the camera-movement/frame-interval throttle. `nil` forces an evaluation
    /// the first time this entity is seen.
    var lastEvaluatedDistance: Float?

    /// `true` when the caller explicitly supplied a `boundingBoxHalfExtent` (always the case
    /// for the streaming path, optional for the non-streaming path). When `false`,
    /// `loadGaussianLODLevel` auto-populates `LocalTransformComponent.boundingBox` from the
    /// first (coarsest) tier's real splat data once it loads, instead of leaving the entity on
    /// its default placeholder box forever.
    var hasExplicitBoundingBox: Bool = false

    /// Last state GaussianLODSystem's diagnostic log reported for this entity — used only to
    /// dedup consecutive identical log lines (log on change, not every evaluation).
    var lastLoggedDesiredLOD: Int = -2
    var lastLoggedActualLOD: Int = -2

    public required init() {}

    public func isLODResident(_ lodIndex: Int) -> Bool {
        isLODLevelResident(lodLevels, lodIndex)
    }

    public func findFallbackLOD(from desiredIndex: Int) -> Int? {
        findFallbackLODLevel(lodLevels, from: desiredIndex)
    }

    /// Cancels in-flight loads and drops residency for every tier. Does not touch
    /// currentLOD/desiredLOD — callers decide those based on whether this is a
    /// stream-out (reset to coarsest) or full teardown (component removed right after).
    func releaseAllLevelResources() {
        for index in lodLevels.indices {
            lodLevels[index].loadTask?.cancel()
            lodLevels[index].loadTask = nil
            releaseLevelResources(at: index)
        }
    }

    /// Drops one tier's residency: its pager is shut down (the pool leaves
    /// `GaussianPagePoolRegistry` at once, the reads in flight are dropped when they land) and
    /// its buffers are let go — the Metal buffers themselves go once the in-flight frames that
    /// reference them complete, since committed command buffers retain them. The tier reads
    /// `.notResident`, so `GaussianLODSystem` requests it again through the normal path when
    /// the selection wants it. Safe on a tier already released (nil buffers, a closed pager).
    /// Does not touch a load in flight; `releaseAllLevelResources` cancels those. The tier's
    /// bake-time stats (`splatCount`, `meanSquaredSplatExtent`) stay known for the overdraw
    /// clamp.
    func releaseLevelResources(at index: Int) {
        lodLevels[index].buffers?.pager?.shutdown()
        lodLevels[index].buffers = nil
        lodLevels[index].residencyState = .notResident
    }
}

// MARK: Tile LOD Tag Component

/// Lightweight tag placed on the render-descendant mesh entities spawned by
/// GeometryStreamingSystem for per-tile LOD levels and HLODs.  Used by the
/// LOD debug renderer (colorRenderablesByLOD) to colour these meshes the same
/// way entity-level LODComponent meshes are coloured.
///
/// levelIndex follows the lodDebugPalette in RenderPasses:
///   0 = full tile (unused here)   1 = tile LOD1 (green)
///   2 = tile LOD2 (blue)          5 = HLOD (cyan / palette wraps)
public class TileLODTagComponent: Component {
    public var levelIndex: Int = 0
    public required init() {}
    public init(levelIndex: Int) {
        self.levelIndex = levelIndex
    }
}

/// Per-render-descendant dither state used while tile LOD/HLOD/full-tile
/// representations hand off visibility.
public class TileRepresentationFadeComponent: Component {
    /// 0...1 cross-fade progress.
    public var progress: Float = 0
    /// Matches MaterialParametersUniform.lodDither.y.
    /// 1 = incoming representation, 2 = outgoing representation.
    public var mode: Float = 0

    public required init() {}
    public init(progress: Float, mode: Float) {
        self.progress = progress
        self.mode = mode
    }
}

// MARK: Static Batching Component

public class StaticBatchComponent: Component {
    public var isStatic: Bool = true // Object doesn't move
    public var batchGroupId: UUID? // Assigned during batching
    public var canBatch: Bool = true // User can disable batching per object

    public required init() {}
}

// MARK: Tile Streaming

/// Asset-level lifecycle state of a manifest tile stub.
/// Describes the parse/setup progress of the tile's geometry data.
///   unloaded → parsing → parsed → unloading → unloaded
///   Any state → failed (on error) → unloaded (after retry backoff)
public enum TileAssetState {
    case unloaded // stub registered, tile file not parsed yet
    case parsing // setEntityMeshAsync in progress for this tile
    case parsed // tile parsed; child mesh stubs registered and streaming
    case failed // last parse/upload attempt failed — retry after backoff
    case unloading // tile being torn down; child entities being destroyed
}

/// Lifecycle state of a tile's coarse HLOD mesh or per-tile LOD level.
public enum HLODAssetState {
    case unloaded // no geometry in flight
    case loading // setEntityMeshAsync in progress
    case loaded // mesh is GPU-resident and rendering
    case unloading // being torn down
}

/// One LOD level for a tile stub.  Levels are stored sorted ascending by
/// switchDistance (smallest = finest = closest to camera).  The streaming
/// system loads the single appropriate level for the current camera distance
/// and unloads all others, so at most one TileLODLevel is active at a time.
public final class TileLODLevel {
    /// Absolute URL to the coarser USDC/USDZ for this LOD level.
    public let url: URL
    /// Camera distance beyond which this LOD is preferred over the next finer level
    /// (or the full tile if this is the finest LOD).
    public let switchDistance: Float
    /// Child entity carrying the RenderComponent for this LOD.  .invalid when not loaded.
    public var entityId: EntityID = .invalid
    /// Lifecycle state — mirrors HLODAssetState.
    public var state: HLODAssetState = .unloaded
    /// Task handle for the in-flight setEntityMeshAsync call.
    var loadTask: Task<Void, Never>?

    public init(url: URL, switchDistance: Float) {
        self.url = url
        self.switchDistance = switchDistance
    }
}

/// Visual residency state of a tile's GPU geometry.
/// Derived from the ratio of OCC sub-mesh stubs that have completed GPU upload.
/// Eager tiles (no OCC stubs) jump directly to .complete when parsed.
public enum TileVisualState {
    case empty // no GPU geometry resident
    case partial // some OCC stubs uploaded (< 50 %)
    case usable // majority of OCC geometry uploaded (≥ 50 %)
    case complete // all OCC stubs fully GPU-resident
}

/// Marker component attached to the root entity of a tiled scene.
/// Every tile stub created from the manifest is parented under the entity
/// that carries this component.  Use it to identify, move, or unload an
/// entire tiled scene as a single logical object.
///
/// - Note: Root-entity transforms are not propagated to streaming/culling
///   bounds in this release.  `setEntityStreamScene` resets the root's own
///   transform to identity; keep it, and the root's ancestors, there.
public class TiledSceneComponent: Component {
    /// Human-readable label derived from the manifest filename.
    public var manifestLabel: String = ""

    /// Original manifest URL used to create this streamed scene.
    public var manifestURL: URL?

    public required init() {}
}

/// Attached to every tile stub entity created by setEntityStreamScene().
/// Carries the metadata the streaming bootstrap needs to trigger a full
/// tile parse (setEntityMeshAsync) when the camera enters streaming range,
/// and to tear down the tile when the camera leaves.
public class TileComponent: Component {
    /// Resolved URL to the tile's USDC/USDZ file.
    public var tileURL: URL = .init(fileURLWithPath: "")

    /// File size in bytes (from manifest). Used by the pre-parse memory budget gate.
    public var fileSizeBytes: Int = 0

    /// Distance at which the tile begins loading.
    public var streamingRadius: Float = 80.0

    /// Distance beyond which the tile is torn down.
    public var unloadRadius: Float = 120.0

    /// Load priority (higher = loads first when multiple tiles are in range).
    public var priority: Int = 10

    /// Human-readable tile identifier from the manifest (e.g. "tile_3_2").
    public var tileId: String = ""

    /// Quadtree node identifier from the manifest (e.g. "F02Q100").
    /// Present only in v4 quadtree_floor manifests; nil for v3 uniform-grid tiles.
    /// Used by the hierarchy-aware tile culling gate in GeometryStreamingSystem.
    public var quadtreeNodeId: String?

    /// When true this tile contains interior-only geometry (StructuralInterior,
    /// RoomContents, FineProps).  The streaming system gates loading of these
    /// tiles on the camera being inside the scene's interior_zone.
    public var isInterior: Bool = false

    /// True when this tile came from a floor-aware manifest entry.
    /// The floor-proximity gate must key off this explicit metadata, not a nonzero
    /// Y center, because older uniform-grid manifests can have large padded Y bounds.
    public var hasFloorMetadata: Bool = false

    /// Floor index from the manifest.  0 is a valid ground-floor value when
    /// `hasFloorMetadata` is true.
    /// Used by the floor-proximity gate in GeometryStreamingSystem to skip tiles
    /// whose floor band is vertically distant from the camera.
    public var floorId: Int = 0

    /// Y-axis centre of the tile's world-space AABB.
    /// Stored at registration time so the floor-proximity gate can skip vertically
    /// distant tiles without a repeated LocalTransformComponent lookup per tick.
    public var worldYCenter: Float = 0

    /// Asset-level lifecycle state driven by the streaming bootstrap.
    public var state: TileAssetState = .unloaded

    // MARK: - Streaming Radii

    /// Distance at which this tile begins loading in the background (prefetch zone).
    /// Set to 0 to auto-compute as the midpoint between `streamingRadius` and
    /// `unloadRadius`, guaranteeing the tile is fully parsed before the camera
    /// physically enters the visual display zone (`streamingRadius`).
    /// Set explicitly (> 0) to override; must be ≤ `unloadRadius`.
    public var prefetchRadius: Float = 0

    /// Effective prefetch radius, resolving 0 (auto) to the midpoint formula.
    public var effectivePrefetchRadius: Float {
        if prefetchRadius > 0 { return prefetchRadius }
        return streamingRadius + (unloadRadius - streamingRadius) * 0.5
    }

    // MARK: - Unload Grace Period

    /// CFAbsoluteTime at which this tile first exceeded its `unloadRadius`.
    /// Reset to 0 when the camera returns inside `unloadRadius` or the tile unloads.
    /// The streaming system waits `GeometryStreamingSystem.unloadGracePeriod` seconds
    /// from this timestamp before actually tearing the tile down, preventing rapid
    /// load/unload oscillation at tile boundaries.
    /// Both `.parsed` and `.parsing` tiles honour the grace period: the window lets
    /// an in-flight parse complete naturally rather than being cancelled and immediately
    /// re-dispatched, preventing tight load-cancel cycles at the boundary.
    public var pendingUnloadSince: CFAbsoluteTime = 0

    /// CFAbsoluteTime at which this tile most recently became `.parsed`.
    /// Used by the streaming system to enforce a minimum resident dwell so a
    /// newly visible full tile cannot be immediately torn down when the camera
    /// hovers near an unload boundary.
    public var parsedResidentSince: CFAbsoluteTime = 0

    // MARK: - Visual Readiness (OCC sub-mesh tracking)

    /// Total number of OCC (out-of-core) streaming stubs created during tile parse.
    /// 0 for eager tiles — those are visually complete as soon as the parse finishes.
    public var totalOCCStubs: Int = 0

    /// Number of OCC stubs that have completed GPU upload and are now renderable.
    public var uploadedOCCStubs: Int = 0

    /// Computed visual residency state based on OCC upload progress.
    public var visualState: TileVisualState {
        guard state == .parsed else { return .empty }
        if totalOCCStubs == 0 { return .complete }
        switch uploadedOCCStubs {
        case 0: return .empty
        case let n where n >= totalOCCStubs: return .complete
        case let n where Float(n) / Float(totalOCCStubs) >= 0.5: return .usable
        default: return .partial
        }
    }

    // MARK: - Failure / Retry

    /// Number of consecutive parse failures (reset to 0 on successful load).
    public var failureCount: Int = 0

    /// CFAbsoluteTime of the most recent failure. Used to compute retry eligibility.
    public var lastFailureTime: Double = 0

    /// Exponential backoff delay before the next retry attempt (5 s, 10 s, 20 s … max 60 s).
    public var retryDelaySeconds: Double {
        min(pow(2.0, Double(max(failureCount - 1, 0))) * 5.0, 60.0)
    }

    /// Task handle for the in-flight setEntityMeshAsync call.
    var loadTask: Task<Void, Never>?

    /// Entity ID of the child mesh entity created for the current load cycle.
    /// Stored so the parse-timeout guard can force-release the AssetLoadingGate
    /// (opened inside setEntityMeshAsync's own Task) without reverse-iterating the
    /// meshEntityToTileEntity map.  Reset to .invalid when the load completes or is
    /// cancelled.
    var meshEntityId: EntityID = .invalid

    /// CFAbsoluteTime at which the current parse was dispatched.
    /// Used by the streaming system to detect hung tile loads (e.g. ModelIO
    /// blocking indefinitely on an unsupported image format) and force them
    /// to .failed so the concurrency slot is freed and retry backoff applies.
    /// Reset to 0 when the tile transitions out of .parsing.
    public var parseStartTime: CFAbsoluteTime = 0

    // MARK: - Per-tile LOD levels

    /// One entry per LOD level parsed from the manifest, sorted ascending by
    /// switchDistance (smallest = finest detail = closest to camera).
    /// LOD levels fill the distance band between the tile's streaming radius
    /// (where full geometry loads) and the HLOD switch distance (where the coarse
    /// proxy takes over).  Only one level is active at a time.
    public var lodLevels: [TileLODLevel] = []

    // MARK: - HLOD (coarse distant mesh)

    /// Resolved URL to the tile's HLOD USDC file.  nil means no HLOD for this tile.
    public var hlodURL: URL?

    /// Camera distance beyond which the HLOD mesh is shown instead of full geometry.
    /// 0 means no HLOD configured.
    public var hlodSwitchDistance: Float = 0

    /// Entity ID of the child entity carrying the HLOD RenderComponent.
    /// nil when HLOD is not loaded.
    public var hlodEntityId: EntityID?

    /// Lifecycle state of the HLOD mesh.
    public var hlodState: HLODAssetState = .unloaded

    /// Task handle for the in-flight HLOD setEntityMeshAsync call.
    var hlodLoadTask: Task<Void, Never>?

    /// Timestamp of the most recent HLOD state transition that materially changed
    /// residency (.loaded or .unloaded). Used to enforce a minimum dwell so HLOD does
    /// not flap at the boundary between far-field and mid-field representation bands.
    public var lastHLODTransitionTime: CFAbsoluteTime = 0

    /// Timestamp of the most recent per-tile LOD residency change. Used alongside the
    /// geometry streaming system's dwell rule to prevent rapid level churn.
    public var lastLODTransitionTime: CFAbsoluteTime = 0

    /// Last LOD level index that was loaded for this tile, or nil when none is active.
    /// Tracks representation churn for diagnostics and dwell logic.
    public var lastLoadedLODIndex: Int?

    /// Partition-cell AABB from the manifest (key: "cell_bounds").
    /// Tighter than the mesh content AABB for spanning tiles whose geometry
    /// overflows the cell boundary.  Used by the debug tile-bounds visualizer
    /// so the drawn box matches the Blender overlay partition cells.
    /// nil for manifests that predate the cell_bounds field and for the shared bucket.
    public var cellBounds: AABB?

    /// True when this entity represents the shared-bucket tile (the monolithic asset
    /// holding world-spanning objects).  The shared bucket is not a partition cell so
    /// it is excluded from the "Tile Bounds" debug overlay.
    public var isSharedBucket: Bool = false

    /// What kind of asset this tile's own geometry is. `.mesh` (the default) loads `tileURL`
    /// through `setEntityMeshAsync`, same as always. `.gaussianSplat` loads it through
    /// `setEntityGaussianAsync` instead — a tile whose own content is a `.untoldgs` splat
    /// capture, not a mesh with a splat prop attached (that's `StreamingComponent.assetKind`,
    /// a different, already-existing mechanism). See issue #1450.
    public var assetKind: StreamingAssetKind = .mesh

    public required init() {}
}

// MARK: Geometry Streaming

/// State of an entity's streamed mesh
public enum MeshStreamingState: String {
    case unloaded // No mesh data loaded
    case loading // Async load in progress
    case loaded // Mesh is fully loaded
    case unloading // Being unloaded
}

/// Kind of asset a StreamingComponent loads/unloads.
///
/// Determines which loader `GeometryStreamingSystem.loadMesh`/`unloadMesh` dispatch to.
/// `.mesh` goes through the existing `.untold`/OCC mesh pipeline; `.gaussianSplat` goes
/// through `setEntityGaussianAsync`/`unloadGaussian`. The distance/radius scheduling,
/// concurrency, and memory-budget eviction logic in `GeometryStreamingSystem` is shared
/// across both kinds.
public enum StreamingAssetKind {
    case mesh
    case gaussianSplat
}

/// Component that marks an entity for geometry streaming
public class StreamingComponent: Component {
    /// Distance from camera at which mesh starts loading
    public var streamingRadius: Float = 100.0

    /// Distance from camera beyond which mesh unloads
    public var unloadRadius: Float = 150.0

    /// Higher priority entities load first (default: 0)
    public var priority: Int = 0

    /// Filename of the asset (without extension)
    public var assetFilename: String = ""

    /// File extension (e.g., "usdz", or "ply" for gaussian splats)
    public var assetExtension: String = ""

    /// Optional: specific mesh name within the asset
    public var assetName: String?

    /// Which loader this entity streams through. See `StreamingAssetKind`.
    public var assetKind: StreamingAssetKind = .mesh

    /// Current streaming state
    public var state: MeshStreamingState = .unloaded

    /// Frame when entity was last visible (for LRU eviction)
    public var lastVisibleFrame: Int = 0

    /// How many loads the streaming system has dispatched for this entity. Counted the moment
    /// a load is dispatched, before its outcome is known, and never reset by the outcome, so a
    /// caller can tell "the gates let this entity load" from "it loaded" (a load that fails at
    /// once puts `state` back to `.unloaded` asynchronously).
    public internal(set) var loadDispatchCount: Int = 0

    /// Task handle for cancellation
    var loadTask: Task<Void, Never>?

    /// A streamed splat's `GaussianComponent.splatToEntity` while it is evicted: stashed by
    /// `unloadGaussian` before the component goes and put back on the component the reload
    /// builds, so the entity's alignment outlives the residency cycle like it does a reload of
    /// a resident entity. Nil until a splat with one has been evicted.
    var retainedSplatToEntity: simd_float4x4?

    public required init() {}

    /// Convenience initializer
    public convenience init(
        filename: String,
        withExtension ext: String,
        streamingRadius: Float = 100.0,
        unloadRadius: Float = 150.0,
        priority: Int = 0,
        assetKind: StreamingAssetKind = .mesh
    ) {
        self.init()
        assetFilename = filename
        assetExtension = ext
        self.streamingRadius = streamingRadius
        self.unloadRadius = unloadRadius
        self.priority = priority
        self.assetKind = assetKind
    }
}

// MARK: - USC Scripting Component

public class ScriptComponent: Component, Codable {
    // New multi-script storage
    public var scripts: [USCScript] = []
    public var scriptFilePaths: [String]? = nil

    public required init() {}

    /// Backward-compatible coding keys
    enum CodingKeys: String, CodingKey {
        case scripts
        case scriptFilePaths
        // Legacy single-script fields supported for decoding
        case script
        case scriptFilePath
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        // Only encode the new multi-script fields
        try container.encode(scripts, forKey: .scripts)
        try container.encodeIfPresent(scriptFilePaths, forKey: .scriptFilePaths)
    }

    public required init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        // Try new array-based decoding first
        let decodedScripts = try container.decodeIfPresent([USCScript].self, forKey: .scripts)
        let decodedPaths = try container.decodeIfPresent([String].self, forKey: .scriptFilePaths)

        if let decodedScripts {
            scripts = decodedScripts
            scriptFilePaths = decodedPaths
            return
        }

        // Fallback to legacy single-script decoding
        let legacyScript = try container.decodeIfPresent(USCScript.self, forKey: .script)
        let legacyPath = try container.decodeIfPresent(String.self, forKey: .scriptFilePath)

        if let legacyScript {
            scripts = [legacyScript]
        } else {
            scripts = []
        }
        if let legacyPath {
            scriptFilePaths = [legacyPath]
        } else {
            scriptFilePaths = nil
        }
    }
}
