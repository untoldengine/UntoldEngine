//
//  UntoldGSTileBakerTests.swift
//  UntoldEngineTests
//
//  Tests for the cook-time Gaussian tile splitter (issue #1450): the grid-assignment math and
//  an end-to-end bake of a synthetic multi-cluster capture into a tile set + manifest.
//
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CShaderTypes
import simd
@testable import UntoldEngine
import XCTest

final class UntoldGSTileBakerTests: XCTestCase {
    // MARK: - Grid assignment

    func testTileCoordIsFloorDivisionByTileSize() {
        let origin = SIMD3<Float>.zero
        XCTAssertEqual(gaussianTileCoord(for: [0, 0, 0], origin: origin, tileSize: 10), [0, 0, 0])
        XCTAssertEqual(gaussianTileCoord(for: [9.9, 0, 0], origin: origin, tileSize: 10), [0, 0, 0])
        XCTAssertEqual(gaussianTileCoord(for: [10.0, 0, 0], origin: origin, tileSize: 10), [1, 0, 0])
        // Negative coordinates: floor, not truncation toward zero.
        XCTAssertEqual(gaussianTileCoord(for: [-0.1, 0, 0], origin: origin, tileSize: 10), [-1, 0, 0])
        XCTAssertEqual(gaussianTileCoord(for: [-10.0, 0, 0], origin: origin, tileSize: 10), [-1, 0, 0])
        XCTAssertEqual(gaussianTileCoord(for: [-10.1, 0, 0], origin: origin, tileSize: 10), [-2, 0, 0])
    }

    func testTileCoordRespectsOrigin() {
        let origin = SIMD3<Float>(5, 0, 0)
        XCTAssertEqual(gaussianTileCoord(for: [5, 0, 0], origin: origin, tileSize: 10), [0, 0, 0])
        XCTAssertEqual(gaussianTileCoord(for: [4.9, 0, 0], origin: origin, tileSize: 10), [-1, 0, 0])
    }

    func testOverlapMarginZeroGivesOneCoord() {
        let coords = gaussianOverlappingTileCoords(for: [9.99, 0, 0], margin: 0, origin: .zero, tileSize: 10)
        XCTAssertEqual(coords, [[0, 0, 0]])
    }

    func testOverlapMarginNearBoundaryGivesBothNeighbors() {
        // 0.05 units from the x=10 plane with a 0.1 margin should straddle both cells.
        let coords = gaussianOverlappingTileCoords(for: [9.95, 5, 5], margin: 0.1, origin: .zero, tileSize: 10)
        XCTAssertEqual(Set(coords), Set([SIMD3<Int32>(0, 0, 0), SIMD3<Int32>(1, 0, 0)]))
    }

    func testOverlapMarginAtCornerGivesEightCoords() {
        // Right at a corner shared by 8 cells, with enough margin to reach into all of them.
        let coords = gaussianOverlappingTileCoords(for: [10, 10, 10], margin: 0.5, origin: .zero, tileSize: 10)
        XCTAssertEqual(Set(coords).count, 8)
    }

    func testOverlapMarginFarFromBoundaryGivesOneCoord() {
        let coords = gaussianOverlappingTileCoords(for: [5, 5, 5], margin: 0.5, origin: .zero, tileSize: 10)
        XCTAssertEqual(coords, [[0, 0, 0]])
    }

    func testTileIdFormat() {
        XCTAssertEqual(gaussianTileId([2, -1, 0]), "tile_2_-1_0")
    }

    // MARK: - End-to-end bake

