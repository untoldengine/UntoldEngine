//
//  ShaderTypes.h
//  UntoldEngine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.


//
//  ShaderTypes.h
//  UntoldEngine
//
//  Created by Harold Serrano on 5/17/23.
//

//
//  Header containing types and enum constants shared between Metal shaders and Swift source
//
#ifndef ShaderTypes_h
#define ShaderTypes_h

#ifdef __METAL_VERSION__
#define NS_ENUM(_type, _name) enum _name : _type _name; enum _name : _type
typedef metal::int32_t EnumBackingType;
#else
#import <Foundation/Foundation.h>
typedef NSInteger EnumBackingType;
#endif

#include <simd/simd.h>

#define BLOCK_SIZE 256

typedef struct
{
    matrix_float4x4 projectionMatrix;
    matrix_float4x4 viewMatrix;
    matrix_float4x4 modelViewMatrix;
    matrix_float3x3 normalMatrix;
    matrix_float4x4 modelMatrix;
    simd_float3 cameraPosition;
    // For the velocity the opaque pass writes per pixel: this frame's view-projection without
    // its jitter, the previous frame's (of the same eye), and the model matrix the entity was
    // drawn with the previous frame.
    matrix_float4x4 unjitteredViewProjectionMatrix;
    matrix_float4x4 prevViewProjectionMatrix;
    matrix_float4x4 prevModelMatrix;
} Uniforms;


typedef struct{
    simd_float4 attenuation;
    simd_float3 position;
    simd_float3 color;
    float intensity;
    float radius;
}PointLightUniform;

typedef struct{
    simd_float4 attenuation;
    // Emission direction from the spot light into the scene.
    simd_float3 direction;
    simd_float3 position;
    simd_float3 color;
    float intensity;
    float innerCone;
    float outerCone;
    float radius;
}SpotLightUniform;

typedef struct{
    simd_float3 position;
    simd_float3 color;
    // LTC polygon/front normal used to choose rectangle winding in the area-light shader.
    simd_float3 forward;
    simd_float3 right;
    simd_float3 up;
    simd_float2 bounds;
    float intensity;
    float range;
    float nearSourceSuppressionRadius;
    bool twoSided;
    
}AreaLightUniform;

// Upload 6 planes as float4(nx, ny, nz, d)
struct FrustumPlanes {
    simd_float4 p[6];
};

struct EntityAABB {
    simd_float4 center;
    simd_float4 halfExtent;
    uint index; // upper 32 bits of EntityID
    uint version; // lower 32 bits of EntityID
    uint pad0;
    uint pad1;
};

typedef enum{
    gridPassPositionIndex,
    gridPassUniformIndex,
}GridPassBufferIndices;

typedef enum{
    skyPassPositionIndex,
    skyPassUniformIndex,
}SkyPassBufferIndices;

// Uniforms for the procedural atmospheric sky background pass. invViewMatrix/invProjectionMatrix
// let the vertex shader reconstruct a world-space ray per pixel; sunDirection/sunColor/sunIntensity
// are sourced from the engine's active directional light so the sun position drives the sky's
// appearance. Physical scattering constants (Rayleigh/Mie/ozone coefficients, planet/atmosphere
// radii) live as `constant` values inside SkyShader.metal, not here, so they can later be promoted
// into LUT precompute passes (Transmittance/Sky-View/Aerial Perspective) without changing this struct.
typedef struct
{
    matrix_float4x4 invViewMatrix;
    matrix_float4x4 invProjectionMatrix;
    simd_float3 cameraPosition;
    simd_float3 sunDirection;
    simd_float3 sunColor;
    float sunIntensity;
} SkyUniforms;

typedef enum{
    modelPassVerticesIndex,
    modelPassNormalIndex,
    modelPassUVIndex,
    modelPassTangentIndex,
    modelPassJointIdIndex,
    modelPassJointWeightsIndex,
    modelPassBitangentIndex,
    modelPassUniformIndex,
    modelPassJointTransformIndex,
    modelPassHasArmature,
    modelPassOccluderShrinkIndex,
    // The ModelInstanceUniform records of an instanced draw (vertexModelInstancedShader).
    modelPassInstanceIndex,
}ModelPassBufferIndices;
typedef enum{
    modelPassFragmentUniformIndex,
    modelPassFragmentHasNormalTextureIndex,
    modelPassFragmentMaterialParameterIndex,
    modelPassFragmentSTScaleIndex,
    modelPassFragmentPOMQualityIndex,
    modelPassFragmentNormalIsPackedXYIndex,
    // Per-fragment indirect lighting: the light pass's inputs the geometry shares.
    modelPassFragmentCSMUniformsIndex,
    modelPassFragmentLightParamsIndex,
    modelPassFragmentIBLParamIndex,
    modelPassFragmentIBLRotationAngleIndex,
    // Per-fragment lighting: the light quad's other inputs, when the geometry lights itself whole.
    modelPassFragmentPointLightsIndex,
    modelPassFragmentSpotLightsIndex,
    modelPassFragmentAreaLightsIndex,
    modelPassFragmentPointShadowUniformIndex,
    modelPassFragmentSpotShadowUniformIndex,
}ModelPassFragmentBufferIndices;

// What one instance of an instanced model draw has of its own: its transforms. Draws that
// share their meshes, materials and ghost opacity are encoded once, with a record per
// instance; the draw's base instance is the index of its first record. Only the vertex
// stage reads the records; the fragment stage is fragmentModelShader, bound as for a
// single draw.
typedef struct
{
    matrix_float4x4 modelViewMatrix;
    matrix_float4x4 modelMatrix;
    // The model matrix the instance was drawn with the previous frame, for the velocity
    // (see Uniforms.prevModelMatrix).
    matrix_float4x4 prevModelMatrix;
    matrix_float3x3 normalMatrix;
} ModelInstanceUniform;

typedef enum{
    deformationPassInPositionIndex,
    deformationPassInNormalIndex,
    deformationPassInTangentIndex,
    deformationPassJointIdIndex,
    deformationPassJointWeightsIndex,
    deformationPassJointTransformIndex,
    deformationPassOutPositionIndex,
    deformationPassOutNormalIndex,
    deformationPassOutTangentIndex,
    deformationPassParamsIndex,
    deformationPassOmegaIndex,
    deformationPassMorphPositionDeltaIndex,
    deformationPassMorphNormalDeltaIndex,
}DeformationPassBufferIndices;

typedef struct{
    unsigned int vertexCount;
    unsigned int hasMorphDeltas;
}DeformationPassParams;

// One sparse morph delta entry; must match UntoldMorphSparseEntryV1 (16 B).
// Delta components are float16 bit patterns.
typedef struct{
    unsigned int vertexIndex;
    unsigned short dPosition[3];
    unsigned short dNormal[3];
}MorphSparseEntry;

typedef enum{
    morphPassEntriesIndex,
    morphPassPositionDeltaIndex,
    morphPassNormalDeltaIndex,
    morphPassParamsIndex,
}MorphPassBufferIndices;

typedef struct{
    unsigned int entryOffset;
    unsigned int entryCount;
    unsigned int vertexCount;
    float weightTimesScale;
}MorphPassParams;

// Per-joint rigid transform + scale for dual-quaternion skinning, converted
// from the joint matrix palette by the deformDualQuatPalette kernel.
typedef struct{
    simd_float4 real;   // rotation quaternion (x, y, z, w)
    simd_float4 dual;   // 0.5 * translation ⊗ real
    simd_float4 scale;  // per-axis scale factored out of the matrix, w unused
}JointDualQuat;

typedef enum{
    dualQuatPaletteJointTransformIndex,
    dualQuatPaletteOutIndex,
    dualQuatPaletteParamsIndex,
}DualQuatPaletteBufferIndices;

typedef struct{
    unsigned int jointCount;
}DualQuatPaletteParams;

// One Direct Delta Mush precomputed matrix per (vertex, influencing joint):
// the upper triangle of the symmetric 4x4 smoothed homogeneous outer-product
// sum, in row-major order [a00,a01,a02,a03,a11,a12,a13,a22,a23,a33].
// Four entries per vertex; jointIndex 0xFFFFFFFF marks an unused slot.
typedef struct{
    unsigned int jointIndex;
    float m[10];
}DDMOmegaEntry;

#define DDM_OMEGAS_PER_VERTEX 4

// MARK: - Volumetric muscles (XPBD)

typedef enum{
    musclePassPositionsIndex,            // float4: xyz + inverse mass in w
    musclePassPositionsOutIndex,         // solve destination (ping-pong)
    musclePassPrevPositionsIndex,
    musclePassParticleInfoIndex,         // MuscleParticleInfo per particle
    musclePassEdgesIndex,                // MuscleEdge
    musclePassTetsIndex,                 // MuscleTet (skin wrap only)
    musclePassTrianglesIndex,            // MuscleSurfaceTriangle (closed surface per muscle)
    musclePassParticleEdgeOffsetsIndex,  // uint, particleCount + 1 (CSR)
    musclePassParticleEdgeListIndex,     // uint edge indices
    musclePassParticleTriOffsetsIndex,   // uint, particleCount + 1 (CSR)
    musclePassParticleTriListIndex,      // uint triangle indices
    musclePassGradientsIndex,            // float4 per particle: volume gradient, w = invMass * |grad|^2
    musclePassMuscleParamsIndex,         // MuscleFrameParams per muscle
    musclePassParamsIndex,               // MuscleSimParams
    musclePassSkinBindingIndex,          // MuscleSkinBinding per skin vertex
    musclePassSkinPositionsIndex,        // deformed skin streams, updated in place
    musclePassSkinNormalsIndex,
    musclePassSkinTangentsIndex,
}MusclePassBufferIndices;

#define MUSCLE_ATTACHMENT_FREE 0
#define MUSCLE_ATTACHMENT_ORIGIN 1
#define MUSCLE_ATTACHMENT_INSERTION 2
// Ring centre: not simulated, follows the mean of its ring (skin wrap tets).
#define MUSCLE_ATTACHMENT_CENTER 3

// Static per-particle data of a muscle cage.
typedef struct{
    simd_float4 restPosition;   // bind-pose model space; w = axial parameter t in [0, 1]
    simd_float4 restRadial;     // rest offset from the muscle axis at t (w unused)
    unsigned int muscleIndex;
    unsigned int attachment;    // MUSCLE_ATTACHMENT_*
    unsigned int ringSegments;  // centres: number of ring particles that follow
    unsigned int pad0;
}MuscleParticleInfo;

typedef struct{
    unsigned int a;
    unsigned int b;
    float restLength;
    float fiber;                // 1 = runs along the fibers (contracts with activation)
}MuscleEdge;

