#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>

using namespace metal;

// MARK: - Shared Procedural Math Helpers

static inline float hash21(float2 p) {
    p = fract(p * float2(234.34f, 435.345f));
    p += dot(p, p + 34.23f);
    return fract(p.x * p.y);
}

static inline float2 hash22(float2 p) {
    float3 p3 = fract(float3(p.xyx) * float3(0.1031f, 0.1030f, 0.0973f));
    p3 += dot(p3, p3.yzx + 33.33f);
    return fract((p3.xx + p3.yz) * p3.zy);
}

static inline float valueNoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0f - 2.0f * f);

    float a = hash21(i);
    float b = hash21(i + float2(1.0f, 0.0f));
    float c = hash21(i + float2(0.0f, 1.0f));
    float d = hash21(i + float2(1.0f, 1.0f));

    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

static inline float fbm4(float2 p) {
    float sum = 0.0f;
    float amp = 0.5f;
    float2x2 rot = float2x2(0.80f, -0.60f, 0.60f, 0.80f);
    for (int i = 0; i < 4; ++i) {
        sum += amp * valueNoise(p);
        p = rot * p * 2.04f + float2(1.7f, 9.2f);
        amp *= 0.5f;
    }
    return sum;
}

static inline float2 rotate2D(float2 p, float angle) {
    float s = sin(angle);
    float c = cos(angle);
    return float2(p.x * c - p.y * s, p.x * s + p.y * c);
}

static inline float3 softToneMap(float3 c) {
    c = max(c, float3(0.0f));
    return (c * (2.51f * c + 0.03f)) / (c * (2.43f * c + 0.59f) + 0.14f);
}

static inline float sampleBand8(float4 bandsLow, float4 bandsHigh, float t) {
    float x = clamp(t, 0.0f, 1.0f) * 7.0f;
    int idx = clamp(int(floor(x)), 0, 6);
    float f = fract(x);
    float vals[8] = {
        bandsLow.x, bandsLow.y, bandsLow.z, bandsLow.w,
        bandsHigh.x, bandsHigh.y, bandsHigh.z, bandsHigh.w
    };
    float a = vals[idx];
    float b = vals[idx + 1];
    return mix(a, b, f * f * (3.0f - 2.0f * f));
}

// MARK: - 1. Fluid Liquid Aurora (Domain-Warped FBM Silk Ribbons)

