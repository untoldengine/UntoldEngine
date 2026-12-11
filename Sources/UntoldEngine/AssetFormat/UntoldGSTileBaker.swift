//
//  UntoldGSTileBaker.swift
//  UntoldEngine
//
//  Splits a Gaussian splat capture into a grid of small `.untoldgs` tiles at cook time, plus a
//  tile-streaming manifest the existing mesh tile-streaming decoder already understands (see
//  `TileManifest`/`TileEntry` in RegistrationSystem.swift) with one new `asset_kind` field. This
//  is the cook-time half of issue #1450: a room/building-scale capture becomes many small,
//  independently-culled, independently-budgeted Gaussian entities instead of one giant entity
//  whose whole-entity bounding-box-center distance metric breaks down once the camera is inside
//  it (see #1440's investigation).
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import simd

// MARK: - Grid assignment

/// The world-space grid cell `position` falls into, given an absolute grid origin and cell
/// size — plain `floor((position - origin) / tileSize)` per axis. Unlike `UntoldGSWriter
/// .gridChunkPlan`'s Morton-bit grid (relative to one asset's own bounding box, sized to hit a
/// target chunk count), tile cells are a fixed, absolute size shared across the whole scene, so
/// two captures tiled with the same origin/size produce coordinate-compatible tiles.
func gaussianTileCoord(for position: SIMD3<Float>, origin: SIMD3<Float>, tileSize: Float) -> SIMD3<Int32> {
    let relative = (position - origin) / tileSize
    return SIMD3<Int32>(Int32(floor(relative.x)), Int32(floor(relative.y)), Int32(floor(relative.z)))
}

/// Every tile coordinate a splat's centre, expanded by `margin` in every direction, overlaps —
/// so a splat near a tile boundary lands in its neighbour too, avoiding a seam/gap when one
/// neighbour unloads and the other doesn't. `margin <= 0` gives exactly the one coordinate
/// `gaussianTileCoord` would. Mirrors the mesh exporter's `overlapping_tile_coords`
/// (`scripts/tilestreamingpartition.py`) in spirit, not in code — splats have no AABB to clip
/// against, just a point and a margin.
func gaussianOverlappingTileCoords(for position: SIMD3<Float>, margin: Float, origin: SIMD3<Float>, tileSize: Float) -> [SIMD3<Int32>] {
    guard margin > 0 else { return [gaussianTileCoord(for: position, origin: origin, tileSize: tileSize)] }
    let marginVector = SIMD3<Float>(repeating: margin)
    let minCoord = gaussianTileCoord(for: position - marginVector, origin: origin, tileSize: tileSize)
    let maxCoord = gaussianTileCoord(for: position + marginVector, origin: origin, tileSize: tileSize)
    guard minCoord != maxCoord else { return [minCoord] }
    var coords: [SIMD3<Int32>] = []
    coords.reserveCapacity(8)
    for x in minCoord.x ... maxCoord.x {
        for y in minCoord.y ... maxCoord.y {
            for z in minCoord.z ... maxCoord.z {
                coords.append(SIMD3<Int32>(x, y, z))
            }
        }
    }
    return coords
}

/// Human-readable tile id matching the mesh manifest's `"tile_X_Y"`-style convention, extended
/// to three axes since a Gaussian capture's tiling isn't floor-plan-flat the way a building's is.
func gaussianTileId(_ coord: SIMD3<Int32>) -> String {
    "tile_\(coord.x)_\(coord.y)_\(coord.z)"
}

/// The world-space AABB of one grid cell, independent of what splats (if any) fall inside it.
func gaussianTileCellBounds(_ coord: SIMD3<Int32>, origin: SIMD3<Float>, tileSize: Float) -> (min: SIMD3<Float>, max: SIMD3<Float>) {
    let cellMin = origin + SIMD3<Float>(Float(coord.x), Float(coord.y), Float(coord.z)) * tileSize
    return (min: cellMin, max: cellMin + SIMD3<Float>(repeating: tileSize))
}

// MARK: - Options and result

