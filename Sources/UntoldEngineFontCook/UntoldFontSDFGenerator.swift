//
//  UntoldFontSDFGenerator.swift
//  UntoldEngineFontCook
//
//  Turns a binary glyph coverage mask into a signed distance field using 8SSEDT
//  (eight-points signed sequential Euclidean distance transform), the standard
//  two-pass algorithm behind most SDF-font tools (Valve's original technique,
//  libgdx Hiero, etc). Pure math, no CoreText dependency, so it is directly
//  unit-testable against synthetic bitmaps.
//
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

enum UntoldFontSDFGenerator {
    /// Sign convention: positive outside the glyph, negative inside. Mirrors the
    /// `sdfConvention` field persisted in the metrics sidecar so a later runtime
    /// milestone never has to guess it.
    private struct OffsetVector {
        var dx: Int
        var dy: Int

        static let farAway = OffsetVector(dx: 9999, dy: 9999)

        var squaredLength: Int {
            dx * dx + dy * dy
        }
    }

    /// Signed distance, in input-grid pixels, for every pixel of `coverage`. Positive
    /// outside the glyph's ink, negative inside.
    static func signedDistanceField(coverage: [UInt8], width: Int, height: Int) -> [Float] {
        precondition(coverage.count == width * height, "coverage buffer must match width*height")

        var inside = [Bool](repeating: false, count: coverage.count)
        for index in coverage.indices {
            inside[index] = coverage[index] >= 128
        }
        var outside = [Bool](repeating: false, count: coverage.count)
        for index in inside.indices {
            outside[index] = !inside[index]
        }

        let distanceToNearestOutside = eightPointsEuclideanDistanceTransform(seeds: outside, width: width, height: height)
        let distanceToNearestInside = eightPointsEuclideanDistanceTransform(seeds: inside, width: width, height: height)

        var signed = [Float](repeating: 0, count: coverage.count)
        for index in signed.indices {
            if inside[index] {
                signed[index] = -distanceMagnitude(distanceToNearestOutside[index])
            } else {
                signed[index] = distanceMagnitude(distanceToNearestInside[index])
            }
        }
        return signed
    }

    /// Averages `supersample x supersample` blocks of `distances` down to `cellSize x cellSize`,
    /// then normalizes into a 16-bit unorm channel: `distance == -spread -> 0`,
    /// `distance == 0 -> 0.5`, `distance == +spread -> 1.0`, clamped beyond that range.
    static func downsampleAndEncode(
        distances: [Float], width: Int, height: Int, supersample: Int, cellSize: Int, spread: Float
    ) -> [UInt16] {
        precondition(width == cellSize * supersample && height == cellSize * supersample)
        var output = [UInt16](repeating: 0, count: cellSize * cellSize)
        let sampleCount = Float(supersample * supersample)

        for cellY in 0 ..< cellSize {
            for cellX in 0 ..< cellSize {
                var sum: Float = 0
                for sy in 0 ..< supersample {
                    let py = cellY * supersample + sy
                    let rowStart = py * width + cellX * supersample
                    for sx in 0 ..< supersample {
                        sum += distances[rowStart + sx]
                    }
                }
                // distances are in supersampled-grid pixels; convert back to output-pixel units.
                let averageDistanceInOutputPixels = (sum / sampleCount) / Float(supersample)
                output[cellY * cellSize + cellX] = encode(distance: averageDistanceInOutputPixels, spread: spread)
            }
        }
        return output
    }

    static func encode(distance: Float, spread: Float) -> UInt16 {
        let normalized = (distance / spread) * 0.5 + 0.5
        let clamped = min(max(normalized, 0), 1)
        return UInt16((clamped * 65535).rounded())
    }

    static func decode(_ encoded: UInt16, spread: Float) -> Float {
        let normalized = Float(encoded) / 65535
        return (normalized - 0.5) * 2 * spread
    }

    private static func distanceMagnitude(_ vector: OffsetVector) -> Float {
        sqrt(Float(vector.squaredLength))
    }

    /// Two-pass 8SSEDT: each pixel stores the offset vector to the nearest `true` pixel in
    /// `seeds`, propagated from its 4 already-visited neighbors on each pass (top-left to
    /// bottom-right, then the reverse), so every pixel sees all 8 neighbors across both passes.
    private static func eightPointsEuclideanDistanceTransform(seeds: [Bool], width: Int, height: Int) -> [OffsetVector] {
        var grid = [OffsetVector](repeating: .farAway, count: seeds.count)
        for index in seeds.indices where seeds[index] {
            grid[index] = OffsetVector(dx: 0, dy: 0)
        }

        func compare(_ best: inout OffsetVector, _ x: Int, _ y: Int, _ offsetX: Int, _ offsetY: Int) {
            let nx = x + offsetX
            let ny = y + offsetY
            guard nx >= 0, nx < width, ny >= 0, ny < height else { return }
            let neighbor = grid[ny * width + nx]
            let candidate = OffsetVector(dx: neighbor.dx + offsetX, dy: neighbor.dy + offsetY)
            if candidate.squaredLength < best.squaredLength {
                best = candidate
            }
        }

        for y in 0 ..< height {
            for x in 0 ..< width {
                var best = grid[y * width + x]
                compare(&best, x, y, -1, 0)
                compare(&best, x, y, 0, -1)
                compare(&best, x, y, -1, -1)
                compare(&best, x, y, 1, -1)
                grid[y * width + x] = best
            }
        }
        for y in stride(from: height - 1, through: 0, by: -1) {
            for x in stride(from: width - 1, through: 0, by: -1) {
                var best = grid[y * width + x]
                compare(&best, x, y, 1, 0)
                compare(&best, x, y, 0, 1)
                compare(&best, x, y, 1, 1)
                compare(&best, x, y, -1, 1)
                grid[y * width + x] = best
            }
        }
        return grid
    }
}