// Skin-wrap interpolation cell (ring centre + ring pair wedge split).
typedef struct{
    simd_uint4 vertices;
    float restVolume;
    unsigned int muscleIndex;
    unsigned int pad0;
    unsigned int pad1;
}MuscleTet;

// Outward-oriented surface triangle of a muscle's closed cage.
typedef struct{
    unsigned int a;
    unsigned int b;
    unsigned int c;
    unsigned int muscleIndex;
}MuscleSurfaceTriangle;

// Per-muscle, per-frame parameters computed on the CPU from the skeleton pose.
typedef struct{
    simd_float4x4 originJoint;       // bind space -> current model space, origin joint
    simd_float4x4 insertionJoint;    // same, insertion joint
    simd_float4x4 referenceRotation; // minimal rotation taking the rest axis to the current axis
    simd_float4 originCurrent;       // xyz current origin attachment point
    simd_float4 insertionCurrent;    // xyz current insertion attachment point
    simd_float4 capsuleA0;           // origin bone capsule start; radius in w
    simd_float4 capsuleA1;           // origin bone capsule end
    simd_float4 capsuleB0;           // insertion bone capsule start; radius in w
    simd_float4 capsuleB1;
    float fiberScale;                // rest-length multiplier of fiber edges (activation)
    float fiberAlpha;                // fiber compliance / dt^2
    float crossAlpha;                // cross-fiber compliance / dt^2
    float volumeAlpha;               // volume compliance / dt^2
    float damping;                   // velocity damping per second
    float skinWeight;                // multiplier on the skin binding weight
    float restVolume;                // closed-cage rest volume
    float pad0;
    unsigned int particleStart;      // first particle of this muscle
    unsigned int particleCount;
    unsigned int pad1;
    unsigned int pad2;
}MuscleFrameParams;

typedef struct{
    unsigned int particleCount;
    unsigned int skinVertexCount;
    float dt;                        // substep length
    float relaxation;                // averaged-Jacobi relaxation
    simd_float4 gravity;             // model space; w unused
    float maxVelocity;
    unsigned int pad0;
    unsigned int pad1;
    unsigned int pad2;
}MuscleSimParams;

// Skin-wrap binding of one skin vertex to the nearest muscle tet.
typedef struct{
    simd_float4 barycentric;
    unsigned int tetIndex;           // 0xFFFFFFFF = unbound
    float weight;
    unsigned int pad0;
    unsigned int pad1;
}MuscleSkinBinding;

#define MUSCLE_SKIN_UNBOUND 0xFFFFFFFFu

// MARK: - ML deformer (PCA decode)

typedef enum{
    mlDecodePositionsIndex,        // deformed skin positions, updated in place
    mlDecodeNormalsIndex,
    mlDecodeActiveIndicesIndex,    // uint per active vertex: mesh-local vertex index
    mlDecodeDeltaMeanIndex,        // half[activeCount * 6]
    mlDecodeBasisIndex,            // half[componentCount * activeCount * 6]
    mlDecodeCoefficientsIndex,     // float[componentCount]
    mlDecodeParamsIndex,
}MLDecodeBufferIndices;

// Deformation override: vertices whose deformed position and normal are
// supplied from outside (a cloth simulation driving part of a skinned
// mesh); runs last in the deformation pass.
typedef enum{
    deformOverrideIndicesIndex,    // uint per entry: mesh-local vertex index
    deformOverridePositionsIndex,  // float4 per entry, model space
    deformOverrideNormalsIndex,    // float4 per entry, model space
    deformOverrideOutPositionIndex,
    deformOverrideOutNormalIndex,
    deformOverrideParamsIndex,
}DeformOverrideBufferIndices;

typedef struct{
    uint count;
}DeformOverrideParams;

typedef struct{
    unsigned int activeCount;
    unsigned int vertexCount;
    unsigned int componentCount;
    float weight;                  // blend of the decoded delta (0...1)
}MLDecodeParams;


/// Function constants of the model fragment shader (`fragmentModelShader`).
typedef enum{
    /// bool: whether a draw through the pipeline may discard fragments (an alpha-masked or
    /// blended material, a dither fade). False compiles the discards out, which lets the
    /// GPU resolve visibility before it shades: hidden fragments are never shaded.
    modelFunctionConstantMayDiscard = 0,
    /// True evaluates the image-based light and the sun's cascade shadow once per fragment
    /// and writes them into the G-buffer (the emissive attachment: indirect light added to
    /// the emissive, the shadow factor in alpha); the light pass then adds them from there
    /// instead of computing them once per sample. `setRendering(.perFragmentIndirectLighting)`.
    modelFunctionConstantIndirectInGBuffer = 3,
    /// True lights the surface whole once per fragment — the direct light of the sun, the
    /// point, spot and area lights with their shadows, over the indirect light of
    /// `modelFunctionConstantIndirectInGBuffer`, which it needs — and writes the lit colour to
    /// the attachment the light pass would write, so that pass stands down.
    /// `setRendering(.perFragmentLighting)`.
    modelFunctionConstantLitInGBuffer = 5
}ModelFunctionConstants;

/// Function constants of `fragmentLightShaderTBDR`. The indices share one space with the
/// model shader's across the library, so they continue its numbering.
typedef enum{
    /// True takes the indirect light and the sun's shadow from the G-buffer, where the
    /// geometry wrote them once per fragment (`modelFunctionConstantIndirectInGBuffer`).
    lightFunctionConstantIndirectFromGBuffer = 4
}LightFunctionConstants;

typedef enum{
    prePassGizmoBufferIndex,
    prePassPassthroughBufferIndex,
    prePassSSAOEnabledIndex,
    prePassGaussianLayerIndex      // bool: the Gaussian pass drew its layer this frame
}PrePassBufferIndices;

typedef enum{
    debugPassModeIndex,
    debugPassFrustumPlanesIndex,
    debugPassReverseZIndex
}DebugPassBufferIndices;

typedef enum{
    prePassFinalTextureIndex,
    prePassEnvTextureIndex,
    prePassDepthTextureIndex,
    prePassGizmoTextureIndex,
    prePassGaussianTextureIndex,
    prePassSSAOTextureIndex,
}PrePassTextureIndices;

typedef enum{
    lightPassLightOrthoViewMatrixIndex,
    lightPassCameraPositionIndex,
    lightPassLightParamsIndex,
    lightPassPointLightsIndex,
    lightPassPointLightsCountIndex,
    lightPassIBLParamIndex,
    lightPassIBLRotationAngleIndex,
    lightPassSpotLightsIndex,
    lightPassSpotLightsCountIndex,
    lightPassAreaLightsIndex,
    lightPassAreaLightsCountIndex,
    lightPassGameModeIndex,
    lightPassSSAOEnabledIndex,
    lightPassSpotShadowUniformIndex,
    lightPassPointShadowUniformIndex
}LightPassBufferIndices;

typedef enum{
    modelPassBaseTextureIndex,
    modelPassRoughnessTextureIndex,
    modelPassMetallicTextureIndex,
    modelPassNormalTextureIndex,
    modelPassHeightTextureIndex,
    modelPassEmissiveTextureIndex,
    // Per-fragment indirect lighting: the light pass's textures the geometry shares.
    modelPassIBLIrradianceTextureIndex,
    modelPassIBLSpecularTextureIndex,
    modelPassIBLBRDFTextureIndex,
    modelPassCSMShadowTextureIndex,
    // Per-fragment lighting: the light quad's other textures, when the geometry lights itself whole.
    modelPassAreaLTCMagTextureIndex,
    modelPassAreaLTCMatTextureIndex,
    modelPassPointShadowTextureIndex,
    modelPassSpotShadowTextureIndex,
}ModelPassTextureIndices;

typedef enum{
    modelPassBaseSamplerIndex,
    modelPassNormalSamplerIndex,
    modelPassMaterialSamplerIndex,
    modelPassHeightSamplerIndex
}ModelPassSamplerIndices;

typedef enum{
    lightPassAlbedoTextureIndex,
    lightPassNormalTextureIndex,
    lightPassPositionTextureIndex,
    lightPassMaterialTextureIndex,
    lightPassShadowTextureIndex,
    lightPassSSAOTextureIndex,
    lightPassIBLIrradianceTextureIndex,
    lightPassIBLSpecularTextureIndex,
    lightPassIBLBRDFMapTextureIndex,
    lightPassAreaLTCMagTextureIndex,
    lightPassAreaLTCMatTextureIndex,
    lightPassSpotShadowTextureIndex,
    lightPassPointShadowTextureIndex
}LightPassTextureIndices;

typedef enum{
    envPassPositionIndex,
    envPassNormalIndex,
    envPassUVIndex,
    envPassConstantIndex,
    envPassRotationAngleIndex
}EnvironmentPassBufferIndices;

typedef enum{
    toneMapPassColorTextureIndex,
    toneMapPassToneMappingIndex,
    toneMapPassExposureIndex,
    toneMapPassGammaIndex,
}ToneMapPassBufferIndices;

typedef enum{
    colorGradingPassColorTextureIndex,
    colorGradingPassBrightnessIndex,
    colorGradingPassContrastIndex,
    colorGradingPassSaturationIndex,
    colorGradingPassExposureIndex,
    colorGradingWhiteBalanceCoeffsIndex,
    colorGradingPassEnabledIndex
}ColorGradingPassBufferIndices;

typedef enum {
    lookPassColorLUTTextureIndex = 1,    // texture(0) is the look pass's sceneTexture
} LookPassLUTTextureIndices;

typedef enum{
    colorLUTEnabledIndex = 7,    // starts after ColorGradingPassBufferIndices (0-6) — both
                                 // enums bind buffers on the same fragmentLookShader
    colorLUTShaperMinStopsIndex,
    colorLUTShaperMaxStopsIndex,
    colorLUTSizeIndex,
}ColorLUTPassBufferIndices;

typedef enum {
    colorGradeLUTTextureIndex = 2,   // texture(0)=sceneTexture, texture(1)=colorLUTTexture (whole-transform bake)
} LookPassGradeLUTTextureIndices;

typedef enum{
    // An externally-authored .cube LUT (see CubeLUTLoader.swift), applied as a
    // post-tonemap creative grade -- independent of, and composable with,
    // ColorLUTPassBufferIndices above (which replaces the tonemap entirely).
    colorGradeLUTEnabledIndex = 11,   // starts after ColorLUTPassBufferIndices (7-10)
    colorGradeLUTDomainMinIndex,
    colorGradeLUTDomainMaxIndex,
}ColorGradeLUTPassBufferIndices;

