//
//  SceneSerializer.swift
//
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import simd

public struct SceneData: Codable {
    var schemaVersion: Int? = 2
    var entities: [EntityData] = []
    var sceneAuthoredSource: SceneAssetReference? = nil
    var environment: EnvironmentData? = nil
    var toneMapping: ToneMappingData? = nil
    /// The native Look-pass tonemap operator (see TonemapParams/setPostFX(.tonemapOperator(_))
    /// -- ACES/AgX). Distinct from the legacy `toneMapping` field above, which
    /// backs an older, currently-unused RTX tonemap pass.
    var tonemapOperator: TonemapOperator? = nil
    /// A standalone .cube color-grade LUT set via setColorGradeLUT(filename:),
    /// independent of any scene-authored asset. nil when the active grade LUT
    /// (if any) instead came from sceneAuthoredSource's colorGradeLUT, which is
    /// already restorable via that reference alone.
    var colorGradeLUTFilename: String? = nil
    var colorGradeLUTExtension: String? = nil
    var colorGrading: ColorGradingData? = nil
    var colorCorrection: ColorCorrectionData? = nil
    var bloom: BloomThresholdData? = nil
    var vignette: VignetteData? = nil
    var chromaticAberration: ChromaticAberrationData? = nil
    var depthOfField: DepthOfFieldData? = nil
    var ssao: SSAOData? = nil
    var antiAliasing: AntiAliasingData? = nil
    /// The named `TextureStreamingSystem.Profile` active when the scene was saved, if any.
    /// Only the named profile is persisted (not post-`apply` property overrides) -- see
    /// issue #1404 for the scoping rationale.
    var textureStreamingProfile: TextureStreamingProfileData? = nil
}

enum SceneAssetKind: String, Codable, Equatable {
    case model
    case animation
    case streamModel
    case procedural
}

struct SceneAssetReference: Codable {
    var kind: SceneAssetKind
    /// Asset path. For local assets this is a project-relative path from the asset base folder
    /// (e.g. "Models/Robot/Robot.untold"). For remote stream models this is the full
    /// https:// URL string (e.g. "https://cdn.example.com/dungeon/dungeon.json").
    var path: String
    var displayName: String? = nil
}

struct ToneMappingData: Codable {
    var exposure: Float = 1.0
    var toneMapOperator: Int = 0
    var gamma: Float = 1.0
}

struct ColorGradingData: Codable {
    var brightness: Float = 0.0
    var contrast: Float = 1.0
    var saturation: Float = 1.0
    var exposure: Float = 0.0
    var temperature: Float = 0.0
    var tint: Float = 0.0
    var enabled: Bool? = false
}

struct ColorCorrectionData: Codable {
    var temperature: Float = 0.0 // -1.0 to 1.0 (-1.0 bluish, 0.0 neutral, +1.0 warm, yellowish/orange)
    var tint: Float = 0.0 // -1.0 to 1.0 Green (-)/Magenta (+)
    var lift: simd_float3 = .zero // RGB adjustment for shadows (0 - 2)
    var gamma: simd_float3 = .one // RGB adjustment for midtones (0.5 - 2.5)
    var gain: simd_float3 = .one // RGB adjustment for highlights (0 - 2)
    var enabled: Bool? = false
}

struct BloomThresholdData: Codable {
    var threshold: Float = 1.0 // 0.0 to 5.0
    var intensity: Float = 1.0 // 0.0 to 2.0
    var enabled: Bool? = false
}

struct VignetteData: Codable {
    var intensity: Float = 0.7 // 0.0 to 1.0
    var radius: Float = 0.75 // 0.5 to 1.0
    var softness: Float = 0.45 // 0.0 to 1.0
    var center: simd_float2 = .init(0.5, 0.5) // 0-1
    var enabled: Bool? = false
}

struct ChromaticAberrationData: Codable {
    var intensity: Float = 0.0 // 0.0 to 0.1
    var center: simd_float2 = .init(0.5, 0.5) // 0-1
    var enabled: Bool? = false
}

struct DepthOfFieldData: Codable {
    var focusDistance: Float = 1.0 // 0.0 to 1.0
    var focusRange: Float = 0.1 // 0.01-0.3
    var maxBlur: Float = 0 // 0.005-0.05
    var enabled: Bool? = false
}

struct SSAOData: Codable {
    var radius: Float = 0.5
    var bias: Float = 0.0
    var intensity: Float = 0.0
    var enabled: Bool? = false
}

enum AntiAliasingModeData: String, Codable {
    case none
    case fxaa
    case smaa
    case msaa
    case taa
    case msaaTaa
}

struct FXAAData: Codable {
    var subpixelQuality: Float = 0.75
    var edgeThreshold: Float = 0.125
    var edgeThresholdMin: Float = 0.0625
}

struct SMAAData: Codable {
    var edgeThreshold: Float = 0.1
}

struct AntiAliasingData: Codable {
    var mode: AntiAliasingModeData = .fxaa
    var fxaa: FXAAData = .init()
    var smaa: SMAAData = .init()
}

enum TextureStreamingProfileData: String, Codable {
    case detailed
    case superdetailed
    case archviz
    case openWorld
    case balanced
    case tiled
}

struct LightData: Codable {
    var color: simd_float3 = .one
    var radius: Float = 1.0
    var range: Float? = nil
    var intensity: Float = 1.0
    var usesRadiometricUnits: Bool? = nil
    var falloff: Float = 0.5
    var coneAngle: Float = 30.0
    var forward: simd_float3 = .init(0.0, 0.0, -1.0) // Normal vector of the light's surface
    var right: simd_float3 = .init(1.0, 0.0, 0.0) // Right vector defining the surface orientation
    var up: simd_float3 = .init(0.0, 1.0, 0.0) // Up vector defining the surface orientation
    var bounds: simd_float2 = .one
    var twoSided: Bool = false
    var castsShadow: Bool? = nil
}

struct CameraData: Codable {
    var eye: simd_float3 = .zero
    var target: simd_float3 = .zero
    var up: simd_float3 = .init(0.0, 1.0, 0.0)
}

enum TextPlacementModeData: String, Codable {
    case worldSpace
    case screenSpace
}

enum ScreenPointData: String, Codable {
    case topLeft, topCenter, topRight
    case centerLeft, center, centerRight
    case bottomLeft, bottomCenter, bottomRight
}

struct TextData: Codable {
    var text: String = ""
    /// Same bare filename `TextComponent.fontAsset` already holds -- resolved back through
    /// `setEntityText`'s own probing (same mechanism as `GaussianSceneData.sourcePath` for a
    /// non-progressive source), not a project-relative `SceneAssetReference` path.
    var fontAsset: String = ""
    var color: simd_float4 = .init(1, 1, 1, 1)
    var size: Float = 1.0
    var placementMode: TextPlacementModeData = .worldSpace
    var screenPoint: ScreenPointData = .topLeft
    var screenOffset: simd_float2 = .zero
    var localPoint: ScreenPointData = .center
}

struct ImageData: Codable {
    /// Same bare filename `ImageComponent.imageAsset` already holds -- resolved back through
    /// `setEntityImage`'s own probing, same convention as `TextData.fontAsset`.
    var imageAsset: String = ""
    var size: simd_float2 = .init(64, 64)
    var tint: simd_float4 = .init(1, 1, 1, 1)
    var uvRect: simd_float4 = .init(0, 0, 1, 1)
    var screenPoint: ScreenPointData = .topLeft
    var screenOffset: simd_float2 = .zero
    var localPoint: ScreenPointData = .center
    var interactive: Bool = false
}

struct ButtonData: Codable {
    var normalTint: simd_float4 = .init(1, 1, 1, 1)
    var hoverTint: simd_float4 = .init(1, 1, 1, 1)
    var pressedTint: simd_float4 = .init(1, 1, 1, 1)
}

struct EnvironmentData: Codable {
    var applyIBL: Bool? = nil
    var renderEnvironment: Bool? = nil
    var hdr: String? = nil
    var ambientIntensity: Float? = nil
}

struct MaterialData: Codable {
    var baseColorValue: simd_float4 = .zero
    var emissiveValue: simd_float3 = .zero
    var roughnessValue: Float = 1.0
    var metallicValue: Float = 0.0
    var opacity: Float? = nil
    var alphaCutoff: Float? = nil
    var alphaMode: Int32? = nil // MaterialAlphaMode rawValue
    var baseColorURL: URL? = nil
    var roughnessURL: URL? = nil
    var metallicURL: URL? = nil
    var normalURL: URL? = nil
    var heightURL: URL? = nil
    var stScale: Float? = nil
    var baseColorWrapMode: Int? = nil // WrapMode rawValue
    var roughnessWrapMode: Int? = nil // WrapMode rawValue
    var metallicWrapMode: Int? = nil // WrapMode rawValue
    var normalWrapMode: Int? = nil // WrapMode rawValue
    var heightWrapMode: Int? = nil // WrapMode rawValue
    var heightScale: Float? = nil
    var heightMidlevel: Float? = nil
    var heightEnabled: Bool? = nil
    var heightRemapMin: Float? = nil
    var heightRemapMax: Float? = nil
    var transmission: Float? = nil
}

// MARK: - Asset Instance Data

struct LocalTransformOverrideData: Codable {
    var position: simd_float3?
    var scale: simd_float3?
    var axisOfRotations: simd_float3?
}

struct AssetOverrideData: Codable {
    var nodePath: String
    var transform: LocalTransformOverrideData?
    var material: MaterialData?
    var visibility: Bool?
    var name: String?
    var pickParticipation: Bool?
    var pickHitRepresentationMode: Int?
    /// Explicit per-node static batching state for derived asset nodes.
    /// true  -> force static for this node
    /// false -> force non-static for this node
    /// nil   -> no override (legacy scenes)
    var hasStaticBatchComponent: Bool?
}

struct AssetInstanceData: Codable {
    var assetURL: URL
    var asset: SceneAssetReference? = nil
    var assetName: String
    var importMode: String // "preserveHierarchy" | "combineMeshes"
    var rootPrimPath: String?
    var overrides: [AssetOverrideData]
}

// MARK: - LOD Data

struct LODLevelData: Codable {
    var url: URL
    var maxDistance: Float
    var screenPercentage: Float
}

struct LODData: Codable {
    var lodLevels: [LODLevelData]
    var currentLOD: Int
    var fadeTransition: Bool
    var transitionDuration: Float
    // Optional: absent in scenes saved before these were tracked (defaults to off).
    var selectsByScreenSize: Bool? = nil
    var screenSizeRadius: Float? = nil
    var levelsShareMaterials: Bool? = nil
}

// MARK: - Geometry Streaming Data

struct StreamingData: Codable {
    var streamingRadius: Float
    var unloadRadius: Float
    var priority: Int
    var assetFilename: String
    var assetExtension: String
    var assetName: String?
}

struct GaussianSceneData: Codable {
    /// Portable identifier for a non-progressive source: a bare filename (no directories),
    /// searched at load time through `LoadingSystem`'s asset folders the same way
    /// `StreamingData.assetFilename` already is, or — only for a source outside the project
    /// (e.g. a file loaded at runtime via `setEntityGaussianAsync(entityId:url:)`) — a resolved
    /// absolute path, matching how `sceneAssetReference` falls back for non-project assets.
    /// Deliberately not a machine-specific absolute path for project assets: that would bake
    /// the current developer's filesystem layout into the scene file (see `legacyAssetURL`'s
    /// comment on why every other asset kind here avoids that). nil when `isProgressive` —
    /// `baseFilename` carries the identifier instead.
    var sourcePath: String? = nil
    var isProgressive: Bool = false
    var baseFilename: String? = nil
    var fileExtension: String
    var levelCount: Int? = nil
    var maxDistances: [Float]? = nil
    var isStreaming: Bool = false
    var streamingRadius: Float? = nil
    var unloadRadius: Float? = nil
    var priority: Int? = nil
}

public struct GaussianSceneRestoreInfo {
    public let sourceURL: URL
    public let isProgressive: Bool
    public let baseFilename: String?
    public let fileExtension: String
    public let levelCount: Int?
    public let maxDistances: [Float]?
    public let isStreaming: Bool
    public let streamingRadius: Float?
    public let unloadRadius: Float?
    public let priority: Int?
}

struct EntityData: Codable {
    var uuid: UUID = .init() // Unique identifier for this entity
    var parentUUID: UUID? = nil // UUID of the parent entity, if any
    var name: String = "" // entity name
    var assetName: String = "" // asset name in 3D software (legacy)
    // `fileURLWithPath: ""` resolves against the process's current working directory, which
    // leaked machine-specific build paths (e.g. Xcode DerivedData) into entities with no asset.
    // Pin the default to "/" so it's deterministic and never carries local filesystem state.
    var assetURL: URL = .init(fileURLWithPath: "/") // legacy
    var asset: SceneAssetReference? = nil
    var position: simd_float3 = .zero
    var axisOfRotations: simd_float3 = .zero // legacy: stale for quaternion-rotated entities, kept for old-file fallback
    var rotation: simd_float4? = nil // quaternion (x, y, z, w) — source of truth for orientation
    var scale: simd_float3 = .one
    var animations: [URL] = []
    var animationAssets: [SceneAssetReference]? = nil
    // Name of the clip active at serialization time, or nil if none was active.
    // Missing on scene files saved before this field existed; those restore with no active clip.
    var activeAnimationName: String? = nil
    var mass: Float = .init(1.0)
    var lightData: LightData? = nil
    var cameraData: CameraData? = nil
    var materialData: MaterialData? = nil
    var hasRenderingComponent: Bool = false // legacy
    var castsShadow: Bool? = nil
    var hasAnimationComponent: Bool = false
    var hasLocalTransformComponent: Bool = false
    var hasKineticComponent: Bool = false
    var hasDirLightComponent: Bool?
    var hasPointLightComponent: Bool?
    var hasSpotLightComponent: Bool?
    var hasAreaLightComponent: Bool?
    var hasCameraComponent: Bool?
    var hasLODComponent: Bool?
    var hasStaticBatchComponent: Bool?
    var hasStreamingComponent: Bool?
    var hasTextComponent: Bool? = nil
    var textData: TextData? = nil
    var hasImageComponent: Bool? = nil
    var imageData: ImageData? = nil
    var hasButtonComponent: Bool? = nil
    var buttonData: ButtonData? = nil
    var pickParticipation: Bool? = nil
    var pickHitRepresentationMode: Int? = nil