[[ stitchable ]] half4 fluidAurora(
    float2 position,
    half4 color,
    float2 size,
    float time,
    float bass,
    float mid,
    float treble,
    float intensity,
    half4 primaryColor,
    half4 secondaryColor
) {
    float2 safeSize = max(size, float2(1.0f));
    float2 uv = position / safeSize;
    float aspect = safeSize.x / safeSize.y;
    float2 p = (uv - 0.5f) * float2(aspect, 1.0f);

    float amp = clamp(intensity, 0.25f, 1.5f);
    float b = clamp(bass, 0.0f, 1.0f) * amp;
    float m = clamp(mid, 0.0f, 1.0f) * amp;
    float tr = clamp(treble, 0.0f, 1.0f) * amp;

    float3 colPrimary = max(float3(primaryColor.rgb), float3(0.08f, 0.12f, 0.22f));
    float3 colSecondary = max(float3(secondaryColor.rgb), float3(0.06f, 0.24f, 0.34f));
    float3 colAccent = mix(colPrimary.gbr, float3(0.42f, 0.94f, 0.88f), 0.45f);

    float t = time * (0.28f + m * 0.18f);

    // Two-stage domain warping for liquid silk motion
    float2 q = float2(
        fbm4(p * 1.65f + float2(t * 0.65f, -t * 0.35f)),
        fbm4(p * 1.65f + float2(-t * 0.42f + 5.2f, t * 0.55f + 1.3f))
    );

    float warpStrength = 0.85f + m * 0.65f + b * 0.35f;
    float2 r = float2(
        fbm4(p * 2.15f + warpStrength * q + float2(1.7f + t * 0.25f, 9.2f - t * 0.18f)),
        fbm4(p * 2.15f + warpStrength * q + float2(8.3f - t * 0.22f, 2.8f + t * 0.31f))
    );

    float field = fbm4(p * 1.85f + r * (1.25f + b * 0.45f));

    // Flowing harmonic silk aurora curtains
    float ribbon1 = exp(-abs(p.y + (q.x - 0.5f) * 0.72f + sin(p.x * 2.6f + t * 1.4f) * (0.14f + b * 0.12f)) * (4.6f - b * 1.4f));
    float ribbon2 = exp(-abs(p.y - 0.12f + (r.y - 0.5f) * 0.85f + cos(p.x * 3.4f - t * 1.1f) * (0.12f + m * 0.10f)) * (5.2f - m * 1.2f));
    float ribbon3 = exp(-abs(p.y + 0.18f + (field - 0.5f) * 0.95f) * 6.5f);

    // Deep obsidian night canvas subtly tinted by album palette
    float3 baseSky = mix(float3(0.025f, 0.032f, 0.068f), colPrimary * 0.16f + colSecondary * 0.12f, smoothstep(0.0f, 1.0f, 1.0f - uv.y) * 0.75f);

    float3 silk = float3(0.0f);
    silk += colPrimary * ribbon1 * (0.78f + b * 0.85f);
    silk += colSecondary * ribbon2 * (0.68f + m * 0.75f);
    silk += colAccent * ribbon3 * (0.36f + tr * 0.95f);

    // Iridescent specular shimmer on silk folds driven by treble
    float foldGlow = pow(clamp(field * 1.18f, 0.0f, 1.0f), 2.4f);
    float shimmer = pow(clamp(sin((p.x * 9.0f + r.x * 6.5f) + time * 2.4f) * 0.5f + 0.5f, 0.0f, 1.0f), 5.0f);
    silk += mix(colSecondary, float3(0.95f, 0.98f, 1.0f), 0.55f) * (foldGlow * (0.28f + m * 0.35f) + shimmer * (ribbon1 + ribbon2) * (0.12f + tr * 0.55f));

    // Soft radial vignette to frame foreground UI cleanly
    float distSq = dot(p, p);
    float vignette = clamp(1.08f - distSq * 0.42f, 0.42f, 1.0f);
    float3 finalCol = softToneMap((baseSky + silk * (0.55f + 0.45f * amp)) * vignette);

    return half4(half3(finalCol) * color.a, color.a);
}

// MARK: - 2. Audio Black Hole Nebula (Gravitational Lensing & Accretion Disk)