    func testBakeSplitsTwoSeparatedClustersIntoTwoTiles() throws {
        var rng = SplitMix64TileBaker(seed: 1)
        // Both clusters sit well inside a single cell on every axis (tileSize 10, origin 0): a
        // [2, 3) spread never crosses a cell boundary, so each cluster lands in exactly one
        // tile with no margin ambiguity.
        var splats: [GaussianSplat] = (0 ..< 400).map { _ in
            makeTileBakerTestSplat(center: [2 + rng.unit(), 2 + rng.unit(), 2 + rng.unit()])
        }
        // A second cluster two tiles away (tileSize 10) on the x axis.
        splats += (0 ..< 300).map { _ in
            makeTileBakerTestSplat(center: [24 + rng.unit(), 2 + rng.unit(), 2 + rng.unit()])
        }

        let cookOptions = UntoldGSCookOptions()
        let cooked = try UntoldGSCooker.cookStore(
            from: GaussianSplatAsset(splats: splats, sphericalHarmonics: nil),
            options: cookOptions,
            emptySourceDescription: "empty",
            progress: UntoldGSCookProgressSink(control: nil, tierCount: 1)
        )

        let outputDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("UntoldGSTileBakerTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        var tileOptions = GaussianTileBakeOptions()
        tileOptions.tileSize = 10
        tileOptions.origin = .zero

        let result = try bakeGaussianSplatTiles(
            cooked: cooked,
            outputDirectory: outputDirectory,
            baseName: "cluster",
            tileOptions: tileOptions,
            cookOptions: UntoldGSCookOptions(),
            progress: UntoldGSCookProgressSink(control: nil, tierCount: 1)
        )

        XCTAssertEqual(result.tiles.count, 2, "two well-separated clusters land in two distinct 10-unit tiles")
        let totalSplats = result.tiles.reduce(0) { $0 + $1.splatCount }
        XCTAssertEqual(totalSplats, 700, "every splat is written to exactly one tile when margin is 0")

        for tile in result.tiles {
            XCTAssertTrue(FileManager.default.fileExists(atPath: tile.url.path))
            let header = try UntoldGSFormat.readHeaderV3(from: tile.url)
            XCTAssertEqual(Int(header.splatCount), tile.splatCount)
        }

        // Manifest round-trip: decode as a plain JSON dictionary (the engine's own TileManifest
        // decoder is `private` to RegistrationSystem.swift and not reachable from test code even
        // via @testable import — Swift's `private` is file-scoped, not module-scoped), and check
        // the exact field names/shape the real decoder expects.
        let manifestData = try Data(contentsOf: result.manifestURL)
        let manifest = try XCTUnwrap(try JSONSerialization.jsonObject(with: manifestData) as? [String: Any])
        XCTAssertEqual(manifest["version"] as? Int, 3)
        XCTAssertEqual(manifest["partitioning_mode"] as? String, "uniform_grid")
        let tiles = try XCTUnwrap(manifest["tiles"] as? [[String: Any]])
        XCTAssertEqual(tiles.count, 2)
        for entry in tiles {
            XCTAssertEqual(entry["asset_kind"] as? String, "gaussianSplat")
            XCTAssertNotNil(entry["tile_id"] as? String)
            XCTAssertNotNil(entry["path_relative_to_manifest"] as? String)
            let bounds = try XCTUnwrap(entry["bounds"] as? [String: Any])
            XCTAssertEqual((bounds["min"] as? [Float])?.count, 3)
            XCTAssertEqual((bounds["max"] as? [Float])?.count, 3)
            XCTAssertNotNil(entry["streaming_radius"] as? Float ?? (entry["streaming_radius"] as? Double).map(Float.init))
        }
    }

    func testBakeWithMarginDuplicatesBoundarySplatsAcrossTiles() throws {
        // A splat right at x=10 (the tile boundary) with a margin should be written into both
        // the x<10 and x>=10 tiles, so neither tile pops when the other unloads.
        let boundarySplat = makeTileBakerTestSplat(center: [10, 1, 1])
        let interiorSplat = makeTileBakerTestSplat(center: [1, 1, 1])
        let splats = [boundarySplat, interiorSplat]

        let cooked = try UntoldGSCooker.cookStore(
            from: GaussianSplatAsset(splats: splats, sphericalHarmonics: nil),
            options: UntoldGSCookOptions(),
            emptySourceDescription: "empty",
            progress: UntoldGSCookProgressSink(control: nil, tierCount: 1)
        )

        let outputDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("UntoldGSTileBakerTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        var tileOptions = GaussianTileBakeOptions()
        tileOptions.tileSize = 10
        tileOptions.origin = .zero
        tileOptions.margin = 0.5

        let result = try bakeGaussianSplatTiles(
            cooked: cooked,
            outputDirectory: outputDirectory,
            baseName: "boundary",
            tileOptions: tileOptions,
            cookOptions: UntoldGSCookOptions(),
            progress: UntoldGSCookProgressSink(control: nil, tierCount: 1)
        )

        XCTAssertEqual(result.tiles.count, 2)
        let totalSplats = result.tiles.reduce(0) { $0 + $1.splatCount }
        XCTAssertEqual(totalSplats, 3, "the boundary splat is duplicated into both neighbouring tiles")
    }

    // MARK: - Issue #1453: small tiles still get coarse levels baked

    func testSmallTileStillBakesCoarseLevelsByDefault() throws {
        var rng = SplitMix64TileBaker(seed: 2)
        // 400 splats is nowhere near UntoldGSFormat.coarseLevelsAutomaticMinimumChunks (64
        // chunks at the default 1024 splats/chunk) -- exactly the small-tile case issue #1453
        // reports. cookOptions.coarseLevels defaults to .automatic, which alone would bake no
        // coarse section at all for a tile this size.
        let splats: [GaussianSplat] = (0 ..< 400).map { _ in
            makeTileBakerTestSplat(center: [2 + rng.unit(), 2 + rng.unit(), 2 + rng.unit()])
        }
        let cooked = try UntoldGSCooker.cookStore(
            from: GaussianSplatAsset(splats: splats, sphericalHarmonics: nil),
            options: UntoldGSCookOptions(),
            emptySourceDescription: "empty",
            progress: UntoldGSCookProgressSink(control: nil, tierCount: 1)
        )

        let outputDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("UntoldGSTileBakerTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        var tileOptions = GaussianTileBakeOptions()
        tileOptions.tileSize = 10
        tileOptions.origin = .zero

        let result = try bakeGaussianSplatTiles(
            cooked: cooked,
            outputDirectory: outputDirectory,
            baseName: "small",
            tileOptions: tileOptions,
            cookOptions: UntoldGSCookOptions(),
            progress: UntoldGSCookProgressSink(control: nil, tierCount: 1)
        )

        XCTAssertEqual(result.tiles.count, 1)
        let header = try UntoldGSFormat.readHeaderV3(from: result.tiles[0].url)
        XCTAssertGreaterThan(header.coarseLevelCount, 0, "a small tile should still bake coarse levels by default (forceCoarseLevelsPerTile)")
    }

    func testForceCoarseLevelsPerTileFalseRestoresAutomaticThreshold() throws {
        var rng = SplitMix64TileBaker(seed: 3)
        let splats: [GaussianSplat] = (0 ..< 400).map { _ in
            makeTileBakerTestSplat(center: [2 + rng.unit(), 2 + rng.unit(), 2 + rng.unit()])
        }
        let cooked = try UntoldGSCooker.cookStore(
            from: GaussianSplatAsset(splats: splats, sphericalHarmonics: nil),
            options: UntoldGSCookOptions(),
            emptySourceDescription: "empty",
            progress: UntoldGSCookProgressSink(control: nil, tierCount: 1)
        )

        let outputDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("UntoldGSTileBakerTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        var tileOptions = GaussianTileBakeOptions()
        tileOptions.tileSize = 10
        tileOptions.origin = .zero
        tileOptions.forceCoarseLevelsPerTile = false

        let result = try bakeGaussianSplatTiles(
            cooked: cooked,
            outputDirectory: outputDirectory,
            baseName: "small",
            tileOptions: tileOptions,
            cookOptions: UntoldGSCookOptions(),
            progress: UntoldGSCookProgressSink(control: nil, tierCount: 1)
        )

        XCTAssertEqual(result.tiles.count, 1)
        let header = try UntoldGSFormat.readHeaderV3(from: result.tiles[0].url)
        XCTAssertEqual(header.coarseLevelCount, 0, "opting out should restore the plain .automatic threshold behavior")
    }

    func testExplicitOffPolicyIsNeverOverridden() throws {
        var rng = SplitMix64TileBaker(seed: 4)
        let splats: [GaussianSplat] = (0 ..< 400).map { _ in
            makeTileBakerTestSplat(center: [2 + rng.unit(), 2 + rng.unit(), 2 + rng.unit()])
        }
        let cooked = try UntoldGSCooker.cookStore(
            from: GaussianSplatAsset(splats: splats, sphericalHarmonics: nil),
            options: UntoldGSCookOptions(),
            emptySourceDescription: "empty",
            progress: UntoldGSCookProgressSink(control: nil, tierCount: 1)
        )

        let outputDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("UntoldGSTileBakerTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        var tileOptions = GaussianTileBakeOptions()
        tileOptions.tileSize = 10
        tileOptions.origin = .zero

        var cookOptions = UntoldGSCookOptions()
        cookOptions.coarseLevels = .off

        let result = try bakeGaussianSplatTiles(
            cooked: cooked,
            outputDirectory: outputDirectory,
            baseName: "small",
            tileOptions: tileOptions,
            cookOptions: cookOptions,
            progress: UntoldGSCookProgressSink(control: nil, tierCount: 1)
        )

        XCTAssertEqual(result.tiles.count, 1)
        let header = try UntoldGSFormat.readHeaderV3(from: result.tiles[0].url)
        XCTAssertEqual(header.coarseLevelCount, 0, "an explicit .off policy must never be overridden to force coarse levels")
    }

    // MARK: - Issue #1455: octree partitioning

    func testOctreeKeepsASparseClusterAsOneLeaf() throws {
        var rng = SplitMix64TileBaker(seed: 10)
        // Well under the default octreeTargetSplatsPerLeaf (50_000): should never subdivide.
        let splats: [GaussianSplat] = (0 ..< 200).map { _ in
            makeTileBakerTestSplat(center: [rng.unit() * 2, rng.unit() * 2, rng.unit() * 2])
        }
        let cooked = try UntoldGSCooker.cookStore(
            from: GaussianSplatAsset(splats: splats, sphericalHarmonics: nil),
            options: UntoldGSCookOptions(),
            emptySourceDescription: "empty",
            progress: UntoldGSCookProgressSink(control: nil, tierCount: 1)
        )

        let outputDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("UntoldGSTileBakerTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        var tileOptions = GaussianTileBakeOptions()
        tileOptions.partitioningMode = .octree

        let result = try bakeGaussianSplatTiles(
            cooked: cooked,
            outputDirectory: outputDirectory,
            baseName: "sparse",
            tileOptions: tileOptions,
            cookOptions: UntoldGSCookOptions(),
            progress: UntoldGSCookProgressSink(control: nil, tierCount: 1)
        )

        XCTAssertEqual(result.tiles.count, 1, "a cluster under the target-splats-per-leaf threshold should stay a single, unsubdivided leaf")
        XCTAssertEqual(result.tiles[0].splatCount, 200)
    }

    func testOctreeSubdividesADenseClusterIntoMultipleLeaves() throws {
        var rng = SplitMix64TileBaker(seed: 11)
        // Spread across a 20-unit cube, well over the lowered target so the recursion has to
        // split at least once to satisfy it.
        let splats: [GaussianSplat] = (0 ..< 2000).map { _ in
            makeTileBakerTestSplat(center: [rng.unit() * 10, rng.unit() * 10, rng.unit() * 10])
        }
        let cooked = try UntoldGSCooker.cookStore(
            from: GaussianSplatAsset(splats: splats, sphericalHarmonics: nil),
            options: UntoldGSCookOptions(),
            emptySourceDescription: "empty",
            progress: UntoldGSCookProgressSink(control: nil, tierCount: 1)
        )

        let outputDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("UntoldGSTileBakerTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        var tileOptions = GaussianTileBakeOptions()
        tileOptions.partitioningMode = .octree
        tileOptions.octreeTargetSplatsPerLeaf = 300

        let result = try bakeGaussianSplatTiles(
            cooked: cooked,
            outputDirectory: outputDirectory,
            baseName: "dense",
            tileOptions: tileOptions,
            cookOptions: UntoldGSCookOptions(),
            progress: UntoldGSCookProgressSink(control: nil, tierCount: 1)
        )

        XCTAssertGreaterThan(result.tiles.count, 1, "a cluster well over the target should subdivide into multiple leaves")
        let totalSplats = result.tiles.reduce(0) { $0 + $1.splatCount }
        XCTAssertEqual(totalSplats, 2000, "every splat lands in exactly one leaf (no margin/overlap for octree tiles)")
        for tile in result.tiles {
            XCTAssertLessThanOrEqual(tile.splatCount, 300, "a leaf should not exceed the target once subdivision has happened")
        }
    }

    func testOctreeManifestEntriesCarryAParsableHierarchicalQuadtreeNodeId() throws {
        var rng = SplitMix64TileBaker(seed: 12)
        let splats: [GaussianSplat] = (0 ..< 2000).map { _ in
            makeTileBakerTestSplat(center: [rng.unit() * 10, rng.unit() * 10, rng.unit() * 10])
        }
        let cooked = try UntoldGSCooker.cookStore(
            from: GaussianSplatAsset(splats: splats, sphericalHarmonics: nil),
            options: UntoldGSCookOptions(),
            emptySourceDescription: "empty",
            progress: UntoldGSCookProgressSink(control: nil, tierCount: 1)
        )

        let outputDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("UntoldGSTileBakerTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        var tileOptions = GaussianTileBakeOptions()
        tileOptions.partitioningMode = .octree
        tileOptions.octreeTargetSplatsPerLeaf = 300

        let result = try bakeGaussianSplatTiles(
            cooked: cooked,
            outputDirectory: outputDirectory,
            baseName: "dense",
            tileOptions: tileOptions,
            cookOptions: UntoldGSCookOptions(),
            progress: UntoldGSCookProgressSink(control: nil, tierCount: 1)
        )
        XCTAssertGreaterThan(result.tiles.count, 1)

        let manifestData = try Data(contentsOf: result.manifestURL)
        let manifest = try XCTUnwrap(try JSONSerialization.jsonObject(with: manifestData) as? [String: Any])
        XCTAssertEqual(manifest["partitioning_mode"] as? String, "octree")
        let tiles = try XCTUnwrap(manifest["tiles"] as? [[String: Any]])
        XCTAssertEqual(tiles.count, result.tiles.count)
        for entry in tiles {
            let nodeId = try XCTUnwrap(entry["quadtree_node_id"] as? String, "every octree tile must carry a quadtree_node_id")
            // Mirrors GeometryStreamingSystem.tileNodeParentPrefix's underscore-format parsing
            // exactly (that function is private to its file, so this inlines the same rule to
            // verify the id scheme this baker writes is actually compatible with it).
            if let lastUnderscore = nodeId.lastIndex(of: "_") {
                let parentPrefix = String(nodeId[..<lastUnderscore])
                XCTAssertFalse(parentPrefix.isEmpty, "a parsable id should never yield an empty parent prefix")
            } else {
                XCTFail("quadtree_node_id '\(nodeId)' has no underscore separator -- tileNodeParentPrefix can't parse it")
            }
        }
    }

    func testOctreeNeverRecursesPastMaxDepthOrBelowMinLeafExtentOnADegenerateCluster() throws {
        // Every splat at (approximately) the same point: splat count alone would never
        // satisfy octreeTargetSplatsPerLeaf by subdividing (every octant keeps getting the
        // whole cluster), so the two size/depth stop conditions must be what terminates it.
        let splats: [GaussianSplat] = (0 ..< 5000).map { _ in makeTileBakerTestSplat(center: [0, 0, 0]) }
        let cooked = try UntoldGSCooker.cookStore(
            from: GaussianSplatAsset(splats: splats, sphericalHarmonics: nil),
            options: UntoldGSCookOptions(),
            emptySourceDescription: "empty",
            progress: UntoldGSCookProgressSink(control: nil, tierCount: 1)
        )

        let outputDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("UntoldGSTileBakerTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        var tileOptions = GaussianTileBakeOptions()
        tileOptions.partitioningMode = .octree
        tileOptions.octreeTargetSplatsPerLeaf = 10 // unreachable by subdivision alone for a coincident cluster
        tileOptions.octreeMaxDepth = 4
        // Deliberately smaller than the capture's own (tiny but nonzero) real half-extent, so
        // the root doesn't immediately satisfy the leaf condition at depth 0 -- this exercises
        // actual recursion, terminated by whichever of the two stop conditions trips first as
        // the cube keeps halving.
        tileOptions.octreeMinLeafExtent = 0.0001

        let result = try bakeGaussianSplatTiles(
            cooked: cooked,
            outputDirectory: outputDirectory,
            baseName: "degenerate",
            tileOptions: tileOptions,
            cookOptions: UntoldGSCookOptions(),
            progress: UntoldGSCookProgressSink(control: nil, tierCount: 1)
        )

        // Terminates (doesn't hang/stack-overflow) and keeps all splats in one leaf: a
        // coincident cluster's every octant always gets the whole set again at every level, so
        // recursion only ever follows one path deeper, never branching into more than one
        // non-empty leaf, until either stop condition trips.
        XCTAssertEqual(result.tiles.count, 1)
        XCTAssertEqual(result.tiles[0].splatCount, 5000)
    }

    func testOctreeOmitsQuadtreeNodeIdForUniformGridTiles() throws {
        // Regression guard: uniform-grid tiling must be completely unaffected by the octree
        // addition -- no quadtree_node_id field at all on a grid tile's manifest entry.
        let splats = [makeTileBakerTestSplat(center: [2, 2, 2])]
        let cooked = try UntoldGSCooker.cookStore(
            from: GaussianSplatAsset(splats: splats, sphericalHarmonics: nil),
            options: UntoldGSCookOptions(),
            emptySourceDescription: "empty",
            progress: UntoldGSCookProgressSink(control: nil, tierCount: 1)
        )

        let outputDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("UntoldGSTileBakerTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: outputDirectory) }

        var tileOptions = GaussianTileBakeOptions()
        tileOptions.tileSize = 10
        tileOptions.origin = .zero

        let result = try bakeGaussianSplatTiles(
            cooked: cooked,
            outputDirectory: outputDirectory,
            baseName: "grid",
            tileOptions: tileOptions,
            cookOptions: UntoldGSCookOptions(),
            progress: UntoldGSCookProgressSink(control: nil, tierCount: 1)
        )

        let manifestData = try Data(contentsOf: result.manifestURL)
        let manifest = try XCTUnwrap(try JSONSerialization.jsonObject(with: manifestData) as? [String: Any])
        XCTAssertEqual(manifest["partitioning_mode"] as? String, "uniform_grid")
        let tiles = try XCTUnwrap(manifest["tiles"] as? [[String: Any]])
        for entry in tiles {
            XCTAssertNil(entry["quadtree_node_id"], "a uniform-grid tile must not carry a quadtree_node_id")
        }
    }
}

private func makeTileBakerTestSplat(center: SIMD3<Float>) -> GaussianSplat {
    GaussianSplat(
        center: SIMD4<Float>(center, 1),
        scale: [0.01, 0.01, 0.01, 1],
        color: [1, 1, 1, 1],
        quat: [1, 0, 0, 0],
        opacity: 0.9
    )
}

private struct SplitMix64TileBaker {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func unit() -> Float {
        Float(next() >> 40) / Float(1 << 24)
    }
}
