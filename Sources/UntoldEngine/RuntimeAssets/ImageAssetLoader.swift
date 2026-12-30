//
//  ImageAssetLoader.swift
//  UntoldEngine
//
//  Loads a baked 2D sprite texture (.utex) into an ImageAsset, process-wide cached by
//  path so entities sharing an image only pay the texture upload once.
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Metal

enum ImageAssetLoader {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var cache: [String: ImageAsset] = [:]

    /// Loads and caches an image asset. Returns nil and logs on any failure (a texture
    /// the engine's .utex loader rejects).
    static func load(url: URL, device: MTLDevice) -> ImageAsset? {
        lock.lock()
        if let cached = cache[url.path] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        guard let nativeLoader = NativeTextureLoader(device: device) else {
            handleError(.textureFailedLoading, url.lastPathComponent)
            return nil
        }
        guard let texture = nativeLoader.loadTexture(from: url, label: "image_\(url.deletingPathExtension().lastPathComponent)") else {
            // NativeTextureLoader already logs the specific failure.
            return nil
        }

        let asset = ImageAsset(texture: texture)
        lock.lock()
        cache[url.path] = asset
        lock.unlock()
        return asset
    }
}
