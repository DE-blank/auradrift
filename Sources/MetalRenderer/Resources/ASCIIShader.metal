#include <metal_stdlib>
using namespace metal;

struct ASCIIUniforms {
    float2 viewportSize;
    float2 gridSize;
    float2 videoScale;
    float2 videoOffset;
    uint32_t glyphCount;
    uint32_t densityCount;
    uint32_t hasVideo;
    float edgeThreshold;
    float contrastBoost;
    float time;
    float2 ambientFlow;
    float4 ambientBaseColor;
    float4 ambientAccentColor;
    float ambientParticleRatio;
    uint32_t hasAmbient;
    float ambientIntensity;
    float _padding;
};

struct VertexOut {
    float4 position [[position]];
    float2 uv;
};

vertex VertexOut vertex_main(uint vertexID [[vertex_id]]) {
    // Fullscreen triangle covering clip space [-1, 1] without a vertex buffer.
    float2 pos = float2((vertexID << 1) & 2, vertexID & 2);
    VertexOut out;
    out.position = float4(pos * 2.0 - 1.0, 0.0, 1.0);
    // Flip Y so uv (0,0) is top-left and (1,1) is bottom-right.
    out.uv = float2(pos.x, 1.0 - pos.y);
    return out;
}

static inline float luma(float3 c) {
    return dot(c, float3(0.2126, 0.7152, 0.0722));
}

static inline float3 sampleVideo(texture2d<float> tex, sampler s, float2 uv) {
    return tex.sample(s, clamp(uv, float2(0.0), float2(1.0))).rgb;
}

static inline float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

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

static inline float3 sampleBlurredVideoEdge(texture2d<float> tex, sampler s, float2 uv, float spread) {
    float2 clamped = clamp(uv, float2(0.002), float2(0.998));
    float2 o = float2(spread, spread);
    float3 c0 = sampleVideo(tex, s, clamped);
    float3 c1 = sampleVideo(tex, s, clamped + float2(-o.x,  0.0));
    float3 c2 = sampleVideo(tex, s, clamped + float2( o.x,  0.0));
    float3 c3 = sampleVideo(tex, s, clamped + float2( 0.0, -o.y));
    float3 c4 = sampleVideo(tex, s, clamped + float2( 0.0,  o.y));
    return (c0 + c1 + c2 + c3 + c4) * 0.2;
}

static inline void computeAmbientCell(
    float2 cellIdx,
    constant ASCIIUniforms& u,
    float emberMask,
    thread uint& outGlyphIndex,
    thread float3& outColor,
    thread float& outEnergy
) {
    float2 worldP = float2(cellIdx.x, cellIdx.y * 2.0) / 130.0;

    float2 flowVec = u.ambientFlow * 0.65;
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

    float cellSeed = hash21(cellIdx);
    float2 driftPos = cellIdx - flowVec * u.time * 6.0;
    float emberSeed = hash21(floor(driftPos));
    float emberDensity = 0.006 + clamp(u.ambientParticleRatio, 0.0, 1.0) * 0.016;
    float isEmber = step(1.0 - emberDensity, emberSeed);
    float lifecycle = pow(0.5 + 0.5 * sin(u.time * 1.5 + cellSeed * 62.8318), 2.2);
    float ember = isEmber * lifecycle * (0.45 + 0.55 * mist) * emberMask;

    float intensityScale = clamp(u.ambientIntensity, 0.0, 2.0);
    if (intensityScale <= 0.001) {
        outColor = float3(0.0);
        outEnergy = 0.0;
        outGlyphIndex = 0;
        return;
    }

    float totalEnergy = clamp((mistIntensity * 0.78 + ember * 0.95) * intensityScale, 0.0, 1.0);
    float softEnvelope = pow(totalEnergy, 1.65);

    float3 mistColor = mix(u.ambientBaseColor.rgb * 1.1, u.ambientAccentColor.rgb, clamp(0.28 + mist * 0.55 + wisp * 0.35, 0.0, 1.0));
    float3 emberTint = mix(u.ambientAccentColor.rgb, float3(1.0), 0.25);
    float3 color = clamp(mistColor * (0.15 + 0.95 * softEnvelope) + emberTint * (ember * 0.95 * intensityScale), 0.0, 1.0);
    outColor = color * smoothstep(0.01, 0.16, totalEnergy);
    outEnergy = totalEnergy;

    uint maxIdx = u.densityCount > 0 ? (u.densityCount - 1) : 0;
    float dither = (cellSeed - 0.5) * 1.15;
    float scaled = clamp(totalEnergy * float(maxIdx) + dither, 0.0, float(maxIdx));
    outGlyphIndex = min(uint(scaled), maxIdx);
}