    var customComponents: [String: Data]? = nil

    /// New Asset Instance system
    var assetInstance: AssetInstanceData? = nil

    /// LOD system
    var lodData: LODData? = nil

    /// Geometry Streaming system
    var streamingData: StreamingData? = nil

    /// Gaussian splat asset reference
    var gaussianData: GaussianSceneData? = nil
}

private func isProceduralAssetURL(_ url: URL) -> Bool {
    let path = url.path
    return path.hasPrefix("/primitive/") || path.hasPrefix("/fallback/")
}

private func projectRelativeAssetPath(for url: URL) -> String? {
    guard let basePath = assetBasePath else {
        return nil
    }

    let base = basePath.standardizedFileURL.resolvingSymlinksInPath().path
    let target = url.standardizedFileURL.resolvingSymlinksInPath().path
    let prefix = base.hasSuffix("/") ? base : base + "/"

    guard target.hasPrefix(prefix) else {
        return nil
    }

    return String(target.dropFirst(prefix.count))
}

func sceneAssetReference(kind: SceneAssetKind, url: URL, displayName: String? = nil) -> SceneAssetReference? {
    if kind == .procedural || isProceduralAssetURL(url) {
        return SceneAssetReference(kind: .procedural, path: url.path, displayName: displayName)
    }

    // Remote URLs are stored as their full https:// string so they survive round-trips.
    if url.scheme?.lowercased() == "https" {
        return SceneAssetReference(kind: kind, path: url.absoluteString, displayName: displayName)
    }

    guard let relativePath = projectRelativeAssetPath(for: url) else {
        Logger.logWarning(message: "[SceneSerializer] Skipping non-project asset reference: \(url.path)")
        return nil
    }

    return SceneAssetReference(kind: kind, path: relativePath, displayName: displayName)
}

/// A portable identifier for a Gaussian asset URL: the full project-relative path, including
/// subdirectories — Gaussian assets are baked one-per-folder (e.g.
/// "Gaussians/robot/robot_lod0.untoldgs", "Gaussians/Lego Hulkbuster/Lego Hulkbuster.ply"), the
/// same layout `sceneAssetReference` already preserves for every other asset kind — when the URL
/// lives inside the project. A bare filename would lose that subdirectory and only resolve
/// through `LoadingSystem`'s flat `Gaussians/<name>.<ext>` search, which doesn't match this
/// layout. Falls back to the resolved absolute path for a source outside the project (e.g. a
/// file loaded at runtime via `setEntityGaussianAsync(entityId:url:)`), matching how
/// `sceneAssetReference` treats non-project assets.
private func gaussianPortableName(for url: URL) -> String {
    let noExtension = url.deletingPathExtension()
    return projectRelativeAssetPath(for: noExtension) ?? noExtension.path
}

/// Resolves a portable Gaussian identifier (from `gaussianPortableName`/
/// `gaussianProgressiveBaseFilename`) back into a path `setEntityGaussian`/
/// `setEntityGaussianProgressive` can load directly: an absolute path joined against this
/// machine's `assetBasePath` when the identifier is project-relative (mirrors
/// `resolvedSceneAssetURL`'s handling of `SceneAssetReference.path`), or the identifier
/// unchanged when it's already absolute or no `assetBasePath` is configured — `LoadingSystem`'s
/// own search then gets a shot at it, same as any other filename.
private func resolvedGaussianAssetPath(_ portableName: String) -> String {
    if portableName.hasPrefix("/") {
        return portableName
    }
    if portableName.hasPrefix("~") {
        return NSString(string: portableName).expandingTildeInPath
    }
    guard let assetBasePath else {
        return portableName
    }
    return assetBasePath.appendingPathComponent(portableName).path
}

private func gaussianSceneData(for entityId: EntityID) -> GaussianSceneData? {
    let streamingComponent = scene.get(component: StreamingComponent.self, for: entityId)
    let isGaussianStreaming = streamingComponent?.assetKind == .gaussianSplat

    if let lodComponent = scene.get(component: GaussianLODComponent.self, for: entityId),
       let firstURL = lodComponent.lodLevels.first?.url
    {
        let baseFilename = gaussianProgressiveBaseFilename(from: firstURL, levelCount: lodComponent.lodLevels.count)
        return GaussianSceneData(
            isProgressive: true,
            baseFilename: baseFilename,
            fileExtension: firstURL.pathExtension,
            levelCount: lodComponent.lodLevels.count,
            maxDistances: lodComponent.lodLevels.map(\.maxDistance),
            isStreaming: isGaussianStreaming,
            streamingRadius: streamingComponent?.streamingRadius,
            unloadRadius: streamingComponent?.unloadRadius,
            priority: streamingComponent?.priority
        )
    }

    if let streamingComponent, isGaussianStreaming {
        // Already a bare, portable resource name — no need to resolve to a URL and back.
        return GaussianSceneData(
            sourcePath: streamingComponent.assetFilename,
            fileExtension: streamingComponent.assetExtension,
            isStreaming: true,
            streamingRadius: streamingComponent.streamingRadius,
            unloadRadius: streamingComponent.unloadRadius,
            priority: streamingComponent.priority
        )
    }

    guard let gaussianComponent = scene.get(component: GaussianComponent.self, for: entityId),
          let sourceURL = gaussianComponent.sourceURL
    else {
        return nil
    }

    return GaussianSceneData(
        sourcePath: gaussianPortableName(for: sourceURL),
        fileExtension: sourceURL.pathExtension
    )
}

private func gaussianProgressiveBaseFilename(from firstTierURL: URL, levelCount: Int) -> String {
    let portableName = gaussianPortableName(for: firstTierURL)
    guard levelCount > 1, portableName.hasSuffix("_lod0") else {
        return portableName
    }
    return String(portableName.dropLast("_lod0".count))
}

private func restoreInfo(from data: GaussianSceneData) -> GaussianSceneRestoreInfo {
    // `baseFilename`/`sourcePath` are project-relative (from `gaussianPortableName`) and need
    // `resolvedGaussianAssetPath` to become loadable — except a streaming source's `sourcePath`,
    // which is already the bare `StreamingComponent.assetFilename` resource name and is used
    // as-is, same as `restoreGaussianSceneData` below.
    let tierZeroName: String
    if data.isProgressive, let baseFilename = data.baseFilename {
        let resolvedBase = resolvedGaussianAssetPath(baseFilename)
        tierZeroName = (data.levelCount ?? 1) > 1 ? "\(resolvedBase)_lod0" : resolvedBase
    } else {
        let sourcePath = data.sourcePath ?? ""
        tierZeroName = data.isStreaming ? sourcePath : resolvedGaussianAssetPath(sourcePath)
    }
    let resolvedURL = LoadingSystem.shared.resourceURL(
        forResource: tierZeroName,
        withExtension: data.fileExtension,
        subResource: nil
    ) ?? URL(fileURLWithPath: tierZeroName).appendingPathExtension(data.fileExtension)

    return GaussianSceneRestoreInfo(
        sourceURL: resolvedURL,
        isProgressive: data.isProgressive,
        baseFilename: data.baseFilename,
        fileExtension: data.fileExtension,
        levelCount: data.levelCount,
        maxDistances: data.maxDistances,
        isStreaming: data.isStreaming,
        streamingRadius: data.streamingRadius,
        unloadRadius: data.unloadRadius,
        priority: data.priority
    )
}

/// A resident (non-streaming, non-progressive) `.untoldgs`/`.ply` source, returned to the
/// caller instead of being loaded here — its decode is genuinely blocking (see
/// `GaussianChunkLoader.load`'s doc comment), so the caller defers it via
/// `setEntityGaussianAsync` rather than the synchronous `setEntityGaussian`. Streaming and
/// progressive sources are registered synchronously below instead, since both are cheap
/// (LOD/streaming-component bookkeeping, at most a header read for the bounding box — a
/// progressive entity's actual tier decode is already dispatched onto its own `Task` by
/// `setEntityGaussianProgressive`) and `deserializeScene` callers rely on that synchronous
/// registration (e.g. inspecting the restored `GaussianLODComponent` immediately after a
/// non-completion-handler call).
private struct DeferredGaussianSingleLoad {
    let filename: String
    let withExtension: String?
}

private func restoreGaussianSceneData(
    _ data: GaussianSceneData,
    entityId: EntityID,
    onGaussianEntityRestored: ((EntityID, GaussianSceneRestoreInfo) -> Void)?
) -> DeferredGaussianSingleLoad? {
    let source: GaussianSource
    if data.isProgressive,
       let baseFilename = data.baseFilename,
       let levelCount = data.levelCount,
       let maxDistances = data.maxDistances
    {
        source = .progressive(
            baseFilename: resolvedGaussianAssetPath(baseFilename),
            withExtension: data.fileExtension,
            levelCount: levelCount,
            maxDistances: maxDistances
        )
    } else if let sourcePath = data.sourcePath {
        // A streaming source's `sourcePath` is already the bare `assetFilename` resource name
        // (see `gaussianSceneData(for:)`) — passed through as-is, not project-relative like the
        // resident single-file case, so it doesn't go through `resolvedGaussianAssetPath`.
        let filename = data.isStreaming ? sourcePath : resolvedGaussianAssetPath(sourcePath)
        source = .single(filename: filename, withExtension: data.fileExtension)
    } else {
        Logger.logWarning(message: "[SceneSerializer] Gaussian scene data for entity \(entityId) has neither a progressive base filename nor a source path — skipping.")
        return nil
    }

    if data.isStreaming {
        setEntityGaussianTileStreaming(
            entityId: entityId,
            source: source,
            options: GaussianStreamingOptions(
                streamingRadius: data.streamingRadius ?? 100.0,
                unloadRadius: data.unloadRadius ?? 150.0,
                priority: data.priority ?? 0
            )
        )
        onGaussianEntityRestored?(entityId, restoreInfo(from: data))
        return nil
    }

    switch source {
    case let .single(filename, ext):
        // The one genuinely blocking case (see GH #1443) — deferred to the caller.
        return DeferredGaussianSingleLoad(filename: filename, withExtension: ext)
    case .progressive:
        setEntityGaussian(entityId: entityId, source: source)
        onGaussianEntityRestored?(entityId, restoreInfo(from: data))
        return nil
    }
}

/// Value stored in the legacy (pre-`SceneAssetReference`) `assetURL`/`animations` fields.
/// These fields are kept only so older scene files (saved before the relative-path asset
/// reference system existed) still decode. When we successfully computed a project-relative
/// `reference`, mirror that same relative path here instead of the absolute filesystem URL —
/// otherwise every save re-bakes the current machine's absolute path into the scene file, even
/// though loading always prefers `reference` when it's present.
private func legacyAssetURL(for url: URL, reference: SceneAssetReference?) -> URL {
    guard let reference, reference.kind != .procedural, !reference.path.hasPrefix("https://") else {
        return url
    }
    return URL(string: reference.path) ?? url
}

func resolvedSceneAssetURL(_ reference: SceneAssetReference) -> URL? {
    if reference.kind == .procedural {
        return URL(fileURLWithPath: reference.path)
    }

    // Remote URLs were stored as full https:// strings — return them directly.
    if reference.path.hasPrefix("https://") {
        return URL(string: reference.path)
    }

    guard let basePath = assetBasePath else {
        Logger.logWarning(message: "[SceneSerializer] Cannot resolve asset '\(reference.path)' because assetBasePath is not set")
        return nil
    }

    return basePath.appendingPathComponent(reference.path)
}

private func resourceNameForLoading(from url: URL) -> String {
    let noExtension = url.deletingPathExtension()
    let path = noExtension.path
    if path.hasPrefix("/") || path.hasPrefix("~") {
        return path
    }
    return noExtension.lastPathComponent
}

private func animationURLs(for entityData: EntityData) -> [URL] {
    if let animationAssets = entityData.animationAssets, animationAssets.isEmpty == false {
        return animationAssets.compactMap { resolvedSceneAssetURL($0) }
    }

    return entityData.animations.filter { ["untold", "untoldanim"].contains($0.pathExtension.lowercased()) }
}

private func applyDeserializedAnimations(entityId: EntityID, entityData: EntityData) {
    let urls = animationURLs(for: entityData)
    guard urls.isEmpty == false else { return }

    for animationURL in urls {
        let animationFilename = resourceNameForLoading(from: animationURL)
        let animationFilenameExt = animationURL.pathExtension
        let animationName = animationURL.deletingPathExtension().lastPathComponent
        setEntityAnimations(entityId: entityId, filename: animationFilename, withExtension: animationFilenameExt, name: animationName, activate: false)
    }

    // Restore exactly the clip that was active at serialization time (or none), instead of
    // letting the loop above always leave the last-registered clip active.
    if let activeAnimationName = entityData.activeAnimationName {
        changeAnimation(entityId: entityId, name: activeAnimationName)
    }

    if let animationComponent = scene.get(component: AnimationComponent.self, for: entityId) {
        animationComponent.animationsFilenames = urls
    }
}

private func applyDeserializedText(entityId: EntityID, entityData: EntityData) {
    guard entityData.hasTextComponent == true, let textData = entityData.textData else { return }

    setEntityText(
        entityId: entityId,
        text: textData.text,
        fontAsset: textData.fontAsset,
        color: textData.color,
        size: textData.size
    )

    if textData.placementMode == .screenSpace {
        setEntityTextScreenPosition(
            entityId: entityId, screenPoint: screenPoint(from: textData.screenPoint), offset: textData.screenOffset,
            localPoint: screenPoint(from: textData.localPoint)
        )
    } else {
        setTextLocalPoint(entityId: entityId, screenPoint(from: textData.localPoint))
    }
}

