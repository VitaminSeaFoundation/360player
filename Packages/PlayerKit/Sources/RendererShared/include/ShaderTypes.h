// Shared between Swift (via the RendererShared module) and Metal (via #include),
// so the uniform layout can never drift between CPU and GPU.
#ifndef ShaderTypes_h
#define ShaderTypes_h

#include <simd/simd.h>

#ifdef __METAL_VERSION__
typedef int32_t SRInt;
#else
#include <stdint.h>
typedef int32_t SRInt;
#endif

// View projections (screen -> direction).
#define SR_VIEW_PERSPECTIVE 0
#define SR_VIEW_LITTLE_PLANET 1
#define SR_VIEW_FLAT 2

// Source layouts (direction -> texture coordinates).
#define SR_LAYOUT_EQUIRECT 0
#define SR_LAYOUT_HALF_EQUIRECT 1
#define SR_LAYOUT_DUAL_FISHEYE 2
#define SR_LAYOUT_FLAT 3

// Stereo packing; we always show the left (or top / base) eye.
#define SR_STEREO_MONO 0
#define SR_STEREO_TOP_BOTTOM 1
#define SR_STEREO_SIDE_BY_SIDE 2

// Dual fisheye packing.
#define SR_FISHEYE_TWO_TEXTURES 0
#define SR_FISHEYE_SIDE_BY_SIDE 1

typedef struct {
    // Rotation from world (camera body) space into this lens's space; lens looks down -Z.
    simd_float3x3 worldToLens;
    // Image-circle centre and radius in the lens's own 0...1 square image (y down).
    simd_float2 center;
    float radius;
    // Half field of view, radians.
    float maxTheta;
    // Kannala-Brandt k1..k4 and 1 / polynomial(maxTheta).
    simd_float4 kb;
    float inversePolyAtMax;
    // Per-lens exposure gain applied before blending.
    float gain;
    // Horizontal placement inside a packed texture: u = uOffset + uScale * lensU.
    float uOffset;
    float uScale;
} SRLensUniform;

typedef struct {
    // Camera to world rotation (columns are camera right, up, back in world space).
    simd_float3x3 cameraToWorld;
    // tan(fov/2) horizontally and vertically.
    simd_float2 tanHalfFov;
    SRInt viewMode;
    SRInt layout;
    SRInt stereo;
    SRInt fisheyePacking;
    SRLensUniform lens[2];
    // Half width of the seam cross-fade, radians.
    float blendHalfWidth;
    // 0 = 8-bit or 10-bit video range, 1 = full range.
    SRInt fullRange;
    // 0 = BT.709, 1 = BT.2020 (ncl), 2 = BT.601.
    SRInt matrix;
    // 1 = apply the Rec.709 preview LUT (log footage).
    SRInt applyLUT;
} SRUniforms;

#endif
