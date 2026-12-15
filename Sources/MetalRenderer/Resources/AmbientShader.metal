#include <metal_stdlib>
using namespace metal;

// Byte-for-byte compatible with `AmbientUniforms` in AmbientUniforms.swift.
// Metal aligns float4 to 16 B, float2 to 8 B, float/uint to 4 B.
// `cloudPhase` + `_padAudio` occupy offsets 120–128 and `audioCloud` occupies
// offsets 128–144, so size == stride == 144.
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
    uint32_t ambientMode;
    uint32_t hasVideo;
    uint32_t isLightTheme;
    float hueShiftRadians;
    float colorizeStrength;
    float cloudPhase;
    float _padAudio;
    float4 audioCloud; // x = kickDrive, y = macroEnergy, z = subPulse, w = active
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

static inline float3 rotateHue(float3 color, float angle) {
    if (abs(angle) < 0.0001) {
        return color;
    }
    const float3 k = float3(0.57735027);
    float cosA = cos(angle);
    float sinA = sin(angle);
    float3 rotated = color * cosA + cross(k, color) * sinA + k * dot(k, color) * (1.0 - cosA);
    return clamp(rotated, 0.0, 1.0);
}

static inline float3 applyColorAdjustment(
    float3 color,
    float hueShiftRadians,
    float3 baseTint,
    float3 accentTint,
    float colorizeStrength
) {
    float3 rotated = rotateHue(color, hueShiftRadians);
    if (colorizeStrength <= 0.001) {
        return rotated;
    }

    float accentPeak = max(max(accentTint.r, accentTint.g), max(accentTint.b, 0.001));
    float3 normAccent = accentTint / accentPeak;

    float y = dot(color, float3(0.2126, 0.7152, 0.0722));
    float maxC = max(color.r, max(color.g, color.b));
    float minC = min(color.r, min(color.g, color.b));
    float sat = (maxC > 0.001) ? ((maxC - minC) / maxC) : 0.0;

    float3 duotone = mix(baseTint * (y * 1.45), normAccent * y, smoothstep(0.05, 0.72, y));
    float blendAmount = clamp(colorizeStrength * (1.0 - sat * 0.60), 0.0, 0.95);
    if (colorizeStrength > 0.80) {
        blendAmount = max(blendAmount, 0.78);
    }
    return clamp(mix(rotated, duotone, blendAmount), 0.0, 1.0);
}