private func applyDeserializedImage(entityId: EntityID, entityData: EntityData) {
    guard entityData.hasImageComponent == true, let imageData = entityData.imageData else { return }

    if entityData.hasButtonComponent == true, let buttonData = entityData.buttonData {
        setEntityButton(
            entityId: entityId,
            imageAsset: imageData.imageAsset,
            size: imageData.size,
            normalTint: buttonData.normalTint,
            hoverTint: buttonData.hoverTint,
            pressedTint: buttonData.pressedTint
        )
    } else {
        setEntityImage(
            entityId: entityId,
            imageAsset: imageData.imageAsset,
            size: imageData.size,
            tint: imageData.tint,
            interactive: imageData.interactive
        )
    }

    updateImageUVRect(entityId: entityId, uvRect: imageData.uvRect)

    setImageScreenPoint(
        entityId: entityId,
        screenPoint: screenPoint(from: imageData.screenPoint),
        offset: imageData.screenOffset,
        localPoint: screenPoint(from: imageData.localPoint)
    )
}

private func screenPoint(from data: ScreenPointData) -> ScreenPoint {
    switch data {
    case .topLeft: .topLeft
    case .topCenter: .topCenter
    case .topRight: .topRight
    case .centerLeft: .centerLeft
    case .center: .center
    case .centerRight: .centerRight
    case .bottomLeft: .bottomLeft
    case .bottomCenter: .bottomCenter
    case .bottomRight: .bottomRight
    }
}

private func screenPointData(from point: ScreenPoint) -> ScreenPointData {
    switch point {
    case .topLeft: .topLeft
    case .topCenter: .topCenter
    case .topRight: .topRight
    case .centerLeft: .centerLeft
    case .center: .center
    case .centerRight: .centerRight
    case .bottomLeft: .bottomLeft
    case .bottomCenter: .bottomCenter
    case .bottomRight: .bottomRight
    }
}

private func appendUniqueURL(_ url: URL, to urls: inout [URL], seen: inout Set<String>) {
    let key = url.standardizedFileURL.path
    guard seen.contains(key) == false else { return }
    seen.insert(key)
    urls.append(url)
}

private func collectDerivedAnimationSourceURLs(rootEntityId: EntityID, currentEntityId: EntityID, urls: inout [URL], seen: inout Set<String>) {
    for childId in getEntityChildren(parentId: currentEntityId) {
        if let derived = scene.get(component: DerivedAssetNodeComponent.self, for: childId),
           derived.assetRootEntityId == rootEntityId,
           let animationComponent = scene.get(component: AnimationComponent.self, for: childId)
        {
            for url in animationComponent.animationsFilenames {
                appendUniqueURL(url, to: &urls, seen: &seen)
            }
        }

        collectDerivedAnimationSourceURLs(rootEntityId: rootEntityId, currentEntityId: childId, urls: &urls, seen: &seen)
    }
}

private func collectDerivedAssetNodeIds(rootEntityId: EntityID, currentEntityId: EntityID, derivedEntityIds: inout [EntityID]) {
    for childId in getEntityChildren(parentId: currentEntityId) {
        if let derivedComp = scene.get(component: DerivedAssetNodeComponent.self, for: childId),
           derivedComp.assetRootEntityId == rootEntityId
        {
            derivedEntityIds.append(childId)
        }

        collectDerivedAssetNodeIds(rootEntityId: rootEntityId, currentEntityId: childId, derivedEntityIds: &derivedEntityIds)
    }
}

private func derivedAssetNodeIds(rootEntityId: EntityID) -> [EntityID] {
    var derivedEntityIds: [EntityID] = []
    collectDerivedAssetNodeIds(rootEntityId: rootEntityId, currentEntityId: rootEntityId, derivedEntityIds: &derivedEntityIds)
    return derivedEntityIds
}

private func animationSourceURLsForSerialization(entityId: EntityID) -> [URL] {
    var urls: [URL] = []
    var seen = Set<String>()

    if let animationComponent = scene.get(component: AnimationComponent.self, for: entityId) {
        for url in animationComponent.animationsFilenames {
            appendUniqueURL(url, to: &urls, seen: &seen)
        }
    }

    if hasComponent(entityId: entityId, componentType: AssetInstanceComponent.self) {
        collectDerivedAnimationSourceURLs(rootEntityId: entityId, currentEntityId: entityId, urls: &urls, seen: &seen)
    }

    return urls
}

private func isRuntimeGeneratedTiledSceneEntity(_ entityId: EntityID) -> Bool {
    var current: EntityID? = entityId
    while let candidate = current {
        if hasComponent(entityId: candidate, componentType: TileComponent.self) {
            return true
        }
        current = getEntityParent(entityId: candidate)
    }
    return false
}

private func createProceduralMeshes(assetName: String) -> [Mesh] {
    let typeName = assetName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

    if typeName.contains("sphere") {
        return BasicPrimitives.createSphere()
    }
    if typeName.contains("plane") {
        return BasicPrimitives.createPlane()
    }
    if typeName.contains("cylinder") {
        return BasicPrimitives.createCylinder()
    }
    if typeName.contains("cone") {
        return BasicPrimitives.createCone()
    }
    // Default to cube
    return BasicPrimitives.createCube()
}

private func applyDeserializedLocalTransform(entityId: EntityID, entityData: EntityData) {
    guard entityData.hasLocalTransformComponent == true else { return }
    translateTo(entityId: entityId, position: entityData.position)
    scaleTo(entityId: entityId, scale: entityData.scale)
    // Prefer the quaternion (exact, matches whatever actually rotated the entity — gizmo drag,
    // lookAt, light defaults, etc). axisOfRotations is a legacy fallback for scenes saved before
    // this field existed; it can be stale for entities that were only ever rotated via the
    // quaternion-based APIs, since those never wrote back to rotationX/Y/Z.
    if let rotation = entityData.rotation {
        rotateTo(entityId: entityId, rotation: simd_quatf(vector: rotation))
    } else {
        applyAxisRotations(entityId: entityId, axis: entityData.axisOfRotations)
    }
}

private func applyDeserializedRenderProperties(entityId: EntityID, entityData: EntityData) {
    guard scene.get(component: RenderComponent.self, for: entityId) != nil else { return }
    if let castsShadow = entityData.castsShadow {
        setEntityCastsShadow(entityId: entityId, castsShadow)
    }
}

/// Applies saved material overrides (colors, scalars, texture URLs, wrap modes) to an entity.
/// Must run only once the entity's mesh/submeshes actually exist — updateMaterial's material-slot
/// lookup silently no-ops otherwise, which previously dropped every texture reassignment made
/// through the Inspector because this ran before setEntityMeshAsync's completion fired.
private func applyDeserializedMaterialData(entityId: EntityID, entityData: EntityData) {
    guard let materialData = entityData.materialData else { return }

    let baseColorValue: simd_float4 = materialData.baseColorValue
    let roughnessValue: Float = materialData.roughnessValue
    let metallicValue: Float = materialData.metallicValue
    let emissiveValue: simd_float3 = materialData.emissiveValue

    updateMaterialColor(entityId: entityId, color: colorFromSimd(baseColorValue))
    updateMaterialRoughness(entityId: entityId, roughness: roughnessValue)
    updateMaterialMetallic(entityId: entityId, metallic: metallicValue)
    updateMaterialEmmisive(entityId: entityId, emmissive: emissiveValue)
    if let opacity = materialData.opacity {
        updateMaterialOpacity(entityId: entityId, opacity: opacity)
    }
    if let alphaCutoff = materialData.alphaCutoff {
        updateMaterialAlphaCutoff(entityId: entityId, cutoff: alphaCutoff)
    }
    if let alphaModeRawValue = materialData.alphaMode,
       let alphaMode = MaterialAlphaMode(rawValue: alphaModeRawValue)
    {
        updateMaterialAlphaMode(entityId: entityId, mode: alphaMode)
    }
    if let transmission = materialData.transmission {
        updateMaterialTransmission(entityId: entityId, transmission: transmission)
    }

    if let baseColorURL = materialData.baseColorURL {
        updateMaterialTexture(entityId: entityId, textureType: .baseColor, path: baseColorURL)
    }

    if let roughnessURL = materialData.roughnessURL {
        updateMaterialTexture(entityId: entityId, textureType: .roughness, path: roughnessURL)
    }

    if let metallicURL = materialData.metallicURL {
        updateMaterialTexture(entityId: entityId, textureType: .metallic, path: metallicURL)
    }

    if let normalURL = materialData.normalURL {
        updateMaterialTexture(entityId: entityId, textureType: .normal, path: normalURL)
    }

    if let heightURL = materialData.heightURL {
        updateMaterialTexture(entityId: entityId, textureType: .height, path: heightURL)
    }

    if let stScale = materialData.stScale {
        updateMaterialSTScale(entityId: entityId, stScale: stScale)
    }

    if let heightScale = materialData.heightScale {
        updateMaterialHeightScale(entityId: entityId, heightScale: heightScale)
    }

    if let heightMidlevel = materialData.heightMidlevel {
        updateMaterialHeightMidlevel(entityId: entityId, heightMidlevel: heightMidlevel)
    }

    if let heightEnabled = materialData.heightEnabled {
        updateMaterialHeightEnabled(entityId: entityId, heightEnabled: heightEnabled)
    } else if materialData.heightURL != nil {
        // Legacy scenes saved before `heightEnabled` existed relied on POM
        // activating implicitly whenever a height texture was present.
        updateMaterialHeightEnabled(entityId: entityId, heightEnabled: true)
    }

    if let heightRemapMin = materialData.heightRemapMin {
        updateMaterialHeightRemapMin(entityId: entityId, heightRemapMin: heightRemapMin)
    }

    if let heightRemapMax = materialData.heightRemapMax {
        updateMaterialHeightRemapMax(entityId: entityId, heightRemapMax: heightRemapMax)
    }

    if let baseColorWrapModeRawValue = materialData.baseColorWrapMode,
       let wrapMode = WrapMode(rawValue: baseColorWrapModeRawValue)
    {
        updateTextureSampler(entityId: entityId, textureType: .baseColor, wrapMode: wrapMode)
    }

    if let roughnessWrapModeRawValue = materialData.roughnessWrapMode,
       let wrapMode = WrapMode(rawValue: roughnessWrapModeRawValue)
    {
        updateTextureSampler(entityId: entityId, textureType: .roughness, wrapMode: wrapMode)
    }

    if let metallicWrapModeRawValue = materialData.metallicWrapMode,
       let wrapMode = WrapMode(rawValue: metallicWrapModeRawValue)
    {
        updateTextureSampler(entityId: entityId, textureType: .metallic, wrapMode: wrapMode)
    }

    if let normalWrapModeRawValue = materialData.normalWrapMode,
       let wrapMode = WrapMode(rawValue: normalWrapModeRawValue)
    {
        updateTextureSampler(entityId: entityId, textureType: .normal, wrapMode: wrapMode)
    }

    if let heightWrapModeRawValue = materialData.heightWrapMode,
       let wrapMode = WrapMode(rawValue: heightWrapModeRawValue)
    {
        updateTextureSampler(entityId: entityId, textureType: .height, wrapMode: wrapMode)
    }
}