/// How a capture's splats are bucketed into tiles. See issue #1455: `.uniformGrid` gives every
/// tile the same fixed size regardless of local density (simple, but a sparse and a dense region
/// of the same capture end up with wildly uneven tile splat counts); `.octree` adapts tile size
/// to local density and additionally gives each tile a hierarchical `quadtree_node_id` the
/// runtime's existing hierarchy-aware occlusion gate (`GeometryStreamingSystem
/// .buildTileHierarchyIndex`) can use to cheaply deprioritize a whole occluded subtree -- a
/// mesh-only benefit until now purely because uniform-grid tiles never populated that field.
public enum GaussianTilePartitioningMode: Sendable, Equatable {
    case uniformGrid
    case octree
}

public struct GaussianTileBakeOptions: Sendable {
    /// Which strategy buckets splats into tiles. `.uniformGrid` (default) preserves this type's
    /// original behavior exactly; `.octree` is an opt-in alternative (see
    /// `GaussianTilePartitioningMode`).
    public var partitioningMode: GaussianTilePartitioningMode = .uniformGrid

    // MARK: Uniform grid (used only when partitioningMode == .uniformGrid)

    /// World-space size of one cubic tile cell, in metres. ~10m is a reasonable starting point
    /// for room-scale indoor captures; tune empirically per asset.
    public var tileSize: Float = 10
    /// Grid origin. `nil` aligns the grid to the cooked store's own bounding-box minimum, so a
    /// single capture always tiles the same way regardless of where it sits in world space.
    public var origin: SIMD3<Float>?
    /// Grows a splat's inclusion test by this distance in every direction, so a splat near a
    /// tile boundary is written into both neighbouring tiles — mirrors
    /// `UntoldGSCookOptions.cropMargin`'s convention. 0 disables overlap (hard cut at the grid
    /// plane); needs visual validation once real captures are tiled. Uniform grid only -- octree
    /// leaves are always a hard cut in this release (see `GaussianTilePartitioningMode.octree`).
    public var margin: Float = 0

    // MARK: Octree (used only when partitioningMode == .octree)

    /// Stop subdividing a node once its splat count is at or under this.
    public var octreeTargetSplatsPerLeaf: Int = 50000
    /// Hard depth cap regardless of splat count -- avoids runaway recursion on a degenerate,
    /// near-coincident cluster of splats that never thins out by subdividing.
    public var octreeMaxDepth: Int = 8
    /// Stop subdividing once a node's half-extent would go below this, in metres -- a second,
    /// size-based stop condition for the same degenerate-cluster case `octreeMaxDepth` guards.
    public var octreeMinLeafExtent: Float = 0.5

    // MARK: Shared

    /// Per-tile streaming radius/unload radius/priority, written into the manifest. Defaults
    /// scale with `tileSize` for uniform-grid tiles, roughly matching the mesh tile-streaming
    /// convention of `unloadRadius` being noticeably larger than `streamingRadius` to avoid
    /// load/unload thrashing at the boundary. Octree leaves scale these per-leaf instead, by
    /// their own half-extent (a large, sparse leaf should start streaming in from farther away
    /// than a small, dense one) -- see `gaussianOctreePartition`.
    public var streamingRadius: Float?
    public var unloadRadius: Float?
    public var priority: Int = 10
    /// A tile is cooked independently, at a much smaller splat count than the whole capture, so
    /// `cookOptions.coarseLevels`'s default `.automatic` policy -- which only bakes a coarse
    /// section for a tier of at least `UntoldGSFormat.coarseLevelsAutomaticMinimumChunks` chunks
    /// -- can silently skip a small tile entirely. Such a tile then has nothing to demote to by
    /// distance, and the chunk-level debug views (`setGaussianChunkBoundsDebug(colorMode: .level)`,
    /// `GaussianDebugOptions.levelDebugTint`) show no signal at all on it rather than an honest
    /// "fine" (see issue #1453). `true` (default) rewrites an `.automatic` `cookOptions` policy
    /// to force that same template's levels on every tile regardless of its own chunk count; an
    /// explicit `.off` or `.levels(...)` policy is always left untouched.
    public var forceCoarseLevelsPerTile: Bool = true

    public init() {}

    func resolvedStreamingRadius(leafHalfExtent: Float? = nil) -> Float {
        let base = streamingRadius ?? tileSize * 1.5
        guard let leafHalfExtent else { return base }
        return max(base, leafHalfExtent * 1.5)
    }

    func resolvedUnloadRadius(leafHalfExtent: Float? = nil) -> Float {
        let base = unloadRadius ?? tileSize * 2.0
        guard let leafHalfExtent else { return base }
        return max(base, leafHalfExtent * 2.0)
    }
}