// Selects which native tonemap operator the look pass runs when colorLUTEnabled
// (the whole-transform bake) is off. Only meaningful in that branch -- the
// baked LUT and the .cube grade above are unaffected by this selector.
typedef enum {
    tonemapOperatorSelectIndex = 14,   // starts after ColorGradeLUTPassBufferIndices (11-13)
} TonemapSelectBufferIndices;

typedef enum {
    tonemapOperatorACES = 0,
    tonemapOperatorAgX = 1,
    /// No tone map: the scene's linear colour as it is, for a mixed-immersion space where
    /// the passthrough sets the display's response and the compositor applies it.
    tonemapOperatorNone = 2,
} TonemapOperatorID;

// The Gaussian pass's layer on the look pass: a splat pixel is display-referred already
// (blended in the capture's own space, decoded once in the pre-composite) and keeps its colour
// through the grade and the tone map; a partly covered pixel has only the scene behind the
// splats graded. The gizmo layer says which pixels the pre-composite let the editor's gizmo
// override, so those are graded whole.
typedef enum {
    lookPassSplatCoverageTextureIndex = 3,   // texture(0..2) above: the splat layer, premultiplied
    lookPassGizmoTextureIndex = 4,
    lookPassDepthTextureIndex = 5,   // the opaque depth, when the look pass presents the frame itself
} LookPassSplatTextureIndices;

typedef enum {
    lookPassSplatMaskIndex = 15,   // starts after TonemapSelectBufferIndices (14)
    lookPassGizmoOverrideIndex = 16,   // bool: the gizmo layer overrides pixels (the editor, not game mode)
    lookPassEncodingModeIndex = 17,   // int: the display's encoding, when the look pass presents the frame itself
    lookPassColorPrimariesIndex = 18,   // int: ColorPrimariesID, the primaries the scene is shown with
} LookPassSplatBufferIndices;

/// The primaries the look pass shows the scene with: its sRGB colour as it is, or the colour
/// taken as Display P3 coordinates and shown with the panel's wider primaries, as RealityKit
/// shows a mixed-immersion scene (its colours measure as the P3→sRGB matrix of their sRGB
/// values, to a count).
typedef enum {
    colorPrimariesSRGB = 0,
    colorPrimariesDisplayP3 = 1,
} ColorPrimariesID;

typedef enum{
    colorCorrectionPassColorTextureIndex,
    colorCorrectionPassTemperatureIndex,
    colorCorrectionPassTintIndex,
    colorCorrectionPassLiftIndex,
    colorCorrectionPassGammaIndex,
    colorCorrectionPassGainIndex,
    colorCorrectionPassEnabledIndex
}ColorCorrectionPassBufferIndices;

typedef enum{
    blurPassDirectionIndex,
    blurPassRadiusIndex,
    blurPassEnabledIndex
}BlurPassBufferIndices;

typedef enum{
    bloomThresholdPassCutoffIndex,
    bloomThresholdPassIntensityIndex,
    bloomThresholdPassEnabledIndex
}BloomThresholdBufferIndices;

typedef enum{
    bloomCompositePassIntensityIndex,
    bloomCompositePassEnabledIndex
}BloomCompositeBufferIndices;

typedef enum{
    vignettePassIntensityIndex,
    vignettePassRadiusIndex,
    vignettePassSoftnessIndex,
    vignettePassCenterIndex,
    vignettePassEnabledIndex
}VignetteBufferIndices;

typedef enum{
    chromaticAberrationPassIntensityIndex,
    chromaticAberrationPassCenterIndex,
    chromaticAberrationPassEnabledIndex
}ChromaticAberrationBufferIndices;

typedef enum{
    ssaoPassRadiusIndex,
    ssaoPassBiasIndex,
    ssaoPassIntensityIndex,
    ssaoPassEnabledIndex,
    ssaoPassViewPortIndex,
    ssaoPassFrustumIndex,
    ssaoPassReverseZIndex,
    ssaoPassProjScaleIndex,
    ssaoPassRateMapDataIndex,   // rasterization_rate_map_data of the eye's rate map (XR foveation; a never-read placeholder otherwise)
    ssaoPassRateMapSizesIndex,  // float4: the map's screen size in xy, the depth texture's size in zw; x <= 0 when there is no map
}SSAOBufferIndices;

typedef enum{
    ssaoDepthTextureIndex
}SSAOTextureIndices;

typedef enum{
    depthOfFieldPassFocusDistanceIndex,
    depthOfFieldPassFocusRangeIndex,
    depthOfFieldPassMaxBlurIndex,
    depthOfFieldPassFrustumIndex,
    depthOfFieldPassEnabledIndex,
    depthOfFieldPassReverseZIndex
}DepthOfFieldBufferIndices;

typedef enum{
    shadowPassModelPositionIndex,
    shadowPassJointIdIndex,
    shadowPassJointWeightsIndex,
    shadowPassModelUniform,
    shadowPassLightMatrixUniform,
    shadowPassLightPositionUniform,
    shadowPassJointTransformIndex,
    shadowPassHasArmature,
    // The model matrix of each instance of an instanced shadow draw (vertexShadowInstancedShader).
    shadowPassInstanceIndex,
}ShadowBufferIndices;

typedef struct{

    matrix_float4x4 projectionMatrix;
    matrix_float4x4 viewMatrix;
    matrix_float4x4 modelMatrix;
    matrix_float4x4 environmentRotation;

}EnvironmentConstants;

typedef enum RenderTargets{
    colorTarget = 0,
    normalTarget,
    positionTarget,
    materialTarget,
    emissiveTarget
}RenderTargets;


typedef struct{
    simd_float4 baseColor;
    simd_int4 hasTexture; //x=hasbasecolor,y=hasroughmap, z=hasmetalmap, w=hasheightmap
    simd_int4 textureChannels; //x=roughness channel, y=metallic channel; 0=r,1=g,2=b,3=a
    simd_float4 edgeTint;
    simd_float3 emmissive;
    float roughness;
    float specular;
    float subsurface;
    float metallic;
    float specularTint;
    float anisotropic;
    float sheen;
    float sheenTint;
    float clearCoat;
    float clearCoatGloss;
    float ior;
    float alphaCutoff;
    float passthroughAlpha; // mixed passthrough color alpha; depth remains opaque
    int alphaMode; // 0=opaque, 1=mask, 2=blend
    simd_float4 lodDither; // x=threshold, y=mode: 0 off, 1 keep below, 2 keep at/above
    bool interactWithLight;
    // Parallax Occlusion Mapping. heightScale is the total ray-march depth in UV-normalized
    // units — named after Blender's Displacement node "Scale" input, but NOT unit-equivalent:
    // Blender's Scale is a world-space distance, this is a UV-space fraction. A raw Scale
    // value carried through from Blender needs retuning, not a straight copy (see the
    // exporter's ExportedMaterial.height_scale docstring). heightMidlevel matches its
    // "Midlevel" input.
    float heightScale;
    float heightMidlevel;
    // Contrast-stretch applied to the raw height sample before heightMidlevel: many real-world
    // displacement maps only use a narrow slice of [0,1], leaving POM almost no local
    // contrast to work with unless that slice is remapped back out first. Identity is (0,1).
    float heightRemapMin;
    float heightRemapMax;
    // How much of the normal map the surface takes: 1 as authored, 0 none (the surface's
    // own normal). Blender's Normal Map "Strength", which a native asset's material carries.
    float normalScale;
    // 1 when the material has an emissive texture: the light it gives off is then
    // `emmissive` times the texture's color, and `emmissive` alone otherwise.
    int hasEmissiveTexture;
    // How much of the surface is glass, from 0 to 1: what is behind it shows through,
    // tinted by the base color (see fragmentTransparencyShader).
    float transmission;
}MaterialParametersUniform;

// Glass and roughness. Nothing is blurred behind glass, so rough glass shows less of
// what is behind it and glows with the light that comes from behind it instead: all of
// what is behind it shows up to the first roughness, none of it from the second, and a
// smooth step leads from one to the other (see fragmentTransparencyShader). From the
// second roughness on a material is drawn as a solid surface (Material.transmitsLight).
// The exporter's roughness_sharpness repeats the two values.
#define GLASS_CLEAR_UP_TO_ROUGHNESS 0.05f
#define GLASS_FROSTED_FROM_ROUGHNESS 0.5f

// Runtime-tunable Parallax Occlusion Mapping cost controls (global, not per-material — see
// POMQualitySettings in Globals.swift). minSteps/maxSteps bound the adaptive ray-march step
// count; maxDistance/fadeStartDistance fade POM out entirely beyond a configurable distance,
// gating the ray march itself for distant fragments rather than just fading the visual result.
typedef struct{
    float minSteps;
    float maxSteps;
    float maxDistance;
    float fadeStartDistance;
}POMQualityUniform;

typedef struct{
    float ambientIntensity;
    bool applyIBL;
}IBLParamsUniform;

typedef struct{
    simd_float3 direction;
    simd_float3 color;
    float intensity;
}LightParameters;

typedef enum{
    rayModelAccelStructIndex,
    rayModelBufferInstanceIndex,
    rayModelOriginIndex,
    rayModelDirectionIndex,
    rayModelInstanceHitIndex,
}RayModelBufferIndices;

typedef struct{
    int instanceHit;
    float distance;
    unsigned int triangleIndex;
    unsigned int geometryIndex;
    simd_float2 barycentric;
}RayModelPickOutput;

typedef enum{
    lightVisualPassPositionIndex,
    lightVisualPassUVIndex,
    lightVisualPassViewMatrixIndex,
    lightVisualPassProjMatrixIndex,
    lightVisualPassModelMatrixIndex,
}LightVisualBufferIndices;

/// One procedurally-quadded SDF glyph. localOffsetAndSize is in billboard-local space
/// (xy = bottom-left corner, baseline-relative; zw = quad width/height); uvRect is the
/// glyph's cell in the atlas (xy = top-left origin, zw = width/height), both normalized [0,1].
typedef struct{
    simd_float4 localOffsetAndSize;
    simd_float4 uvRect;
    simd_float4 color;
}TextGlyphInstance;

typedef enum{
    textPassGlyphInstanceIndex = 0, // TextGlyphInstance[]
    textPassEntityPositionIndex,    // float3, world-space anchor
    textPassViewMatrixIndex,
    textPassProjMatrixIndex,
    textPassBillboardRightIndex,    // float3, look-at billboard axis (CPU-computed per entity)
    textPassBillboardUpIndex,       // float3, look-at billboard axis (CPU-computed per entity)
}TextPassBufferIndices;

