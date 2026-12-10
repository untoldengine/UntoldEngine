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

public struct GaussianTileBakeOptions: Sendable {
    /// World-space size of one cubic tile cell, in metres. ~10m is a reasonable starting point
    /// for room-scale indoor captures; tune empirically per asset.
    public var tileSize: Float = 10
    /// Grid origin. `nil` aligns the grid to the cooked store's own bounding-box minimum, so a
    /// single capture always tiles the same way regardless of where it sits in world space.
    public var origin: SIMD3<Float>?
    /// Grows a splat's inclusion test by this distance in every direction, so a splat near a
    /// tile boundary is written into both neighbouring tiles — mirrors
    /// `UntoldGSCookOptions.cropMargin`'s convention. 0 disables overlap (hard cut at the grid
    /// plane); needs visual validation once real captures are tiled.
    public var margin: Float = 0
    /// Per-tile streaming radius/unload radius/priority, written into the manifest. Defaults
    /// scale with `tileSize`, roughly matching the mesh tile-streaming convention of
    /// `unloadRadius` being noticeably larger than `streamingRadius` to avoid load/unload
    /// thrashing at the boundary.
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

    func resolvedStreamingRadius() -> Float {
        streamingRadius ?? tileSize * 1.5
    }

    func resolvedUnloadRadius() -> Float {
        unloadRadius ?? tileSize * 2.0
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

    let origin = tileOptions.origin ?? cooked.boundingBox.min
    let tileSize = tileOptions.tileSize
    let margin = tileOptions.margin

    // See GaussianTileBakeOptions.forceCoarseLevelsPerTile: an .automatic policy is evaluated
    // per tile below, not against the whole capture, so it's rewritten to force that same
    // template's levels regardless of chunk count. .off/.levels(...) are explicit caller choices
    // and pass through unchanged either way.
    var tileCookOptions = cookOptions
    if tileOptions.forceCoarseLevelsPerTile, case let .automatic(template) = cookOptions.coarseLevels {
        tileCookOptions.coarseLevels = .levels(template)
    }

    // One pass over every splat, each one landing in one coordinate (or several, with a
    // margin), building the bucket lists the write loop below runs over.
    var buckets: [SIMD3<Int32>: [Int]] = [:]
    for index in 0 ..< store.count {
        let position = store.position(index)
        for coord in gaussianOverlappingTileCoords(for: position, margin: margin, origin: origin, tileSize: tileSize) {
            buckets[coord, default: []].append(index)
        }
    }

    try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
    let manifestURL = outputDirectory.appendingPathComponent("\(baseName)_tiles.json")

    let sortedCoords = buckets.keys.sorted { lhs, rhs in
        (lhs.x, lhs.y, lhs.z) < (rhs.x, rhs.y, rhs.z)
    }

    var staged: [(tile: GaussianSplatTile, staged: UntoldGSStagedTier)] = []
    var manifestEntries: [GaussianTileManifestEntry] = []
    do {
        for (tierIndex, coord) in sortedCoords.enumerated() {
            guard let indices = buckets[coord], !indices.isEmpty else { continue }
            progress.beginTier(tierIndex)
            try progress.checkCancelled()

            let tileId = gaussianTileId(coord)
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
            let cellBounds = gaussianTileCellBounds(coord, origin: origin, tileSize: tileSize)
            let cellCenter = (cellBounds.min + cellBounds.max) * 0.5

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
                streamingRadius: tileOptions.resolvedStreamingRadius(),
                unloadRadius: tileOptions.resolvedUnloadRadius(),
                priority: tileOptions.priority,
                assetKind: "gaussianSplat"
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