public func serializeScene() -> SceneData {
    var sceneData = SceneData()
    sceneData.sceneAuthoredSource = SceneAuthoredSourceStore.shared.source
    var entityIdToUUID: [EntityID: UUID] = [:]

    var authoredEntityCount = 0
    var derivedEntityCount = 0

    // assign UUIDs only to authored entities (skip derived/runtime-generated nodes)
    for entityId in getAllGameEntities() {
        // Skip derived asset nodes and generated stream tiles - they will be recreated on import
        if hasComponent(entityId: entityId, componentType: DerivedAssetNodeComponent.self)
            || isRuntimeGeneratedTiledSceneEntity(entityId)
        {
            derivedEntityCount += 1
            continue
        }

        let uuid = UUID()
        entityIdToUUID[entityId] = uuid
        authoredEntityCount += 1
    }

    Logger.log(message: "[SceneSerializer] Serializing \(authoredEntityCount) authored entities, skipping \(derivedEntityCount) derived nodes")

    for entityId in getAllGameEntities() {
        // Skip derived asset nodes and generated stream tiles
        if hasComponent(entityId: entityId, componentType: DerivedAssetNodeComponent.self)
            || isRuntimeGeneratedTiledSceneEntity(entityId)
        {
            continue
        }

        var entityData = EntityData()

        // assign uuid
        entityData.uuid = entityIdToUUID[entityId]!

        // parent uuid (if any)
        if let parentId = getEntityParent(entityId: entityId) {
            entityData.parentUUID = entityIdToUUID[parentId]
        }

        entityData.name = getEntityName(entityId: entityId)

        if let renderComponent = scene.get(component: RenderComponent.self, for: entityId) {
            entityData.assetName = renderComponent.assetName
            entityData.castsShadow = renderComponent.castsShadow

            let assetKind: SceneAssetKind = isProceduralAssetURL(renderComponent.assetURL) ? .procedural : .model
            entityData.asset = sceneAssetReference(
                kind: assetKind,
                url: renderComponent.assetURL,
                displayName: renderComponent.assetName.isEmpty ? nil : renderComponent.assetName
            )
            entityData.assetURL = legacyAssetURL(for: renderComponent.assetURL, reference: entityData.asset)

            // material data
            let baseColor: simd_float4 = getMaterialBaseColor(entityId: entityId)
            let roughnessValue: Float = getMaterialRoughness(entityId: entityId)
            let metallicValue: Float = getMaterialMetallic(entityId: entityId)
            let emissiveValue: simd_float3 = getMaterialEmmissive(entityId: entityId)
            let opacity: Float = getMaterialOpacity(entityId: entityId)
            let alphaCutoff: Float = getMaterialAlphaCutoff(entityId: entityId)
            let alphaModeRawValue: Int32 = getMaterialAlphaMode(entityId: entityId).rawValue
            let transmission: Float = getMaterialTransmission(entityId: entityId)

            var baseColorURL: URL?
            var roughnessURL: URL?
            var metallicURL: URL?
            var normalURL: URL?
            var heightURL: URL?

            if let baseColorTexture: URL = getMaterialTextureURL(entityId: entityId, type: .baseColor) {
                baseColorURL = baseColorTexture
            }

            if let roughnessTexture: URL = getMaterialTextureURL(entityId: entityId, type: .roughness) {
                roughnessURL = roughnessTexture
            }

            if let metallicTexture: URL = getMaterialTextureURL(entityId: entityId, type: .metallic) {
                metallicURL = metallicTexture
            }

            if let normalTexture: URL = getMaterialTextureURL(entityId: entityId, type: .normal) {
                normalURL = normalTexture
            }

            if let heightTexture: URL = getMaterialTextureURL(entityId: entityId, type: .height) {
                heightURL = heightTexture
            }

            let stScale: Float = getMaterialSTScale(entityId: entityId)
            let heightScale: Float = getMaterialHeightScale(entityId: entityId)
            let heightMidlevel: Float = getMaterialHeightMidlevel(entityId: entityId)
            let heightEnabled: Bool = getMaterialHeightEnabled(entityId: entityId)
            let heightRemapMin: Float = getMaterialHeightRemapMin(entityId: entityId)
            let heightRemapMax: Float = getMaterialHeightRemapMax(entityId: entityId)
            let baseColorWrapMode = getTextureWrapMode(entityId: entityId, textureType: .baseColor)?.rawValue
            let roughnessWrapMode = getTextureWrapMode(entityId: entityId, textureType: .roughness)?.rawValue
            let metallicWrapMode = getTextureWrapMode(entityId: entityId, textureType: .metallic)?.rawValue
            let normalWrapMode = getTextureWrapMode(entityId: entityId, textureType: .normal)?.rawValue
            let heightWrapMode = getTextureWrapMode(entityId: entityId, textureType: .height)?.rawValue

            entityData.materialData = MaterialData(
                baseColorValue: baseColor,
                emissiveValue: emissiveValue,
                roughnessValue: roughnessValue,
                metallicValue: metallicValue,
                opacity: opacity,
                alphaCutoff: alphaCutoff,
                alphaMode: alphaModeRawValue,
                baseColorURL: baseColorURL,
                roughnessURL: roughnessURL,
                metallicURL: metallicURL,
                normalURL: normalURL,
                heightURL: heightURL,
                stScale: stScale,
                baseColorWrapMode: baseColorWrapMode,
                roughnessWrapMode: roughnessWrapMode,
                metallicWrapMode: metallicWrapMode,
                normalWrapMode: normalWrapMode,
                heightWrapMode: heightWrapMode,
                heightScale: heightScale,
                heightMidlevel: heightMidlevel,
                heightEnabled: heightEnabled,
                heightRemapMin: heightRemapMin,
                heightRemapMax: heightRemapMax,
                transmission: transmission
            )
        }

        // Rendering properties
        entityData.hasRenderingComponent = hasComponent(entityId: entityId, componentType: RenderComponent.self)
        if let pickInteractionComponent = scene.get(component: PickInteractionComponent.self, for: entityId) {
            entityData.pickParticipation = pickInteractionComponent.participatesInPicking
            entityData.pickHitRepresentationMode = pickInteractionComponent.hitRepresentationMode.rawValue
        }

        // Transform properties
        if scene.get(component: LocalTransformComponent.self, for: entityId) != nil {
            entityData.position = getLocalPosition(entityId: entityId)
            entityData.scale = getScale(entityId: entityId)
            let axisOfRotations = getAxisRotations(entityId: entityId)

            entityData.axisOfRotations = axisOfRotations
            entityData.rotation = getRotationQuaternion(entityId: entityId).vector
        }

        entityData.hasLocalTransformComponent = hasComponent(entityId: entityId, componentType: LocalTransformComponent.self)

        // Animation properties. For hierarchical runtime assets, AnimationComponent may
        // live on a derived skeleton child that is skipped by scene serialization, so
        // asset roots collect animation source URLs from their derived descendants.
        let animationSourceURLs = animationSourceURLsForSerialization(entityId: entityId)
        if animationSourceURLs.isEmpty == false {
            let animationReferences = animationSourceURLs.map {
                sceneAssetReference(kind: .animation, url: $0, displayName: $0.deletingPathExtension().lastPathComponent)
            }
            entityData.animations = zip(animationSourceURLs, animationReferences).map(legacyAssetURL(for:reference:))
            let validReferences = animationReferences.compactMap { $0 }
            entityData.animationAssets = validReferences.isEmpty ? nil : validReferences
            entityData.activeAnimationName = getCurrentAnimationName(entityId: entityId)
        }

        entityData.hasAnimationComponent = animationSourceURLs.isEmpty == false || hasComponent(entityId: entityId, componentType: AnimationComponent.self)

        // Text properties
        if let textComponent = scene.get(component: TextComponent.self, for: entityId) {
            entityData.hasTextComponent = true
            entityData.textData = TextData(
                text: textComponent.text,
                fontAsset: textComponent.fontAsset,
                color: textComponent.color,
                size: textComponent.size,
                placementMode: textComponent.placementMode == .screenSpace ? .screenSpace : .worldSpace,
                screenPoint: screenPointData(from: textComponent.screenPoint),
                screenOffset: textComponent.screenOffset,
                localPoint: screenPointData(from: textComponent.localPoint)
            )
        }

        // Image properties
        if let imageComponent = scene.get(component: ImageComponent.self, for: entityId) {
            entityData.hasImageComponent = true
            entityData.imageData = ImageData(
                imageAsset: imageComponent.imageAsset,
                size: imageComponent.size,
                tint: imageComponent.tint,
                uvRect: imageComponent.uvRect,
                screenPoint: screenPointData(from: imageComponent.screenPoint),
                screenOffset: imageComponent.screenOffset,
                localPoint: screenPointData(from: imageComponent.localPoint),
                interactive: imageComponent.interactive
            )
        }

        // Button properties (layered onto an interactive ImageComponent)
        if let buttonComponent = scene.get(component: ButtonComponent.self, for: entityId) {
            entityData.hasButtonComponent = true
            entityData.buttonData = ButtonData(
                normalTint: buttonComponent.normalTint,
                hoverTint: buttonComponent.hoverTint,
                pressedTint: buttonComponent.pressedTint
            )
        }

        if let tiledSceneComponent = scene.get(component: TiledSceneComponent.self, for: entityId),
           let manifestURL = tiledSceneComponent.manifestURL
        {
            entityData.asset = sceneAssetReference(
                kind: .streamModel,
                url: manifestURL,
                displayName: tiledSceneComponent.manifestLabel.isEmpty ? nil : tiledSceneComponent.manifestLabel
            )
        }

        // Kinetic properties
        entityData.hasKineticComponent = hasComponent(entityId: entityId, componentType: KineticComponent.self)

        entityData.mass = entityData.hasKineticComponent ? getMass(entityId: entityId) : 0.0

        // Dir Light properties
        let hasDirLight: Bool = hasComponent(entityId: entityId, componentType: DirectionalLightComponent.self)

        if hasDirLight {
            entityData.hasDirLightComponent = hasDirLight

            entityData.lightData = LightData()

            entityData.lightData?.color = getLightColor(entityId: entityId)

            entityData.lightData?.intensity = getLightIntensity(entityId: entityId)
            entityData.lightData?.usesRadiometricUnits = scene.get(component: LightComponent.self, for: entityId)?.usesRadiometricUnits
            entityData.lightData?.castsShadow = scene.get(component: DirectionalLightComponent.self, for: entityId)?.castsShadow
        }

        // Point Light properties
        let hasPointLight: Bool = hasComponent(entityId: entityId, componentType: PointLightComponent.self)

        if hasPointLight {
            entityData.hasPointLightComponent = hasPointLight

            entityData.lightData = LightData()

            entityData.lightData?.color = getLightColor(entityId: entityId)

            entityData.lightData?.radius = getLightRadius(entityId: entityId)

            entityData.lightData?.intensity = getLightIntensity(entityId: entityId)
            entityData.lightData?.falloff = getLightFalloff(entityId: entityId)
            entityData.lightData?.castsShadow = getPointLightCastsShadow(entityId: entityId)
            entityData.lightData?.range = scene.get(component: PointLightComponent.self, for: entityId)?.range
            entityData.lightData?.usesRadiometricUnits = scene.get(component: LightComponent.self, for: entityId)?.usesRadiometricUnits
        }

        // Spot light properties
        let hasSpotLight: Bool = hasComponent(entityId: entityId, componentType: SpotLightComponent.self)

        if hasSpotLight {
            entityData.hasSpotLightComponent = hasSpotLight

            entityData.lightData = LightData()

            entityData.lightData?.color = getLightColor(entityId: entityId)

            entityData.lightData?.radius = getLightRadius(entityId: entityId)

            entityData.lightData?.intensity = getLightIntensity(entityId: entityId)

            entityData.lightData?.falloff = getLightFalloff(entityId: entityId)

            entityData.lightData?.coneAngle = getLightConeAngle(entityId: entityId)

            entityData.lightData?.castsShadow = getSpotLightCastsShadow(entityId: entityId)
            entityData.lightData?.range = scene.get(component: SpotLightComponent.self, for: entityId)?.range
            entityData.lightData?.usesRadiometricUnits = scene.get(component: LightComponent.self, for: entityId)?.usesRadiometricUnits
        }

        // Area light properties
        let hasAreaLight: Bool = hasComponent(entityId: entityId, componentType: AreaLightComponent.self)

        if hasAreaLight {
            entityData.hasAreaLightComponent = hasAreaLight

            entityData.lightData = LightData()

            entityData.lightData?.color = getLightColor(entityId: entityId)

            entityData.lightData?.intensity = getLightIntensity(entityId: entityId)
            entityData.lightData?.forward = getForwardAxisVector(entityId: entityId)

            entityData.lightData?.right = getRightAxisVector(entityId: entityId)

            entityData.lightData?.up = getUpAxisVector(entityId: entityId)

            let (width, height, _) = getDimension(entityId: entityId)

            entityData.lightData?.bounds = simd_float2(width, height)

            if let areaLightComponent = scene.get(component: AreaLightComponent.self, for: entityId) {
                entityData.lightData?.twoSided = areaLightComponent.twoSided
                entityData.lightData?.range = areaLightComponent.range
                entityData.lightData?.castsShadow = areaLightComponent.castsShadow
            }
            entityData.lightData?.usesRadiometricUnits = scene.get(component: LightComponent.self, for: entityId)?.usesRadiometricUnits
        }

        // Camera properties
        let hasCamera: Bool = hasComponent(entityId: entityId, componentType: CameraComponent.self)

        if hasCamera {
            entityData.hasCameraComponent = hasCamera

            entityData.cameraData = CameraData()

            entityData.cameraData?.eye = getCameraEye(entityId: entityId)
            entityData.cameraData?.target = getCameraTarget(entityId: entityId)
            entityData.cameraData?.up = getCameraUp(entityId: entityId)
        }

        // LOD properties
        let hasLOD: Bool = hasComponent(entityId: entityId, componentType: LODComponent.self)

        if hasLOD {
            entityData.hasLODComponent = hasLOD

            if let lodComponent = scene.get(component: LODComponent.self, for: entityId) {
                var lodLevelsData: [LODLevelData] = []

                for lodLevel in lodComponent.lodLevels {
                    // Only serialize if URL is available
                    if let url = lodLevel.url {
                        let lodLevelData = LODLevelData(
                            url: url,
                            maxDistance: lodLevel.maxDistance,
                            screenPercentage: lodLevel.screenPercentage
                        )
                        lodLevelsData.append(lodLevelData)
                    }
                }

                if !lodLevelsData.isEmpty {
                    entityData.lodData = LODData(
                        lodLevels: lodLevelsData,
                        currentLOD: lodComponent.currentLOD,
                        fadeTransition: lodComponent.fadeTransition,
                        transitionDuration: lodComponent.transitionDuration,
                        selectsByScreenSize: lodComponent.selectsByScreenSize,
                        screenSizeRadius: lodComponent.screenSizeRadius,
                        levelsShareMaterials: lodComponent.levelsShareMaterials
                    )
                }
            }
        }

        /// Static Batch properties
        /// Check if entity or any of its children have StaticBatchComponent
        func hasStaticBatchInHierarchy(entityId: EntityID) -> Bool {
            // Check self
            if hasComponent(entityId: entityId, componentType: StaticBatchComponent.self) {
                return true
            }
            // Check children recursively
            let children = getEntityChildren(parentId: entityId)
            for child in children {
                if hasStaticBatchInHierarchy(entityId: child) {
                    return true
                }
            }
            return false
        }

        // Only set the flag if true (leave as nil otherwise)
        if hasStaticBatchInHierarchy(entityId: entityId) {
            entityData.hasStaticBatchComponent = true
        }

        // Geometry Streaming properties. Gaussian-streaming entities are excluded here and
        // fully described by `gaussianData` below instead: restoring them also through this
        // generic path would `registerComponent`/`scene.assign` a second, freshly-defaulted
        // StreamingComponent on top of the one the Gaussian-specific restore already
        // configured — assetKind isn't among the fields the generic restore re-sets, so it
        // would silently revert from .gaussianSplat back to the .mesh default and the entity
        // would stream through the wrong loader after every reload.
        let hasStreaming: Bool = hasComponent(entityId: entityId, componentType: StreamingComponent.self)

        if hasStreaming, let streamingComponent = scene.get(component: StreamingComponent.self, for: entityId),
           streamingComponent.assetKind != .gaussianSplat
        {
            entityData.hasStreamingComponent = true
            entityData.streamingData = StreamingData(
                streamingRadius: streamingComponent.streamingRadius,
                unloadRadius: streamingComponent.unloadRadius,
                priority: streamingComponent.priority,
                assetFilename: streamingComponent.assetFilename,
                assetExtension: streamingComponent.assetExtension,
                assetName: streamingComponent.assetName
            )
        }

        entityData.gaussianData = gaussianSceneData(for: entityId)

        // custom component
        var customComponents: [String: Data] = [:]

        // Serialize every registered custom component; the closure returns nil if the entity doesn’t have it
        for (encKey, serialize) in customComponentEncoderMap {
            if let data = serialize(entityId),
               let typeName = customComponentTypeNameById[encKey]
            {
                customComponents[typeName] = data
            }
        }

        entityData.customComponents = customComponents

        // Check if this is an Asset Instance root
        if let assetInstanceComp = scene.get(component: AssetInstanceComponent.self, for: entityId) {
            // Collect overrides from derived descendants
            var overrides: [AssetOverrideData] = []

            for childId in derivedAssetNodeIds(rootEntityId: entityId) {
                if let derivedComp = scene.get(component: DerivedAssetNodeComponent.self, for: childId) {
                    // Only collect overrides if the derived node belongs to this asset instance
                    if derivedComp.assetRootEntityId == entityId {
                        // MVP: always serialize derived node state (we don't track "initial" values yet)
                        let transformOverride = LocalTransformOverrideData(
                            position: getLocalPosition(entityId: childId),
                            scale: getScale(entityId: childId),
                            axisOfRotations: getAxisRotations(entityId: childId)
                        )

                        var materialOverride: MaterialData? = nil
                        if hasComponent(entityId: childId, componentType: RenderComponent.self) {
                            let baseColor = getMaterialBaseColor(entityId: childId)
                            let roughness = getMaterialRoughness(entityId: childId)
                            let metallic = getMaterialMetallic(entityId: childId)
                            let emissive = getMaterialEmmissive(entityId: childId)
                            let opacity = getMaterialOpacity(entityId: childId)
                            let alphaCutoff = getMaterialAlphaCutoff(entityId: childId)
                            let alphaModeRawValue = getMaterialAlphaMode(entityId: childId).rawValue
                            let transmission = getMaterialTransmission(entityId: childId)
                            let stScale = getMaterialSTScale(entityId: childId)
                            let heightScale = getMaterialHeightScale(entityId: childId)
                            let heightMidlevel = getMaterialHeightMidlevel(entityId: childId)
                            let heightEnabled = getMaterialHeightEnabled(entityId: childId)
                            let heightRemapMin = getMaterialHeightRemapMin(entityId: childId)
                            let heightRemapMax = getMaterialHeightRemapMax(entityId: childId)
                            let baseColorWrapMode = getTextureWrapMode(entityId: childId, textureType: .baseColor)?.rawValue
                            let roughnessWrapMode = getTextureWrapMode(entityId: childId, textureType: .roughness)?.rawValue
                            let metallicWrapMode = getTextureWrapMode(entityId: childId, textureType: .metallic)?.rawValue
                            let normalWrapMode = getTextureWrapMode(entityId: childId, textureType: .normal)?.rawValue
                            let heightWrapMode = getTextureWrapMode(entityId: childId, textureType: .height)?.rawValue
                            let baseColorURL = getMaterialTextureURL(entityId: childId, type: .baseColor)
                            let roughnessURL = getMaterialTextureURL(entityId: childId, type: .roughness)
                            let metallicURL = getMaterialTextureURL(entityId: childId, type: .metallic)
                            let normalURL = getMaterialTextureURL(entityId: childId, type: .normal)
                            let heightURL = getMaterialTextureURL(entityId: childId, type: .height)
                            materialOverride = MaterialData(
                                baseColorValue: baseColor,
                                emissiveValue: emissive,
                                roughnessValue: roughness,
                                metallicValue: metallic,
                                opacity: opacity,
                                alphaCutoff: alphaCutoff,
                                alphaMode: alphaModeRawValue,
                                baseColorURL: baseColorURL,
                                roughnessURL: roughnessURL,
                                metallicURL: metallicURL,
                                normalURL: normalURL,
                                heightURL: heightURL,
                                stScale: stScale,
                                baseColorWrapMode: baseColorWrapMode,
                                roughnessWrapMode: roughnessWrapMode,
                                metallicWrapMode: metallicWrapMode,
                                normalWrapMode: normalWrapMode,
                                heightWrapMode: heightWrapMode,
                                heightScale: heightScale,
                                heightMidlevel: heightMidlevel,
                                heightEnabled: heightEnabled,
                                heightRemapMin: heightRemapMin,
                                heightRemapMax: heightRemapMax,
                                transmission: transmission
                            )
                        }

                        let visibilityOverride: Bool? = nil // TODO: track visibility if needed

                        let entityName = getEntityName(entityId: childId)

                        let override = AssetOverrideData(
                            nodePath: derivedComp.nodePath,
                            transform: transformOverride,
                            material: materialOverride,
                            visibility: visibilityOverride,
                            name: entityName,
                            pickParticipation: scene.get(component: PickInteractionComponent.self, for: childId)?.participatesInPicking,
                            pickHitRepresentationMode: scene.get(component: PickInteractionComponent.self, for: childId)?.hitRepresentationMode.rawValue,
                            hasStaticBatchComponent: hasComponent(entityId: childId, componentType: StaticBatchComponent.self)
                        )
                        overrides.append(override)
                    }
                }
            }

            let assetInstanceReference = sceneAssetReference(kind: .model, url: assetInstanceComp.assetURL, displayName: assetInstanceComp.assetName)
            entityData.assetInstance = AssetInstanceData(
                assetURL: legacyAssetURL(for: assetInstanceComp.assetURL, reference: assetInstanceReference),
                asset: assetInstanceReference,
                assetName: assetInstanceComp.assetName,
                importMode: assetInstanceComp.importMode,
                rootPrimPath: assetInstanceComp.rootPrimPath,
                overrides: overrides
            )

            Logger.log(message: "[SceneSerializer] Asset instance '\(entityData.name)' serialized with \(overrides.count) overrides")
        }

        sceneData.entities.append(entityData)
    }

    // Persist the HDR choice and environment toggles independently. IBL and
    // environment rendering are separate controls in the editor.
    if applyIBL || renderEnvironment || hdrURL.isEmpty == false {
        var validatedHDR: String? = hdrURL
        var shouldApplyIBL = applyIBL

        if hdrURL.isEmpty == false {
            // Resolve through the same search LoadingSystem/generateHDR already use
            // (assetBasePath/HDR, app bundle, engine bundle) rather than only checking
            // assetBasePath/HDR directly. The active HDR may legitimately be one of the
            // engine's built-in defaults (e.g. teatro_massimo_2k.hdr), which lives in the
            // engine's resource bundle, not the project's asset folder -- checking only
            // assetBasePath/HDR falsely reported those as "not found" and disabled IBL.
            let nsName = hdrURL as NSString
            let providedExtension = nsName.pathExtension
            let candidates: [(base: String, ext: String)] = providedExtension.isEmpty
                ? ["hdr", "exr", "png"].map { (hdrURL, $0) }
                : [(nsName.deletingPathExtension, providedExtension)]

            let hdrExists = candidates.contains { candidate in
                LoadingSystem.shared.resourceURL(forResource: candidate.base, withExtension: candidate.ext, subResource: nil) != nil
            }

            if !hdrExists {
                Logger.logWarning(message: "[SceneSerializer] HDR file not found in assets: \(hdrURL), disabling IBL")
                validatedHDR = nil
                shouldApplyIBL = false
            }
        }

        if shouldApplyIBL || renderEnvironment || validatedHDR != nil {
            sceneData.environment = EnvironmentData(
                applyIBL: shouldApplyIBL,
                renderEnvironment: renderEnvironment,
                hdr: validatedHDR,
                ambientIntensity: ambientIntensity
            )
        }
    }

    // Load post-process data
    sceneData.toneMapping = ToneMappingData(
        toneMapOperator: ToneMappingParams.shared.toneMapOperator,
        gamma: ToneMappingParams.shared.gamma
    )

    sceneData.tonemapOperator = TonemapParams.shared.operator
    if let source = ColorGradeLUTParams.shared.source {
        sceneData.colorGradeLUTFilename = source.filename
        sceneData.colorGradeLUTExtension = source.extension
    }

    sceneData.colorCorrection = ColorCorrectionData(
        lift: ColorCorrectionParams.shared.lift,
        gamma: ColorCorrectionParams.shared.gamma,
        gain: ColorCorrectionParams.shared.gain,
        enabled: ColorCorrectionParams.shared.enabled
    )

    sceneData.colorGrading = ColorGradingData(
        brightness: ColorGradingParams.shared.brightness,
        contrast: ColorGradingParams.shared.contrast,
        saturation: ColorGradingParams.shared.saturation,
        exposure: ColorGradingParams.shared.exposure,
        temperature: ColorGradingParams.shared.temperature,
        tint: ColorGradingParams.shared.tint,
        enabled: ColorGradingParams.shared.enabled
    )

    sceneData.bloom = BloomThresholdData(threshold: BloomThresholdParams.shared.threshold, intensity: BloomThresholdParams.shared.intensity, enabled: BloomThresholdParams.shared.enabled)

    sceneData.vignette = VignetteData(intensity: VignetteParams.shared.intensity, radius: VignetteParams.shared.radius, softness: VignetteParams.shared.softness, center: VignetteParams.shared.center, enabled: VignetteParams.shared.enabled)

    sceneData.chromaticAberration = ChromaticAberrationData(intensity: ChromaticAberrationParams.shared.intensity, center: ChromaticAberrationParams.shared.center, enabled: ChromaticAberrationParams.shared.enabled)

    sceneData.depthOfField = DepthOfFieldData(focusDistance: DepthOfFieldParams.shared.focusDistance, focusRange: DepthOfFieldParams.shared.focusRange, maxBlur: DepthOfFieldParams.shared.maxBlur, enabled: DepthOfFieldParams.shared.enabled)

    sceneData.ssao = SSAOData(radius: SSAOParams.shared.radius, bias: SSAOParams.shared.bias, intensity: SSAOParams.shared.intensity, enabled: SSAOParams.shared.enabled)

    let antiAliasingModeData: AntiAliasingModeData
    switch antiAliasingMode {
    case .none:
        antiAliasingModeData = .none
    case .fxaa:
        antiAliasingModeData = .fxaa
    case .smaa:
        antiAliasingModeData = .smaa
    case .msaa:
        antiAliasingModeData = .msaa
    case .taa:
        antiAliasingModeData = .taa
    case .msaaTaa:
        antiAliasingModeData = .msaaTaa
    }
    sceneData.antiAliasing = AntiAliasingData(
        mode: antiAliasingModeData,
        fxaa: FXAAData(
            subpixelQuality: FXAAParams.shared.subpixelQuality,
            edgeThreshold: FXAAParams.shared.edgeThreshold,
            edgeThresholdMin: FXAAParams.shared.edgeThresholdMin
        ),
        smaa: SMAAData(edgeThreshold: SMAAParams.shared.edgeThreshold)
    )

    if let activeProfile = TextureStreamingSystem.shared.activeProfile {
        switch activeProfile {
        case .detailed:
            sceneData.textureStreamingProfile = .detailed
        case .superdetailed:
            sceneData.textureStreamingProfile = .superdetailed
        case .archviz:
            sceneData.textureStreamingProfile = .archviz
        case .openWorld:
            sceneData.textureStreamingProfile = .openWorld
        case .balanced:
            sceneData.textureStreamingProfile = .balanced
        case .tiled:
            sceneData.textureStreamingProfile = .tiled
        }
    }

    // Intentionally not persisting `assetBasePath`: it's an absolute, machine-specific
    // filesystem path. Baking it into the scene file breaks portability when the project
    // (and its .untoldscene files) is shared or checked into version control. Consumers
    // should establish assetBasePath themselves (e.g. via setupAssetPaths()).

    return sceneData
}

