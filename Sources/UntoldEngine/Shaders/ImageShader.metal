//
//  ImageShader.metal
//  UntoldEngine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#include <metal_stdlib>
#include "../../CShaderTypes/ShaderTypes.h"
using namespace metal;

struct ImageVertexOut {
    float4 position [[position]];
    float2 uv;
};

// Triangle-strip quad corners for vertex_id 0..3: (0,0), (1,0), (0,1), (1,1).
inline float2 imageQuadCorner(uint vertexId) {
    return float2(vertexId & 1, (vertexId >> 1) & 1);
}

// Pins the sprite at a fixed pixel position on screen (a HUD/UI image) -- no view/projection
// matrix at all, straight pixel-to-NDC, same convention as vertexTextScreenShader.
vertex ImageVertexOut vertexImageScreenShader(
    uint vertexId [[vertex_id]],
    constant float2 &size [[buffer(imagePassSizeIndex)]],
    constant float4 &uvRect [[buffer(imagePassUVRectIndex)]],
    constant float2 &screenAnchor [[buffer(imagePassAnchorIndex)]],
    constant float2 &viewportSize [[buffer(imagePassViewportIndex)]])
{
    float2 corner = imageQuadCorner(vertexId);
    // Unlike text's baseline-relative glyph quads, an image has no ascender/baseline concept
    // -- local space is y-down, matching screen pixels directly, so the anchor point is always
    // the quad's top-left corner and it grows right+down from there, like any other UI rect.
    float2 localPos = corner * size;
    float2 pixelPos = screenAnchor + localPos;
    float2 ndc = float2((pixelPos.x / viewportSize.x) * 2.0 - 1.0, 1.0 - (pixelPos.y / viewportSize.y) * 2.0);

    ImageVertexOut out;
    out.position = float4(ndc, 0.0, 1.0);
    // No flip needed: the texture's v=0 row is already its top row (NativeTextureLoader
    // uploads rows in source order), which now matches corner.y=0 being the quad's top edge.
    out.uv = uvRect.xy + corner * uvRect.zw;
    return out;
}

fragment float4 fragmentImageShader(
    ImageVertexOut in [[stage_in]],
    constant float4 &tint [[buffer(imagePassTintIndex)]],
    texture2d<float, access::sample> image [[texture(0)]])
{
    constexpr sampler imageSampler(mag_filter::linear, min_filter::linear, mip_filter::linear, address::clamp_to_edge);
    float4 sampleColor = image.sample(imageSampler, in.uv);
    return sampleColor * tint;
}