[[ stitchable ]] half4 blackHoleNebula(
    float2 position,
    half4 color,
    float2 size,
    float time,
    float bass,
    float mid,
    float treble,
    float intensity,
    half4 primaryColor,
    half4 secondaryColor
) {
    float2 safeSize = max(size, float2(1.0f));
    float2 uv = position / safeSize;
    float aspect = safeSize.x / safeSize.y;
    float2 p = (uv - 0.5f) * float2(aspect, 1.0f) * 2.0f;

    float amp = clamp(intensity, 0.25f, 1.5f);
    float b = clamp(bass, 0.0f, 1.0f) * amp;
    float m = clamp(mid, 0.0f, 1.0f) * amp;
    float tr = clamp(treble, 0.0f, 1.0f) * amp;

    float3 colPrimary = max(float3(primaryColor.rgb), float3(0.28f, 0.34f, 0.92f));
    float3 colSecondary = max(float3(secondaryColor.rgb), float3(0.95f, 0.46f, 0.28f));

    // Subtle bass-induced gravitational center breathing
    p += float2(sin(time * 0.55f), cos(time * 0.43f)) * (0.015f + b * 0.018f);

    float r = length(p);
    float safeR = max(r, 0.0005f);
    float angle = atan2(p.y, p.x);

    float horizonRadius = 0.22f + b * 0.032f;

    // Gravitational lensing deflection near event horizon
    float lensFactor = 1.0f + (0.14f + b * 0.06f) / (safeR * safeR + 0.06f);
    float2 lensedP = p * (1.0f + 0.09f / (safeR + 0.12f));

    // Procedural lensed starfield
    float2 starUV = rotate2D(lensedP, time * 0.025f) * 14.0f;
    float2 starCell = floor(starUV);
    float2 starFrac = fract(starUV) - 0.5f;
    float2 starRnd = hash22(starCell);
    float starDist = length(starFrac - (starRnd - 0.5f) * 0.72f);
    float twinkle = 0.55f + 0.45f * sin(time * (2.5f + starRnd.x * 5.0f) + starRnd.y * 20.0f);
    float stars = smoothstep(0.085f, 0.008f, starDist) * step(0.68f, starRnd.x) * (0.45f + twinkle * (0.45f + tr * 0.95f));

    // Swirling relativistic accretion disk (elliptical tilt + lensed halo)
    float2 diskP = rotate2D(p, -0.28f);
    float diskEllipse = length(float2(diskP.x * 0.78f, diskP.y * 2.15f));
    float swirlAngle = angle + (2.35f / (safeR + 0.24f)) - time * (0.95f + m * 0.65f);
    float spiralNoise = fbm4(float2(cos(swirlAngle) * 2.2f + r * 3.1f, sin(swirlAngle) * 2.2f - time * 0.4f));
    float spiralArms = sin(swirlAngle * 3.0f + spiralNoise * 4.2f) * 0.5f + 0.5f;

    float diskBand = exp(-abs(diskEllipse - (0.42f + b * 0.05f)) * (4.4f - m * 0.8f));
    float lensedHalo = exp(-abs(r - (horizonRadius + 0.085f)) * 9.5f);
    float outerNebula = fbm4(rotate2D(p * 1.45f, -time * 0.08f) + float2(spiralNoise * 0.65f)) * exp(-r * 0.82f);

    // Expanding radial bass shockwaves
    float shockPhase = fract(r * 1.65f - time * (0.55f + b * 0.35f));
    float shockWave = exp(-pow((shockPhase - 0.5f) * 9.0f, 2.0f)) * smoothstep(horizonRadius, horizonRadius + 0.15f, r) * exp(-r * 1.15f) * (0.18f + b * 1.15f);

    // Relativistic photon ring around the event horizon
    float photonRing = exp(-pow((r - (horizonRadius + 0.014f)) * 46.0f, 2.0f)) * (1.25f + b * 1.35f + tr * 0.45f);
    float eventHorizonMask = smoothstep(horizonRadius - 0.012f, horizonRadius + 0.016f, r);

    // Doppler beaming: approaching side burns brighter
    float doppler = 0.72f + 0.45f * clamp(-diskP.x / (safeR + 0.35f), -1.0f, 1.0f);

    float3 col = float3(0.012f, 0.014f, 0.028f);
    col += mix(colPrimary, colSecondary, clamp(outerNebula * 1.4f, 0.0f, 1.0f)) * outerNebula * (0.45f + m * 0.42f);
    col += mix(colPrimary, float3(0.95f, 0.97f, 1.0f), 0.65f) * stars * smoothstep(horizonRadius, horizonRadius + 0.25f, r);

    float3 diskColor = mix(colPrimary, colSecondary, clamp(spiralArms * 0.75f + 0.2f, 0.0f, 1.0f));
    diskColor = mix(diskColor, float3(1.0f, 0.93f, 0.82f), clamp(lensedHalo * 0.7f, 0.0f, 1.0f));
    col += diskColor * (diskBand * (0.55f + spiralArms * 0.85f) + lensedHalo * (0.45f + spiralNoise * 0.55f)) * doppler * (0.75f + b * 0.55f + m * 0.35f);

    col += mix(colSecondary, float3(0.98f, 0.96f, 1.0f), 0.65f) * photonRing;
    col += mix(colPrimary, colSecondary, 0.5f) * shockWave * 0.72f;

    // Carve pure black event horizon core
    col *= eventHorizonMask;

    // Slight lensing aura compression for high energy
    col *= clamp(0.92f + 0.08f * min(lensFactor, 2.0f), 0.85f, 1.15f);
    float3 finalCol = softToneMap(col * (0.65f + 0.35f * amp));

    return half4(half3(finalCol) * color.a, color.a);
}

// MARK: - 3. 3D Spectrum Terrain (Perspective Synthwave / Glass Mountain Grid)