typedef enum{
    textScreenPassGlyphInstanceIndex = 0, // TextGlyphInstance[] (same struct as world-space text)
    textScreenPassAnchorIndex,            // float2, pixel coordinates, top-left origin
    textScreenPassViewportIndex,          // float2, pixels (renderInfo.viewPort)
}TextScreenPassBufferIndices;

typedef enum{
    imagePassSizeIndex = 0, // float2, pixel width/height of the quad
    imagePassUVRectIndex,   // float4, normalized sub-region of the texture (xy = origin, zw = size)
    imagePassTintIndex,     // float4, straight-alpha RGBA tint multiplied onto the sample
    imagePassAnchorIndex,   // float2, pixel coordinates, top-left origin
    imagePassViewportIndex, // float2, pixels (renderInfo.viewPort)
}ImagePassBufferIndices;

typedef enum{
    frustumCullingPassPlanesIndex,
    frustumCullingPassVisibilityIndex,
    frustumCullingPassVisibleCountIndex,
    frustumCullingPassObjectIndex,
    frustumCullingPassObjectCountIndex,
    frustumCullingPassFlagIndex
}FrustumCullingBufferIndices;

typedef enum{
    markVisibilityPassFrustumIndex,
    markVisibilityPassEntityAABBIndex,
    markVisibilityPassEntityAABBCountIndex,
    markVisibilityPassFlagIndex
}MarkVisibilityBufferIndices;

typedef enum{
    scanLocalPassFlagIndex,
    scanLocalPassIndicesIndex,
    scanLocalPassBlockSumsIndex,
    scanLocalPassCountIndex
}ScanLocalBufferIndices;

typedef enum{
    scanBlockSumPassSumIndex,
    scanBlockSumPassOffsetIndex,
    scanBlockSumPassNumBlocksIndex
}ScanBlockSumBufferIndices;

typedef enum{
    compactPassFlagsIndex,
    compactPassIndicesIndex,
    compactPassBlockOffsetIndex,
    compactPassEntityAABBIndex,
    compactPassCountIndex,
    compactPassVisibilityIndicesIndex,
    compactPassVisibilityCountIndex
}ScatterCompactBufferIndices;

// HZB build
typedef enum{
    hzbBuildPassMipLevelIndex,
    hzbBuildPassSourceDimensionsIndex,
    hzbBuildPassReverseZIndex
}HZBBuildBufferIndices;

typedef enum{
    hzbBuildPassDepthTextureIndex,
    hzbBuildPassSourceMipTextureIndex,
    hzbBuildPassDestMipTextureIndex
}HZBBuildTextureIndices;

// HZB occlusion culling
typedef enum{
    hzbCullPassFrustumIndex,
    hzbCullPassEntityAABBIndex,
    hzbCullPassEntityAABBCountIndex,
    hzbCullPassVisibilityIndex,
    hzbCullPassVisibleCountIndex,
    hzbCullPassProjectionMatrixIndex,
    hzbCullPassViewportIndex,
    hzbCullPassMipCountIndex,
    hzbCullPassReverseZIndex,
    hzbCullPassOcclusionBiasIndex,
    hzbCullPassRateMapDataIndex,   // rasterization_rate_map_data the pyramid was drawn through (XR foveation; a never-read placeholder otherwise)
    hzbCullPassRateMapSizesIndex   // float4: the map's screen size in xy, the pyramid's base size in zw; x <= 0 when there is no map
}HZBOcclusionCullingBufferIndices;

typedef enum{
    hzbCullPassDepthPyramidTextureIndex
}HZBOcclusionCullingTextureIndices;

typedef enum {
    imagePlaneARPositions    = 0,
} ARBufferIndices;

typedef enum {
    kVertexAttributePosition  = 0,
    kVertexAttributeTexcoord  = 1,
    kVertexAttributeNormal    = 2
} ARVertexAttributes;

typedef enum {
    textureARIndexColor    = 0,
    textureARIndexY        = 1,
    textureARIndexCbCr     = 2
} ARTextureIndices;

typedef enum{
    gaussianEncodedSplatIndex,
    gaussianUniformIndex,
    gaussianNumberOfSplatsIndex,
    gaussianIndicesIndex,
    gaussianVisibleIndicesIndex,
    gaussianVisibleCountIndex,
    gaussianCullHZBReverseZIndex,
    gaussianCullHZBOcclusionBiasIndex,
    gaussianCullHZBValidIndex,
    gaussianCullHZBRateMapDataIndex,   // rasterization_rate_map_data the pyramid was drawn through (XR foveation; a never-read placeholder otherwise)
    gaussianCullHZBRateMapSizesIndex,  // float4: the map's screen size in xy, the pyramid's base size in zw; x <= 0 when there is no map
}GaussianDepthBufferIndices;

typedef enum{
    gaussianCullHZBDepthPyramidTextureIndex = 0,
}GaussianCullTextureIndices;

/// Threads per threadgroup for every pass that runs over the visible splat list (depth keys,
/// preprocess, radix histogram and scatter). Fixed so the threadgroup count the GPU writes
/// into GaussianVisibleSet matches what the CPU encodes as threadsPerThreadgroup.
#define gaussianVisibleBlockSize 256

/// Per-entity, per-in-flight-frame record of the splats that survived gaussianFrustumCull.
/// The cull appends into visibleCount atomically; gaussianFinalizeVisibleSet then derives the
/// indirect dispatch and draw arguments from it, so every later stage of the frame (depth
/// keys, preprocess, radix sort, draw) is sized on the GPU from this frame's count. The CPU
/// only ever sees this count through a completed-buffer readback two or three frames later,
/// and a list that grew since then must not be cut to that older size.
///
/// The same record shape describes an entity's visible-chunk list (gaussianChunkCull /
/// gaussianFinalizeVisibleChunks / gaussianComputeChunkQuotas): there threadgroupCount and
/// threadgroupsPerGrid[0] are the number of visible chunks — one threadgroup of
/// gaussianChunkDecodePreprocess per chunk — instanceCount is the sum of the visible chunks'
/// splat counts (what the entity asked of the frame's budget) and visibleCount the sum of their
/// quotas (the most the fused pass can append for this entity), both for readbacks only.
typedef struct{
    uint32_t visibleCount;           // atomic_uint appended by gaussianFrustumCull
    uint32_t threadgroupCount;       // ceil(visibleCount / gaussianVisibleBlockSize)
    uint32_t overflowCount;          // shared set only: splats appended past its capacity (dropped)
    uint32_t _pad0;
    uint32_t threadgroupsPerGrid[3]; // MTLDispatchThreadgroupsIndirectArguments
    uint32_t _pad1;
    uint32_t vertexCount;            // MTLDrawPrimitivesIndirectArguments: 4 (the splat quad)
    uint32_t instanceCount;          //   visibleCount
    uint32_t vertexStart;            //   0
    uint32_t baseInstance;           //   0
}GaussianVisibleSet;

/// Byte offsets of the two indirect-argument blocks inside GaussianVisibleSet.
#define gaussianVisibleSetDispatchArgumentsOffset 16
#define gaussianVisibleSetDrawArgumentsOffset 32

/// Upper bound on splat entities the shared draw addresses per frame (entity slot in each record).
#define gaussianMaxEntitiesPerFrame 256

/// One entry of the frame's shared working set, written by gaussianPreprocess for every splat
/// that survived its entity's cull: everything the splat draw needs. The draw projects
/// `position` with the entity's per-eye constants, so one record serves both eyes.
typedef struct{
    simd_float4 positionAndEntity;  // xyz: entity-local centre; w: entity index as uint bits (index into GaussianEntityDrawConstants)
    simd_float4 conicAndOpacity;    // xyz: inverse 2D covariance, head-centre view; w: opacity
    simd_float4 color;              // xyz: linear colour, spherical harmonics evaluated for the head-centre view; w unused
    simd_float4 axes;               // xy: quad semi-axis 1, zw: semi-axis 2, in pixels
}GaussianWorkingSetSplat;           // 64 bytes; with its 8-byte key, the per-slot cost the removed per-entity buffers had

/// Per-entity constants the shared splat draw reads through GaussianWorkingSetSplat.entityIndex,
/// written per eye by the draw pass.
typedef struct{
    matrix_float4x4 projectionMatrix;
    matrix_float4x4 modelViewMatrix;
}GaussianEntityDrawConstants;

/// Per-entity inputs of gaussianPreprocess beyond the splat data.
typedef struct{
    uint32_t entityIndex;
    uint32_t workingSetCapacity;
    uint32_t debugColorEnabled;
    uint32_t _pad0;
    simd_float4 debugColor;
    simd_float4 colorGain;     // xyz: linear multiplier on the splat colour (capture exposure, editor offset, XR tint); w unused
    float opacityScale;        // multiplier on every splat's opacity: 1 normal, 0 hidden (nothing is appended), between for a cross-fade
    float maxScreenRadius;     // GaussianRuntimeLimits.maxScreenRadius: ceiling on a splat's screen-space half-extent, in pixels; the preprocess also caps it at the viewport's shorter side
    uint32_t crispKernel;      // non-zero: GaussianDebugOptions.crispSplatKernel — the quad stops at 2√2 σ, where the crisp falloff reaches zero
    float _pad1;
}GaussianPreprocessEntityConstants;

typedef struct{
    simd_float4 center;
    simd_float4 scale;
    simd_float4 color;
    simd_float4 quat;
    float opacity;
}GaussianSplat;

// position stays full float precision (fed directly into world/view/clip-space matrix math,
// where half-precision error would visibly drift); covariance and color/opacity are
// half-precision, matching the density another native Metal/simd Gaussian-splat renderer
// (MetalSplatter) uses for the same fields. simd_half3/simd_half4 pack tightly (8 bytes each,
// no padding between them) unlike simd_float3 (16-byte-aligned even for a 3-component vector),
// so this is 48 bytes total per splat vs. the previous 128 — not just "half the bytes" of the
// 3 vector fields, but a ~2.7x reduction overall once the float3 alignment padding that also
// disappears is accounted for. colorAndOpacity folds opacity into color's 4th component
// (again matching MetalSplatter) since a lone scalar field here would otherwise force the
// same kind of alignment padding this change is trying to eliminate.
typedef struct{
    simd_float3 position;
    simd_half3  covA;
    simd_half3  covB;
    simd_half4  colorAndOpacity; // .xyz = SH0 base color, .w = opacity
}EncodedGaussianSplat;

// Higher-order SH coefficients are stored in a separate packed byte buffer,
// quantized to a fixed [-1, 1] range: byte = round(clamp(x,-1,1)*127)+128,
// dequantized on read as (byte-128)/128 — see loadGaussianSHCoefficient.
// Layout per splat: R[1...n], G[1...n], B[1...n]. The DC coefficient remains
// represented by EncodedGaussianSplat.colorAndOpacity.xyz.
typedef struct{
    uint degree;
    uint coefficientsPerChannel;
    uint higherOrderCoefficientsPerSplat;
    uint _pad0;
}GaussianSHMetadata;

