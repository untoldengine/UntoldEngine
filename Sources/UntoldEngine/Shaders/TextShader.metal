//
//  TextShader.metal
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

struct TextVertexOut {
    float4 position [[position]];
    float2 uv;
    float4 color;
};

// Triangle-strip quad corners for vertex_id 0..3: (0,0), (1,0), (0,1), (1,1).
inline float2 textQuadCorner(uint vertexId) {
    return float2(vertexId & 1, (vertexId >> 1) & 1);
}

// The atlas has v=0 at its top row while local space has corner.y=1 at the glyph's top edge,
// so v (unlike u) is flipped relative to the local-space corner.
inline float2 textGlyphUV(TextGlyphInstance glyph, float2 corner) {
    return glyph.uvRect.xy + float2(corner.x, 1.0 - corner.y) * glyph.uvRect.zw;
}

vertex TextVertexOut vertexTextShader(
    uint vertexId [[vertex_id]],
    uint instanceId [[instance_id]],
    const device TextGlyphInstance *instances [[buffer(textPassGlyphInstanceIndex)]],
    constant float3 &entityPosition [[buffer(textPassEntityPositionIndex)]],
    constant float4x4 &viewMatrix [[buffer(textPassViewMatrixIndex)]],
    constant float4x4 &projectionMatrix [[buffer(textPassProjMatrixIndex)]],
    constant float3 &billboardRight [[buffer(textPassBillboardRightIndex)]],
    constant float3 &billboardUp [[buffer(textPassBillboardUpIndex)]])
{
    TextGlyphInstance glyph = instances[instanceId];
    float2 corner = textQuadCorner(vertexId);

    // Local billboard space is y-up, baseline-relative, same convention as the baked glyph
    // bounding box -- no flip needed here.
    float2 localPos = glyph.localOffsetAndSize.xy + corner * glyph.localOffsetAndSize.zw;

    // billboardRight/Up are computed on the CPU from the camera's *position* relative to this
    // entity (a "look-at" billboard), not from the view matrix's rotation -- rotating the view
    // (turning your head in place, camera position unchanged) must not reorient the quad, only
    // translating the camera should. Deriving right/up from the view matrix's rows instead
    // (the camera's current look direction) made the text visibly swing/rotate from head
    // rotation alone, pivoting around whichever glyph sat at the local origin.
    float3 worldPosition = entityPosition + billboardRight * localPos.x + billboardUp * localPos.y;

    TextVertexOut out;
    out.position = projectionMatrix * viewMatrix * float4(worldPosition, 1.0);
    out.uv = textGlyphUV(glyph, corner);
    out.color = glyph.color;
    return out;
}

// Pins glyphs at a fixed pixel position on screen (a HUD/UI label) instead of billboarding in
// world space -- no view/projection matrix at all, straight pixel-to-NDC, mirroring how other
// screen-space passes in this engine (e.g. the Gaussian TBDR postprocess pass) skip any matrix
// multiply entirely for 2D overlay content.
vertex TextVertexOut vertexTextScreenShader(
    uint vertexId [[vertex_id]],
    uint instanceId [[instance_id]],
    const device TextGlyphInstance *instances [[buffer(textScreenPassGlyphInstanceIndex)]],
    constant float2 &screenAnchor [[buffer(textScreenPassAnchorIndex)]],
    constant float2 &viewportSize [[buffer(textScreenPassViewportIndex)]])
{
    TextGlyphInstance glyph = instances[instanceId];
    float2 corner = textQuadCorner(vertexId);

    float2 localPos = glyph.localOffsetAndSize.xy + corner * glyph.localOffsetAndSize.zw;
    // Local +y is up (ascender direction); screen pixels are y-down, so it subtracts.
    float2 pixelPos = screenAnchor + float2(localPos.x, -localPos.y);
    float2 ndc = float2((pixelPos.x / viewportSize.x) * 2.0 - 1.0, 1.0 - (pixelPos.y / viewportSize.y) * 2.0);

    TextVertexOut out;
    out.position = float4(ndc, 0.0, 1.0);
    out.uv = textGlyphUV(glyph, corner);
    out.color = glyph.color;
    return out;
}

fragment float4 fragmentTextShader(
    TextVertexOut in [[stage_in]],
    texture2d<float, access::sample> atlas [[texture(0)]])
{
    // mip_filter::linear matters here, not just mag/min: a label viewed from far away
    // minifies this texture, and the atlas now carries a real mip chain (see
    // UntoldFontAtlasWriter) specifically so the GPU can blend a properly pre-filtered
    // smaller mip instead of aliasing against mip 0's full-resolution texels -- that aliasing
    // showed up as moiré-like lines at the cell/glyph edges, worse the more minified the label.
    constexpr sampler atlasSampler(mag_filter::linear, min_filter::linear, mip_filter::linear, address::clamp_to_edge);
    float distance = atlas.sample(atlasSampler, in.uv).r;

    // The atlas encodes signed distance as 0.5 == the glyph edge, with values ABOVE 0.5
    // outside the ink (positiveOutside convention) -- so alpha is highest BELOW 0.5. A
    // one-texel-wide smoothstep around the edge, scaled by the sampled derivative, keeps
    // it antialiased at any on-screen size on top of the mip-filtered base sample.
    float edgeWidth = max(fwidth(distance), 1e-5);
    float alpha = smoothstep(0.5 + edgeWidth, 0.5 - edgeWidth, distance);

    if (alpha <= 0.001) {
        discard_fragment();
    }

    return float4(in.color.rgb, in.color.a * alpha);
}