/// One written tile.
public struct GaussianSplatTile: Sendable {
    public let tileId: String
    public let url: URL
    public let splatCount: Int
    public let boundsMin: simd_float3
    public let boundsMax: simd_float3
}

public struct GaussianTileBakeResult: Sendable {
    public let tiles: [GaussianSplatTile]
    public let manifestURL: URL
    public let cookReport: UntoldGSCookReport
}

// MARK: - Manifest (encode side)

/// Mirrors `TileEntry`'s JSON shape exactly (`RegistrationSystem.swift`) so the existing engine
/// decoder reads a Gaussian tile manifest with no changes beyond the one new `asset_kind` field
/// already added there. Encode-only: kept separate from the (private, decode-only) engine type
/// rather than sharing it, since the two sides serve different callers (cook-time Swift tool vs.
/// runtime decode).
struct GaussianTileManifestEntry: Encodable {
    var tileId: String
    var pathRelativeToManifest: String
    var fileSizeBytes: Int
    var bounds: GaussianTileManifestBounds
    var center: [Float]
    var streamingRadius: Float
    var unloadRadius: Float
    var priority: Int
    var assetKind: String
    /// Hierarchical path (e.g. `"tile_2_5_0"`), present only for octree-partitioned tiles --
    /// `nil` for uniform-grid tiles, which don't participate in the runtime's hierarchy-aware
    /// occlusion gate (`GeometryStreamingSystem.buildTileHierarchyIndex`). Matches `TileEntry
    /// .quadtreeNodeId`'s existing decode-side field exactly (`RegistrationSystem.swift`), so no
    /// runtime change is needed to read it.
    var quadtreeNodeId: String?

    enum CodingKeys: String, CodingKey {
        case tileId = "tile_id"
        case pathRelativeToManifest = "path_relative_to_manifest"
        case fileSizeBytes = "file_size_bytes"
        case bounds
        case center
        case streamingRadius = "streaming_radius"
        case unloadRadius = "unload_radius"
        case priority
        case assetKind = "asset_kind"
        case quadtreeNodeId = "quadtree_node_id"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(tileId, forKey: .tileId)
        try container.encode(pathRelativeToManifest, forKey: .pathRelativeToManifest)
        try container.encode(fileSizeBytes, forKey: .fileSizeBytes)
        try container.encode(bounds, forKey: .bounds)
        try container.encode(center, forKey: .center)
        try container.encode(streamingRadius, forKey: .streamingRadius)
        try container.encode(unloadRadius, forKey: .unloadRadius)
        try container.encode(priority, forKey: .priority)
        try container.encode(assetKind, forKey: .assetKind)
        try container.encodeIfPresent(quadtreeNodeId, forKey: .quadtreeNodeId)
    }
}

struct GaussianTileManifestBounds: Encodable {
    var min: [Float]
    var max: [Float]
}

struct GaussianTileManifestStreamingDefaults: Encodable {
    var streamingRadius: Float
    var unloadRadius: Float
    var priority: Int

    enum CodingKeys: String, CodingKey {
        case streamingRadius = "streaming_radius"
        case unloadRadius = "unload_radius"
        case priority
    }
}

struct GaussianTileManifest: Encodable {
    var version = 3
    var partitioningMode = "uniform_grid"
    var streamingDefaults: GaussianTileManifestStreamingDefaults
    var tiles: [GaussianTileManifestEntry]

    enum CodingKeys: String, CodingKey {
        case version
        case partitioningMode = "partitioning_mode"
        case streamingDefaults = "streaming_defaults"
        case tiles
    }
}

// MARK: - Partitioning

/// What one tile's write loop needs, regardless of which strategy produced it — a human-readable
/// id, the splat indices it holds, and its own world-space bounds. `quadtreeNodeId` is `nil` for
/// a uniform-grid tile (opts out of the hierarchy occlusion gate, same as before this field
/// existed) and equal to `id` for an octree leaf.
struct GaussianTilePartition {
    let id: String
    let quadtreeNodeId: String?
    let indices: [Int]
    let bounds: (min: SIMD3<Float>, max: SIMD3<Float>)
}

