//
//  UntoldGSOutlierRejection.swift
//  UntoldEngine
//
//  Drops stray/floater splats — a common photogrammetry/NeRF capture artifact — before the
//  asset-level bounding box is computed, so a handful of far-flung points can't blow out the box
//  that `entityDistanceToCamera` and `CullingSystem` both key off of. See issue #1440.
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import simd

/// Whether a cook drops stray/floater splats before computing the asset-level bounding box.
public enum UntoldGSOutlierRejectionPolicy: Sendable, Equatable {
    /// Drops splats whose centre is more than `k` median-absolute-deviations from the median
    /// centre, on any axis. Self-scales to the capture's own spread, so one `k` works across a
    /// tiny object scan and a large room-scale capture alike. `k` is deliberately loose — this
    /// targets a capture's egregious stray points, not routine edge noise.
    case automatic(k: Float = 8)
    case off
}

/// Per-axis median and median-absolute-deviation of `count` centres given by `position`. `nil`
/// for an empty input. Three `Float` scratch arrays (one per axis, reused in place for the
/// deviation pass), the same order of scratch as the cooker's own budget-selection step.
func robustCenterStats(count: Int, position: (Int) -> SIMD3<Float>) -> (median: SIMD3<Float>, mad: SIMD3<Float>)? {
    guard count > 0 else { return nil }
    var xs = [Float](repeating: 0, count: count)
    var ys = [Float](repeating: 0, count: count)
    var zs = [Float](repeating: 0, count: count)
    for index in 0 ..< count {
        let p = position(index)
        xs[index] = p.x; ys[index] = p.y; zs[index] = p.z
    }
    xs.sort(); ys.sort(); zs.sort()
    let median = SIMD3<Float>(medianOfSorted(xs), medianOfSorted(ys), medianOfSorted(zs))
    // Reuses the sorted buffers for the deviation pass: their sorted order is no longer needed
    // once the median is read off, so there's no need for three more scratch arrays.
    for index in 0 ..< count {
        xs[index] = abs(xs[index] - median.x)
        ys[index] = abs(ys[index] - median.y)
        zs[index] = abs(zs[index] - median.z)
    }
    xs.sort(); ys.sort(); zs.sort()
    let mad = SIMD3<Float>(medianOfSorted(xs), medianOfSorted(ys), medianOfSorted(zs))
    return (median, mad)
}

/// Median of an already-sorted array.
private func medianOfSorted(_ sorted: [Float]) -> Float {
    guard !sorted.isEmpty else { return 0 }
    let mid = sorted.count / 2
    return sorted.count % 2 == 0 ? (sorted[mid - 1] + sorted[mid]) * 0.5 : sorted[mid]
}

/// Whether `position` is more than `k` MADs from `median` on any axis. A per-axis floor on `mad`
/// avoids a degenerate zero-spread axis (e.g. a perfectly flat capture) flagging every splat.
func isOutlierCenter(_ position: SIMD3<Float>, median: SIMD3<Float>, mad: SIMD3<Float>, k: Float) -> Bool {
    let floor: Float = 1e-4
    let deviation = simd_abs(position - median)
    let threshold = k * simd_max(mad, SIMD3<Float>(repeating: floor))
    return deviation.x > threshold.x || deviation.y > threshold.y || deviation.z > threshold.z
}

extension UntoldGSSplatStore {
    /// Drops splats flagged by `isOutlierCenter`, remapping `nonFiniteIndices` to match (same
    /// idiom as the budget prune in `UntoldGSCooker.finishCook`). Returns the number dropped.
    mutating func rejectOutliers(k: Float, nonFiniteIndices: inout [Int]) -> Int {
        guard count >= UntoldGSFormat.automaticOutlierRejectionMinimumSplats,
              let stats = robustCenterStats(count: count, position: { position($0) })
        else { return 0 }
        var survivors: [Int] = []
        survivors.reserveCapacity(count)
        for index in 0 ..< count where !isOutlierCenter(position(index), median: stats.median, mad: stats.mad, k: k) {
            survivors.append(index)
        }
        let dropped = count - survivors.count
        guard dropped > 0 else { return 0 }
        if !nonFiniteIndices.isEmpty {
            nonFiniteIndices = nonFiniteIndices.compactMap { old in
                var low = 0
                var high = survivors.count
                while low < high {
                    let mid = (low + high) / 2
                    if survivors[mid] < old { low = mid + 1 } else { high = mid }
                }
                return low < survivors.count && survivors[low] == old ? low : nil
            }
        }
        compact(keeping: survivors)
        return dropped
    }
}