// Per-splat conic/axes/color, computed once per splat per frame by the gaussianPreprocess
// compute kernel instead of redundantly 4x per splat (once per instanced quad vertex) in the
// draw vertex shader — see gaussianPreprocess in Gaussians.metal. Indexed by the same
// original splat index as EncodedGaussianSplat.
//
// axis1/axis2 are the projected covariance ellipse's two (orthogonal) semi-axis vectors in
// screen pixels — i.e. eigenvectors of the 2D covariance scaled by sigma*sqrt(eigenvalue),
// where sigma is this splat's opacity-adaptive extent (gaussianAdaptiveSigma in Gaussians.metal,
// which reaches kGaussianQuadSigma exactly at opacity 1 and shrinks below it as opacity drops) —
// used to build a tight, rotated quad instead of an axis-aligned bounding box. An axis-aligned
// box has to cover a rotated ellipse's full extent along screen X/Y, which for an anisotropic
// splat (the common case — Gaussians are oriented however the surface they came from sits) can
// be several times larger in area than the ellipse itself, costing that many more rasterized/
// shaded fragments regardless of how cheap the per-fragment TBDR blend itself is.

typedef enum{
    gaussianPreprocessSplatIndex = 0,
    gaussianPreprocessUniformIndex,
    gaussianPreprocessNumOfSplatsIndex,
    gaussianPreprocessVisibleIndicesIndex,
    gaussianPreprocessVisibleCountIndex,
    gaussianPreprocessViewportIndex,
    gaussianPreprocessSHIndex,
    gaussianPreprocessSHMetadataIndex,
    gaussianPreprocessLocalCameraIndex,
    gaussianPreprocessEntityConstantsIndex,   // GaussianPreprocessEntityConstants
    gaussianPreprocessWorkingSetIndex,        // GaussianWorkingSetSplat[], shared per frame
    gaussianPreprocessSharedKeysIndex,        // uint64_t depth keys, shared per frame
    gaussianPreprocessSharedVisibleSetIndex,  // GaussianVisibleSet, shared per frame
}GaussianPreprocessBufferIndices;

typedef enum{
      gaussianTBDRRenderIndicesIndex = 0,      // sorted shared keys
      gaussianTBDRRenderWorkingSetIndex,       // GaussianWorkingSetSplat[]
      gaussianTBDRRenderEntityConstantsIndex,  // GaussianEntityDrawConstants[] for this eye
      gaussianTBDRRenderViewPortIndex,
      gaussianTBDRRenderReverseZIndex,
      gaussianTBDRRenderDrawDebugIndex,        // GaussianTBDRDrawDebug
  }GaussianTBDRRenderBufferIndices;

/// Per-draw switches for the splat fragment shader, set from GaussianDebugOptions each frame.
typedef struct{
    uint32_t maxBlendedSplatsPerPixel;  // GaussianRuntimeLimits.maxBlendedSplatsPerPixel (64 mobile, 128 Mac); 255 lifts the cap
    uint32_t skipOpaqueDepthTest;       // non-zero: never occlude splats by the opaque depth snapshot
    uint32_t crispKernel;               // non-zero: GaussianDebugOptions.crispSplatKernel — cut every splat at 2√2 σ with the falloff renormalised to reach zero there
}GaussianTBDRDrawDebug;

typedef enum{
      gaussianTBDRDrawOpaqueDepthTextureIndex = 0,
  }GaussianTBDRDrawTextureIndices;

// Per-chunk constants for decoding a .untoldgs v3 chunk on the GPU — see gaussianDecodeChunks
// in Gaussians.metal, gaussianChunkDecodePreprocess in GaussianChunkPreprocess.metal and
// UntoldGSChunkEntry (Swift). Plain floats rather than simd_float3 so the C, Swift and Metal
// layouts agree byte for byte (48 bytes, no alignment padding).
typedef struct{
    float aabbMinX, aabbMinY, aabbMinZ;
    float logScaleMin;
    float aabbMaxX, aabbMaxY, aabbMaxZ;
    float logScaleMax;
    uint  firstSplat;   // index of this chunk's first record in the packed input and the output
    uint  splatCount;
    uint  _pad0;
    uint  _pad1;
}GaussianChunkDecodeConstants;

typedef enum{
    gaussianDecodePackedIndex = 0,   // uint4 per splat: packed position, rotation, scale, rgba
    gaussianDecodeChunksIndex,       // GaussianChunkDecodeConstants[]
    gaussianDecodeChunkCountIndex,   // uint
    gaussianDecodeOutputIndex,       // EncodedGaussianSplat[]
}GaussianDecodeBufferIndices;

// MARK: - Chunk-level cull of .untoldgs entities (GaussianChunkCull.metal)

/// One entry of the per-entity, per-in-flight-frame visible-chunk list gaussianChunkCull appends
/// to: the chunk's index into the entity's GaussianChunkDecodeConstants table, its splat count,
/// the quota gaussianComputeChunkQuotas grants it from the frame's working-set budget — the
/// number of its first (most important) splats one threadgroup of gaussianChunkDecodePreprocess
/// then decodes, tests and appends — and the screen area the quota is weighted by: the chunk's
/// padded box projected and clipped to the guard-banded view, in view units (a box filling the
/// view has area 1; kGaussianScreenAreaGuard when it reaches behind the eye), the larger of the
/// two eyes' in stereo, clamped to at least kGaussianScreenAreaMin. The cull writes
/// quota = splatCount; the quota pass lowers it to min(splatCount, floor(densityCap × screenArea)).
/// With GaussianDebugOptions.disableScreenWeightedQuotas the cull writes screenArea = splatCount
/// (every chunk at density 1), which turns that rule into the uniform floor(scale × splatCount).
typedef struct{
    uint32_t chunkIndex;
    uint32_t splatCount;
    uint32_t quota;
    float screenArea;
    /// 0 (near) to 1 (far), the smoothstep blend of the priority bands' caps this chunk draws
    /// at (issue #1423): gaussianComputeChunkQuotas applies mix(densityCap, farDensityCap,
    /// bandWeight) rather than picking one cap outright, so a chunk inside the transition zone
    /// between nearPriorityDistance and nearPriorityDistance + priorityTransitionWidth degrades
    /// gradually instead of snapping. Always 0 when distancePrioritizedBudget is off.
    float bandWeight;
}GaussianVisibleChunk;   // 20 bytes

/// The smallest screen area a visible chunk is charged for: 2^-24 view units, a quarter of a
/// pixel at 4K. A chunk no view keeps (GaussianDebugOptions.disableChunkCull) carries it and is
/// therefore the densest chunk of the frame, cut first under a budget.
#define kGaussianScreenAreaMin (1.0f / 16777216.0f)

/// The screen area of a chunk whose padded box reaches behind the eye — the chunk the camera
/// stands in: the whole guard-banded clip volume, (1 + clipGuardBand)² with the 0.25 band. The
/// cull recomputes it from its own limit; this is the value for the 0.25 band.
#define kGaussianScreenAreaGuard 1.5625f

/// Per-entity inputs of gaussianChunkCull. Both view-projections already include the entity's
/// model matrix; a chunk is visible when its padded box passes either one (viewCount 2, the two
/// eyes of a stereo frame) or the first (viewCount 1, mono). In stereo both views are always
/// evaluated: the chunk's screen area is the larger of the two eyes' that keep it.
typedef struct{
    matrix_float4x4 viewProjection0;
    matrix_float4x4 viewProjection1;
    simd_float2 viewport;        // pixels; picks the HZB mip whose texel covers the chunk's rect
    float clipGuardBand;         // the per-splat cull's guard band (0.25)
    float hzbOcclusionBias;      // the mesh cull's bias (0.02)
    uint32_t chunkCount;
    uint32_t viewCount;          // 1 or 2
    uint32_t hzbValid;           // non-zero: also test the box against the previous frame's HZB
    uint32_t hzbReverseZ;
    uint32_t hzbMipCount;
    uint32_t forceAllVisible;    // GaussianDebugOptions.disableChunkCull: every chunk is appended
    uint32_t uniformQuotas;      // GaussianDebugOptions.disableScreenWeightedQuotas: screenArea = splatCount, the uniform quota rule
    uint32_t paged;              // 0: every record resident; 1: a paged entity (the cull writes the demand table and lists resident ranks only, the fused pass reads the page pool); 2: demand only (a warming tier: write the demand word and return)
    uint32_t rangeCount;         // entries of ranges[] (gaussianChunkCullRangesIndex, GaussianChunkTreeCull); a thread whose chunkIndex falls in none of them skips the per-chunk test. 0 (GaussianDebugOptions.disableTreeSkip, or a file without a tree) skips the check entirely, as before the tree was wired in
    simd_float4 hzbRateMapSizes; // the rasterization rate map the HZB was drawn through (XR foveation): its screen size in xy, the pyramid's base size in zw; x <= 0 when there is none and the rate map buffer is a never-read placeholder
    simd_float3 cameraPositionLocal;    // 208: the frame's effective camera position (SceneRootTransform-corrected) transformed into this entity's local space — chunk AABBs are stored local, so the near/far split (issue #1423) compares like spaces; the inverse of the entity's model matrix, applied once per entity per frame on the CPU side rather than per chunk here
    float nearPriorityDistance;        // 224: GaussianPagingPolicy.nearPriorityDistanceInEffect — within this local-space distance of cameraPositionLocal a chunk's band weight is 0 (pure near); beyond nearPriorityDistance + priorityTransitionWidth it is 1 (pure far). Local and world distances agree only up to the entity's scale (identity/uniform scale: exactly; a non-uniformly scaled entity's local-space "distance" is distorted by that scaling, same caveat as every other local-space size in this file)
    uint32_t distancePrioritizedBudget; // 228: GaussianPagingPolicy.distancePrioritizedBudget; 0 disables the band split so the cull bins every chunk as near (today's single uniform cap)
    float priorityTransitionWidth;      // 232: GaussianPagingPolicy.priorityTransitionWidthInEffect — local-space distance over which a chunk's band weight smoothsteps from 0 to 1, starting at nearPriorityDistance; 0 (or distancePrioritizedBudget off) reproduces the original hard near/far cutoff (smoothstep's edges coincide, so it degenerates to a step)
}GaussianChunkCullConstants;  // 240 bytes (236 + padding to the struct's 16-byte alignment)