public func loadGameScene(from url: URL) -> SceneData? {
    // Ensure it's a file URL
    guard url.isFileURL else {
        Logger.log(message: "Invalid URL: must be a file URL")
        return nil
    }

    // Check if file exists and is readable
    guard FileManager.default.isReadableFile(atPath: url.path) else {
        Logger.log(message: "File not accesible or doesn't exist: \(url.path)")
        return nil
    }

    do {
        let data = try Data(contentsOf: url)
        let scene = try JSONDecoder().decode(SceneData.self, from: data)
        Logger.log(message: "Scene loaded from \(url.path)")
        return scene
    } catch {
        Logger.log(message: "Failed to load scene: \(error)")
        return nil
    }
}

public enum MeshLoadingMode: Sendable {
    case asyncDefault
    case sync
}

/// Tracks async loading operations during scene deserialization
private struct VoidCompletionBox: @unchecked Sendable {
    let callback: () -> Void

    func call() {
        if Thread.isMainThread {
            callback()
            return
        }
        Task { @MainActor in
            callback()
        }
    }
}

private final class AsyncLoadTracker: @unchecked Sendable {
    private var pendingLoads = 0
    private var completedLoads = 0
    private var didFinishRegistration = false
    private var didCallCompletion = false
    private let lock = NSLock()
    var completion: VoidCompletionBox?

    /// Register a new async operation
    func registerLoad() {
        lock.lock()
        pendingLoads += 1
        lock.unlock()
    }

    /// Mark an async operation as complete
    func completeLoad() {
        lock.lock()
        completedLoads += 1
        let callback = completionIfReadyLocked()
        lock.unlock()

        dispatchCompletion(callback)
    }

    /// Marks registration as complete and resolves completion if all async work is done.
    func finishRegistration() {
        lock.lock()
        didFinishRegistration = true
        let callback = completionIfReadyLocked()
        lock.unlock()

        dispatchCompletion(callback)
    }

    private func completionIfReadyLocked() -> VoidCompletionBox? {
        guard didFinishRegistration, didCallCompletion == false else {
            return nil
        }

        guard completedLoads >= pendingLoads else {
            return nil
        }

        didCallCompletion = true
        return completion
    }

    private func dispatchCompletion(_ callback: VoidCompletionBox?) {
        callback?.call()
    }
}