[[ stitchable ]] half4 spectrumTerrain(
    float2 position,
    half4 color,
    float2 size,
    float time,
    float bass,
    float mid,
    float treble,
    float intensity,
    float4 bandsLow,
    float4 bandsHigh,
    half4 primaryColor,
    half4 secondaryColor
) {
    float2 safeSize = max(size, float2(1.0f));
    float2 uv = position / safeSize;
    float aspect = safeSize.x / safeSize.y;
    // Flip y so +1 is top of screen, -1 is bottom
    float2 p = float2((uv.x - 0.5f) * aspect, 0.5f - uv.y);

    float amp = clamp(intensity, 0.25f, 1.5f);
    float b = clamp(bass, 0.0f, 1.0f) * amp;
    float m = clamp(mid, 0.0f, 1.0f) * amp;
    float tr = clamp(treble, 0.0f, 1.0f) * amp;

    float3 colPrimary = max(float3(primaryColor.rgb), float3(0.24f, 0.52f, 0.98f));
    float3 colSecondary = max(float3(secondaryColor.rgb), float3(0.94f, 0.28f, 0.72f));

    float horizonY = 0.06f;

    // Deep atmospheric sky + horizon sun bloom
    float skyGrad = clamp((p.y - horizonY) * 2.2f, 0.0f, 1.0f);
    float3 sky = mix(colSecondary * 0.22f + colPrimary * 0.18f, float3(0.018f, 0.022f, 0.055f), pow(skyGrad, 0.65f));

    float2 sunPos = float2(0.0f, horizonY + 0.14f);
    float sunDist = length(p - sunPos);
    float sunRadius = 0.16f + b * 0.028f;
    float sunDisc = smoothstep(sunRadius + 0.008f, sunRadius - 0.006f, sunDist);
    float sunScan = smoothstep(-0.2f, 0.35f, sin((p.y - horizonY) * 95.0f - time * 1.4f));
    float sunMask = sunDisc * mix(1.0f, sunScan, smoothstep(horizonY + 0.18f, horizonY + 0.02f, p.y));
    float3 sunColor = mix(colSecondary, float3(1.0f, 0.88f, 0.68f), clamp((p.y - horizonY) * 3.8f, 0.0f, 1.0f));
    sky += sunColor * sunMask * (0.85f + b * 0.45f);
    sky += mix(colPrimary, colSecondary, 0.55f) * exp(-sunDist * 4.8f) * (0.42f + b * 0.55f);

    // Twinkling high-altitude stars reacting to treble
    if (p.y > horizonY) {
        float2 st = p * 28.0f;
        float2 sc = floor(st);
        float2 sf = fract(st) - 0.5f;
        float2 sr = hash22(sc);
        float sd = length(sf - (sr - 0.5f) * 0.7f);
        float stGlow = smoothstep(0.09f, 0.01f, sd) * step(0.76f, sr.x) * smoothstep(horizonY, horizonY + 0.22f, p.y);
        sky += float3(0.92f, 0.96f, 1.0f) * stGlow * (0.35f + tr * 0.95f);
    }

    float3 finalCol = sky;

    // Layered 3D glass/neon mountain ridges deformed dynamically by all 8 audio bands
    for (int layer = 0; layer < 5; ++layer) {
        float fl = float(layer);
        float depth = 1.0f - fl / 5.0f; // 1.0 = far back, 0.2 = near front
        float baseH = horizonY + 0.015f - fl * 0.068f;

        // Symmetric frequency coordinate from center outwards so terrain frames vocals + bass cleanly
        float symX = clamp(abs(p.x) / max(aspect * 0.52f, 0.4f), 0.0f, 1.0f);
        float bandEnergy = sampleBand8(bandsLow, bandsHigh, clamp(symX * 0.88f + fl * 0.03f, 0.0f, 1.0f));

        float ridgeScroll = time * (0.45f + fl * 0.14f);
        float ridgeNoise = fbm4(float2(p.x * (2.6f + fl * 0.75f) + fl * 3.1f, ridgeScroll * 0.35f + fl * 1.7f));
        float ridgeElev = (0.045f + ridgeNoise * 0.11f) * (0.45f + depth * 0.55f)
            + bandEnergy * (0.14f + 0.08f * depth) * amp
            + (fl < 2.0f ? b * 0.045f : m * 0.035f);

        float ridgeY = baseH + ridgeElev;

        if (p.y < ridgeY) {
            float below = clamp((ridgeY - p.y) * 9.0f, 0.0f, 1.0f);
            float3 bodyTint = mix(colPrimary * 0.18f, float3(0.02f, 0.025f, 0.065f), below);
            bodyTint = mix(bodyTint, colSecondary * 0.16f, (1.0f - depth) * 0.55f);
            finalCol = mix(finalCol, bodyTint, 0.88f);
        }

        // Crisp glowing glass ridge crest
        float crestDist = abs(p.y - ridgeY);
        float crestLine = exp(-crestDist * (95.0f - fl * 10.0f));
        float crestHalo = exp(-crestDist * 22.0f) * (0.28f + bandEnergy * 0.65f);
        float3 ridgeColor = mix(colPrimary, colSecondary, fl / 4.0f);
        finalCol += mix(ridgeColor, float3(0.95f, 0.98f, 1.0f), 0.45f) * (crestLine * (0.75f + bandEnergy * 0.85f + tr * 0.35f) + crestHalo);
    }

    // Perspective-projected 3D terrain grid below the horizon
    if (p.y < horizonY) {
        float viewY = max(horizonY - p.y, 0.0045f);
        float z = 0.24f / viewY;
        float worldX = p.x * z;
        float worldZ = z + time * (1.85f + b * 0.85f);

        // Band-reactive elevation warp on grid lines
        float symGrid = clamp(abs(p.x) / max(aspect * 0.55f, 0.4f), 0.0f, 1.0f);
        float gridBand = sampleBand8(bandsLow, bandsHigh, symGrid);
        float elevWarp = (valueNoise(float2(worldX * 0.45f, worldZ * 0.35f)) - 0.5f) * (0.22f + gridBand * 0.65f * amp);

        float gx = abs(fract(worldX * 0.85f + 0.5f) - 0.5f);
        float gz = abs(fract((worldZ + elevWarp) * 0.65f + 0.5f) - 0.5f);

        float lineThickness = clamp(0.022f + viewY * 0.055f, 0.012f, 0.06f);
        float lineX = smoothstep(lineThickness, 0.002f, gx);
        float lineZ = smoothstep(lineThickness, 0.002f, gz);
        float gridMask = max(lineX, lineZ);

        float fog = exp(-z * 0.14f) * smoothstep(0.0f, 0.05f, viewY);
        float3 gridCol = mix(colPrimary, colSecondary, clamp(symGrid * 0.75f + gridBand * 0.35f, 0.0f, 1.0f));
        finalCol += gridCol * gridMask * fog * (0.72f + gridBand * 0.95f + b * 0.45f);
    }

    // Horizon atmospheric bloom line
    float horizonGlow = exp(-abs(p.y - horizonY) * 28.0f);
    finalCol += mix(colPrimary, colSecondary, 0.5f) * horizonGlow * (0.45f + b * 0.65f);

    float3 toned = softToneMap(finalCol * (0.68f + 0.32f * amp));
    return half4(half3(toned) * color.a, color.a);
}

