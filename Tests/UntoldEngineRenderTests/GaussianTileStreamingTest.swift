//
//  GaussianTileStreamingTest.swift
//  UntoldEngine
//
//  Integration test for issue #1450's runtime half: a tile manifest whose own tiles are
//  `.untoldgs` splats (`asset_kind: "gaussianSplat"`) loads and unloads through
//  `TileComponent`/`GeometryStreamingSystem` exactly like a mesh tile manifest does — same
//  `loadTile`/`unloadTile` state machine, same octree/manifest decode path — reusing the
//  cook-time splitter (`UntoldGSTileBaker.swift`) to produce a real manifest + `.untoldgs` file
//  rather than a hand-built fixture.
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import CShaderTypes
import Foundation
import simd
@testable import UntoldEngine
import XCTest

@MainActor
final class GaussianTileStreamingTest: BaseRenderSetup {
    private var outputDirectory: URL!

    override func setUp() async throws {
        try await super.setUp()
        GeometryStreamingSystem.shared.reset()
        GeometryStreamingSystem.shared.enabled = true
        GeometryStreamingSystem.shared.updateInterval = 0.0
        MemoryBudgetManager.shared.clear()
        MemoryBudgetManager.shared.enabled = true
        MemoryBudgetManager.shared.geometryBudget = 512 * 1024 * 1024
        MemoryBudgetManager.shared.textureBudget = 256 * 1024 * 1024

        outputDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("GaussianTileStreamingTest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        GeometryStreamingSystem.shared.reset()
        GeometryStreamingSystem.shared.enabled = false
        MemoryBudgetManager.shared.clear()
        if let outputDirectory {
            try? FileManager.default.removeItem(at: outputDirectory)
        }
        destroyAllEntities()
        try await super.tearDown()
    }

    override func initializeAssets() {}

    func testGaussianTileLoadsAndUnloadsThroughTheSameTileComponentLifecycleAsAMeshTile() async throws {
        var rng = SplitMix64GaussianTileTest(seed: 7)
        let splats: [GaussianSplat] = (0 ..< 400).map { _ in
            GaussianSplat(
                center: SIMD4<Float>(2 + rng.unit(), 2 + rng.unit(), 2 + rng.unit(), 1),
                scale: [0.01, 0.01, 0.01, 1],
                color: [1, 1, 1, 1],
                quat: [1, 0, 0, 0],
                opacity: 0.9
            )
        }
        let plyURL = outputDirectory.appendingPathComponent("source.ply")
        try PLYWriterForTest.write(splats: splats, to: plyURL)

        var tileOptions = GaussianTileBakeOptions()
        tileOptions.tileSize = 10
        tileOptions.origin = .zero
        let bakeResult = try bakeGaussianSplatTiles(
            plyURL: plyURL,
            outputDirectory: outputDirectory,
            baseName: "room",
            tileOptions: tileOptions
        )
        XCTAssertEqual(bakeResult.tiles.count, 1, "every splat sits in [2, 3) on every axis — one tile")
        let tile = try XCTUnwrap(bakeResult.tiles.first)

        let didLoadManifest = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            loadTiledScene(url: bakeResult.manifestURL) { @Sendable success in
                continuation.resume(returning: success)
            }
        }
        XCTAssertTrue(didLoadManifest, "Gaussian tile manifest should decode and register through the existing mesh-tile manifest path")

        let tileEntityId = try XCTUnwrap(reverseEntityNameMap[tile.tileId]?.first(where: { scene.exists($0) }))
        let tileComp = try XCTUnwrap(scene.get(component: TileComponent.self, for: tileEntityId))
        XCTAssertEqual(tileComp.assetKind, .gaussianSplat)
        XCTAssertEqual(tileComp.state, .unloaded)
        XCTAssertEqual(tileComp.tileURL.lastPathComponent, tile.url.lastPathComponent)

        GeometryStreamingSystem.shared.loadTile(entityId: tileEntityId)

        let parsed = await waitUntil(timeout: 5.0) {
            scene.get(component: TileComponent.self, for: tileEntityId)?.state == .parsed
        }
        XCTAssertTrue(parsed, "Gaussian tile should parse through loadTile's new assetKind branch")

        let children = getEntityChildren(parentId: tileEntityId)
        XCTAssertEqual(children.count, 1, "the tile stub should own one dedicated splat-entity child")
        let splatEntityId = try XCTUnwrap(children.first)
        let gaussianComponent = try XCTUnwrap(scene.get(component: GaussianComponent.self, for: splatEntityId))
        XCTAssertEqual(Int(gaussianComponent.splatCount), tile.splatCount)

        GeometryStreamingSystem.shared.unloadTile(entityId: tileEntityId)
        XCTAssertEqual(scene.get(component: TileComponent.self, for: tileEntityId)?.state, .unloaded)
        XCTAssertTrue(getEntityChildren(parentId: tileEntityId).isEmpty, "unloadTile should destroy the splat child the same way it does a mesh child")

        GeometryStreamingSystem.shared.loadTile(entityId: tileEntityId)
        let reparsed = await waitUntil(timeout: 5.0) {
            scene.get(component: TileComponent.self, for: tileEntityId)?.state == .parsed
        }
        XCTAssertTrue(reparsed, "Gaussian tile should reload from the same .untoldgs payload, same as a mesh tile")
        XCTAssertFalse(getEntityChildren(parentId: tileEntityId).isEmpty)
    }

    private func waitUntil(timeout: TimeInterval, pollIntervalNanoseconds: UInt64 = 25_000_000, condition: @escaping @MainActor () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            try? await Task.sleep(nanoseconds: pollIntervalNanoseconds)
        }
        return condition()
    }
}

private struct SplitMix64GaussianTileTest {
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

/// Minimal ASCII `.ply` writer — just enough to round-trip `bakeGaussianSplatTiles`'s `.ply`
/// entry point in a test without a vendored fixture file.
private enum PLYWriterForTest {
    static func write(splats: [GaussianSplat], to url: URL) throws {
        var lines = [
            "ply",
            "format ascii 1.0",
            "element vertex \(splats.count)",
            "property float x",
            "property float y",
            "property float z",
            "property float scale_0",
            "property float scale_1",
            "property float scale_2",
            "property float f_dc_0",
            "property float f_dc_1",
            "property float f_dc_2",
            "property float opacity",
            "property float rot_0",
            "property float rot_1",
            "property float rot_2",
            "property float rot_3",
            "end_header",
        ]
        for splat in splats {
            let c = splat.center
            let s = splat.scale
            let color = splat.color
            let q = splat.quat
            lines.append("\(c.x) \(c.y) \(c.z) \(s.x) \(s.y) \(s.z) \(color.x) \(color.y) \(color.z) \(splat.opacity) \(q.x) \(q.y) \(q.z) \(q.w)")
        }
        try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}
