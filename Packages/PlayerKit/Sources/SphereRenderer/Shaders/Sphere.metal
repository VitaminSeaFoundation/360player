// One pass per frame: each screen pixel becomes a world direction, which is looked up
// in the source (equirect, half-equirect or two raw fisheye lenses). No intermediate equirect.
#include <metal_stdlib>
#include "../../RendererShared/include/ShaderTypes.h"
using namespace metal;

struct VSOut {
    float4 position [[position]];
    float2 ndc;
};

// Full-screen triangle, no vertex buffer.
vertex VSOut sphere_vertex(uint vid [[vertex_id]]) {
    float2 p = float2((vid << 1) & 2, vid & 2) * 2.0 - 1.0;
    VSOut o;
    o.position = float4(p, 0, 1);
    o.ndc = p;
    return o;
}

constexpr sampler linearClamp(filter::linear, address::clamp_to_edge);
constexpr sampler linearRepeatX(filter::linear, s_address::repeat, t_address::clamp_to_edge);

static float3 yuvToRgb(float y, float2 cbcr, constant SRUniforms& u) {
    if (u.fullRange == 0) {
        y = (y - 16.0 / 255.0) * (255.0 / 219.0);
        cbcr = (cbcr - 128.0 / 255.0) * (255.0 / 224.0);
    } else {
        cbcr -= 0.5;
    }
    float cb = cbcr.x, cr = cbcr.y;
    float3 rgb;
    if (u.matrix == 1) {        // BT.2020 ncl
        rgb = float3(y + 1.4746 * cr, y - 0.16455 * cb - 0.57135 * cr, y + 1.8814 * cb);
    } else if (u.matrix == 2) { // BT.601
        rgb = float3(y + 1.402 * cr, y - 0.344136 * cb - 0.714136 * cr, y + 1.772 * cb);
    } else {                    // BT.709
        rgb = float3(y + 1.5748 * cr, y - 0.1873 * cb - 0.4681 * cr, y + 1.8556 * cb);
    }
    return saturate(rgb);
}

static float3 sampleYUV(texture2d<float> luma, texture2d<float> chroma, sampler s, float2 uv, constant SRUniforms& u) {
    return yuvToRgb(luma.sample(s, uv).r, chroma.sample(s, uv).rg, u);
}

static float3 viewDirection(float2 ndc, constant SRUniforms& u) {
    float3 d;
    if (u.viewMode == SR_VIEW_FLAT) {
        float lon = ndc.x * M_PI_F, lat = ndc.y * M_PI_2_F;
        return float3(cos(lat) * sin(lon), sin(lat), -cos(lat) * cos(lon));
    } else if (u.viewMode == SR_VIEW_LITTLE_PLANET) {
        float2 p = ndc * u.tanHalfFov;
        float r2 = dot(p, p);
        d = float3(2 * p.x, r2 - 1, -2 * p.y) / (1 + r2);
    } else {
        d = float3(ndc * u.tanHalfFov, -1);
    }
    return normalize(u.cameraToWorld * d);
}

static float2 equirectUV(float3 d) {
    float lon = atan2(d.x, -d.z);
    float lat = asin(clamp(d.y, -1.0, 1.0));
    return float2(lon / (2 * M_PI_F) + 0.5, 0.5 - lat / M_PI_F);
}

static float2 leftEye(float2 uv, int stereo) {
    if (stereo == SR_STEREO_TOP_BOTTOM) return float2(uv.x, uv.y * 0.5);
    if (stereo == SR_STEREO_SIDE_BY_SIDE) return float2(uv.x * 0.5, uv.y);
    return uv;
}

static float kbPoly(float t, float4 k) {
    float t2 = t * t, t3 = t * t2, t5 = t3 * t2, t7 = t5 * t2, t9 = t7 * t2;
    return t + k.x * t3 + k.y * t5 + k.z * t7 + k.w * t9;
}

// Direction -> this lens's texture coordinate; returns the angle off its axis in theta.
static float2 fisheyeUV(float3 d, constant SRLensUniform& lens, thread float& theta) {
    float3 l = lens.worldToLens * d;
    theta = acos(clamp(-l.z, -1.0, 1.0));
    float phi = atan2(l.y, l.x);
    float r = lens.radius * kbPoly(theta, lens.kb) * lens.inversePolyAtMax;
    float2 uv = lens.center + r * float2(cos(phi), -sin(phi));
    return float2(lens.uOffset + lens.uScale * uv.x, uv.y);
}

fragment float4 sphere_fragment(VSOut in [[stage_in]],
                                texture2d<float> lumaA [[texture(0)]],
                                texture2d<float> chromaA [[texture(1)]],
                                texture2d<float> lumaB [[texture(2)]],
                                texture2d<float> chromaB [[texture(3)]],
                                constant SRUniforms& u [[buffer(0)]]) {
    if (u.layout == SR_LAYOUT_FLAT) {
        float2 uv = float2(in.ndc.x * 0.5 + 0.5, 0.5 - in.ndc.y * 0.5);
        return float4(sampleYUV(lumaA, chromaA, linearClamp, uv, u), 1);
    }
    float3 d = viewDirection(in.ndc, u);

    if (u.layout == SR_LAYOUT_EQUIRECT) {
        float2 uv = leftEye(equirectUV(d), u.stereo);
        return float4(sampleYUV(lumaA, chromaA, linearRepeatX, uv, u), 1);
    }

    if (u.layout == SR_LAYOUT_HALF_EQUIRECT) {
        float lon = atan2(d.x, -d.z);
        float lat = asin(clamp(d.y, -1.0, 1.0));
        // Behind the viewer: dark vignette rather than hard black, so the edge reads as intentional.
        float fade = 1.0 - smoothstep(M_PI_2_F - 0.08, M_PI_2_F + 0.02, abs(lon));
        float2 uv = leftEye(float2(clamp(lon / M_PI_F + 0.5, 0.0, 1.0), 0.5 - lat / M_PI_F), u.stereo);
        float3 c = sampleYUV(lumaA, chromaA, linearClamp, uv, u);
        return float4(mix(float3(0.04), c, fade), 1);
    }

    // Dual fisheye with a feathered seam.
    float thetaF, thetaB;
    float2 uvF = fisheyeUV(d, u.lens[0], thetaF);
    float2 uvB = fisheyeUV(d, u.lens[1], thetaB);
    float edge = M_PI_2_F;
    float wF = 1.0 - smoothstep(edge - u.blendHalfWidth, edge + u.blendHalfWidth, thetaF);
    if (thetaF > u.lens[0].maxTheta) wF = 0.0;
    if (thetaB > u.lens[1].maxTheta) wF = 1.0;
    float wB = 1.0 - wF;

    bool packed = u.fisheyePacking == SR_FISHEYE_SIDE_BY_SIDE;
    float3 c = float3(0);
    if (wF > 0.0) c += wF * u.lens[0].gain * sampleYUV(lumaA, chromaA, linearClamp, uvF, u);
    if (wB > 0.0) {
        float3 cb = packed ? sampleYUV(lumaA, chromaA, linearClamp, uvB, u)
                           : sampleYUV(lumaB, chromaB, linearClamp, uvB, u);
        c += wB * u.lens[1].gain * cb;
    }
    // (todo) blend in linear light and apply the Rec.709 preview LUT for log footage.
    return float4(c, 1);
}
