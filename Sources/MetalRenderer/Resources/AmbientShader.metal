#include <metal_stdlib>
using namespace metal;

// Byte-for-byte compatible with `AmbientUniforms` in AmbientUniforms.swift.
// Metal aligns float4 to 16 B, float2 to 8 B, float/uint to 4 B.
// `ambientIntensity` + `_pad0` + `_pad1` occupy offsets 96–112, so the struct
// size lands exactly on its 16 B alignment: size == stride == 112.
struct AmbientUniforms {
    float2 gridSize;
    float4 baseColor;
    float4 accentColor;
    float4 edgeColor;
    float edgeLuminance;
    float particleRatio;
    float2 flow;
    float time;
    uint32_t glyphCount;
    uint32_t densityCount;
    uint32_t edgeDirection;
    float ambientIntensity;
    float _pad0;
    float2 _pad1;
};

struct VertexOut {
    float4 position [[position]];
    float2 uv;
};

vertex VertexOut vertex_ambient(uint vertexID [[vertex_id]]) {
    // Fullscreen triangle covering clip space [-1, 1] without a vertex buffer.
    float2 pos = float2((vertexID << 1) & 2, vertexID & 2);
    VertexOut out;
    out.position = float4(pos * 2.0 - 1.0, 0.0, 1.0);
    // Flip Y so uv (0,0) is top-left and (1,1) is bottom-right.
    out.uv = float2(pos.x, 1.0 - pos.y);
    return out;
}

static inline float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

// Smooth 2D value noise from bilinearly interpolated hashed corners.
static inline float valueNoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + float2(1.0, 0.0));
    float c = hash21(i + float2(0.0, 1.0));
    float d = hash21(i + float2(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

static inline float fbm(float2 p) {
    float v = 0.0;
    float a = 0.5;
    for (int i = 0; i < 3; i++) {
        v += a * valueNoise(p);
        p = p * 2.03 + float2(17.1, 31.7);
        a *= 0.5;
    }
    return v / 0.875;
}

fragment float4 fragment_ambient(
    VertexOut in [[stage_in]],
    constant AmbientUniforms& u [[buffer(0)]],
    texture2d<float> glyphAtlas [[texture(0)]]
) {
    constexpr sampler glyphSampler(address::clamp_to_edge, min_filter::linear, mag_filter::linear, mip_filter::linear);

    float2 gridPos = in.uv * u.gridSize;
    float2 cellIdx = floor(gridPos);
    float2 localUV = fract(gridPos);
    float2 cellCenterScreenUV = (cellIdx + 0.5) / u.gridSize;

    // World-space cell coordinates (glyphAspect ~ 0.5 -> Y*2 for square metric)
    // so mist scale and density are identical across 9:16, 16:10, 16:9, and 21:9.
    float2 worldP = float2(cellIdx.x, cellIdx.y * 2.0) / 130.0;

    // --- Domain-warped fBM mist drifting along u.flow. ---
    float2 flowVec = u.flow * 0.65;
    float2 p = worldP - flowVec * u.time * 0.35;
    float2 warp = float2(
        fbm(p + float2(0.0, u.time * 0.06)),
        fbm(p + float2(5.2, 1.3) - u.time * 0.05)
    );
    float mistRaw = fbm(p + warp * 1.45);
    float mist = smoothstep(0.18, 0.85, mistRaw);
    float wispRaw = fbm(p * 1.85 + warp * 1.75 - float2(u.time * 0.04, 0.0));
    float wisp = smoothstep(0.30, 0.85, wispRaw);
    float mistIntensity = clamp(mist * 0.62 + wisp * 0.45, 0.0, 1.0);

    // --- Sparse, breathing embers modulated by the mist field. ---
    float cellSeed = hash21(cellIdx);
    float2 driftPos = cellIdx - flowVec * u.time * 6.0;
    float emberSeed = hash21(floor(driftPos));
    float emberDensity = 0.006 + clamp(u.particleRatio, 0.0, 1.0) * 0.016;
    float isEmber = step(1.0 - emberDensity, emberSeed);
    float lifecycle = pow(0.5 + 0.5 * sin(u.time * 1.5 + cellSeed * 62.8318), 2.2);
    float ember = isEmber * lifecycle * (0.45 + 0.55 * mist);

    // --- Directed edge tint: fade u.edgeColor in gently near the edge of the
    // ambient monitor that faces the main display (0=top, 1=bottom, 2=left,
    // 3=right, 4=none). ---
    float edgeWeight = 0.0;
    if (u.edgeDirection == 0u) {
        edgeWeight = 1.0 - smoothstep(0.0, 0.35, in.uv.y);
    } else if (u.edgeDirection == 1u) {
        edgeWeight = smoothstep(0.65, 1.0, in.uv.y);
    } else if (u.edgeDirection == 2u) {
        edgeWeight = 1.0 - smoothstep(0.0, 0.35, in.uv.x);
    } else if (u.edgeDirection == 3u) {
        edgeWeight = smoothstep(0.65, 1.0, in.uv.x);
    }
    float edgeAmount = edgeWeight * u.edgeLuminance * 0.18;

    float intensityScale = clamp(u.ambientIntensity, 0.0, 2.0);
    if (intensityScale <= 0.001) {
        return float4(0.0, 0.0, 0.0, 1.0);
    }

    float totalEnergy = clamp((mistIntensity * 0.78 + ember * 0.95 + edgeAmount * 0.25) * intensityScale, 0.0, 1.0);
    float softEnvelope = pow(totalEnergy, 1.65);

    float3 mistColor = mix(u.baseColor.rgb * 1.1, u.accentColor.rgb, clamp(0.28 + mist * 0.55 + wisp * 0.35, 0.0, 1.0));
    float3 emberTint = mix(u.accentColor.rgb, float3(1.0), 0.25);
    float3 baseField = mistColor * (0.15 + 0.95 * softEnvelope);
    float3 color = clamp(mix(baseField, u.edgeColor.rgb * softEnvelope, edgeAmount) + emberTint * (ember * 0.95 * intensityScale), 0.0, 1.0);
    color *= smoothstep(0.01, 0.16, totalEnergy);

    uint maxIdx = u.densityCount > 0 ? (u.densityCount - 1) : 0;
    float dither = (cellSeed - 0.5) * 1.15;
    float scaled = clamp(totalEnergy * float(maxIdx) + dither, 0.0, float(maxIdx));
    uint glyphIndex = min(uint(scaled), maxIdx);

    float u0 = float(glyphIndex) / float(max(u.glyphCount, 1u));
    float u1 = float(glyphIndex + 1u) / float(max(u.glyphCount, 1u));
    // Inset slightly inside each glyph cell to avoid bleeding from neighbors.
    float insetU = mix(u0, u1, clamp(localUV.x, 0.02, 0.98));
    float insetV = clamp(localUV.y, 0.01, 0.99);

    float glyphAlpha = glyphAtlas.sample(glyphSampler, float2(insetU, insetV)).r;
    return float4(color * glyphAlpha, 1.0);
}
