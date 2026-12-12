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
    float2 _padding;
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

        // Outside the aspect-fitted video rectangle -> pure black background.
        if (videoUV.x < 0.0 || videoUV.x > 1.0 || videoUV.y < 0.0 || videoUV.y > 1.0) {
            return float4(0.0, 0.0, 0.0, 1.0);
        }

        // Soft vignette at the video boundary so Ultrawide/9:16 edges fade cleanly.
        float edgeDist = min(min(videoUV.x, 1.0 - videoUV.x), min(videoUV.y, 1.0 - videoUV.y));
        float borderFade = smoothstep(0.0, 0.025, edgeDist);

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

        // 3x3 Sobel gradient for sharp anime contours.
        float gx = (tr + 2.0 * mr + br) - (tl + 2.0 * ml + bl);
        float gy = (bl + 2.0 * bc + br) - (tl + 2.0 * tc + tr);
        float edgeMag = sqrt(gx * gx + gy * gy);

        float boostedLuma = clamp(pow(max(mc, 0.0), 0.9) * u.contrastBoost, 0.0, 1.0);

        if (edgeMag > u.edgeThreshold && u.glyphCount >= u.densityCount + 4) {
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
            cellColor = clamp(centerRGB * edgeBoost, 0.0, 1.0) * borderFade;
        } else {
            // Suppress very dark noise floor so dark anime backgrounds stay clean.
            if (boostedLuma < 0.03) {
                return float4(0.0, 0.0, 0.0, 1.0);
            }
            uint maxDensityIdx = u.densityCount > 0 ? (u.densityCount - 1) : 0;
            glyphIndex = min(uint(round(boostedLuma * float(maxDensityIdx))), maxDensityIdx);
            cellColor = centerRGB * borderFade;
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