/// Runs a batch of async load-starter closures through a bounded concurrency window
/// instead of firing all of them at once. Mirrors `PackLoadDispatcher`
/// (RegistrationSystem.swift): `setEntityMeshAsync`'s Task body eventually takes
/// `withWorldMutationGate`'s thread-blocking lock, and firing dozens of these
/// simultaneously -- one per scene entity, as `deserializeScene` used to -- can park
/// every thread in Swift's cooperative pool on that lock with none free to run the
/// continuation that would release it. That's a genuine deadlock, reproducible with
/// plain `setEntityMeshAsync` calls in a tight loop regardless of where they come
/// from, and it's exactly what a multi-dozen-entity scene load hit here.
private final class BoundedAsyncLoadDispatcher: @unchecked Sendable {
    private let lock = NSLock()
    private let starters: [(@escaping (Bool) -> Void) -> Void]
    private let onAllComplete: (() -> Void)?
    private var nextIndex = 0
    private var remaining: Int

    /// See `scaledMaxConcurrentLoads` (AssetLoadingState.swift) for why this scales with
    /// the device's core count instead of a flat constant.
    private static let maxConcurrentLoads = scaledMaxConcurrentLoads(processorCount: ProcessInfo.processInfo.activeProcessorCount)

    init(starters: [(@escaping (Bool) -> Void) -> Void], onAllComplete: (() -> Void)? = nil) {
        self.starters = starters
        self.onAllComplete = onAllComplete
        remaining = starters.count
    }

    func start() {
        guard starters.isEmpty == false else {
            onAllComplete?()
            return
        }
        let initialCount = min(Self.maxConcurrentLoads, starters.count)
        for _ in 0 ..< initialCount {
            startNext()
        }
    }

    private func startNext() {
        lock.lock()
        let index = nextIndex
        guard index < starters.count else {
            lock.unlock()
            return
        }
        nextIndex += 1
        lock.unlock()

        let starter = starters[index]
        starter { [self] _ in
            recordCompletionAndAdvance()
        }
    }

    private func recordCompletionAndAdvance() {
        lock.lock()
        remaining -= 1
        let isDone = remaining <= 0
        lock.unlock()

        if isDone {
            onAllComplete?()
        } else {
            startNext()
        }
    }
}

