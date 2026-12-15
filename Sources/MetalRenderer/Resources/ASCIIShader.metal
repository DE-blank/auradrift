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
    float crossfadeAlpha;
    uint32_t ambientMode;
    uint32_t isLightTheme;
    float hueShiftRadians;
    float colorizeStrength;
    float4 audioCloud; // x = kickDrive, y = macroEnergy, z = subPulse, w = active
    float cloudPhase;
    float _padAudio0;
    float2 _padAudio1;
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

    float y = luma(color);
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

static inline float3 sampleVideo(texture2d<float> tex, sampler s, float2 uv) {
    return tex.sample(s, clamp(uv, float2(0.0), float2(1.0))).rgb;
}

static inline float3 sampleBlendedVideo(
    texture2d<float> videoTex,
    texture2d<float> crossfadeTex,
    sampler s,
    float2 uv,
    float alpha
) {
    float3 a = sampleVideo(videoTex, s, uv);
    if (alpha <= 0.001) {
        return a;
    }
    return mix(a, sampleVideo(crossfadeTex, s, uv), clamp(alpha, 0.0, 1.0));
}

static inline float hash21(float2 p) {
    float3 p3 = fract(float3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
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

static inline float3 sampleBlurredVideoEdge(
    texture2d<float> tex,
    texture2d<float> crossfadeTex,
    sampler s,
    float2 uv,
    float spread,
    float crossfadeAlpha
) {
    float2 clamped = clamp(uv, float2(0.002), float2(0.998));
    float2 o = float2(spread, spread);
    float3 c0 = sampleBlendedVideo(tex, crossfadeTex, s, clamped, crossfadeAlpha);
    float3 c1 = sampleBlendedVideo(tex, crossfadeTex, s, clamped + float2(-o.x,  0.0), crossfadeAlpha);
    float3 c2 = sampleBlendedVideo(tex, crossfadeTex, s, clamped + float2( o.x,  0.0), crossfadeAlpha);
    float3 c3 = sampleBlendedVideo(tex, crossfadeTex, s, clamped + float2( 0.0, -o.y), crossfadeAlpha);
    float3 c4 = sampleBlendedVideo(tex, crossfadeTex, s, clamped + float2( 0.0,  o.y), crossfadeAlpha);
    return (c0 + c1 + c2 + c3 + c4) * 0.2;
}

static inline void computeMirrorWarpBorder(
    float2 cellIdx,
    float2 videoUV,
    float distOutside,
    float3 bgColor,
    constant ASCIIUniforms& u,
    texture2d<float> videoTex,
    texture2d<float> crossfadeTex,
    sampler mirrorSampler,
    thread uint& outGlyphIndex,
    thread float3& outColor,
    thread float3& outCellBg,
    thread float& outEnergy
) {
    float intensityScale = clamp(u.ambientIntensity, 0.0, 2.0);
    if (intensityScale <= 0.001) {
        outColor = bgColor;
        outCellBg = bgColor;
        outEnergy = 0.0;
        outGlyphIndex = 0;
        return;
    }

    float2 worldP = float2(cellIdx.x, cellIdx.y * 2.0) / 130.0;
    float2 flowVec = u.ambientFlow * 0.65;
    float2 p = worldP - flowVec * u.time * 0.35;
    float2 warp = float2(
        fbm(p + float2(0.0, u.time * 0.06)),
        fbm(p + float2(5.2, 1.3) - u.time * 0.05)
    );

    float warpStrength = 0.075 * smoothstep(0.0, 0.12, distOutside);
    float2 sampleUV = videoUV + (warp - 0.5) * warpStrength;
    float spread = 0.025 + distOutside * 0.05;

    float3 c0 = videoTex.sample(mirrorSampler, sampleUV).rgb;
    float3 c1 = videoTex.sample(mirrorSampler, sampleUV + float2(-spread, 0.0)).rgb;
    float3 c2 = videoTex.sample(mirrorSampler, sampleUV + float2( spread, 0.0)).rgb;
    float3 c3 = videoTex.sample(mirrorSampler, sampleUV + float2(0.0, -spread)).rgb;
    float3 c4 = videoTex.sample(mirrorSampler, sampleUV + float2(0.0,  spread)).rgb;
    float3 blurred = (c0 + c1 + c2 + c3 + c4) * 0.2;

    if (u.crossfadeAlpha > 0.001) {
        float3 cf = crossfadeTex.sample(mirrorSampler, sampleUV).rgb;
        blurred = mix(blurred, cf, clamp(u.crossfadeAlpha, 0.0, 1.0));
    }
    blurred = applyColorAdjustment(blurred, u.hueShiftRadians, u.ambientBaseColor.rgb, u.ambientAccentColor.rgb, u.colorizeStrength);

    if (u.isLightTheme != 0u) {
        float edgeBlend = smoothstep(0.0, 0.25, distOutside);
        float fgGain = mix(1.05, 0.78 * intensityScale, edgeBlend);
        float bgGain = mix(0.42, 0.28 * intensityScale, edgeBlend);
        outColor = clamp(blurred * fgGain, 0.0, 1.0);
        outCellBg = clamp(blurred * bgGain, 0.0, 1.0);
        outEnergy = clamp(luma(outColor) * 1.15, 0.0, 1.0);
    } else {
        float damp = mix(0.85, 0.45 * intensityScale, smoothstep(0.0, 0.25, distOutside));
        outCellBg = bgColor;
        outColor = clamp(blurred * damp, 0.0, 1.0);
        outEnergy = clamp(luma(outColor) * 1.15, 0.0, 1.0);
    }

    uint maxIdx = u.densityCount > 0 ? (u.densityCount - 1) : 0;
    float dither = (hash21(cellIdx) - 0.5) * 1.15;
    float scaled = clamp(outEnergy * float(maxIdx) + dither, 0.0, float(maxIdx));
    outGlyphIndex = min(uint(scaled), maxIdx);
}

static inline void computeAmbientCell(
    float2 cellIdx,
    float3 bgColor,
    constant ASCIIUniforms& u,
    float emberMask,
    thread uint& outGlyphIndex,
    thread float3& outColor,
    thread float3& outCellBg,
    thread float& outEnergy
) {
    float2 worldP = float2(cellIdx.x, cellIdx.y * 2.0) / 130.0;

    float2 flowVec = u.ambientFlow * 0.65;
    float macroEnergy = (u.ambientMode == 0u) ? u.audioCloud.y : 0.0;

    float cloudTime = u.cloudPhase;
    float2 p = worldP - flowVec * cloudTime * 0.35;
    float2 warp = float2(
        fbm(p + float2(0.0, cloudTime * 0.06)),
        fbm(p + float2(5.2, 1.3) - cloudTime * 0.05)
    );
    float mistRaw = fbm(p + warp * 1.45);
    float mist = smoothstep(0.18, 0.85, mistRaw);
    float wispRaw = fbm(p * 1.85 + warp * 1.75 - float2(cloudTime * 0.04, 0.0));
    float wisp = smoothstep(0.30, 0.85, wispRaw);
    float cloudGain = 1.0 + macroEnergy * 0.22;
    float mistIntensity = clamp((mist * 0.62 + wisp * 0.45) * cloudGain, 0.0, 1.0);

    // Stars / embers: independent random phase & speed per star for organic twinkling
    float cellSeed = hash21(cellIdx);
    float2 driftPos = cellIdx - flowVec * u.time * 6.0;
    float2 emberCell = floor(driftPos);
    float emberSeed = hash21(emberCell);
    float emberDensity = 0.006 + clamp(u.ambientParticleRatio, 0.0, 1.0) * 0.016;
    float isEmber = step(1.0 - emberDensity, emberSeed);
    float emberPhase = hash21(emberCell + float2(31.7, 79.3));
    float emberSpeed = 1.05 + 0.95 * hash21(emberCell + float2(53.1, 17.9));
    float lifecycle = pow(0.5 + 0.5 * sin(u.time * emberSpeed + emberPhase * 6.2831853), 2.4);
    float ember = isEmber * lifecycle * (0.35 + 0.65 * mist) * emberMask;

    float intensityScale = clamp(u.ambientIntensity, 0.0, 2.0);
    if (intensityScale <= 0.001) {
        outColor = bgColor;
        outCellBg = bgColor;
        outEnergy = 0.0;
        outGlyphIndex = 0;
        return;
    }

    float totalEnergy = clamp((mistIntensity * 0.78 + ember * 0.95) * intensityScale, 0.0, 1.0);
    float softEnvelope = pow(totalEnergy, 1.65);

    float3 mistColor = mix(u.ambientBaseColor.rgb * 1.1, u.ambientAccentColor.rgb, clamp(0.28 + mist * 0.55 + wisp * 0.35 + macroEnergy * 0.22, 0.0, 1.0));
    float3 emberTint = mix(u.ambientAccentColor.rgb, float3(1.0), 0.25);

    if (u.isLightTheme != 0u) {
        float3 color = clamp(mistColor * (0.28 + 1.05 * softEnvelope) + emberTint * (ember * 1.0 * intensityScale), 0.0, 1.0);
        outColor = color * smoothstep(0.01, 0.16, totalEnergy);
        outCellBg = outColor * 0.35;
    } else {
        float3 color = clamp(mistColor * (0.15 + 0.95 * softEnvelope) + emberTint * (ember * 0.95 * intensityScale), 0.0, 1.0);
        outColor = color * smoothstep(0.01, 0.16, totalEnergy);
        outCellBg = bgColor;
    }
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
    texture2d<float> videoTex [[texture(1)]],
    texture2d<float> crossfadeTex [[texture(2)]]
) {
    constexpr sampler texSampler(address::clamp_to_edge, filter::linear);
    constexpr sampler mirrorSampler(address::mirrored_repeat, filter::linear);
    constexpr sampler glyphSampler(address::clamp_to_edge, min_filter::linear, mag_filter::linear, mip_filter::linear);

    float2 gridPos = in.uv * u.gridSize;
    float2 cellIdx = floor(gridPos);
    float2 localUV = fract(gridPos);
    float2 cellCenterScreenUV = (cellIdx + 0.5) / u.gridSize;

    float3 bgColor = float3(0.0);
    float3 cellBg = bgColor;

    uint glyphIndex = 0;
    float3 cellColor = bgColor;

    if (u.hasVideo == 0) {
        // Procedural ASCII star/rain wave fallback when no clip is loaded.
        float wave = 0.5 + 0.5 * sin(cellCenterScreenUV.x * 8.0 + u.time * 0.9) * cos(cellCenterScreenUV.y * 5.0 - u.time * 0.6);
        float drop = fract(hash21(float2(cellIdx.x, 1.0)) * 7.0 + u.time * 0.25 + cellIdx.y / max(u.gridSize.y, 1.0));
        float spark = smoothstep(0.96, 1.0, 1.0 - abs(drop - 0.5) * 2.0) * 0.65;
        float intensity = clamp(wave * 0.25 + spark, 0.0, 1.0);
        glyphIndex = min(uint(intensity * float(u.densityCount - 1)), u.densityCount - 1);
        cellColor = applyColorAdjustment(mix(float3(0.08, 0.14, 0.22), float3(0.35, 0.85, 0.78), intensity), u.hueShiftRadians, u.ambientBaseColor.rgb, u.ambientAccentColor.rgb, u.colorizeStrength);
        if (u.isLightTheme != 0u) {
            cellBg = cellColor * 0.32;
        }
    } else {
        float2 videoUV = (cellCenterScreenUV - u.videoOffset) / max(u.videoScale, float2(0.0001));
        bool hasXBorder = (u.videoScale.x < 0.995);
        bool hasYBorder = (u.videoScale.y < 0.995);

        uint maxIdx = u.densityCount > 0 ? (u.densityCount - 1) : 0;
        float cellSeed = hash21(cellIdx);

        // Outside the aspect-fitted video rectangle -> continuous edge bleed + ambient mode.
        if (videoUV.x < 0.0 || videoUV.x > 1.0 || videoUV.y < 0.0 || videoUV.y > 1.0) {
            float dxOut = max(0.0, max(-videoUV.x, videoUV.x - 1.0));
            float dyOut = max(0.0, max(-videoUV.y, videoUV.y - 1.0));
            float distOutside = length(float2(dxOut, dyOut));
            float signedDist = -distOutside;

            if (u.ambientMode == 1u) {
                float mwEnergy = 0.0;
                computeMirrorWarpBorder(cellIdx, videoUV, distOutside, bgColor, u, videoTex, crossfadeTex, mirrorSampler, glyphIndex, cellColor, cellBg, mwEnergy);
            } else {
                float3 edgeRGB = applyColorAdjustment(sampleBlurredVideoEdge(videoTex, crossfadeTex, texSampler, videoUV, 0.025 + distOutside * 0.08, u.crossfadeAlpha), u.hueShiftRadians, u.ambientBaseColor.rgb, u.ambientAccentColor.rgb, u.colorizeStrength);
                float bleedWeight = exp(-distOutside * 7.5) * smoothstep(0.38, 0.0, distOutside);
                float bleedGain = (u.isLightTheme != 0u) ? 1.05 : 0.85;
                float3 bleedRGB = edgeRGB * bleedWeight * bleedGain;

                if (u.hasAmbient != 0) {
                    uint ambientGlyph = 0;
                    float3 ambientColor = float3(0.0);
                    float3 ambientBg = bgColor;
                    float ambientEnergy = 0.0;
                    float emberMask = smoothstep(0.0, 0.12, distOutside);
                    float mistWeight = smoothstep(0.12, -0.06, signedDist);
                    computeAmbientCell(cellIdx, bgColor, u, emberMask, ambientGlyph, ambientColor, ambientBg, ambientEnergy);

                    cellColor = clamp(bleedRGB + ambientColor * mistWeight, 0.0, 1.0);
                    if (u.isLightTheme != 0u) {
                        cellBg = clamp(bleedRGB * 0.40 + ambientBg * mistWeight, 0.0, 1.0);
                    }
                    float combinedEnergy = clamp(max(ambientEnergy * mistWeight, luma(bleedRGB)), 0.0, 1.0);
                    float dither = (cellSeed - 0.5) * 1.15;
                    float scaled = clamp(combinedEnergy * float(maxIdx) + dither, 0.0, float(maxIdx));
                    glyphIndex = min(uint(scaled), maxIdx);
                } else {
                    if (bleedWeight < 0.005) {
                        return float4(0.0, 0.0, 0.0, 1.0);
                    }
                    cellColor = bleedRGB;
                    if (u.isLightTheme != 0u) {
                        cellBg = bleedRGB * 0.40;
                    }
                    float bleedEnergy = clamp(luma(bleedRGB), 0.0, 1.0);
                    float dither = (cellSeed - 0.5) * 1.15;
                    float scaled = clamp(bleedEnergy * float(maxIdx) + dither, 0.0, float(maxIdx));
                    glyphIndex = min(uint(scaled), maxIdx);
                }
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

            float tl = luma(sampleBlendedVideo(videoTex, crossfadeTex, texSampler, videoUV + float2(-stepUV.x, -stepUV.y), u.crossfadeAlpha));
            float tc = luma(sampleBlendedVideo(videoTex, crossfadeTex, texSampler, videoUV + float2(0.0,       -stepUV.y), u.crossfadeAlpha));
            float tr = luma(sampleBlendedVideo(videoTex, crossfadeTex, texSampler, videoUV + float2( stepUV.x, -stepUV.y), u.crossfadeAlpha));
            float ml = luma(sampleBlendedVideo(videoTex, crossfadeTex, texSampler, videoUV + float2(-stepUV.x,  0.0),       u.crossfadeAlpha));
            float3 centerRGB = applyColorAdjustment(sampleBlendedVideo(videoTex, crossfadeTex, texSampler, videoUV, u.crossfadeAlpha), u.hueShiftRadians, u.ambientBaseColor.rgb, u.ambientAccentColor.rgb, u.colorizeStrength);
            float mc = luma(centerRGB);
            float mr = luma(sampleBlendedVideo(videoTex, crossfadeTex, texSampler, videoUV + float2( stepUV.x,  0.0),       u.crossfadeAlpha));
            float bl = luma(sampleBlendedVideo(videoTex, crossfadeTex, texSampler, videoUV + float2(-stepUV.x,  stepUV.y), u.crossfadeAlpha));
            float bc = luma(sampleBlendedVideo(videoTex, crossfadeTex, texSampler, videoUV + float2(0.0,        stepUV.y), u.crossfadeAlpha));
            float br = luma(sampleBlendedVideo(videoTex, crossfadeTex, texSampler, videoUV + float2( stepUV.x,  stepUV.y), u.crossfadeAlpha));

            // 3x3 Sobel gradient for sharp anime contours, fading gently near letterbox borders.
            float gx = (tr + 2.0 * mr + br) - (tl + 2.0 * ml + bl);
            float gy = (bl + 2.0 * bc + br) - (tl + 2.0 * tc + tr);
            float edgeMag = sqrt(gx * gx + gy * gy);
            float effectiveEdgeMag = edgeMag * smoothstep(0.02, 0.14, signedDist);

            float boostedLuma = clamp(pow(max(mc, 0.0), 0.9) * u.contrastBoost, 0.0, 1.0);

            float3 borderColor = bgColor;
            float3 borderBg = bgColor;
            float borderEnergy = 0.0;
            if (signedDist < 0.14) {
                if (u.ambientMode == 1u) {
                    uint mwGlyph = 0;
                    computeMirrorWarpBorder(cellIdx, videoUV, 0.0, bgColor, u, videoTex, crossfadeTex, mirrorSampler, mwGlyph, borderColor, borderBg, borderEnergy);
                } else {
                    float bleedGain = (u.isLightTheme != 0u) ? 1.05 : 0.85;
                    float3 bleedRGB = applyColorAdjustment(sampleBlurredVideoEdge(videoTex, crossfadeTex, texSampler, videoUV, 0.025, u.crossfadeAlpha), u.hueShiftRadians, u.ambientBaseColor.rgb, u.ambientAccentColor.rgb, u.colorizeStrength) * bleedGain;
                    if (u.hasAmbient != 0) {
                        uint ambientGlyph = 0;
                        float3 ambientColor = float3(0.0);
                        float3 ambientBg = bgColor;
                        float ambientEnergy = 0.0;
                        computeAmbientCell(cellIdx, bgColor, u, 0.0, ambientGlyph, ambientColor, ambientBg, ambientEnergy);
                        borderColor = clamp(bleedRGB + ambientColor * mistWeight, 0.0, 1.0);
                        if (u.isLightTheme != 0u) {
                            borderBg = clamp(bleedRGB * 0.40 + ambientBg * mistWeight, 0.0, 1.0);
                        }
                        borderEnergy = clamp(max(ambientEnergy * mistWeight, luma(bleedRGB)), 0.0, 1.0);
                    } else {
                        borderColor = bleedRGB;
                        if (u.isLightTheme != 0u) {
                            borderBg = bleedRGB * 0.40;
                        }
                        borderEnergy = clamp(luma(bleedRGB), 0.0, 1.0);
                    }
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
                if (u.isLightTheme != 0u) {
                    float bgFactor = mix(0.22, 0.62, boostedLuma);
                    float3 videoBg = clamp(centerRGB * bgFactor, 0.0, 0.80);
                    float edgeBoost = clamp(1.12 + edgeMag * 0.35, 1.0, 1.45);
                    float3 videoColor = clamp(centerRGB * edgeBoost, 0.0, 1.0);
                    cellColor = mix(borderColor, videoColor, videoWeight);
                    cellBg = mix(borderBg, videoBg * 0.65, videoWeight);
                } else {
                    float edgeBoost = clamp(1.05 + edgeMag * 0.35, 1.0, 1.35);
                    float3 videoColor = clamp(centerRGB * edgeBoost, 0.0, 1.0);
                    cellColor = mix(borderColor, videoColor, videoWeight);
                }
            } else if (u.isLightTheme != 0u) {
                if (videoWeight >= 0.999 && boostedLuma < 0.02) {
                    return float4(0.0, 0.0, 0.0, 1.0);
                }
                float bgFactor = mix(0.22, 0.62, boostedLuma);
                float3 videoBg = clamp(centerRGB * bgFactor, 0.0, 0.80);
                float3 videoColor = clamp(centerRGB * 1.18, 0.0, 1.0);
                cellColor = mix(borderColor, videoColor, videoWeight);
                cellBg = mix(borderBg, videoBg, videoWeight);
                float finalEnergy = mix(borderEnergy, boostedLuma, videoWeight);
                float dither = (cellSeed - 0.5) * (1.15 * (1.0 - videoWeight));
                float scaled = clamp(finalEnergy * float(maxIdx) + dither, 0.0, float(maxIdx));
                glyphIndex = min(uint(round(scaled)), maxIdx);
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
    return float4(mix(cellBg, cellColor, glyphAlpha), 1.0);
}