/// One span of GaussianChunkTreeCull.visibleChunkRanges (Swift): chunk indices [firstChunk,
/// firstChunk + chunkCount) the tree walk could not rule out this frame. Every chunk still gets
/// a thread (the dispatch grid is unchanged, one thread per chunk of chunkCount) — a thread
/// outside every span skips the frustum/HZB test and the histogram/visible-list writes, clearing
/// its demand word first if the entity pages, so a chunk the tree prunes still tells the pager
/// it is not wanted. ranges[] is sorted by firstChunk; a thread finds its span (or finds none)
/// with a short linear scan, cheap next to the per-chunk work it decides whether to do.
typedef struct{
    uint32_t firstChunk;
    uint32_t chunkCount;
}GaussianChunkCullRange;  // 8 bytes

typedef enum{
    gaussianChunkCullChunkTableIndex = 0,  // GaussianChunkDecodeConstants[]
    gaussianChunkCullConstantsIndex,       // GaussianChunkCullConstants
    gaussianChunkCullVisibleChunksIndex,   // GaussianVisibleChunk[] (output, chunkCount entries)
    gaussianChunkCullSplatTotalIndex,      // atomic_uint: the chunk record's visibleCount (sum of appended splat counts), byte offset 0
    gaussianChunkCullChunkTotalIndex,      // atomic_uint: the chunk record's threadgroupCount (appended chunks), byte offset 4
    gaussianChunkCullBudgetStateIndex = 6, // gaussianFinalizeVisibleChunks: GaussianBudgetState whose requestedSplats the entity's total joins (the record itself sits at gaussianVisibleCountIndex, 5)
    gaussianChunkCullDensityHistogramIndex = 7, // gaussianChunkCull: the frame's GaussianBudgetDensityHistogram tiers as atomic_uint words (8t splats, 8t + 1 scaledArea, 8t + 2 coarse1, 8t + 3 coarse2, 8t + 4 levelledSplats, 8t + 5 levelledScaledArea); gaussianFinalizeVisibleChunks: its visibleChunks, bound at byte offset 2060
    gaussianChunkCullResidencyIndex = 8,   // GaussianChunkResidency[] of this slot (paged entities; a never-read stand-in otherwise)
    gaussianChunkCullDemandIndex = 9,      // uint[] of this slot: the chunk's seen screen area as float bits, 0 unseen (paged entities; a never-read stand-in otherwise)
    gaussianChunkCullCoarseTableIndex = 10, // GaussianChunkDecodeConstants[levelCount × chunkCount]: the coarse levels' rows, level-major (entities with coarse levels; a never-read stand-in otherwise)
    gaussianChunkCullLevelStateIndex = 11, // GaussianChunkLevelState[chunkCount], persistent, written by gaussianComputeChunkQuotas (a never-read stand-in without coarse levels)
    gaussianChunkCullLevelConstantsIndex = 12, // GaussianChunkLevelConstants (setBytes); hasCoarse = 0 keeps every path as it was
    gaussianChunkCullRangesIndex = 13,     // GaussianChunkCullRange[rangeCount] (setBytes; a never-read stand-in when rangeCount == 0)
    gaussianChunkCullRateMapDataIndex = 14, // rasterization_rate_map_data the HZB was drawn through (XR foveation; read only when hzbRateMapSizes.x > 0, a placeholder otherwise)
    gaussianChunkCullFarDensityHistogramIndex = 15, // gaussianChunkCull: the far priority band's GaussianBudgetDensityHistogram (issue #1423), same layout as gaussianChunkCullDensityHistogramIndex; a chunk splits its contribution between this histogram and the near one by its smoothstep band weight (params.nearPriorityDistance .. + priorityTransitionWidth of params.cameraPositionLocal), weight 0 (all near) whenever params.distancePrioritizedBudget == 0
}GaussianChunkCullBufferIndices;

typedef enum{
    gaussianChunkCullHZBDepthPyramidTextureIndex = 0,
}GaussianChunkCullTextureIndices;

// MARK: - Budgeted working set (GaussianWorkingSetBudget.metal)

/// The frame's working-set budget state, one persistent buffer read and written on the GPU
/// every frame (command buffers on one queue run in order, so frame N+1 sees frame N's scale
/// and density cap): gaussianFinalizeVisibleChunks adds each chunked entity's visible splat
/// total to requestedSplats, gaussianReserveBudgetSplats adds each whole-buffer entity's
/// visible count to reservedSplats, gaussianComputeBudgetScale fits the request to what the
/// reservation leaves of the budget — the scale (the uniform rule's fraction, diagnostic when
/// the quotas are weighted) and the density cap the weighted quotas apply, each with its own
/// hysteresis (a fall taken at once, a rise smoothed against the previous frame's) —
/// gaussianComputeChunkQuotas adds the quotas it grants to quotaSplats, and
/// gaussianPublishBudgetState copies the record into the frame's in-flight slot for the CPU
/// readback (profiling, tests).
typedef struct{
    uint32_t requestedSplats;   // atomic: Σ over chunked entities of their visible chunks' splat counts
    uint32_t quotaSplats;       // atomic: Σ over chunked entities of the quotas granted
    uint32_t budget;            // records the quotas were fitted to this frame (the shared set's capacity)
    uint32_t frameCount;        // frames the state has been through; 0 means the first frame takes the target as is
    float targetScale;          // min(1, (headroom · budget − reservedSplats) / requestedSplats)
    float scale;                // targetScale, or the previous frame's scale raised by at most one step when the target is above it
    uint32_t reservedSplats;    // atomic: Σ over whole-buffer entities of their visible counts, granted before the quotas
    float densityCap;           // splats per view unit of screen area the quotas apply this frame, after the density hysteresis: +inf = every chunk whole, 0 = nothing left; the scale itself with uniform quotas
    uint32_t transitionSplats;  // 32, atomic: Σ over the outgoing windows of fading chunks the culls listed this frame (inside requestedSplats; the solve fits the rest)
    uint32_t coarseChunks;      // 36, atomic: incoming entries drawn at a coarse level this frame
    uint32_t coarseSplats;      // 40, atomic: their quota sum
    float farDensityCap;        // 44: the far priority band's density cap (issue #1423), solved against whatever room the near band's actual grant leaves of the frame's room; its own hysteresis, mirroring densityCap's. Equal to densityCap when distancePrioritizedBudget is off (every chunk bins near, the far histogram stays empty, this field is unread)
}GaussianBudgetState;           // 48 bytes

/// Inputs of gaussianComputeBudgetScale.
typedef struct{
    uint32_t budget;            // the shared set's capacity this frame
    uint32_t forceUnitScale;    // GaussianDebugOptions.disableWorkingSetBudget: every chunk keeps its whole splat count
    float headroom;             // fraction of the budget the quotas aim for (0.98), leaving room for rounding
    float maxStepFraction;      // largest relative rise of scale (and of the density cap) per frame (0.1)
    float minStep;              // smallest absolute rise of the scale per frame (0.05), so a climb from a low scale does not crawl
    uint32_t resetHysteresis;   // 1: take the target as on the first frame (a frame without splat entities went by)
    uint32_t uniformQuotas;     // GaussianDebugOptions.disableScreenWeightedQuotas: the density cap is the scale, no solve
    float densityMinStepFraction; // smallest rise of the density cap per frame as a fraction of its target (0.05)
    float densityFloor;         // 32: the level rule's density floor, maxSplatsPerPixel × viewport pixels (+inf when the knob is off) — the solve evaluates the rule at min(cap, floor)
    uint32_t tierShift1;        // 36: half-octave tiers under a chunk's own density at which its level 1 is chosen, the maximum over the frame's entities with coarse levels (2 × (ratioLog2 − 1)) — the widest fine regime, so R(d) charges fine wherever any entity still draws fine
    uint32_t tierShift2;        // 40: the same for level 2
    uint32_t distancePrioritizedBudget; // 44: GaussianPagingPolicy.distancePrioritizedBudget (issue #1423); 0 gives the near band the whole room, exactly the solve before priority bands existed
    float nearPriorityShare;    // 48: GaussianPagingPolicy.nearPriorityShareInEffect — the near band's ceiling as a fraction of the room when distancePrioritizedBudget != 0 (room − near's actual grant is the far band's room, so far always keeps at least (1 − nearPriorityShare) of the room; near is thinned, not just protected, once its own demand exceeds its share)
}GaussianBudgetScaleConstants;  // 52 bytes (every field a 4-byte scalar, no vector member to force 16-byte alignment)

/// The density histogram the weighted quotas are solved from: how many half-octave tiers of
/// splats per view unit of screen area, from 2^gaussianBudgetDensityTierLog2Floor upward
/// (densities above the last tier clamp into it).
#define gaussianBudgetDensityTierCount 64
#define gaussianBudgetDensityTiersPerOctave 2
#define gaussianBudgetDensityTierLog2Floor (-2)

/// The tail of the request a climb toward a fitting frame leaves to the whole: the density the
/// cap climbs to (and becomes whole, +inf, at) is the floor of the tier above the densest tiers
/// holding together at most this fraction of the requested splats, so the smallest chunks on
/// screen — a sliver in the guard band, a forced chunk no view keeps — set neither the step nor
/// the frames of the climb; they become whole with the cap.
#define kGaussianBudgetDensityClimbTail 0.05f

/// One tier of GaussianBudgetDensityHistogram: the splats of the visible chunks whose density
/// falls in the tier, and their screen area in whole-splat units of the tier's lower density,
/// Σ ceil(area × ρ_t) — an over-estimate of the area, so the grant it bounds is one-sided.
/// For entities with per-chunk coarse levels (GaussianChunkLevelConstants.hasCoarse) the tier
/// also holds, over its chunks that have a coarse level available, the level counts the rule
/// would draw in the level-1 and level-2 regimes (coarse1, coarse2), the listed splats of those
/// same chunks (levelledSplats, each at least its level-1 count) and their scaled area
/// (levelledScaledArea), so splats − levelledSplats and scaledArea − levelledScaledArea are the
/// population the solve keeps fine whatever the cap. The tier is binned by the chunk's full
/// density (splatCount / screenArea) when the entity has coarse levels, by its listed density
/// otherwise.
typedef struct{
    uint32_t splats;            //  0
    uint32_t scaledArea;        //  4
    uint32_t coarse1;           //  8
    uint32_t coarse2;           // 12
    uint32_t levelledSplats;    // 16
    uint32_t levelledScaledArea; // 20
    uint32_t _pad0[2];          // 24 … 31
}GaussianBudgetDensityTier;     // 32 bytes