public func deserializeScene(
    sceneData: SceneData,
    meshLoadingMode: MeshLoadingMode = .asyncDefault,
    onGaussianEntityRestored: ((EntityID, GaussianSceneRestoreInfo) -> Void)? = nil,
    completion: (() -> Void)? = nil
) {
    var uuidToEntityMap: [UUID: EntityID] = [:]

    // Shared across every asset-instance load in this scene, so repeated placements of
    // the same .untold file parse and build their GPU meshes once instead of once per entity.
    let sceneLoadBuilds = UntoldBuildCache()

    // Track async loading operations for completion callback
    let loadTracker = AsyncLoadTracker()
    loadTracker.completion = VoidCompletionBox(callback: {
        // Finalize static-batch membership for authored entities after all async imports finish.
        // This preserves explicit opt-outs (entity flag not true) even if an ancestor marked
        // static re-applied recursive tagging during mesh restoration.
        withWorldMutationGate {
            for sceneDataEntity in sceneData.entities {
                guard let entityId = uuidToEntityMap[sceneDataEntity.uuid] else { continue }
                if sceneDataEntity.hasStaticBatchComponent != true {
                    removeEntityStaticBatch(entityId: entityId)
                }
            }
        }
        completion?()
    })

    SceneAuthoredSourceStore.shared.clear()
    ColorLUTParams.shared.clear()
    if let filename = sceneData.colorGradeLUTFilename {
        setColorGradeLUT(filename: filename, withExtension: sceneData.colorGradeLUTExtension ?? "cube")
    } else {
        ColorGradeLUTParams.shared.clear()
    }

    if let tonemapOperator = sceneData.tonemapOperator {
        TonemapParams.shared.operator = tonemapOperator
    }

    if let env = sceneData.environment {
        applyIBL = env.applyIBL ?? false
        renderEnvironment = env.renderEnvironment ?? false
        ambientIntensity = env.ambientIntensity ?? 0.4

        if let hdr = env.hdr, !hdr.isEmpty {
            hdrURL = hdr
            // generateHDR (behind .asset) is a synchronous, multi-second-on-weaker-GPUs
            // regen (see GH #1444) -- only pay it when this scene actually uses the result.
            // hdrURL is still recorded either way so the Inspector/an authored scene file
            // round-trips the filename even when it's currently unused; toggling applyIBL/
            // renderEnvironment on later still requires an explicit setRendering(.environment
            // (.asset(...))) call to (re)generate, same as the documented runtime-toggle API.
            if applyIBL || renderEnvironment {
                setRendering(.environment(.asset(hdr)))
            }
        } else {
            hdrURL = ""
            hdrDirectoryURL = nil
        }
    } else {
        applyIBL = false
        renderEnvironment = false
        ambientIntensity = 0.4
        hdrURL = ""
        hdrDirectoryURL = nil
    }

    if let colorGrading = sceneData.colorGrading {
        ColorGradingParams.shared.brightness = colorGrading.brightness
        ColorGradingParams.shared.contrast = colorGrading.contrast
        ColorGradingParams.shared.saturation = colorGrading.saturation
        ColorGradingParams.shared.exposure = colorGrading.exposure
        ColorGradingParams.shared.temperature = colorGrading.temperature
        ColorGradingParams.shared.tint = colorGrading.tint
        if let enabled = colorGrading.enabled {
            ColorGradingParams.shared.enabled = enabled
        }
    }

    if let colorCorrection = sceneData.colorCorrection {
        ColorCorrectionParams.shared.lift = colorCorrection.lift
        ColorCorrectionParams.shared.gamma = colorCorrection.gamma
        ColorCorrectionParams.shared.gain = colorCorrection.gain
        if let enabled = colorCorrection.enabled {
            ColorCorrectionParams.shared.enabled = enabled
        }
    }

    if let bloomThreshold = sceneData.bloom {
        BloomThresholdParams.shared.intensity = bloomThreshold.intensity
        BloomThresholdParams.shared.threshold = bloomThreshold.threshold
        if let enabled = bloomThreshold.enabled {
            BloomThresholdParams.shared.enabled = enabled
        }
    }

    if let vignette = sceneData.vignette {
        VignetteParams.shared.intensity = vignette.intensity
        VignetteParams.shared.radius = vignette.radius
        VignetteParams.shared.softness = vignette.softness
        VignetteParams.shared.center = vignette.center
        if let enabled = vignette.enabled {
            VignetteParams.shared.enabled = enabled
        }
    }

    if let chromaticAberration = sceneData.chromaticAberration {
        ChromaticAberrationParams.shared.intensity = chromaticAberration.intensity
        ChromaticAberrationParams.shared.center = chromaticAberration.center
        if let enabled = chromaticAberration.enabled {
            ChromaticAberrationParams.shared.enabled = enabled
        }
    }

    if let depthOfField = sceneData.depthOfField {
        DepthOfFieldParams.shared.focusDistance = depthOfField.focusDistance
        DepthOfFieldParams.shared.focusRange = depthOfField.focusRange
        DepthOfFieldParams.shared.maxBlur = depthOfField.maxBlur
        if let enabled = depthOfField.enabled {
            DepthOfFieldParams.shared.enabled = enabled
        }
    }

    if let ssao = sceneData.ssao {
        SSAOParams.shared.radius = ssao.radius
        SSAOParams.shared.intensity = ssao.intensity
        SSAOParams.shared.bias = ssao.bias
        if let enabled = ssao.enabled {
            SSAOParams.shared.enabled = enabled
        }
    }

    if let antiAliasing = sceneData.antiAliasing {
        switch antiAliasing.mode {
        case .none:
            antiAliasingMode = .none
        case .fxaa:
            antiAliasingMode = .fxaa
        case .smaa:
            antiAliasingMode = .smaa
        case .msaa:
            antiAliasingMode = .msaa
        case .taa:
            antiAliasingMode = .taa
        case .msaaTaa:
            antiAliasingMode = .msaaTaa
        }

        FXAAParams.shared.subpixelQuality = antiAliasing.fxaa.subpixelQuality
        FXAAParams.shared.edgeThreshold = antiAliasing.fxaa.edgeThreshold
        FXAAParams.shared.edgeThresholdMin = antiAliasing.fxaa.edgeThresholdMin
        SMAAParams.shared.edgeThreshold = antiAliasing.smaa.edgeThreshold
    }

    if let textureStreamingProfile = sceneData.textureStreamingProfile {
        let profile: TextureStreamingSystem.Profile
        switch textureStreamingProfile {
        case .detailed:
            profile = .detailed
        case .superdetailed:
            profile = .superdetailed
        case .archviz:
            profile = .archviz
        case .openWorld:
            profile = .openWorld
        case .balanced:
            profile = .balanced
        case .tiled:
            profile = .tiled
        }
        // Applied before entities below start streaming in so the restored profile's
        // radii/tiers are in effect from the first texture load, not just future updates.
        TextureStreamingSystem.shared.apply(profile)
    }

    // Mesh loads discovered below are queued here rather than fired immediately --
    // see BoundedAsyncLoadDispatcher for why an unbounded burst of setEntityMeshAsync
    // calls (one per entity) can deadlock Swift's cooperative thread pool.
    var pendingMeshLoads: [(@escaping (Bool) -> Void) -> Void] = []

    withWorldMutationGate {
        for sourceEntityData in sceneData.entities {
            var sceneDataEntity = sourceEntityData
            let entityId = createEntity()

            uuidToEntityMap[sceneDataEntity.uuid] = entityId

            setEntityName(entityId: entityId, name: sceneDataEntity.name)
            if let pickParticipation = sceneDataEntity.pickParticipation {
                setEntityPickParticipation(entityId: entityId, enabled: pickParticipation)
            }
            if let pickHitRepresentationMode = sceneDataEntity.pickHitRepresentationMode,
               let mode = PickHitRepresentationMode(rawValue: pickHitRepresentationMode)
            {
                setEntityPickHitRepresentationMode(entityId: entityId, mode: mode)
            }

            if let assetReference = sceneDataEntity.asset {
                switch assetReference.kind {
                case .model, .procedural:
                    if let resolvedURL = resolvedSceneAssetURL(assetReference) {
                        sceneDataEntity.assetURL = resolvedURL
                        sceneDataEntity.hasRenderingComponent = assetReference.kind == .model || assetReference.kind == .procedural
                        if sceneDataEntity.assetName.isEmpty {
                            sceneDataEntity.assetName = assetReference.displayName ?? resolvedURL.deletingPathExtension().lastPathComponent
                        }
                    }
                case .streamModel:
                    if let manifestURL = resolvedSceneAssetURL(assetReference) {
                        let entityName = sceneDataEntity.name
                        loadTracker.registerLoad()
                        setEntityStreamScene(entityId: entityId, url: manifestURL) { success in
                            if success {
                                Logger.log(message: "✅ Stream model loaded for \(entityName)")
                            } else {
                                Logger.logWarning(message: "❌ Stream model failed for \(entityName)")
                            }
                            loadTracker.completeLoad()
                        }
                    }
                case .animation:
                    break
                }
            }

            // Check for new Asset Instance system
            if let assetInstance = sceneDataEntity.assetInstance {
                // New asset instance workflow
                let assetURL = assetInstance.asset.flatMap { resolvedSceneAssetURL($0) } ?? assetInstance.assetURL
                let filename = resourceNameForLoading(from: assetURL)
                let withExtension = assetURL.pathExtension
                // Re-derive the pack-driven LOD chain for this placement, if any (see
                // packLODChain's doc comment -- a saved scene never keeps a link to the
                // .untoldpack that originally placed this model).
                let placementScale = simd_reduce_max(simd_abs(sceneDataEntity.scale))
                let lodChain = packLODChain(forModelAt: assetURL, placementScale: placementScale)

                switch meshLoadingMode {
                case .sync:
                    loadTracker.registerLoad()
                    pendingMeshLoads.append { loadDone in
                        loadEntityMeshAsync(entityId: entityId, filename: filename, withExtension: withExtension, assetName: nil, streamingPolicy: .immediate, blockRenderLoop: true, sharedBuilds: sceneLoadBuilds, lodChain: lodChain) { success in
                            applyDeserializedLocalTransform(entityId: entityId, entityData: sceneDataEntity)
                            applyDeserializedRenderProperties(entityId: entityId, entityData: sceneDataEntity)
                            if success {
                                if sceneDataEntity.hasStaticBatchComponent == true {
                                    setEntityStaticBatchComponent(entityId: entityId)
                                }
                                applyAssetInstanceOverrides(entityId: entityId, overrides: assetInstance.overrides)
                                if sceneDataEntity.hasAnimationComponent == true {
                                    applyDeserializedAnimations(entityId: entityId, entityData: sceneDataEntity)
                                }
                            }
                            loadTracker.completeLoad()
                            loadDone(success)
                        }
                    }
                case .asyncDefault:
                    loadTracker.registerLoad()
                    pendingMeshLoads.append { loadDone in
                        loadEntityMeshAsync(entityId: entityId, filename: filename, withExtension: withExtension, assetName: nil, streamingPolicy: .immediate, blockRenderLoop: true, sharedBuilds: sceneLoadBuilds, lodChain: lodChain) { success in
                            applyDeserializedLocalTransform(entityId: entityId, entityData: sceneDataEntity)
                            applyDeserializedRenderProperties(entityId: entityId, entityData: sceneDataEntity)
                            if success {
                                Logger.log(message: "✅ Asset instance '\(sceneDataEntity.name)' loaded")
                                // Restore Static Batch Component (meshes now loaded)
                                if sceneDataEntity.hasStaticBatchComponent == true {
                                    setEntityStaticBatchComponent(entityId: entityId)
                                }
                                // Apply overrides after async import completes (must run after static restore so
                                // per-node static opt-outs can remove static from selected children).
                                applyAssetInstanceOverrides(entityId: entityId, overrides: assetInstance.overrides)

                                // Setup animations (skeleton is now available)
                                if sceneDataEntity.hasAnimationComponent == true {
                                    applyDeserializedAnimations(entityId: entityId, entityData: sceneDataEntity)
                                }
                            } else {
                                Logger.logWarning(message: "❌ Asset instance '\(sceneDataEntity.name)' failed to load")
                            }
                            loadTracker.completeLoad()
                            loadDone(success)
                        }
                    }
                }
            } else if sceneDataEntity.hasRenderingComponent == true {
                // Legacy rendering component workflow (backward compatibility)
                let filename = resourceNameForLoading(from: sceneDataEntity.assetURL)
                let withExtension = sceneDataEntity.assetURL.pathExtension
                let isProcedural = isProceduralAssetURL(sceneDataEntity.assetURL)
                switch meshLoadingMode {
                case .sync:
                    if isProcedural {
                        let meshes = createProceduralMeshes(assetName: sceneDataEntity.assetName)
                        setEntityMeshDirect(entityId: entityId, meshes: meshes, assetName: sceneDataEntity.assetName)
                        applyDeserializedLocalTransform(entityId: entityId, entityData: sceneDataEntity)
                        applyDeserializedRenderProperties(entityId: entityId, entityData: sceneDataEntity)
                        applyDeserializedMaterialData(entityId: entityId, entityData: sceneDataEntity)

                        // Restore Static Batch Component (procedural mesh already loaded)
                        if sceneDataEntity.hasStaticBatchComponent == true {
                            setEntityStaticBatchComponent(entityId: entityId)
                        }
                    } else {
                        loadTracker.registerLoad()
                        pendingMeshLoads.append { loadDone in
                            setEntityMeshAsync(entityId: entityId, filename: filename, withExtension: withExtension, assetName: sceneDataEntity.assetName) { success in
                                applyDeserializedLocalTransform(entityId: entityId, entityData: sceneDataEntity)
                                applyDeserializedRenderProperties(entityId: entityId, entityData: sceneDataEntity)
                                if success {
                                    applyDeserializedMaterialData(entityId: entityId, entityData: sceneDataEntity)
                                    if sceneDataEntity.hasStaticBatchComponent == true {
                                        setEntityStaticBatchComponent(entityId: entityId)
                                    }
                                    if sceneDataEntity.hasAnimationComponent == true {
                                        applyDeserializedAnimations(entityId: entityId, entityData: sceneDataEntity)
                                    }
                                }
                                loadTracker.completeLoad()
                                loadDone(success)
                            }
                        }
                    }
                case .asyncDefault:
                    if isProcedural {
                        let meshes = createProceduralMeshes(assetName: sceneDataEntity.assetName)
                        setEntityMeshDirect(entityId: entityId, meshes: meshes, assetName: sceneDataEntity.assetName)
                        applyDeserializedLocalTransform(entityId: entityId, entityData: sceneDataEntity)
                        applyDeserializedRenderProperties(entityId: entityId, entityData: sceneDataEntity)
                        applyDeserializedMaterialData(entityId: entityId, entityData: sceneDataEntity)

                        // Restore Static Batch Component (procedural mesh already loaded)
                        if sceneDataEntity.hasStaticBatchComponent == true {
                            setEntityStaticBatchComponent(entityId: entityId)
                        }
                    } else {
                        let fallbackLabel = withExtension.isEmpty ? filename : "\(filename).\(withExtension)"
                        let meshLabel = sceneDataEntity.name.isEmpty ? fallbackLabel : sceneDataEntity.name
                        loadTracker.registerLoad()
                        pendingMeshLoads.append { loadDone in
                            setEntityMeshAsync(entityId: entityId, filename: filename, withExtension: withExtension, assetName: sceneDataEntity.assetName) { success in
                                applyDeserializedLocalTransform(entityId: entityId, entityData: sceneDataEntity)
                                applyDeserializedRenderProperties(entityId: entityId, entityData: sceneDataEntity)
                                if success {
                                    Logger.log(message: "✅ Mesh loaded for \(meshLabel)")

                                    applyDeserializedMaterialData(entityId: entityId, entityData: sceneDataEntity)

                                    // Restore Static Batch Component (mesh now loaded)
                                    if sceneDataEntity.hasStaticBatchComponent == true {
                                        setEntityStaticBatchComponent(entityId: entityId)
                                    }

                                    // Setup animations (skeleton is now available)
                                    if sceneDataEntity.hasAnimationComponent == true {
                                        applyDeserializedAnimations(entityId: entityId, entityData: sceneDataEntity)
                                    }
                                } else {
                                    Logger.logWarning(message: "❌ Mesh failed for \(meshLabel)")
                                }
                                loadTracker.completeLoad()
                                loadDone(success)
                            }
                        }
                    }
                }
            }

            // Animation setup is now handled inside mesh loading completion handlers
            // (for asset instances and rendering components) to ensure skeleton component is available.
            // For entities without meshes (cameras, lights, empty parents), animations wouldn't apply anyway
            // since they require a skeleton, which comes from mesh loading.
            //
            // Note: For multi-mesh assets, the skeleton is on child entities, not the parent.
            // If sceneDataEntity has hasAnimationComponent but is a multi-mesh parent, the animations
            // should actually be applied to the specific child entity that has the skeleton.

            if sceneDataEntity.hasKineticComponent == true {
                setEntityKinetics(entityId: entityId)

                guard let physicsComponent = scene.get(component: PhysicsComponents.self, for: entityId) else {
                    handleError(.noPhysicsComponent)
                    continue
                }

                physicsComponent.mass = sceneDataEntity.mass
            }

            if sceneDataEntity.hasDirLightComponent == true {
                if let light = sceneDataEntity.lightData {
                    let color: simd_float3 = light.color
                    let intensity: Float = light.intensity

                    createDirLight(entityId: entityId)
                    // createDirLight() only activates a light if activeDirectionalLight is nil.
                    // Callers that clear the scene (destroyAllEntities()) right before
                    // deserializing only mark the previous entities for deferred destruction —
                    // the pointer isn't nulled until finalizePendingDestroys() runs on a later
                    // frame — so this can silently see a stale non-nil pointer and skip
                    // activation. A scene file that declares a directional light should always
                    // become the active one when loaded, so force it explicitly.
                    setDirectionalLight(.active(entityId))

                    guard let lightComponent = scene.get(component: LightComponent.self, for: entityId) else {
                        handleError(.noLightComponent)
                        continue
                    }

                    lightComponent.color = color
                    lightComponent.intensity = intensity
                    lightComponent.usesRadiometricUnits = light.usesRadiometricUnits ?? false
                    scene.get(component: DirectionalLightComponent.self, for: entityId)?.castsShadow = light.castsShadow ?? true

                    guard scene.get(component: RenderComponent.self, for: entityId) != nil else {
                        handleError(.noRenderComponent)
                        continue
                    }

                    applyDeserializedLocalTransform(entityId: entityId, entityData: sceneDataEntity)
                    applyDeserializedRenderProperties(entityId: entityId, entityData: sceneDataEntity)

                    if let materialData = sceneDataEntity.materialData {
                        let emmissiveValue: simd_float3 = materialData.emissiveValue
                        updateMaterialEmmisive(entityId: entityId, emmissive: emmissiveValue)
                    }
                }
            }

            if sceneDataEntity.hasPointLightComponent == true {
                if let light = sceneDataEntity.lightData {
                    let color: simd_float3 = light.color
                    let radius: Float = light.radius
                    let intensity: Float = light.intensity
                    let falloff: Float = light.falloff

                    createPointLight(entityId: entityId)

                    guard let lightComponent = scene.get(component: LightComponent.self, for: entityId) else {
                        handleError(.noLightComponent)
                        continue
                    }

                    guard let pointlightComponent = scene.get(component: PointLightComponent.self, for: entityId) else {
                        handleError(.noPointLightComponent)
                        continue
                    }

                    lightComponent.color = color
                    lightComponent.intensity = intensity
                    lightComponent.usesRadiometricUnits = light.usesRadiometricUnits ?? false
                    pointlightComponent.radius = radius
                    pointlightComponent.range = max(light.range ?? 0.0, 0.0)
                    pointlightComponent.falloff = falloff
                    pointlightComponent.castsShadow = light.castsShadow ?? false

                    guard scene.get(component: RenderComponent.self, for: entityId) != nil else {
                        handleError(.noRenderComponent)
                        continue
                    }

                    applyDeserializedLocalTransform(entityId: entityId, entityData: sceneDataEntity)
                    applyDeserializedRenderProperties(entityId: entityId, entityData: sceneDataEntity)

                    if let materialData = sceneDataEntity.materialData {
                        let emmissiveValue: simd_float3 = materialData.emissiveValue
                        updateMaterialEmmisive(entityId: entityId, emmissive: emmissiveValue)
                    }
                }
            }

            if sceneDataEntity.hasSpotLightComponent == true {
                if let light = sceneDataEntity.lightData {
                    let color: simd_float3 = light.color
                    let radius: Float = light.radius
                    let intensity: Float = light.intensity
                    let falloff: Float = light.falloff
                    let coneAngle: Float = light.coneAngle

                    createSpotLight(entityId: entityId)

                    guard let lightComponent = scene.get(component: LightComponent.self, for: entityId) else {
                        handleError(.noLightComponent)
                        continue
                    }

                    guard let spotlightComponent = scene.get(component: SpotLightComponent.self, for: entityId) else {
                        handleError(.noSpotLightComponent)
                        continue
                    }

                    lightComponent.color = color
                    lightComponent.intensity = intensity
                    lightComponent.usesRadiometricUnits = light.usesRadiometricUnits ?? false
                    spotlightComponent.radius = radius
                    spotlightComponent.range = max(light.range ?? 0.0, 0.0)
                    spotlightComponent.falloff = falloff
                    spotlightComponent.coneAngle = coneAngle
                    spotlightComponent.castsShadow = light.castsShadow ?? false

                    guard scene.get(component: RenderComponent.self, for: entityId) != nil else {
                        handleError(.noRenderComponent)
                        continue
                    }

                    applyDeserializedLocalTransform(entityId: entityId, entityData: sceneDataEntity)
                    applyDeserializedRenderProperties(entityId: entityId, entityData: sceneDataEntity)

                    if let materialData = sceneDataEntity.materialData {
                        let emmissiveValue: simd_float3 = materialData.emissiveValue
                        updateMaterialEmmisive(entityId: entityId, emmissive: emmissiveValue)
                    }
                }
            }

            if sceneDataEntity.hasAreaLightComponent == true {
                if let light = sceneDataEntity.lightData {
                    let color: simd_float3 = light.color
                    let intensity: Float = light.intensity
                    let forward = light.forward
                    let right = light.right
                    let up = light.up
                    let bounds = light.bounds
                    let twoSided = light.twoSided

                    createAreaLight(entityId: entityId)

                    guard let lightComponent = scene.get(component: LightComponent.self, for: entityId) else {
                        handleError(.noLightComponent)
                        continue
                    }

                    guard let areaLightComponent = scene.get(component: AreaLightComponent.self, for: entityId) else {
                        handleError(.noAreaLightComponent)
                        continue
                    }

                    lightComponent.color = color
                    lightComponent.intensity = intensity
                    lightComponent.usesRadiometricUnits = light.usesRadiometricUnits ?? false
                    areaLightComponent.forward = forward
                    areaLightComponent.right = right
                    areaLightComponent.up = up
                    areaLightComponent.bounds = bounds
                    areaLightComponent.twoSided = twoSided
                    areaLightComponent.range = max(light.range ?? 0.0, 0.0)
                    areaLightComponent.castsShadow = light.castsShadow ?? false

                    guard scene.get(component: RenderComponent.self, for: entityId) != nil else {
                        handleError(.noRenderComponent)
                        continue
                    }

                    applyDeserializedLocalTransform(entityId: entityId, entityData: sceneDataEntity)
                    applyDeserializedRenderProperties(entityId: entityId, entityData: sceneDataEntity)

                    if let materialData = sceneDataEntity.materialData {
                        let emmissiveValue: simd_float3 = materialData.emissiveValue
                        updateMaterialEmmisive(entityId: entityId, emmissive: emmissiveValue)
                    }
                }
            }

            if sceneDataEntity.assetInstance == nil, sceneDataEntity.hasRenderingComponent != true {
                applyDeserializedLocalTransform(entityId: entityId, entityData: sceneDataEntity)
                applyDeserializedRenderProperties(entityId: entityId, entityData: sceneDataEntity)
            }

            applyDeserializedText(entityId: entityId, entityData: sceneDataEntity)
            applyDeserializedImage(entityId: entityId, entityData: sceneDataEntity)

            if let gaussianData = sceneDataEntity.gaussianData {
                // Progressive/streaming sources register synchronously inline here, same as
                // before. A resident single-file source is the one genuinely blocking case
                // (GH #1443) -- restoreGaussianSceneData hands that back as a deferred load
                // instead, which is queued into pendingMeshLoads (like the mesh/LOD loads
                // above) and drained by the same bounded dispatcher once the gate below is
                // released, so it doesn't block this loop's thread on parse/GPU upload.
                if let deferredSingleLoad = restoreGaussianSceneData(
                    gaussianData,
                    entityId: entityId,
                    onGaussianEntityRestored: onGaussianEntityRestored
                ) {
                    loadTracker.registerLoad()
                    pendingMeshLoads.append { loadDone in
                        setEntityGaussianAsync(
                            entityId: entityId,
                            filename: deferredSingleLoad.filename,
                            withExtension: deferredSingleLoad.withExtension
                        ) { success in
                            onGaussianEntityRestored?(entityId, restoreInfo(from: gaussianData))
                            loadTracker.completeLoad()
                            loadDone(success)
                        }
                    }
                }
            }

            if sceneDataEntity.hasCameraComponent == true {
                if let camera = sceneDataEntity.cameraData {
                    let eye = camera.eye
                    let target = camera.target
                    let up = camera.up

                    createGameCamera(entityId: entityId)

                    guard let cameraComponent = scene.get(component: CameraComponent.self, for: entityId) else {
                        handleError(.noGameCamera)
                        continue
                    }

                    cameraComponent.eye = eye
                    cameraComponent.target = target
                    cameraComponent.up = up

                    cameraLookAt(entityId: entityId, eye: eye, target: target, up: up)
                }
            }

            // LOD Component
            if sceneDataEntity.hasLODComponent == true {
                if let lodData = sceneDataEntity.lodData {
                    switch meshLoadingMode {
                    case .sync:
                        // Synchronous LOD loading not yet implemented
                        Logger.logWarning(message: "[SceneSerializer] Synchronous LOD loading not supported, skipping LOD for '\(sceneDataEntity.name)'")
                    case .asyncDefault:
                        // Register LOD component first
                        setEntityLodComponent(entityId: entityId)

                        // Track completion
                        let lodLoadCountLock = NSLock()
                        var loadedCount = 0
                        let totalLevels = lodData.lodLevels.count

                        // Load each LOD level using the granular API
                        for (index, lodLevelData) in lodData.lodLevels.enumerated() {
                            let url = lodLevelData.url
                            let filename = resourceNameForLoading(from: url)
                            let ext = url.pathExtension
                            let maxDistance = lodLevelData.maxDistance

                            loadTracker.registerLoad()
                            // Deferred into pendingMeshLoads (like the base-mesh loads below) and
                            // drained by the same bounded dispatcher: a scene with many LOD
                            // entities used to fire every level's addLODLevel Task at once here,
                            // which is the same thread-pool-exhaustion hazard PackLoadDispatcher
                            // and BoundedAsyncLoadDispatcher exist to avoid elsewhere.
                            pendingMeshLoads.append { loadDone in
                                addLODLevel(
                                    entityId: entityId,
                                    lodIndex: index,
                                    fileName: filename,
                                    withExtension: ext,
                                    maxDistance: maxDistance,
                                    sharedBuilds: sceneLoadBuilds
                                ) { success in
                                    if success {
                                        var finishedAllLevels = false
                                        lodLoadCountLock.lock()
                                        loadedCount += 1
                                        finishedAllLevels = loadedCount == totalLevels
                                        lodLoadCountLock.unlock()

                                        // When all levels are loaded, restore LOD settings.
                                        if finishedAllLevels {
                                            Logger.log(message: "✅ LOD loaded for '\(sceneDataEntity.name)' with \(totalLevels) levels")
                                            withWorldMutationGate {
                                                if let lodComponent = scene.get(component: LODComponent.self, for: entityId) {
                                                    lodComponent.currentLOD = lodData.currentLOD
                                                    lodComponent.fadeTransition = lodData.fadeTransition
                                                    lodComponent.transitionDuration = lodData.transitionDuration
                                                    lodComponent.selectsByScreenSize = lodData.selectsByScreenSize ?? false
                                                    lodComponent.screenSizeRadius = lodData.screenSizeRadius ?? 0
                                                    lodComponent.levelsShareMaterials = lodData.levelsShareMaterials ?? false
                                                }
                                            }
                                        }
                                    } else {
                                        Logger.logWarning(message: "⚠️ Failed to load LOD level \(index) for '\(sceneDataEntity.name)'")
                                    }
                                    loadTracker.completeLoad()
                                    loadDone(success)
                                }
                            }
                        }
                    }
                }
            }

            // Static Batch Component is now restored inside mesh loading completion handlers
            // (moved there to ensure RenderComponent exists before adding StaticBatchComponent)

            // Geometry Streaming Component
            if sceneDataEntity.hasStreamingComponent == true {
                if let streamingData = sceneDataEntity.streamingData {
                    // Register streaming component
                    registerComponent(entityId: entityId, componentType: StreamingComponent.self)

                    if let streamingComponent = scene.get(component: StreamingComponent.self, for: entityId) {
                        streamingComponent.streamingRadius = streamingData.streamingRadius
                        streamingComponent.unloadRadius = streamingData.unloadRadius
                        streamingComponent.priority = streamingData.priority
                        streamingComponent.assetFilename = streamingData.assetFilename
                        streamingComponent.assetExtension = streamingData.assetExtension
                        streamingComponent.assetName = streamingData.assetName
                        streamingComponent.state = MeshStreamingState.unloaded

                        Logger.log(message: "✅ Streaming component restored for '\(sceneDataEntity.name)'")
                    } else {
                        Logger.logWarning(message: "⚠️ Failed to restore streaming component for '\(sceneDataEntity.name)'")
                    }
                }
            }

            // custom components
            if let customComponents = sceneDataEntity.customComponents {
                for (typeName, jsonData) in customComponents {
                    if let deserializeFunc = customComponentDecoderMap[typeName] {
                        deserializeFunc(entityId, jsonData)
                    }
                }
            }
        }

        // secon pass: rebuild hierarchy
        for sceneDataEntity in sceneData.entities {
            guard let childId = uuidToEntityMap[sceneDataEntity.uuid],
                  let parentUUID = sceneDataEntity.parentUUID,
                  let parentId = uuidToEntityMap[parentUUID]
            else {
                continue
            }

            setParent(childId: childId, parentId: parentId)
        }
    }

    // Fire the queued mesh loads now that entity creation/hierarchy setup is done and
    // the world-mutation gate above has been released -- bounded so a scene with many
    // entities doesn't burst dozens of setEntityMeshAsync calls at once (see
    // BoundedAsyncLoadDispatcher).
    BoundedAsyncLoadDispatcher(starters: pendingMeshLoads).start()

    // Allow completion once all registrations are known and async work is finished.
    loadTracker.finishRegistration()
}

