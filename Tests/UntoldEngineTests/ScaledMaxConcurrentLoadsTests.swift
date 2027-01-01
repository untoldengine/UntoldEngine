//
//  ScaledMaxConcurrentLoadsTests.swift
//  UntoldEngine
//
//  scaledMaxConcurrentLoads (AssetLoadingState.swift) sizes BoundedAsyncLoadDispatcher's
//  and PackLoadDispatcher's concurrency window. A flat 8 was safe on many-core
//  Macs/Simulators but could exhaust a low-core device's cooperative thread pool,
//  deadlocking scene/pack loads (GH #1484) -- these tests pin the scaling formula.
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

@testable import UntoldEngine
import XCTest

final class ScaledMaxConcurrentLoadsTests: XCTestCase {
    func testNeverExceedsCoreCountMinusOne() {
        for cores in 1 ... 64 {
            let cap = scaledMaxConcurrentLoads(processorCount: cores)
            XCTAssertLessThanOrEqual(cap, max(2, cores - 1), "cap must leave at least one thread free once there's headroom to do so (cores: \(cores))")
        }
    }

    func testNeverDropsBelowTwoEvenOnASingleCoreDevice() {
        XCTAssertEqual(scaledMaxConcurrentLoads(processorCount: 1), 2)
        XCTAssertEqual(scaledMaxConcurrentLoads(processorCount: 2), 2)
        XCTAssertEqual(scaledMaxConcurrentLoads(processorCount: 3), 2)
    }

    func testMatchesTheA13SixCoreRepro() {
        // GH #1484's repro device: an A13 (6 cores) deadlocked at the old flat cap of 8.
        XCTAssertEqual(scaledMaxConcurrentLoads(processorCount: 6), 5)
    }

    func testCapsAtEightOnManyCoreDevices() {
        XCTAssertEqual(scaledMaxConcurrentLoads(processorCount: 9), 8)
        XCTAssertEqual(scaledMaxConcurrentLoads(processorCount: 16), 8)
        XCTAssertEqual(scaledMaxConcurrentLoads(processorCount: 100), 8)
    }

    func testScalesLinearlyBetweenTheFloorAndTheCeiling() {
        XCTAssertEqual(scaledMaxConcurrentLoads(processorCount: 4), 3)
        XCTAssertEqual(scaledMaxConcurrentLoads(processorCount: 8), 7)
        XCTAssertEqual(scaledMaxConcurrentLoads(processorCount: 9), 8)
    }
}