fragment float4 fragment_main(
    VertexOut in [[stage_in]],
    constant ASCIIUniforms& u [[buffer(0)]],
    texture2d<float> glyphAtlas [[texture(0)]],
    texture2d<float> videoTex [[texture(1)]]
) {
    constexpr sampler texSampler(address::clamp_to_edge, filter::linear);
    constexpr sampler glyphSampler(address::clamp_to_edge, min_filter::linear, mag_filter::linear, mip_filter::linear);

    float2 gridPos = in.uv * u.gridSize;
    float2 cellIdx = floor(gridPos);
    float2 localUV = fract(gridPos);
    float2 cellCenterScreenUV = (cellIdx + 0.5) / u.gridSize;

    uint glyphIndex = 0;
    float3 cellColor = float3(0.0);

    if (u.hasVideo == 0) {
        // Procedural ASCII star/rain wave fallback when no clip is loaded.
        float wave = 0.5 + 0.5 * sin(cellCenterScreenUV.x * 8.0 + u.time * 0.9) * cos(cellCenterScreenUV.y * 5.0 - u.time * 0.6);
        float drop = fract(hash21(float2(cellIdx.x, 1.0)) * 7.0 + u.time * 0.25 + cellIdx.y / max(u.gridSize.y, 1.0));
        float spark = smoothstep(0.96, 1.0, 1.0 - abs(drop - 0.5) * 2.0) * 0.65;
        float intensity = clamp(wave * 0.25 + spark, 0.0, 1.0);
        glyphIndex = min(uint(intensity * float(u.densityCount - 1)), u.densityCount - 1);
        cellColor = mix(float3(0.08, 0.14, 0.22), float3(0.35, 0.85, 0.78), intensity);
    } else {
        float2 videoUV = (cellCenterScreenUV - u.videoOffset) / max(u.videoScale, float2(0.0001));
        bool hasXBorder = (u.videoScale.x < 0.995);
        bool hasYBorder = (u.videoScale.y < 0.995);

        uint maxIdx = u.densityCount > 0 ? (u.densityCount - 1) : 0;
        float cellSeed = hash21(cellIdx);

        // Outside the aspect-fitted video rectangle -> continuous edge bleed + ambient mist.
        if (videoUV.x < 0.0 || videoUV.x > 1.0 || videoUV.y < 0.0 || videoUV.y > 1.0) {
            float dxOut = max(0.0, max(-videoUV.x, videoUV.x - 1.0));
            float dyOut = max(0.0, max(-videoUV.y, videoUV.y - 1.0));
            float distOutside = length(float2(dxOut, dyOut));
            float signedDist = -distOutside;

            float3 edgeRGB = sampleBlurredVideoEdge(videoTex, texSampler, videoUV, 0.025 + distOutside * 0.08);
            float bleedWeight = exp(-distOutside * 7.5) * smoothstep(0.38, 0.0, distOutside);
            float3 bleedRGB = edgeRGB * bleedWeight * 0.85;

            if (u.hasAmbient != 0) {
                uint ambientGlyph = 0;
                float3 ambientColor = float3(0.0);
                float ambientEnergy = 0.0;
                float emberMask = smoothstep(0.0, 0.12, distOutside);
                float mistWeight = smoothstep(0.12, -0.06, signedDist);
                computeAmbientCell(cellIdx, u, emberMask, ambientGlyph, ambientColor, ambientEnergy);

                cellColor = clamp(bleedRGB + ambientColor * mistWeight, 0.0, 1.0);
                float combinedEnergy = clamp(max(ambientEnergy * mistWeight, luma(bleedRGB)), 0.0, 1.0);
                float dither = (cellSeed - 0.5) * 1.15;
                float scaled = clamp(combinedEnergy * float(maxIdx) + dither, 0.0, float(maxIdx));
                glyphIndex = min(uint(scaled), maxIdx);
            } else {
                if (bleedWeight < 0.005) {
                    return float4(0.0, 0.0, 0.0, 1.0);
                }
                cellColor = bleedRGB;
                float bleedEnergy = clamp(luma(bleedRGB), 0.0, 1.0);
                float dither = (cellSeed - 0.5) * 1.15;
                float scaled = clamp(bleedEnergy * float(maxIdx) + dither, 0.0, float(maxIdx));
                glyphIndex = min(uint(scaled), maxIdx);
            }
        } else {
            // Feather only along axes that actually have letterbox/pillarbox borders.
            float edgeDistX = hasXBorder ? min(videoUV.x, 1.0 - videoUV.x) : 1.0;
            float edgeDistY = hasYBorder ? min(videoUV.y, 1.0 - videoUV.y) : 1.0;
            float signedDist = min(edgeDistX, edgeDistY);
            float videoWeight = smoothstep(0.0, 0.14, signedDist);
            float mistWeight = smoothstep(0.12, -0.06, signedDist);

            float2 texelStep = 1.0 / max(float2(videoTex.get_width(), videoTex.get_height()), float2(1.0));
            float2 stepUV = max(1.0 / (u.gridSize * max(u.videoScale, float2(0.0001))), texelStep);

            float tl = luma(sampleVideo(videoTex, texSampler, videoUV + float2(-stepUV.x, -stepUV.y)));
            float tc = luma(sampleVideo(videoTex, texSampler, videoUV + float2(0.0,       -stepUV.y)));
            float tr = luma(sampleVideo(videoTex, texSampler, videoUV + float2( stepUV.x, -stepUV.y)));
            float ml = luma(sampleVideo(videoTex, texSampler, videoUV + float2(-stepUV.x,  0.0)));
            float3 centerRGB = sampleVideo(videoTex, texSampler, videoUV);
            float mc = luma(centerRGB);
            float mr = luma(sampleVideo(videoTex, texSampler, videoUV + float2( stepUV.x,  0.0)));
            float bl = luma(sampleVideo(videoTex, texSampler, videoUV + float2(-stepUV.x,  stepUV.y)));
            float bc = luma(sampleVideo(videoTex, texSampler, videoUV + float2(0.0,        stepUV.y)));
            float br = luma(sampleVideo(videoTex, texSampler, videoUV + float2( stepUV.x,  stepUV.y)));

            // 3x3 Sobel gradient for sharp anime contours, fading gently near letterbox borders.
            float gx = (tr + 2.0 * mr + br) - (tl + 2.0 * ml + bl);
            float gy = (bl + 2.0 * bc + br) - (tl + 2.0 * tc + tr);
            float edgeMag = sqrt(gx * gx + gy * gy);
            float effectiveEdgeMag = edgeMag * smoothstep(0.02, 0.14, signedDist);

            float boostedLuma = clamp(pow(max(mc, 0.0), 0.9) * u.contrastBoost, 0.0, 1.0);

            float3 borderColor = float3(0.0);
            float borderEnergy = 0.0;
            if (signedDist < 0.14) {
                float3 bleedRGB = sampleBlurredVideoEdge(videoTex, texSampler, videoUV, 0.025) * 0.85;
                if (u.hasAmbient != 0) {
                    uint ambientGlyph = 0;
                    float3 ambientColor = float3(0.0);
                    float ambientEnergy = 0.0;
                    computeAmbientCell(cellIdx, u, 0.0, ambientGlyph, ambientColor, ambientEnergy);
                    borderColor = clamp(bleedRGB + ambientColor * mistWeight, 0.0, 1.0);
                    borderEnergy = clamp(max(ambientEnergy * mistWeight, luma(bleedRGB)), 0.0, 1.0);
                } else {
                    borderColor = bleedRGB;
                    borderEnergy = clamp(luma(bleedRGB), 0.0, 1.0);
                }
            }

            if (effectiveEdgeMag > u.edgeThreshold && u.glyphCount >= u.densityCount + 4) {
                // Map gradient normal direction to tangent contour glyphs (|, _, /, backslash)
                float angle = atan2(gy, gx);
                float normAngle = fmod(angle + M_PI_F, M_PI_F); // [0, pi)
                uint contourOffset = 0;
                if (normAngle < 0.3927 || normAngle >= 2.7489) {
                    // Horizontal gradient -> vertical edge '|'
                    contourOffset = 0;
                } else if (normAngle < 1.1781) {
                    // Diagonal edge '/'
                    contourOffset = 2;
                } else if (normAngle < 1.9635) {
                    // Vertical gradient -> horizontal edge '_'
                    contourOffset = 1;
                } else {
                    // Diagonal backslash edge
                    contourOffset = 3;
                }
                glyphIndex = u.densityCount + contourOffset;
                float edgeBoost = clamp(1.05 + edgeMag * 0.35, 1.0, 1.35);
                float3 videoColor = clamp(centerRGB * edgeBoost, 0.0, 1.0);
                cellColor = mix(borderColor, videoColor, videoWeight);
            } else {
                // Suppress very dark noise floor deep inside the video, while keeping
                // the border feather zone continuous into the ambient mist.
                if (videoWeight >= 0.999 && boostedLuma < 0.03) {
                    return float4(0.0, 0.0, 0.0, 1.0);
                }
                cellColor = mix(borderColor, centerRGB, videoWeight);
                float finalEnergy = mix(borderEnergy, boostedLuma, videoWeight);
                if (luma(cellColor) < 0.004 && finalEnergy < 0.01) {
                    return float4(0.0, 0.0, 0.0, 1.0);
                }
                float dither = (cellSeed - 0.5) * (1.15 * (1.0 - videoWeight));
                float scaled = clamp(finalEnergy * float(maxIdx) + dither, 0.0, float(maxIdx));
                glyphIndex = min(uint(round(scaled)), maxIdx);
            }
        }
    }

    float u0 = float(glyphIndex) / float(max(u.glyphCount, 1u));
    float u1 = float(glyphIndex + 1u) / float(max(u.glyphCount, 1u));
    // Inset slightly inside each glyph cell to avoid bleeding from neighbors.
    float insetU = mix(u0, u1, clamp(localUV.x, 0.02, 0.98));
    float insetV = clamp(localUV.y, 0.01, 0.99);

    float glyphAlpha = glyphAtlas.sample(glyphSampler, float2(insetU, insetV)).r;
    return float4(cellColor * glyphAlpha, 1.0);
}