// MARK: - Scene Loading

private let untoldSceneFileExtension = "untoldscene"

private func normalizedUntoldSceneBaseName(_ sceneName: String) -> String? {
    let trimmedName = sceneName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmedName.isEmpty == false else {
        return nil
    }

    let sceneURL = URL(fileURLWithPath: trimmedName)
    let fileExtension = sceneURL.pathExtension.lowercased()
    guard fileExtension.isEmpty || fileExtension == untoldSceneFileExtension else {
        return nil
    }

    return sceneURL.deletingPathExtension().lastPathComponent
}

public func loadUntoldScene(
    named sceneName: String,
    meshLoadingMode: MeshLoadingMode = .asyncDefault,
    completion: ((Bool) -> Void)? = nil
) {
    guard let sceneBaseName = normalizedUntoldSceneBaseName(sceneName) else {
        Logger.log(message: "❌ loadUntoldScene(named:) only accepts .\(untoldSceneFileExtension) scene files or names without an extension. Received: \(sceneName)")
        completion?(false)
        return
    }

    guard let gameDataURL = assetBasePath else {
        Logger.log(message: "❌ assetBasePath is not configured. Call setupAssetPaths() first.")
        completion?(false)
        return
    }

    let preferredSceneURL = gameDataURL
        .appendingPathComponent("Scenes", isDirectory: true)
        .appendingPathComponent(sceneBaseName)
        .appendingPathExtension(untoldSceneFileExtension)

    let sceneURL: URL?
    if FileManager.default.fileExists(atPath: preferredSceneURL.path) {
        sceneURL = preferredSceneURL
    } else {
        // SwiftPM test resources can be flattened by `.process("Resources")`; fall back
        // through the shared resolver after preserving the BuildSystem `Scenes/` priority.
        sceneURL = LoadingSystem.shared.resourceURL(forResource: sceneBaseName, withExtension: untoldSceneFileExtension)
    }

    guard let sceneURL else {
        Logger.log(message: "❌ Scene file not found: \(sceneBaseName).\(untoldSceneFileExtension)")
        completion?(false)
        return
    }

    do {
        let data = try Data(contentsOf: sceneURL)
        let sceneData = try JSONDecoder().decode(SceneData.self, from: data)

        assetBasePath = gameDataURL

        Logger.log(message: "📄 Loading Untold scene: \(sceneURL.lastPathComponent)")

        deserializeScene(sceneData: sceneData, meshLoadingMode: meshLoadingMode, completion: {
            Logger.log(message: "✅ Finished loading scene: \(sceneURL.lastPathComponent)")
            completion?(true)
        })
    } catch {
        Logger.log(message: "❌ Failed to load scene \(sceneURL.lastPathComponent): \(error.localizedDescription)")
        completion?(false)
    }
}

/// Notification posted when asset instance has finished loading and overrides have been applied
public extension Notification.Name {
    static let assetInstanceDidLoad = Notification.Name("assetInstanceDidLoad")
}

/// Apply overrides to derived asset nodes after import completes
private func applyAssetInstanceOverrides(entityId: EntityID, overrides: [AssetOverrideData]) {
    // Build nodePath -> derived entity map
    var nodePathMap: [String: EntityID] = [:]

    for childId in derivedAssetNodeIds(rootEntityId: entityId) {
        if let derivedComp = scene.get(component: DerivedAssetNodeComponent.self, for: childId) {
            nodePathMap[derivedComp.nodePath] = childId
        }
    }

    Logger.log(message: "[SceneSerializer] Applying \(overrides.count) overrides to asset instance (found \(nodePathMap.count) derived nodes)")

    var appliedCount = 0
    var failedCount = 0

    for override in overrides {
        guard let derivedEntityId = nodePathMap[override.nodePath] else {
            Logger.logWarning(message: "[SceneSerializer] Override nodePath '\(override.nodePath)' not found in asset instance")
            failedCount += 1
            continue
        }

        // Apply transform override
        if let transform = override.transform {
            if let position = transform.position {
                translateTo(entityId: derivedEntityId, position: position)
            }
            if let scale = transform.scale {
                scaleTo(entityId: derivedEntityId, scale: scale)
            }
            if let axisRotations = transform.axisOfRotations {
                applyAxisRotations(entityId: derivedEntityId, axis: axisRotations)
            }
        }

        // Apply material override
        if let material = override.material {
            if hasComponent(entityId: derivedEntityId, componentType: RenderComponent.self) {
                updateMaterialColor(entityId: derivedEntityId, color: colorFromSimd(material.baseColorValue))
                updateMaterialRoughness(entityId: derivedEntityId, roughness: material.roughnessValue)
                updateMaterialMetallic(entityId: derivedEntityId, metallic: material.metallicValue)
                updateMaterialEmmisive(entityId: derivedEntityId, emmissive: material.emissiveValue)
                if let opacity = material.opacity {
                    updateMaterialOpacity(entityId: derivedEntityId, opacity: opacity)
                }
                if let alphaCutoff = material.alphaCutoff {
                    updateMaterialAlphaCutoff(entityId: derivedEntityId, cutoff: alphaCutoff)
                }
                if let alphaModeRawValue = material.alphaMode,
                   let alphaMode = MaterialAlphaMode(rawValue: alphaModeRawValue)
                {
                    updateMaterialAlphaMode(entityId: derivedEntityId, mode: alphaMode)
                }
                if let transmission = material.transmission {
                    updateMaterialTransmission(entityId: derivedEntityId, transmission: transmission)
                }

                if let baseColorURL = material.baseColorURL {
                    updateMaterialTexture(entityId: derivedEntityId, textureType: .baseColor, path: baseColorURL)
                }
                if let roughnessURL = material.roughnessURL {
                    updateMaterialTexture(entityId: derivedEntityId, textureType: .roughness, path: roughnessURL)
                }
                if let metallicURL = material.metallicURL {
                    updateMaterialTexture(entityId: derivedEntityId, textureType: .metallic, path: metallicURL)
                }
                if let normalURL = material.normalURL {
                    updateMaterialTexture(entityId: derivedEntityId, textureType: .normal, path: normalURL)
                }

                if let stScale = material.stScale {
                    updateMaterialSTScale(entityId: derivedEntityId, stScale: stScale)
                }

                if let baseColorWrapModeRawValue = material.baseColorWrapMode,
                   let wrapMode = WrapMode(rawValue: baseColorWrapModeRawValue)
                {
                    updateTextureSampler(entityId: derivedEntityId, textureType: .baseColor, wrapMode: wrapMode)
                }

                if let roughnessWrapModeRawValue = material.roughnessWrapMode,
                   let wrapMode = WrapMode(rawValue: roughnessWrapModeRawValue)
                {
                    updateTextureSampler(entityId: derivedEntityId, textureType: .roughness, wrapMode: wrapMode)
                }

                if let metallicWrapModeRawValue = material.metallicWrapMode,
                   let wrapMode = WrapMode(rawValue: metallicWrapModeRawValue)
                {
                    updateTextureSampler(entityId: derivedEntityId, textureType: .metallic, wrapMode: wrapMode)
                }

                if let normalWrapModeRawValue = material.normalWrapMode,
                   let wrapMode = WrapMode(rawValue: normalWrapModeRawValue)
                {
                    updateTextureSampler(entityId: derivedEntityId, textureType: .normal, wrapMode: wrapMode)
                }
            }
        }

        // Apply visibility override (if supported in the future)
        if let visibility = override.visibility {
            if let renderComp = scene.get(component: RenderComponent.self, for: derivedEntityId) {
                renderComp.isVisible = visibility
            }
        }
        if let pickParticipation = override.pickParticipation {
            setEntityPickParticipation(entityId: derivedEntityId, enabled: pickParticipation)
        }
        if let pickHitRepresentationMode = override.pickHitRepresentationMode,
           let mode = PickHitRepresentationMode(rawValue: pickHitRepresentationMode)
        {
            setEntityPickHitRepresentationMode(entityId: derivedEntityId, mode: mode)
        }

        // Apply explicit static-batching override for this derived node.
        if let hasStaticBatch = override.hasStaticBatchComponent {
            if hasStaticBatch {
                // Per-node override should not recursively retag descendants.
                setEntityStaticBatch(entityId: derivedEntityId)
            } else {
                // Remove only from this derived node; don't recursively affect sibling branches.
                removeEntityStaticBatch(entityId: derivedEntityId)
            }
        }

        // apply entity name override
        if let entityName = override.name {
            setEntityName(entityId: derivedEntityId, name: entityName)
        }

        appliedCount += 1
    }

    if failedCount > 0 {
        Logger.logWarning(message: "[SceneSerializer] Failed to apply \(failedCount) overrides (nodePath not found)")
    }
    if appliedCount > 0 {
        Logger.log(message: "[SceneSerializer] Successfully applied \(appliedCount) overrides")
    }

    // Post notification to inform UI that asset instance is fully loaded
    NotificationCenter.default.post(name: .assetInstanceDidLoad, object: entityId)
}