// MARK: - 4. Cinematic Bokeh Rain (Anamorphic Orbs & Vertical Rain Streaks)

[[ stitchable ]] half4 bokehRain(
    float2 position,
    half4 color,
    float2 size,
    float time,
    float bass,
    float mid,
    float treble,
    float intensity,
    half4 primaryColor,
    half4 secondaryColor
) {
    float2 safeSize = max(size, float2(1.0f));
    float2 uv = position / safeSize;
    float aspect = safeSize.x / safeSize.y;
    float2 p = (uv - 0.5f) * float2(aspect, 1.0f);

    float amp = clamp(intensity, 0.25f, 1.5f);
    float b = clamp(bass, 0.0f, 1.0f) * amp;
    float m = clamp(mid, 0.0f, 1.0f) * amp;
    float tr = clamp(treble, 0.0f, 1.0f) * amp;

    float3 colPrimary = max(float3(primaryColor.rgb), float3(0.32f, 0.54f, 0.96f));
    float3 colSecondary = max(float3(secondaryColor.rgb), float3(0.98f, 0.58f, 0.36f));
    float3 colWarm = mix(colSecondary, float3(1.0f, 0.84f, 0.56f), 0.45f);

    // Moody cinema night gradient with soft ambient city glow
    float3 bg = mix(
        float3(0.022f, 0.026f, 0.052f),
        colPrimary * 0.14f + colSecondary * 0.10f,
        smoothstep(1.0f, 0.0f, uv.y) * 0.72f
    );

    float3 bokehAccum = float3(0.0f);

    // 3 parallax depth layers of out-of-focus anamorphic bokeh light orbs
    for (int layer = 0; layer < 3; ++layer) {
        float fl = float(layer);
        float scale = 3.2f + fl * 2.1f;
        float speed = 0.06f + fl * 0.045f;
        float2 drift = float2(sin(time * 0.18f + fl * 2.1f) * 0.25f, time * speed);
        float2 gridUV = p * scale + drift;
        float2 cell = floor(gridUV);
        float2 local = fract(gridUV) - 0.5f;

        // Check 3x3 neighborhood so large bokeh discs never clip at cell edges
        for (int oy = -1; oy <= 1; ++oy) {
            for (int ox = -1; ox <= 1; ++ox) {
                float2 nb = cell + float2(float(ox), float(oy));
                float2 rnd = hash22(nb + fl * 37.0f);
                float spawn = hash21(nb + fl * 71.0f);
                if (spawn < 0.42f) {
                    continue;
                }

                float2 center = float2(float(ox), float(oy)) + (rnd - 0.5f) * 0.74f;
                float2 d = local - center;
                // Subtle anamorphic vertical oval bokeh squeeze
                d.x *= 1.18f;
                float dist = length(d);

                float pulse = 0.5f + 0.5f * sin(time * (1.2f + rnd.x * 2.2f) + rnd.y * 12.0f);
                float baseRadius = (0.18f + rnd.y * 0.22f) * (1.0f + b * (0.28f - fl * 0.05f));

                // Optical bokeh profile: soft interior disc + luminous outer rim
                float disc = smoothstep(baseRadius, baseRadius * 0.72f, dist);
                float rim = smoothstep(baseRadius, baseRadius * 0.84f, dist)
                    * smoothstep(baseRadius * 0.58f, baseRadius * 0.86f, dist);
                float orb = (disc * 0.46f + rim * 0.68f) * (0.55f + pulse * 0.45f);

                float3 orbCol = mix(colPrimary, colSecondary, rnd.x);
                orbCol = mix(orbCol, colWarm, step(0.72f, rnd.y) * 0.55f);

                float depthWeight = (1.0f - fl * 0.22f) * (0.42f + m * 0.38f + b * 0.35f);
                bokehAccum += orbCol * orb * depthWeight;
            }
        }
    }

    // Shimmering vertical rain light streaks pulsing with percussion / treble
    float3 rainAccum = float3(0.0f);
    for (int rLayer = 0; rLayer < 2; ++rLayer) {
        float rl = float(rLayer);
        float cols = 22.0f + rl * 18.0f;
        float2 rp = p + float2(p.y * 0.08f, 0.0f); // gentle cinematic wind slant
        float colIdx = floor(rp.x * cols);
        float colLocalX = fract(rp.x * cols) - 0.5f;

        float colSeed = hash21(float2(colIdx, 11.7f + rl * 19.3f));
        float fallSpeed = (1.15f + colSeed * 1.45f) * (1.0f + rl * 0.35f);
        float streakY = fract(rp.y * (1.6f + rl * 0.8f) - time * fallSpeed + colSeed * 13.0f);

        float head = smoothstep(0.16f, 0.0f, streakY) * smoothstep(0.0f, 0.018f, streakY);
        float tail = smoothstep(0.45f, 0.02f, streakY) * 0.42f;
        float widthMask = exp(-abs(colLocalX) * (24.0f + rl * 10.0f));
        float activeStreak = step(0.46f, hash21(float2(colIdx, floor(rp.y * (1.6f + rl * 0.8f) - time * fallSpeed + colSeed * 13.0f))));

        float streakIntensity = (head * 1.35f + tail) * widthMask * activeStreak * (0.28f + tr * 0.92f + b * 0.35f);
        float3 streakCol = mix(colPrimary, float3(0.92f, 0.96f, 1.0f), 0.55f + 0.3f * colSeed);
        if (colSeed > 0.65f) {
            streakCol = mix(colSecondary, float3(1.0f, 0.94f, 0.88f), 0.5f);
        }
        rainAccum += streakCol * streakIntensity;
    }

    // Subtle film vignette
    float vignette = clamp(1.06f - dot(p, p) * 0.46f, 0.45f, 1.0f);
    float3 finalCol = softToneMap((bg + bokehAccum + rainAccum) * vignette * (0.66f + 0.34f * amp));

    return half4(half3(finalCol) * color.a, color.a);
}