/// Today's fixed-size grid bucketing, unchanged in behavior from before issue #1455 — every
/// splat lands in one coordinate (or several, with a margin), one tile per non-empty cell.
func gaussianUniformGridPartition(store: UntoldGSSplatStore, tileOptions: GaussianTileBakeOptions, origin: SIMD3<Float>) -> [GaussianTilePartition] {
    let tileSize = tileOptions.tileSize
    let margin = tileOptions.margin

    var buckets: [SIMD3<Int32>: [Int]] = [:]
    for index in 0 ..< store.count {
        let position = store.position(index)
        for coord in gaussianOverlappingTileCoords(for: position, margin: margin, origin: origin, tileSize: tileSize) {
            buckets[coord, default: []].append(index)
        }
    }

    let sortedCoords = buckets.keys.sorted { lhs, rhs in
        (lhs.x, lhs.y, lhs.z) < (rhs.x, rhs.y, rhs.z)
    }

    return sortedCoords.compactMap { coord in
        guard let indices = buckets[coord], !indices.isEmpty else { return nil }
        let cellBounds = gaussianTileCellBounds(coord, origin: origin, tileSize: tileSize)
        return GaussianTilePartition(id: gaussianTileId(coord), quadtreeNodeId: nil, indices: indices, bounds: cellBounds)
    }
}

/// Recursive top-down octree partitioning (issue #1455): adapts tile size to local splat
/// density, and gives every leaf a hierarchical, underscore-separated id
/// (`GeometryStreamingSystem.tileNodeParentPrefix` splits on the last underscore to find a
/// node's parent, so any depth works) the runtime's existing hierarchy-aware occlusion gate can
/// group by ancestor. Always a hard cut at leaf boundaries -- no margin/overlap in this release
/// (see `GaussianTileBakeOptions.margin`'s doc comment).
func gaussianOctreePartition(store: UntoldGSSplatStore, tileOptions: GaussianTileBakeOptions, boundingBox: (min: SIMD3<Float>, max: SIMD3<Float>)) -> [GaussianTilePartition] {
    // Octant subdivision wants a cube: pad the real bounding box so all three extents match,
    // centered on it, so a split's midpoint always lands at the node's true geometric center.
    let center = (boundingBox.min + boundingBox.max) * 0.5
    let halfExtent = max(
        (boundingBox.max.x - boundingBox.min.x) * 0.5,
        max((boundingBox.max.y - boundingBox.min.y) * 0.5, (boundingBox.max.z - boundingBox.min.z) * 0.5)
    )
    // A single-point or degenerate capture (zero extent) still gets one real leaf, not a
    // zero-size cube no splat could ever be "inside" of.
    let rootHalfExtent = max(halfExtent, tileOptions.octreeMinLeafExtent)
    let rootBounds = (min: center - SIMD3<Float>(repeating: rootHalfExtent), max: center + SIMD3<Float>(repeating: rootHalfExtent))

    var leaves: [GaussianTilePartition] = []

    func subdivide(indices: [Int], bounds: (min: SIMD3<Float>, max: SIMD3<Float>), path: [Int], depth: Int) {
        let nodeHalfExtent = (bounds.max.x - bounds.min.x) * 0.5
        let isLeaf = indices.count <= tileOptions.octreeTargetSplatsPerLeaf
            || depth >= tileOptions.octreeMaxDepth
            || nodeHalfExtent <= tileOptions.octreeMinLeafExtent

        if isLeaf {
            let pathComponents = path.isEmpty ? [0] : path
            let id = "tile_" + pathComponents.map(String.init).joined(separator: "_")
            leaves.append(GaussianTilePartition(id: id, quadtreeNodeId: id, indices: indices, bounds: bounds))
            return
        }

        let nodeCenter = (bounds.min + bounds.max) * 0.5
        var octants: [[Int]] = Array(repeating: [], count: 8)
        for index in indices {
            let position = store.position(index)
            // Octant index: bit0 = +x half, bit1 = +y half, bit2 = +z half.
            let octant = (position.x >= nodeCenter.x ? 1 : 0)
                | (position.y >= nodeCenter.y ? 2 : 0)
                | (position.z >= nodeCenter.z ? 4 : 0)
            octants[octant].append(index)
        }

        for octant in 0 ..< 8 where !octants[octant].isEmpty {
            let childMin = SIMD3<Float>(
                octant & 1 != 0 ? nodeCenter.x : bounds.min.x,
                octant & 2 != 0 ? nodeCenter.y : bounds.min.y,
                octant & 4 != 0 ? nodeCenter.z : bounds.min.z
            )
            let childMax = SIMD3<Float>(
                octant & 1 != 0 ? bounds.max.x : nodeCenter.x,
                octant & 2 != 0 ? bounds.max.y : nodeCenter.y,
                octant & 4 != 0 ? bounds.max.z : nodeCenter.z
            )
            subdivide(indices: octants[octant], bounds: (min: childMin, max: childMax), path: path + [octant], depth: depth + 1)
        }
    }

    subdivide(indices: Array(0 ..< store.count), bounds: rootBounds, path: [], depth: 0)
    return leaves
}