/// The frame's density histogram, one persistent buffer beside GaussianBudgetState and a copy
/// per in-flight slot for the readback: gaussianResetBudgetRequest zeroes it, gaussianChunkCull
/// adds every visible chunk to the tier of its density (splatCount / screenArea),
/// gaussianFinalizeVisibleChunks adds each entity's visible chunk count, and
/// gaussianComputeBudgetScale solves the density cap from the tiers and records the solve in
/// the header: the target cap before the hysteresis (+inf when the frame fits), the density at
/// which every visible chunk is whole (+inf when no chunk is visible) and the grant the cap was
/// solved against (the room the headroom leaves, or the request when it fits).
typedef struct{
    GaussianBudgetDensityTier tiers[gaussianBudgetDensityTierCount]; // atomics
    float targetDensity;        // 2048
    float fullDensity;          // 2052
    uint32_t grant;             // 2056
    uint32_t visibleChunks;     // 2060, atomic
}GaussianBudgetDensityHistogram; // 2064 bytes

typedef enum{
    gaussianBudgetStateIndex = 0,        // GaussianBudgetState, persistent
    gaussianBudgetScaleConstantsIndex,   // GaussianBudgetScaleConstants
    gaussianBudgetChunkSetIndex,         // gaussianComputeChunkQuotas: the entity's chunk record (GaussianVisibleSet); gaussianReserveBudgetSplats: the whole-buffer entity's GaussianVisibleSet
    gaussianBudgetVisibleChunksIndex,    // gaussianComputeChunkQuotas: the entity's GaussianVisibleChunk[]
    gaussianBudgetReadbackIndex,         // gaussianPublishBudgetState: this frame slot's copy of the state
    gaussianBudgetQuotaTotalIndex,       // gaussianComputeChunkQuotas: atomic_uint, the state's quotaSplats (byte offset 4)
    gaussianBudgetReservedTotalIndex,    // gaussianReserveBudgetSplats: atomic_uint, the state's reservedSplats (byte offset 24)
    gaussianBudgetDensityHistogramIndex = 7, // GaussianBudgetDensityHistogram, persistent (gaussianResetBudgetRequest, gaussianComputeBudgetScale, gaussianPublishBudgetState)
    gaussianBudgetDensityReadbackIndex = 8,  // gaussianPublishBudgetState: this frame slot's copy of the histogram
    gaussianBudgetLevelStateIndex = 9,       // gaussianComputeChunkQuotas: GaussianChunkLevelState[chunkCount], persistent, the one writer (a never-read stand-in without coarse levels)
    gaussianBudgetResidencyIndex = 10,       // gaussianComputeChunkQuotas: GaussianChunkResidency[] of this slot (paged entities with coarse levels; a never-read stand-in otherwise)
    gaussianBudgetCoarseTableIndex = 11,     // gaussianComputeChunkQuotas: GaussianChunkDecodeConstants[levelCount × chunkCount], the coarse rows (a never-read stand-in otherwise)
    gaussianBudgetLevelConstantsIndex = 12,  // gaussianComputeChunkQuotas: GaussianChunkLevelConstants (setBytes)
    gaussianBudgetChunkTableIndex = 13,      // gaussianComputeChunkQuotas: GaussianChunkDecodeConstants[chunkCount], the fine rows (the chunk's full splat count)
    gaussianBudgetLevelTotalsIndex = 14,     // gaussianComputeChunkQuotas: atomic_uint[3] at the state's byte offset 32: transitionSplats, coarseChunks, coarseSplats
    gaussianBudgetFarDensityHistogramIndex = 15, // gaussianResetBudgetRequest, gaussianComputeBudgetScale, gaussianPublishBudgetState: the far priority band's GaussianBudgetDensityHistogram (issue #1423), persistent, same layout as gaussianBudgetDensityHistogramIndex
    gaussianBudgetFarDensityReadbackIndex = 16,  // gaussianPublishBudgetState: this frame slot's copy of the far histogram
}GaussianBudgetBufferIndices;

// MARK: - Paged .untoldgs entities (GaussianPageManager.swift)

/// Per chunk, per in-flight slot, of an entity whose records live in a page pool: how many of
/// its first (most important) ranks are resident this frame — a prefix of 256-rank tiers, so
/// 0, R, 2R, … up to the splat count — and the fade of the last arrival: the ranks from
/// fadeFromRank up arrived at pager tick arrivalFrame and fade in over
/// GaussianChunkPagingConstants.fadeFrames executed frames. All zero = absent: the cull lists no
/// such chunk. The cull bounds the listed count by residentRanks, so the budget, the density
/// histogram and the quotas see only drawable ranks.
typedef struct{
    uint32_t residentRanks;   //  0: 0, R, 2R, …, splatCount
    uint32_t fadeFromRank;    //  4: ranks ≥ this arrived at arrivalFrame and fade in
    uint32_t arrivalFrame;    //  8: pager tick of the last arrival
    uint32_t coarseAvailable; // 12: bit 0 = the runtime's coarse level 1 has landed for this chunk, bit 1 = level 2 (per-chunk-lod-tiers; 0 for entities without coarse levels)
}GaussianChunkResidency;      // 16 bytes

/// Per paged entity, set per frame: how the fused pass maps a rank of a chunk to a record of
/// the page pool. Tier k of chunk c is pool slot pageTable[c × pagesPerChunk + k]; rank r of
/// that chunk is pool record (slot << ranksPerPageLog2) | (r & (R − 1)), the same index into
/// the core pool (uint4 per record) and the spherical-harmonics pool (shBytesPerSplat per record).
typedef struct{
    uint32_t pagesPerChunk;    //  0: splatsPerChunk / ranksPerPage (1 … 64)
    uint32_t ranksPerPageLog2; //  4: log2(min(256, splatsPerChunk))
    uint32_t frameIndex;       //  8: the pager's tick this frame
    uint32_t fadeFrames;       // 12: frames an arriving tier fades in over; 0 = at once
    uint32_t debugMode;        // 16: 0 none; 1 tint by resident fraction (GaussianDebugOptions.residencyDebugTint)
    uint32_t _pad0[3];         // 20 … 31
}GaussianChunkPagingConstants; // 32 bytes

/// A page-table entry of a tier that is not resident.
#define kGaussianPageSlotInvalid 0xFFFFFFFFu

// MARK: - Per-chunk coarse levels of .untoldgs entities (per-chunk-lod-tiers)

/// Per chunked entity, set per frame (setBytes) for the cull, the quota pass and the fused pass.
/// hasCoarse = 0 (an entity whose file has no coarse section, or whose coarse buffers did not
/// fit) makes every kernel take the paths it took before the levels existed, byte for byte.
/// The runtime's level 1 is the file's finest resident coarse level: with hasCoarse = 2 the
/// file's level 1 and level 2 are resident, with hasCoarse = 1 only the file's coarsest, drawn
/// as the runtime's level 1 with tierShift1 = tierShift2 = its own shift.
typedef struct{
    uint32_t hasCoarse;        //  0: 0 none; 1 one resident coarse level; 2 two
    uint32_t tierShift1;       //  4: 2 × (ratioLog2 − 1) of the runtime's level 1: half-octave tiers under the chunk's own density at which the level is chosen
    uint32_t tierShift2;       //  8: the same for level 2 (== tierShift1 when hasCoarse == 1)
    uint32_t frameIndex;       // 12: the pager's tick, or the entity's executed-frame counter (whole-resident)
    uint32_t fadeFrames;       // 16: frames a level switch cross-fades over; 0 = switch at once (GaussianDebugOptions.disableLevelCrossFade)
    uint32_t levelMode;        // 20: gaussianChunkLevelModeAuto / FineOnly / CoarseOnly (GaussianDebugOptions.gaussianLevelMode)
    uint32_t debugTint;        // 24: 1 = tint by level: fine white, level 1 yellow, level 2 red (GaussianDebugOptions.levelDebugTint)
    float    densityFloor;     // 28: maxSplatsPerPixel × viewport pixels, +inf when the knob is off; the level rule runs at min(cap, floor), the quota on the cap
    uint32_t chunkCount;       // 32: the entity's chunk count (the coarse rows of level L start at (L − 1) × chunkCount)
    uint32_t paged;            // 36: the cull's `paged`: 1 = read this slot's residency for the resident ranks and the coarse availability
    uint32_t uniformQuotas;    // 40: the cull's `uniformQuotas`: levels are off under the uniform rule
    uint32_t _pad0;            // 44
}GaussianChunkLevelConstants; // 48 bytes

typedef enum{
    gaussianChunkLevelModeAuto = 0,       // the level rule
    gaussianChunkLevelModeFineOnly = 1,   // every chunk fine: byte for byte the frame of a file without a coarse section
    gaussianChunkLevelModeCoarseOnly = 2, // every chunk at its coarsest available level
}GaussianChunkLevelMode;

/// Per chunk of an entity with coarse levels, one persistent buffer (not per slot) written only
/// by gaussianComputeChunkQuotas and read by the cull of the next frame and the fused pass of
/// the same frame, in encoder order on one queue. word0: bits 0–1 the level drawn (0 fine, 1,
/// 2); bits 2–3 the outgoing window's level + 1 (0 = none: nothing is fading out); bits 4–5 the
/// pending level; bit 6 pendingValid (a switch detected last frame, committed this frame once
/// the cull has listed the outgoing window); bit 7 reserved; bits 8–31 outCount, the outgoing
/// window's splat count (24 bits, at least splatsPerChunk). switchFrame: the frame the last
/// switch committed, the fade's clock. All zero is the initial state: fine, nothing fading,
/// nothing pending.
typedef struct{
    uint32_t word0;
    uint32_t switchFrame;
}GaussianChunkLevelState;     // 8 bytes

#define kGaussianChunkLevelStateLevelMask     0x00000003u
#define kGaussianChunkLevelStateOutShift      2u
#define kGaussianChunkLevelStateOutMask       0x0000000Cu
#define kGaussianChunkLevelStatePendingShift  4u
#define kGaussianChunkLevelStatePendingMask   0x00000030u
#define kGaussianChunkLevelStatePendingValid  0x00000040u
#define kGaussianChunkLevelStateCountShift    8u

/// GaussianVisibleChunk.chunkIndex tag bits of an entity with coarse levels (chunk indices are
/// asserted below 2^24 at load; every consumer masks): bits 24–25 the level this entry draws
/// (0 fine, 1, 2), bit 26 set on the outgoing window of a fading chunk, listed as a second entry
/// after the incoming one. Without coarse levels no bit is ever set.
#define kGaussianVisibleChunkIndexMask   0x00FFFFFFu
#define kGaussianVisibleChunkLevelShift  24u
#define kGaussianVisibleChunkLevelMask   0x03000000u
#define kGaussianVisibleChunkOutgoing    0x04000000u