static inline float hash21(float2 p) {
    float3 p3 = fract(float3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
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
    texture2d<float> glyphAtlas [[texture(0)]],
    texture2d<float> videoTex [[texture(1)]]
) {
    constexpr sampler glyphSampler(address::clamp_to_edge, min_filter::linear, mag_filter::linear, mip_filter::linear);
    constexpr sampler mirrorSampler(address::mirrored_repeat, filter::linear);

    float2 gridPos = in.uv * u.gridSize;
    float2 cellIdx = floor(gridPos);
    float2 localUV = fract(gridPos);
    float2 cellCenterScreenUV = (cellIdx + 0.5) / u.gridSize;

    float3 bgColor = float3(0.0);
    float3 cellBg = bgColor;

    float intensityScale = clamp(u.ambientIntensity, 0.0, 2.0);
    if (intensityScale <= 0.001) {
        return float4(bgColor, 1.0);
    }

    // World-space cell coordinates (glyphAspect ~ 0.5 -> Y*2 for square metric)
    // so mist scale and density are identical across 9:16, 16:10, 16:9, and 21:9.
    float2 worldP = float2(cellIdx.x, cellIdx.y * 2.0) / 130.0;
    float2 flowVec = u.flow * 0.65;
    float2 p = worldP - flowVec * u.time * 0.35;
    float2 warp = float2(
        fbm(p + float2(0.0, u.time * 0.06)),
        fbm(p + float2(5.2, 1.3) - u.time * 0.05)
    );

    float cellSeed = hash21(cellIdx);
    uint maxIdx = u.densityCount > 0 ? (u.densityCount - 1) : 0;
    float dither = (cellSeed - 0.5) * 1.15;

    float3 color = float3(0.0);
    uint glyphIndex = 0;

    if (u.ambientMode == 1u && u.hasVideo != 0u) {
        // --- Damped Mirror-Warp mode for bright/colorful clips ---
        float2 baseUV = cellCenterScreenUV;
        if (u.edgeDirection == 2u) {
            baseUV = float2(1.0 - cellCenterScreenUV.x, cellCenterScreenUV.y);
        } else if (u.edgeDirection == 3u) {
            baseUV = float2(-cellCenterScreenUV.x, cellCenterScreenUV.y);
        } else if (u.edgeDirection == 0u) {
            baseUV = float2(cellCenterScreenUV.x, 1.0 - cellCenterScreenUV.y);
        } else if (u.edgeDirection == 1u) {
            baseUV = float2(cellCenterScreenUV.x, -cellCenterScreenUV.y);
        }

        float2 warpOffset = (warp - 0.5) * 0.09;
        float2 sampleUV = baseUV + warpOffset;
        float2 spread = float2(0.035, 0.035);
        float3 c0 = videoTex.sample(mirrorSampler, sampleUV).rgb;
        float3 c1 = videoTex.sample(mirrorSampler, sampleUV + float2(-spread.x, 0.0)).rgb;
        float3 c2 = videoTex.sample(mirrorSampler, sampleUV + float2( spread.x, 0.0)).rgb;
        float3 c3 = videoTex.sample(mirrorSampler, sampleUV + float2(0.0, -spread.y)).rgb;
        float3 c4 = videoTex.sample(mirrorSampler, sampleUV + float2(0.0,  spread.y)).rgb;
        float3 blurred = applyColorAdjustment((c0 + c1 + c2 + c3 + c4) * 0.2, u.hueShiftRadians, u.baseColor.rgb, u.accentColor.rgb, u.colorizeStrength);

        if (u.isLightTheme != 0u) {
            float3 fg = clamp(blurred * (0.78 * intensityScale), 0.0, 1.0);
            cellBg = clamp(blurred * (0.28 * intensityScale), 0.0, 1.0);
            color = fg;
            float energy = clamp(dot(fg, float3(0.2126, 0.7152, 0.0722)) * 1.15, 0.0, 1.0);
            float scaled = clamp(energy * float(maxIdx) + dither, 0.0, float(maxIdx));
            glyphIndex = min(uint(scaled), maxIdx);
        } else {
            float3 damped = mix(u.baseColor.rgb, blurred, 0.78) * (0.42 * intensityScale);
            float energy = clamp(dot(damped, float3(0.2126, 0.7152, 0.0722)) * 1.15, 0.0, 1.0);
            color = clamp(damped, 0.0, 1.0);
            float scaled = clamp(energy * float(maxIdx) + dither, 0.0, float(maxIdx));
            glyphIndex = min(uint(scaled), maxIdx);
        }
    } else {
        // --- Domain-warped fBM mist (audio-reactive clouds) + calm breathing embers ---
        float macroEnergy = u.audioCloud.y;

        // NEVER scale `flowVec` by a live audio value before multiplying by `cloudTime`!
        // `u.cloudPhase` is smoothly forward-integrated on the CPU (equals `u.time` when audio is off).
        float cloudTime = u.cloudPhase;
        float2 cloudP = worldP - flowVec * cloudTime * 0.35;
        float2 cloudWarp = float2(
            fbm(cloudP + float2(0.0, cloudTime * 0.06)),
            fbm(cloudP + float2(5.2, 1.3) - cloudTime * 0.05)
        );

        float mistRaw = fbm(cloudP + cloudWarp * 1.45);
        float mist = smoothstep(0.18, 0.85, mistRaw);
        float wispRaw = fbm(cloudP * 1.85 + cloudWarp * 1.75 - float2(cloudTime * 0.04, 0.0));
        float wisp = smoothstep(0.30, 0.85, wispRaw);
        // Break vs. drop fullness ONLY via slow ~1s macroEnergy (no fast global brightness jump
        // that would cause dithered ASCII cells / stars to flash synchronously on kicks).
        // Fast 200+ BPM kicks drive pure forward cloud flow via `u.cloudPhase`.
        float cloudGain = 1.0 + macroEnergy * 0.22;
        float mistIntensity = clamp((mist * 0.62 + wisp * 0.45) * cloudGain, 0.0, 1.0);

        // Stars / embers: independent random phase & speed per star for organic twinkling
        // (avoids the correlated-seed bug where `cellSeed >= 0.985` synchronized all phases).
        float2 driftPos = cellIdx - flowVec * u.time * 6.0;
        float2 emberCell = floor(driftPos);
        float emberSeed = hash21(emberCell);
        float emberDensity = 0.006 + clamp(u.particleRatio, 0.0, 1.0) * 0.016;
        float isEmber = step(1.0 - emberDensity, emberSeed);
        float emberPhase = hash21(emberCell + float2(31.7, 79.3));
        float emberSpeed = 1.05 + 0.95 * hash21(emberCell + float2(53.1, 17.9));
        float lifecycle = pow(0.5 + 0.5 * sin(u.time * emberSpeed + emberPhase * 6.2831853), 2.4);
        float ember = isEmber * lifecycle * (0.35 + 0.65 * mist);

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

        float totalEnergy = clamp((mistIntensity * 0.78 + ember * 0.95 + edgeAmount * 0.25) * intensityScale, 0.0, 1.0);
        float softEnvelope = pow(totalEnergy, 1.65);

        float3 mistColor = mix(u.baseColor.rgb * 1.1, u.accentColor.rgb, clamp(0.28 + mist * 0.55 + wisp * 0.35 + macroEnergy * 0.22, 0.0, 1.0));
        float3 emberTint = mix(u.accentColor.rgb, float3(1.0), 0.25);

        if (u.isLightTheme != 0u) {
            float3 baseField = mistColor * (0.28 + 1.05 * softEnvelope);
            color = clamp(mix(baseField, u.edgeColor.rgb * softEnvelope, edgeAmount) + emberTint * (ember * 1.0 * intensityScale), 0.0, 1.0);
            color *= smoothstep(0.01, 0.16, totalEnergy);
            cellBg = color * 0.35;
        } else {
            float3 baseField = mistColor * (0.15 + 0.95 * softEnvelope);
            color = clamp(mix(baseField, u.edgeColor.rgb * softEnvelope, edgeAmount) + emberTint * (ember * 0.95 * intensityScale), 0.0, 1.0);
            color *= smoothstep(0.01, 0.16, totalEnergy);
        }

        float scaled = clamp(totalEnergy * float(maxIdx) + dither, 0.0, float(maxIdx));
        glyphIndex = min(uint(scaled), maxIdx);
    }

    float u0 = float(glyphIndex) / float(max(u.glyphCount, 1u));
    float u1 = float(glyphIndex + 1u) / float(max(u.glyphCount, 1u));
    // Inset slightly inside each glyph cell to avoid bleeding from neighbors.
    float insetU = mix(u0, u1, clamp(localUV.x, 0.02, 0.98));
    float insetV = clamp(localUV.y, 0.01, 0.99);

    float glyphAlpha = glyphAtlas.sample(glyphSampler, float2(insetU, insetV)).r;
    return float4(mix(cellBg, color, glyphAlpha), 1.0);
}