// MARK: - Bake

/// Bakes a `.ply` Gaussian capture into a grid of `.untoldgs` tiles plus a manifest, written into
/// `outputDirectory`. Each tile is single-resolution (no internal progressive lod0/lod1/lod2) —
/// tile-level load/unload by camera distance plus each tile's own per-chunk coarse-level system
/// already gives graceful degradation without compounding two LOD systems (see issue #1450).
public func bakeGaussianSplatTiles(
    plyURL: URL,
    outputDirectory: URL,
    baseName: String,
    tileOptions: GaussianTileBakeOptions = GaussianTileBakeOptions(),
    cookOptions: UntoldGSCookOptions = UntoldGSCookOptions(),
    control: UntoldGSCookControl? = nil
) throws -> GaussianTileBakeResult {
    let progress = UntoldGSCookProgressSink(control: control, tierCount: 1)
    let cooked = try UntoldGSCooker.cookStore(
        from: PLYGaussianSource(url: plyURL), options: cookOptions, emptySourceDescription: "source .ply contains no splats", progress: progress
    )
    return try bakeGaussianSplatTiles(cooked: cooked, outputDirectory: outputDirectory, baseName: baseName, tileOptions: tileOptions, cookOptions: cookOptions, progress: progress)
}

/// The `.spz` sibling of the `.ply` entry point above (legacy gzip versions 2-3 only — see
/// `SPZReader`). Same tiling behavior; `SPZReader` produces the same format-neutral
/// `GaussianSplatAsset` shape `PLYReader` does, so cooking and tiling are identical from here on.
public func bakeGaussianSplatTiles(
    spzURL: URL,
    outputDirectory: URL,
    baseName: String,
    tileOptions: GaussianTileBakeOptions = GaussianTileBakeOptions(),
    cookOptions: UntoldGSCookOptions = UntoldGSCookOptions(),
    control: UntoldGSCookControl? = nil
) throws -> GaussianTileBakeResult {
    let progress = UntoldGSCookProgressSink(control: control, tierCount: 1)
    let sourceAsset = try SPZReader.readGaussianAsset(from: spzURL)
    let cooked = try UntoldGSCooker.cookStore(
        from: sourceAsset, options: cookOptions, emptySourceDescription: "source .spz contains no splats", progress: progress
    )
    return try bakeGaussianSplatTiles(cooked: cooked, outputDirectory: outputDirectory, baseName: baseName, tileOptions: tileOptions, cookOptions: cookOptions, progress: progress)
}