// MARK: - Fused decode, test, project and compact of .untoldgs entities (GaussianChunkPreprocess.metal)

/// Bindings of gaussianChunkDecodePreprocess: one threadgroup per visible chunk, indirect from
/// the entity's chunk record, reading the resident 16-byte records and writing the frame's
/// shared working set the way gaussianPreprocess does for a whole-buffer entity.
typedef enum{
    gaussianChunkPreprocessPackedIndex = 0,      // uint4 per splat: the resident .untoldgs core records
    gaussianChunkPreprocessChunkTableIndex,      // GaussianChunkDecodeConstants[]
    gaussianChunkPreprocessVisibleChunksIndex,   // GaussianVisibleChunk[] of this frame
    gaussianChunkPreprocessUniformIndex,         // Uniforms: head-centre model-view and projection
    gaussianChunkPreprocessCullConstantsIndex,   // GaussianChunkCullConstants: the eye view-projections and HZB inputs of the per-splat test
    gaussianChunkPreprocessViewportIndex,        // float2
    gaussianChunkPreprocessSHIndex,              // uchar[]: spherical harmonics by original splat index
    gaussianChunkPreprocessSHMetadataIndex,      // GaussianSHMetadata
    gaussianChunkPreprocessLocalCameraIndex,     // float3: camera position in entity space
    gaussianChunkPreprocessEntityConstantsIndex, // GaussianPreprocessEntityConstants
    gaussianChunkPreprocessWorkingSetIndex,      // GaussianWorkingSetSplat[], shared per frame
    gaussianChunkPreprocessSharedKeysIndex,      // uint64_t depth keys, shared per frame
    gaussianChunkPreprocessSharedVisibleSetIndex,// GaussianVisibleSet, shared per frame
    gaussianChunkPreprocessResidencyIndex,       // 13: GaussianChunkResidency[] of this slot (paged entities; a never-read stand-in otherwise)
    gaussianChunkPreprocessPageTableIndex,       // 14: uint[chunkCount × pagesPerChunk] of this slot: the pool slot of each tier, kGaussianPageSlotInvalid when absent
    gaussianChunkPreprocessPagingConstantsIndex, // 15: GaussianChunkPagingConstants (setBytes)
    gaussianChunkPreprocessCoarseRecordsIndex,   // 16: uint4[coarseRecordCount]: the coarse levels' records as stored (entities with coarse levels; a never-read stand-in otherwise)
    gaussianChunkPreprocessCoarseTableIndex,     // 17: GaussianChunkDecodeConstants[levelCount × chunkCount], the coarse rows, level-major
    gaussianChunkPreprocessLevelStateIndex,      // 18: GaussianChunkLevelState[chunkCount] as gaussianComputeChunkQuotas left it this frame
    gaussianChunkPreprocessLevelConstantsIndex,  // 19: GaussianChunkLevelConstants (setBytes)
    gaussianChunkPreprocessRateMapDataIndex,     // 20: rasterization_rate_map_data the HZB was drawn through (XR foveation; read only when the cull constants' hzbRateMapSizes.x > 0, a placeholder otherwise)
}GaussianChunkPreprocessBufferIndices;

typedef enum{
    gaussianChunkPreprocessHZBDepthPyramidTextureIndex = 0,
}GaussianChunkPreprocessTextureIndices;

typedef enum{
      outputTransformPassEncodingModeIndex
  }OutputTransformBufferIndices;

typedef enum{
    radixClearHistogramBuffer = 0,
}RadixClearHistogramBufferIndices;

typedef enum{
    radixHistogramKeysIn    = 0,
    radixHistogramOutput    = 1,
    radixHistogramVisibleSet = 2,  // GaussianVisibleSet: element count for this pass
    radixHistogramPassIndex = 3,
    radixHistogramPerTGOut  = 4,   // per-threadgroup local histogram output
}RadixHistogramBufferIndices;

typedef enum{
    radixScanHistogram  = 0,
    radixScanNumBuckets = 1,
}RadixScanBufferIndices;

typedef enum{
    radixScanPerTGBuffer    = 0,   // in-place: local histogram → per-TG prefix sums
    radixScanPerTGVisibleSet = 1,  // GaussianVisibleSet: threadgroup count for this pass
}RadixScanPerTGBufferIndices;

typedef enum{
    radixScatterKeysIn      = 0,
    radixScatterKeysOut     = 1,
    radixScatterOffsets     = 2,
    radixScatterVisibleSet  = 3,   // GaussianVisibleSet: element count for this pass
    radixScatterPassIdx     = 4,
    radixScatterPerTGStart  = 5,   // per-TG starting offsets per digit
}RadixScatterBufferIndices;

typedef enum{
    fxaaPassTexelSizeIndex,
    fxaaPassEnabledIndex,
    fxaaPassSubpixelIndex,
    fxaaPassEdgeThresholdIndex,
    fxaaPassEdgeThresholdMinIndex,
    fxaaPassSplatMaskIndex          // non-zero: fxaaPassSplatCoverageTextureIndex is the Gaussian pass's coverage, kept un-filtered
}FXAABufferIndices;

typedef enum{
    fxaaPassColorTextureIndex = 0,
    fxaaPassSplatCoverageTextureIndex = 1
}FXAATextureIndices;

// MARK: - Temporal anti-aliasing (TAAShader.metal)

/// The resolve's inputs: the eye's unjittered matrices for this frame and the frame its
/// history holds, and the rasterization rate maps of both when the frames were foveated
/// (XR): the history is laid out in its own frame's physical space, so a pixel goes
/// physical → screen → world → previous screen → previous physical before the history is read.
typedef struct {
    matrix_float4x4 invViewProjection;   // this frame, unjittered, scene root included
    matrix_float4x4 prevViewProjection;  // the history's frame, unjittered, scene root included
    simd_float4 rateMapSizes;            // this frame's map: screen size xy, physical size zw; x <= 0 when drawn uniformly
    simd_float4 prevRateMapSizes;        // the history frame's map, same layout
    simd_float2 physicalSize;            // the colour, depth and history textures' size in pixels
    float historyWeight;                 // share of the clipped history in the output (0.9)
    uint32_t historyValid;               // 0 on the first frame, after a resize or a mode change: the output is the current frame
    uint32_t reverseZ;
    float clipGamma;                     // the clip box is the 3×3 mean ± clipGamma × standard deviation (1.25)
    uint32_t velocityValid;              // 1 when the opaque pass wrote the frame's velocity texture (per-object motion)
    uint32_t pad1;
} TAAConstants;  // 176 bytes

typedef enum{
    taaPassConstantsIndex = 0,      // TAAConstants
    taaPassRateMapDataIndex,        // rasterization_rate_map_data of this frame (read only when rateMapSizes.x > 0; a placeholder otherwise)
    taaPassPrevRateMapDataIndex,    // rasterization_rate_map_data of the history's frame (read only when prevRateMapSizes.x > 0)
    taaPassEncodingModeIndex        // int: the present encoding (1 = linear to sRGB), for the resolve that presents
}TAABufferIndices;

typedef enum{
    taaPassColorTextureIndex = 0,   // this frame's look output
    taaPassHistoryTextureIndex,     // the previous resolve of this eye
    taaPassDepthTextureIndex,       // this frame's opaque depth
    taaPassVelocityTextureIndex     // this frame's velocity (NDC, this minus previous), when velocityValid
}TAATextureIndices;

typedef enum{
    smaaPassTexelSizeIndex,
    smaaPassEdgeThresholdIndex,
    smaaPassSplatMaskIndex          // non-zero: smaaNeighborhoodSplatCoverageTextureIndex is the Gaussian coverage
}SMAABufferIndices;

typedef enum{
    smaaNeighborhoodColorTextureIndex = 0,
    smaaNeighborhoodBlendTextureIndex = 1,
    smaaNeighborhoodSplatCoverageTextureIndex = 2
}SMAANeighborhoodTextureIndices;

// Transparency
typedef enum{
    transparencyPassFragmentUniformIndex,
    transparencyPassFragmentHasNormalTextureIndex,
    transparencyPassFragmentMaterialParameterIndex,
    transparencyPassFragmentSTScaleIndex,
    transparencyPassFragmentNormalIsPackedXYIndex,
}TransparencyPassFragmentBufferIndices;

typedef enum{
    transparencyPassBaseTextureIndex,
    transparencyPassRoughnessTextureIndex,
    transparencyPassMetallicTextureIndex,
    transparencyPassNormalTextureIndex,
    transparencyPassEmissiveTextureIndex,
}TransparencyPassTextureIndices;

typedef enum{
    transparencyPassBaseSamplerIndex,
    transparencyPassNormalSamplerIndex,
    transparencyPassMaterialSamplerIndex
}TransparencyPassSamplerIndices;

typedef enum {
    transparencyPassLightOrthoViewMatrixIndex = 5, // starts after TransparencyPassFragmentBufferIndices
    transparencyPassLightParamsIndex,
    transparencyPassCameraPositionIndex,           // simd_float3 (camera position)
    transparencyPassPointLightsIndex,              // PointLightBlock
    transparencyPassSpotLightsIndex,               // SpotLightBlock
    transparencyPassAreaLightsIndex,               // AreaLightBlock
    transparencyPassIBLParamIndex,                 // IBLParamsUniform
    transparencyPassIBLRotationAngleIndex,         // float
    transparencyPassFacesIndex,                    // int (TransparencyPassFaces)
} TransparencyPassLightingBufferIndices;

// Which faces of a surface a draw of the transparency pass keeps. Glass is drawn in two
// goes, its faces turned away from the viewer first and the ones turned towards the
// viewer over them, so that the far side of a pane or a bottle never comes out over
// its near side. The other materials are drawn in one go.
typedef enum {
    transparencyPassEveryFace,
    transparencyPassFarFaces,
    transparencyPassNearFaces,
} TransparencyPassFaces;

typedef enum {
    transparencyPassAreaLTCMatTextureIndex = 5,    // starts after TransparencyPassTextureIndices
    transparencyPassAreaLTCMagTextureIndex,        // LTC magnitude texture
    transparencyPassIBLIrradianceTextureIndex,     // IBL irradiance map
    transparencyPassIBLSpecularTextureIndex,       // IBL specular map
    transparencyPassIBLBRDFMapTextureIndex,        // IBL BRDF lookup table
    transparencyPassShadowTextureIndex,
} TransparencyPassLightingTextureIndices;

//Ray tracing structs
#define GEOMETRY_MASK_TRIANGLE 1
#define GEOMETRY_MASK_SPHERE   2
#define GEOMETRY_MASK_LIGHT    4


#endif /* ShaderTypes_h */
