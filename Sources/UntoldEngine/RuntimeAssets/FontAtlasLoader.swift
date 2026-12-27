//
//  FontAtlasLoader.swift
//  UntoldEngine
//
//  Loads a baked SDF font atlas (.utex) + its metrics sidecar (.fontmetrics.json)
//  into a FontAtlasAsset, process-wide cached by atlas path so entities sharing a
//  font only pay the JSON decode and texture upload once.
//
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Metal

enum FontAtlasLoader {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var cache: [String: FontAtlasAsset] = [:]

    /// Loads and caches a font atlas. Returns nil and logs on any failure (missing/
    /// malformed metrics JSON, or a texture the engine's .utex loader rejects).
    static func load(atlasURL: URL, metricsURL: URL, device: MTLDevice) -> FontAtlasAsset? {
        lock.lock()
        if let cached = cache[atlasURL.path] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        guard let metricsData = try? Data(contentsOf: metricsURL),
              let metrics = try? JSONDecoder().decode(FontAtlasMetrics.self, from: metricsData)
        else {
            handleError(.fontMetricsDecodeFailed, metricsURL.lastPathComponent)
            return nil
        }
        guard let nativeLoader = NativeTextureLoader(device: device) else {
            handleError(.textureFailedLoading, atlasURL.lastPathComponent)
            return nil
        }
        guard let texture = nativeLoader.loadTexture(from: atlasURL, label: "font_\(atlasURL.deletingPathExtension().lastPathComponent)") else {
            // NativeTextureLoader already logs the specific failure.
            return nil
        }

        let asset = FontAtlasAsset(texture: texture, metrics: metrics)
        lock.lock()
        cache[atlasURL.path] = asset
        lock.unlock()
        return asset
    }
}