/// The tiling core, over an already-cooked store — the seam tests use to bake a small in-memory
/// fixture without round-tripping it through a `.ply` file on disk.
func bakeGaussianSplatTiles(
    cooked: UntoldGSCookedStore,
    outputDirectory: URL,
    baseName: String,
    tileOptions: GaussianTileBakeOptions,
    cookOptions: UntoldGSCookOptions,
    progress: UntoldGSCookProgressSink
) throws -> GaussianTileBakeResult {
    let store = cooked.store
    guard store.count > 0 else {
        throw UntoldGSError.sizeMismatch("no splats to tile")
    }

    // See GaussianTileBakeOptions.forceCoarseLevelsPerTile: an .automatic policy is evaluated
    // per tile below, not against the whole capture, so it's rewritten to force that same
    // template's levels regardless of chunk count. .off/.levels(...) are explicit caller choices
    // and pass through unchanged either way.
    var tileCookOptions = cookOptions
    if tileOptions.forceCoarseLevelsPerTile, case let .automatic(template) = cookOptions.coarseLevels {
        tileCookOptions.coarseLevels = .levels(template)
    }

    let partitions: [GaussianTilePartition]
    let partitioningModeString: String
    switch tileOptions.partitioningMode {
    case .uniformGrid:
        let origin = tileOptions.origin ?? cooked.boundingBox.min
        partitions = gaussianUniformGridPartition(store: store, tileOptions: tileOptions, origin: origin)
        partitioningModeString = "uniform_grid"
    case .octree:
        partitions = gaussianOctreePartition(store: store, tileOptions: tileOptions, boundingBox: cooked.boundingBox)
        partitioningModeString = "octree"
    }

    try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
    let manifestURL = outputDirectory.appendingPathComponent("\(baseName)_tiles.json")

    var staged: [(tile: GaussianSplatTile, staged: UntoldGSStagedTier)] = []
    var manifestEntries: [GaussianTileManifestEntry] = []
    do {
        for (tierIndex, partition) in partitions.enumerated() {
            let indices = partition.indices
            guard !indices.isEmpty else { continue }
            progress.beginTier(tierIndex)
            try progress.checkCancelled()

            let tileId = partition.id
            let tileURL = outputDirectory.appendingPathComponent("\(baseName)_\(tileId)").appendingPathExtension("untoldgs")
            let contentBox = UntoldGSFormat.expandedBoundingBox(
                count: indices.count,
                position: { store.position(indices[$0]) },
                radius: { store.majorAxis(indices[$0]) }
            )
            let tierExtent = store.meanSquaredSplatExtent(over: indices, count: indices.count)
            let written = try UntoldGSFormat.stageStore(
                UntoldGSStoreView(store: store, indices: indices),
                options: gaussianTierWriteOptions(shDegree: store.shDegree, boundingBox: contentBox, meanSquaredSplatExtent: tierExtent, cookOptions: tileCookOptions),
                to: tileURL,
                progress: progress
            )
            let cellBounds = partition.bounds
            let cellCenter = (cellBounds.min + cellBounds.max) * 0.5
            let leafHalfExtent: Float? = tileOptions.partitioningMode == .octree ? (cellBounds.max.x - cellBounds.min.x) * 0.5 : nil

            staged.append((
                tile: GaussianSplatTile(tileId: tileId, url: tileURL, splatCount: indices.count, boundsMin: contentBox.min, boundsMax: contentBox.max),
                staged: written
            ))
            manifestEntries.append(GaussianTileManifestEntry(
                tileId: tileId,
                pathRelativeToManifest: tileURL.lastPathComponent,
                fileSizeBytes: 0, // filled in after publish, below
                bounds: GaussianTileManifestBounds(min: [cellBounds.min.x, cellBounds.min.y, cellBounds.min.z], max: [cellBounds.max.x, cellBounds.max.y, cellBounds.max.z]),
                center: [cellCenter.x, cellCenter.y, cellCenter.z],
                streamingRadius: tileOptions.resolvedStreamingRadius(leafHalfExtent: leafHalfExtent),
                unloadRadius: tileOptions.resolvedUnloadRadius(leafHalfExtent: leafHalfExtent),
                priority: tileOptions.priority,
                assetKind: "gaussianSplat",
                quadtreeNodeId: partition.quadtreeNodeId
            ))
        }
        for entry in staged {
            try entry.staged.publish()
        }
    } catch {
        for entry in staged {
            entry.staged.discard()
        }
        throw error
    }

    // file_size_bytes is only known once the tile is on disk at its final path.
    for index in manifestEntries.indices {
        let attributes = try? FileManager.default.attributesOfItem(atPath: staged[index].tile.url.path)
        manifestEntries[index].fileSizeBytes = (attributes?[.size] as? Int) ?? 0
    }

    let manifest = GaussianTileManifest(
        partitioningMode: partitioningModeString,
        streamingDefaults: GaussianTileManifestStreamingDefaults(
            streamingRadius: tileOptions.resolvedStreamingRadius(),
            unloadRadius: tileOptions.resolvedUnloadRadius(),
            priority: tileOptions.priority
        ),
        tiles: manifestEntries
    )
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let data = try encoder.encode(manifest)
    try data.write(to: manifestURL, options: .atomic)

    return GaussianTileBakeResult(tiles: staged.map(\.tile), manifestURL: manifestURL, cookReport: cooked.report)
}
