//
//  ImageAsset.swift
//  UntoldEngine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation
import Metal

/// A loaded 2D image/sprite texture, ready to be drawn by the screen-space image render pass.
public final class ImageAsset {
    public let texture: MTLTexture

    init(texture: MTLTexture) {
        self.texture = texture
    }
}
