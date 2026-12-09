//
//  UntoldGSOutlierRejectionTests.swift
//  UntoldEngineTests
//
//  Tests for the stray/floater-splat rejection behind `UntoldGSCookOptions.outlierRejection`
//  (see issue #1440): the median/MAD statistic itself, and the end-to-end effect on a cook's
//  report and asset-level bounding box.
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

final class UntoldGSOutlierRejectionTests: XCTestCase {
    // MARK: - robustCenterStats / isOutlierCenter

    func testRobustStatsFlagAFarOutlierAgainstATightCluster() throws {
        var rng = SplitMix64Outlier(seed: 1)
        var positions: [SIMD3<Float>] = (0 ..< 300).map { _ in
            SIMD3<Float>(rng.unit() * 0.1, rng.unit() * 0.1, rng.unit() * 0.1)
        }
        positions.append(SIMD3<Float>(10000, 10000, 10000))

        let stats = try XCTUnwrap(robustCenterStats(count: positions.count, position: { positions[$0] }))
        for index in 0 ..< 300 {
            XCTAssertFalse(isOutlierCenter(positions[index], median: stats.median, mad: stats.mad, k: 8), "cluster point \(index)")
        }
        XCTAssertTrue(isOutlierCenter(positions[300], median: stats.median, mad: stats.mad, k: 8), "the far point")
    }

    func testDegenerateFlatAxisDoesNotFlagEveryPoint() throws {
        // Every point shares the same y: MAD on that axis is exactly zero without the floor.
        var rng = SplitMix64Outlier(seed: 2)
        let positions: [SIMD3<Float>] = (0 ..< 300).map { _ in
            SIMD3<Float>(rng.unit() * 2 - 1, 0, rng.unit() * 2 - 1)
        }
        let stats = try XCTUnwrap(robustCenterStats(count: positions.count, position: { positions[$0] }))
        XCTAssertEqual(stats.mad.y, 0)
        for (index, position) in positions.enumerated() {
            XCTAssertFalse(isOutlierCenter(position, median: stats.median, mad: stats.mad, k: 8), "flat-axis point \(index)")
        }
    }

    func testEmptyInputReturnsNil() {
        XCTAssertNil(robustCenterStats(count: 0, position: { _ in .zero }))
    }

    // MARK: - End-to-end cook

    func testCookDropsAFarOutlierAndTightensTheBoundingBox() throws {
        var rng = SplitMix64Outlier(seed: 3)
        var splats: [GaussianSplat] = (0 ..< 300).map { _ in
            makeOutlierTestSplat(center: [rng.unit() * 2 - 1, rng.unit() * 2 - 1, rng.unit() * 2 - 1])
        }
        splats.append(makeOutlierTestSplat(center: [50000, 50000, 50000]))

        let cooked = try UntoldGSCooker.cookStore(
            from: GaussianSplatAsset(splats: splats, sphericalHarmonics: nil),
            options: UntoldGSCookOptions(),
            emptySourceDescription: "empty",
            progress: UntoldGSCookProgressSink(control: nil, tierCount: 1)
        )
        XCTAssertEqual(cooked.report.prunedByOutlier, 1)
        XCTAssertEqual(cooked.store.count, 300)
        XCTAssertLessThan(cooked.boundingBox.max.x, 100, "the outlier no longer inflates the asset-level box")
    }

    func testCookWithOutlierRejectionOffKeepsEveryStraySplat() throws {
        var rng = SplitMix64Outlier(seed: 4)
        var splats: [GaussianSplat] = (0 ..< 300).map { _ in
            makeOutlierTestSplat(center: [rng.unit() * 2 - 1, rng.unit() * 2 - 1, rng.unit() * 2 - 1])
        }
        splats.append(makeOutlierTestSplat(center: [50000, 50000, 50000]))

        var options = UntoldGSCookOptions()
        options.outlierRejection = .off
        let cooked = try UntoldGSCooker.cookStore(
            from: GaussianSplatAsset(splats: splats, sphericalHarmonics: nil),
            options: options,
            emptySourceDescription: "empty",
            progress: UntoldGSCookProgressSink(control: nil, tierCount: 1)
        )
        XCTAssertEqual(cooked.report.prunedByOutlier, 0)
        XCTAssertEqual(cooked.store.count, 301)
        XCTAssertGreaterThan(cooked.boundingBox.max.x, 1000, "the outlier still inflates the box with rejection off")
    }

    /// A clean capture below `UntoldGSFormat.automaticOutlierRejectionMinimumSplats` is left
    /// untouched: not enough points for the statistic to distinguish noise from a legitimate,
    /// sparse minority (see the regression this guarded against in `GaussianProgressiveLODTest`).
    func testSmallCaptureIsUnaffectedRegardlessOfSpread() throws {
        XCTAssertLessThan(8, UntoldGSFormat.automaticOutlierRejectionMinimumSplats)
        let splats: [GaussianSplat] = [
            makeOutlierTestSplat(center: [0, 0, 0]),
            makeOutlierTestSplat(center: [0, 1, 0]),
            makeOutlierTestSplat(center: [0, 2, 0]),
            makeOutlierTestSplat(center: [0, 3, 0]),
            makeOutlierTestSplat(center: [0, 4, 0]),
            makeOutlierTestSplat(center: [0, 5, 0]),
            makeOutlierTestSplat(center: [10, 0, 0]),
            makeOutlierTestSplat(center: [10, 1, 0]),
        ]
        let cooked = try UntoldGSCooker.cookStore(
            from: GaussianSplatAsset(splats: splats, sphericalHarmonics: nil),
            options: UntoldGSCookOptions(),
            emptySourceDescription: "empty",
            progress: UntoldGSCookProgressSink(control: nil, tierCount: 1)
        )
        XCTAssertEqual(cooked.report.prunedByOutlier, 0)
        XCTAssertEqual(cooked.store.count, 8)
    }
}

private func makeOutlierTestSplat(center: SIMD3<Float>) -> GaussianSplat {
    GaussianSplat(
        center: SIMD4<Float>(center, 1),
        scale: [0.01, 0.01, 0.01, 1],
        color: [1, 1, 1, 1],
        quat: [1, 0, 0, 0],
        opacity: 0.9
    )
}

private struct SplitMix64Outlier {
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
