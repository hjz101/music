package com.hjz101.music.ui.visuals

import android.graphics.RuntimeShader
import android.os.Build
import androidx.annotation.RequiresApi
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.ShaderBrush
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.hjz101.music.ui.theme.AgslShaderPreset
import com.hjz101.music.ui.theme.CustomThemeStore
import com.hjz101.music.ui.theme.LocalXinranColors
import com.hjz101.music.ui.theme.PastelMeshBackground
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.pow
import kotlin.math.sin

/**
 * Smoothed audio energy uniforms feeding both AGSL RuntimeShaders (API 33+)
 * and Compose Canvas fallback renderers (API 26–32).
 */
@Immutable
data class AudioVisualUniforms(
    val bass: Float = 0f,
    val mid: Float = 0f,
    val treble: Float = 0f,
    val band0: Float = 0f,
    val band1: Float = 0f,
    val band2: Float = 0f,
    val band3: Float = 0f,
    val band4: Float = 0f,
    val band5: Float = 0f,
    val band6: Float = 0f,
    val band7: Float = 0f
) {
    val overallEnergy: Float
        get() = (bass * 0.45f + mid * 0.35f + treble * 0.20f).coerceIn(0f, 1f)

    fun bandAt(index: Int): Float = when (index.coerceIn(0, 7)) {
        0 -> band0
        1 -> band1
        2 -> band2
        3 -> band3
        4 -> band4
        5 -> band5
        6 -> band6
        else -> band7
    }

    companion object {
        fun compute(
            bands: FloatArray,
            previous: AudioVisualUniforms? = null,
            smoothing: Float = 0.28f
        ): AudioVisualUniforms {
            val alpha = smoothing.coerceIn(0.05f, 1f)
            val eight = FloatArray(8)
            if (bands.isNotEmpty()) {
                for (bucket in 0 until 8) {
                    val start = (bucket * bands.size) / 8
                    val end = (((bucket + 1) * bands.size) / 8).coerceAtLeast(start + 1).coerceAtMost(bands.size)
                    var sum = 0f
                    for (i in start until end) {
                        sum += bands[i].coerceIn(0f, 1f)
                    }
                    eight[bucket] = (sum / (end - start).coerceAtLeast(1)).coerceIn(0f, 1f)
                }
            }
            val rawBass = ((eight[0] * 0.55f + eight[1] * 0.45f)).coerceIn(0f, 1f)
            val rawMid = ((eight[2] + eight[3] + eight[4]) / 3f).coerceIn(0f, 1f)
            val rawTreble = ((eight[5] + eight[6] + eight[7]) / 3f).coerceIn(0f, 1f)

            if (previous == null) {
                return AudioVisualUniforms(
                    bass = rawBass,
                    mid = rawMid,
                    treble = rawTreble,
                    band0 = eight[0],
                    band1 = eight[1],
                    band2 = eight[2],
                    band3 = eight[3],
                    band4 = eight[4],
                    band5 = eight[5],
                    band6 = eight[6],
                    band7 = eight[7]
                )
            }
            fun lerp(prev: Float, next: Float): Float = prev + (next - prev) * alpha
            return AudioVisualUniforms(
                bass = lerp(previous.bass, rawBass),
                mid = lerp(previous.mid, rawMid),
                treble = lerp(previous.treble, rawTreble),
                band0 = lerp(previous.band0, eight[0]),
                band1 = lerp(previous.band1, eight[1]),
                band2 = lerp(previous.band2, eight[2]),
                band3 = lerp(previous.band3, eight[3]),
                band4 = lerp(previous.band4, eight[4]),
                band5 = lerp(previous.band5, eight[5]),
                band6 = lerp(previous.band6, eight[6]),
                band7 = lerp(previous.band7, eight[7])
            )
        }

        fun syntheticAmbientBands(timeSec: Float, energyScale: Float = 0.68f): FloatArray {
            val t = timeSec % 600f
            val beat = sin(t * PI.toFloat()).coerceAtLeast(0f).pow(4f)
            return FloatArray(16) { idx ->
                val norm = idx / 15f
                val lowWeight = (1f - norm * 1.4f).coerceAtLeast(0f) * (0.45f + 0.55f * beat)
                val midWave = (sin(t * 2.1f + idx * 0.55f) * 0.5f + 0.5f) * (1f - abs(norm - 0.45f) * 1.4f).coerceAtLeast(0f)
                val highSparkle = (sin(t * 5.3f + idx * 1.15f) * 0.5f + 0.5f) * norm * 0.55f
                ((lowWeight + midWave * 0.65f + highSparkle) * energyScale).coerceIn(0f, 1f)
            }
        }
    }
}

object AgslShaderCapabilities {
    val supportsRuntimeShader: Boolean
        get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU

    val engineSummary: String
        get() = if (supportsRuntimeShader) {
            "AGSL RuntimeShader GPU 加速（Android 13+ · 最高 120Hz）"
        } else {
            "Compose Canvas 柔光降级渲染（Android 8–12 流畅兼容）"
        }
}

// ==================== AGSL Shader Sources (Faithfully Ported from iOS AudioVisualShaders.metal) ====================

private const val AGSL_HELPERS = """
float hash21(float2 p) {
    p = fract(p * float2(234.34, 435.345));
    p += dot(p, p + 34.23);
    return fract(p.x * p.y);
}
float2 hash22(float2 p) {
    float3 p3 = fract(float3(p.xyx) * float3(0.1031, 0.1030, 0.0973));
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.xx + p3.yz) * p3.zy);
}
float valueNoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + float2(1.0, 0.0));
    float c = hash21(i + float2(0.0, 1.0));
    float d = hash21(i + float2(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}
float fbm4(float2 p) {
    float sum = 0.0;
    float amp = 0.5;
    float2x2 rot = float2x2(0.80, -0.60, 0.60, 0.80);
    for (int i = 0; i < 4; ++i) {
        sum += amp * valueNoise(p);
        p = rot * p * 2.04 + float2(1.7, 9.2);
        amp *= 0.5;
    }
    return sum;
}
float2 rotate2D(float2 p, float angle) {
    float s = sin(angle);
    float c = cos(angle);
    return float2(p.x * c - p.y * s, p.x * s + p.y * c);
}
float3 softToneMap(float3 c) {
    c = max(c, float3(0.0));
    return (c * (2.51 * c + 0.03)) / (c * (2.43 * c + 0.59) + 0.14);
}
"""

private const val FLUID_AURORA_AGSL = """
uniform float2 uResolution;
uniform float uTime;
uniform float uBass;
uniform float uMid;
uniform float uTreble;
uniform float uIntensity;
uniform float4 uPrimary;
uniform float4 uSecondary;
$AGSL_HELPERS
half4 main(float2 fragCoord) {
    float2 safeSize = max(uResolution, float2(1.0));
    float2 uv = fragCoord / safeSize;
    float aspect = safeSize.x / safeSize.y;
    float2 p = (uv - 0.5) * float2(aspect, 1.0);

    float amp = clamp(uIntensity, 0.25, 1.5);
    float b = clamp(uBass, 0.0, 1.0) * amp;
    float m = clamp(uMid, 0.0, 1.0) * amp;
    float tr = clamp(uTreble, 0.0, 1.0) * amp;

    float3 colPrimary = max(uPrimary.rgb, float3(0.08, 0.12, 0.22));
    float3 colSecondary = max(uSecondary.rgb, float3(0.06, 0.24, 0.34));
    float3 colAccent = mix(colPrimary.gbr, float3(0.42, 0.94, 0.88), 0.45);

    float t = uTime * (0.28 + m * 0.18);
    float2 q = float2(
        fbm4(p * 1.65 + float2(t * 0.65, -t * 0.35)),
        fbm4(p * 1.65 + float2(-t * 0.42 + 5.2, t * 0.55 + 1.3))
    );
    float warpStrength = 0.85 + m * 0.65 + b * 0.35;
    float2 r = float2(
        fbm4(p * 2.15 + warpStrength * q + float2(1.7 + t * 0.25, 9.2 - t * 0.18)),
        fbm4(p * 2.15 + warpStrength * q + float2(8.3 - t * 0.22, 2.8 + t * 0.31))
    );
    float field = fbm4(p * 1.85 + r * (1.25 + b * 0.45));

    float ribbon1 = exp(-abs(p.y + (q.x - 0.5) * 0.72 + sin(p.x * 2.6 + t * 1.4) * (0.14 + b * 0.12)) * (4.6 - b * 1.4));
    float ribbon2 = exp(-abs(p.y - 0.12 + (r.y - 0.5) * 0.85 + cos(p.x * 3.4 - t * 1.1) * (0.12 + m * 0.10)) * (5.2 - m * 1.2));
    float ribbon3 = exp(-abs(p.y + 0.18 + (field - 0.5) * 0.95) * 6.5);

    float3 baseSky = mix(float3(0.025, 0.032, 0.068), colPrimary * 0.16 + colSecondary * 0.12, smoothstep(0.0, 1.0, 1.0 - uv.y) * 0.75);
    float3 silk = colPrimary * ribbon1 * (0.78 + b * 0.85)
                + colSecondary * ribbon2 * (0.68 + m * 0.75)
                + colAccent * ribbon3 * (0.36 + tr * 0.95);

    float foldGlow = pow(clamp(field * 1.18, 0.0, 1.0), 2.4);
    float shimmer = pow(clamp(sin((p.x * 9.0 + r.x * 6.5) + uTime * 2.4) * 0.5 + 0.5, 0.0, 1.0), 5.0);
    silk += mix(colSecondary, float3(0.95, 0.98, 1.0), 0.55) * (foldGlow * (0.28 + m * 0.35) + shimmer * (ribbon1 + ribbon2) * (0.12 + tr * 0.55));

    float vignette = clamp(1.08 - dot(p, p) * 0.42, 0.42, 1.0);
    float3 finalCol = softToneMap((baseSky + silk * (0.55 + 0.45 * amp)) * vignette);
    return half4(half3(finalCol), 1.0);
}
"""

private const val BLACK_HOLE_NEBULA_AGSL = """
uniform float2 uResolution;
uniform float uTime;
uniform float uBass;
uniform float uMid;
uniform float uTreble;
uniform float uIntensity;
uniform float4 uPrimary;
uniform float4 uSecondary;
$AGSL_HELPERS
half4 main(float2 fragCoord) {
    float2 safeSize = max(uResolution, float2(1.0));
    float2 uv = fragCoord / safeSize;
    float aspect = safeSize.x / safeSize.y;
    float2 p = (uv - 0.5) * float2(aspect, 1.0) * 2.0;

    float amp = clamp(uIntensity, 0.25, 1.5);
    float b = clamp(uBass, 0.0, 1.0) * amp;
    float m = clamp(uMid, 0.0, 1.0) * amp;
    float tr = clamp(uTreble, 0.0, 1.0) * amp;

    float3 colPrimary = max(uPrimary.rgb, float3(0.28, 0.34, 0.92));
    float3 colSecondary = max(uSecondary.rgb, float3(0.95, 0.46, 0.28));

    p += float2(sin(uTime * 0.55), cos(uTime * 0.43)) * (0.015 + b * 0.018);

    float r = length(p);
    float safeR = max(r, 0.0005);
    float angle = atan(p.y, p.x);
    float horizonRadius = 0.22 + b * 0.032;

    float lensFactor = 1.0 + (0.14 + b * 0.06) / (safeR * safeR + 0.06);
    float2 lensedP = p * (1.0 + 0.09 / (safeR + 0.12));

    float2 starUV = rotate2D(lensedP, uTime * 0.025) * 14.0;
    float2 starCell = floor(starUV);
    float2 starFrac = fract(starUV) - 0.5;
    float2 starRnd = hash22(starCell);
    float starDist = length(starFrac - (starRnd - 0.5) * 0.72);
    float twinkle = 0.55 + 0.45 * sin(uTime * (2.5 + starRnd.x * 5.0) + starRnd.y * 20.0);
    float stars = smoothstep(0.085, 0.008, starDist) * step(0.68, starRnd.x) * (0.45 + twinkle * (0.45 + tr * 0.95));

    float2 diskP = rotate2D(p, -0.28);
    float diskEllipse = length(float2(diskP.x * 0.78, diskP.y * 2.15));
    float swirlAngle = angle + (2.35 / (safeR + 0.24)) - uTime * (0.95 + m * 0.65);
    float spiralNoise = fbm4(float2(cos(swirlAngle) * 2.2 + r * 3.1, sin(swirlAngle) * 2.2 - uTime * 0.4));
    float spiralArms = sin(swirlAngle * 3.0 + spiralNoise * 4.2) * 0.5 + 0.5;

    float diskBand = exp(-abs(diskEllipse - (0.42 + b * 0.05)) * (4.4 - m * 0.8));
    float lensedHalo = exp(-abs(r - (horizonRadius + 0.085)) * 9.5);
    float outerNebula = fbm4(rotate2D(p * 1.45, -uTime * 0.08) + float2(spiralNoise * 0.65)) * exp(-r * 0.82);

    float shockPhase = fract(r * 1.65 - uTime * (0.55 + b * 0.35));
    float shockWave = exp(-pow((shockPhase - 0.5) * 9.0, 2.0)) * smoothstep(horizonRadius, horizonRadius + 0.15, r) * exp(-r * 1.15) * (0.18 + b * 1.15);

    float photonRing = exp(-pow((r - (horizonRadius + 0.014)) * 46.0, 2.0)) * (1.25 + b * 1.35 + tr * 0.45);
    float eventHorizonMask = smoothstep(horizonRadius - 0.012, horizonRadius + 0.016, r);
    float doppler = 0.72 + 0.45 * clamp(-diskP.x / (safeR + 0.35), -1.0, 1.0);

    float3 col = float3(0.012, 0.014, 0.028);
    col += mix(colPrimary, colSecondary, clamp(outerNebula * 1.4, 0.0, 1.0)) * outerNebula * (0.45 + m * 0.42);
    col += mix(colPrimary, float3(0.95, 0.97, 1.0), 0.65) * stars * smoothstep(horizonRadius, horizonRadius + 0.25, r);

    float3 diskColor = mix(colPrimary, colSecondary, clamp(spiralArms * 0.75 + 0.2, 0.0, 1.0));
    diskColor = mix(diskColor, float3(1.0, 0.93, 0.82), clamp(lensedHalo * 0.7, 0.0, 1.0));
    col += diskColor * (diskBand * (0.55 + spiralArms * 0.85) + lensedHalo * (0.45 + spiralNoise * 0.55)) * doppler * (0.75 + b * 0.55 + m * 0.35);

    col += mix(colSecondary, float3(0.98, 0.96, 1.0), 0.65) * photonRing;
    col += mix(colPrimary, colSecondary, 0.5) * shockWave * 0.72;
    col *= eventHorizonMask;
    col *= clamp(0.92 + 0.08 * min(lensFactor, 2.0), 0.85, 1.15);

    float3 finalCol = softToneMap(col * (0.65 + 0.35 * amp));
    return half4(half3(finalCol), 1.0);
}
"""

private const val SPECTRUM_TERRAIN_AGSL = """
uniform float2 uResolution;
uniform float uTime;
uniform float uBass;
uniform float uMid;
uniform float uTreble;
uniform float uIntensity;
uniform float4 uBandsLow;
uniform float4 uBandsHigh;
uniform float4 uPrimary;
uniform float4 uSecondary;
$AGSL_HELPERS
float getBand(float4 lo, float4 hi, int idx) {
    if (idx <= 0) return lo.x;
    if (idx == 1) return lo.y;
    if (idx == 2) return lo.z;
    if (idx == 3) return lo.w;
    if (idx == 4) return hi.x;
    if (idx == 5) return hi.y;
    if (idx == 6) return hi.z;
    return hi.w;
}
float sampleBand8(float4 lo, float4 hi, float t) {
    float x = clamp(t, 0.0, 1.0) * 7.0;
    int idx = int(floor(x));
    float f = fract(x);
    float a = getBand(lo, hi, idx);
    float b = getBand(lo, hi, idx + 1);
    return mix(a, b, f * f * (3.0 - 2.0 * f));
}
half4 main(float2 fragCoord) {
    float2 safeSize = max(uResolution, float2(1.0));
    float2 uv = fragCoord / safeSize;
    float aspect = safeSize.x / safeSize.y;
    float2 p = float2((uv.x - 0.5) * aspect, 0.5 - uv.y);

    float amp = clamp(uIntensity, 0.25, 1.5);
    float b = clamp(uBass, 0.0, 1.0) * amp;
    float m = clamp(uMid, 0.0, 1.0) * amp;
    float tr = clamp(uTreble, 0.0, 1.0) * amp;

    float3 colPrimary = max(uPrimary.rgb, float3(0.24, 0.52, 0.98));
    float3 colSecondary = max(uSecondary.rgb, float3(0.94, 0.28, 0.72));
    float horizonY = 0.06;

    float skyGrad = clamp((p.y - horizonY) * 2.2, 0.0, 1.0);
    float3 sky = mix(colSecondary * 0.22 + colPrimary * 0.18, float3(0.018, 0.022, 0.055), pow(skyGrad, 0.65));

    float2 sunPos = float2(0.0, horizonY + 0.14);
    float sunDist = length(p - sunPos);
    float sunRadius = 0.16 + b * 0.028;
    float sunDisc = smoothstep(sunRadius + 0.008, sunRadius - 0.006, sunDist);
    float sunScan = smoothstep(-0.2, 0.35, sin((p.y - horizonY) * 95.0 - uTime * 1.4));
    float sunMask = sunDisc * mix(1.0, sunScan, smoothstep(horizonY + 0.18, horizonY + 0.02, p.y));
    float3 sunColor = mix(colSecondary, float3(1.0, 0.88, 0.68), clamp((p.y - horizonY) * 3.8, 0.0, 1.0));
    sky += sunColor * sunMask * (0.85 + b * 0.45);
    sky += mix(colPrimary, colSecondary, 0.55) * exp(-sunDist * 4.8) * (0.42 + b * 0.55);

    float3 finalCol = sky;

    for (int layer = 0; layer < 5; ++layer) {
        float fl = float(layer);
        float depth = 1.0 - fl / 5.0;
        float baseH = horizonY + 0.015 - fl * 0.068;
        float symX = clamp(abs(p.x) / max(aspect * 0.52, 0.4), 0.0, 1.0);
        float bandEnergy = sampleBand8(uBandsLow, uBandsHigh, clamp(symX * 0.88 + fl * 0.03, 0.0, 1.0));
        float ridgeScroll = uTime * (0.45 + fl * 0.14);
        float ridgeNoise = fbm4(float2(p.x * (2.6 + fl * 0.75) + fl * 3.1, ridgeScroll * 0.35 + fl * 1.7));
        float ridgeElev = (0.045 + ridgeNoise * 0.11) * (0.45 + depth * 0.55)
            + bandEnergy * (0.14 + 0.08 * depth) * amp
            + (fl < 2.0 ? b * 0.045 : m * 0.035);
        float ridgeY = baseH + ridgeElev;

        if (p.y < ridgeY) {
            float below = clamp((ridgeY - p.y) * 9.0, 0.0, 1.0);
            float3 bodyTint = mix(colPrimary * 0.18, float3(0.02, 0.025, 0.065), below);
            bodyTint = mix(bodyTint, colSecondary * 0.16, (1.0 - depth) * 0.55);
            finalCol = mix(finalCol, bodyTint, 0.88);
        }
        float crestDist = abs(p.y - ridgeY);
        float crestLine = exp(-crestDist * (95.0 - fl * 10.0));
        float crestHalo = exp(-crestDist * 22.0) * (0.28 + bandEnergy * 0.65);
        float3 ridgeColor = mix(colPrimary, colSecondary, fl / 4.0);
        finalCol += mix(ridgeColor, float3(0.95, 0.98, 1.0), 0.45) * (crestLine * (0.75 + bandEnergy * 0.85 + tr * 0.35) + crestHalo);
    }

    if (p.y < horizonY) {
        float viewY = max(horizonY - p.y, 0.0045);
        float z = 0.24 / viewY;
        float worldX = p.x * z;
        float worldZ = z + uTime * (1.85 + b * 0.85);
        float symGrid = clamp(abs(p.x) / max(aspect * 0.55, 0.4), 0.0, 1.0);
        float gridBand = sampleBand8(uBandsLow, uBandsHigh, symGrid);
        float elevWarp = (valueNoise(float2(worldX * 0.45, worldZ * 0.35)) - 0.5) * (0.22 + gridBand * 0.65 * amp);
        float gx = abs(fract(worldX * 0.85 + 0.5) - 0.5);
        float gz = abs(fract((worldZ + elevWarp) * 0.65 + 0.5) - 0.5);
        float lineThickness = clamp(0.022 + viewY * 0.055, 0.012, 0.06);
        float gridMask = max(smoothstep(lineThickness, 0.002, gx), smoothstep(lineThickness, 0.002, gz));
        float fog = exp(-z * 0.14) * smoothstep(0.0, 0.05, viewY);
        float3 gridCol = mix(colPrimary, colSecondary, clamp(symGrid * 0.75 + gridBand * 0.35, 0.0, 1.0));
        finalCol += gridCol * gridMask * fog * (0.72 + gridBand * 0.95 + b * 0.45);
    }

    float horizonGlow = exp(-abs(p.y - horizonY) * 28.0);
    finalCol += mix(colPrimary, colSecondary, 0.5) * horizonGlow * (0.45 + b * 0.65);

    float3 toned = softToneMap(finalCol * (0.68 + 0.32 * amp));
    return half4(half3(toned), 1.0);
}
"""

private const val BOKEH_RAIN_AGSL = """
uniform float2 uResolution;
uniform float uTime;
uniform float uBass;
uniform float uMid;
uniform float uTreble;
uniform float uIntensity;
uniform float4 uPrimary;
uniform float4 uSecondary;
$AGSL_HELPERS
half4 main(float2 fragCoord) {
    float2 safeSize = max(uResolution, float2(1.0));
    float2 uv = fragCoord / safeSize;
    float aspect = safeSize.x / safeSize.y;
    float2 p = (uv - 0.5) * float2(aspect, 1.0);

    float amp = clamp(uIntensity, 0.25, 1.5);
    float b = clamp(uBass, 0.0, 1.0) * amp;
    float m = clamp(uMid, 0.0, 1.0) * amp;
    float tr = clamp(uTreble, 0.0, 1.0) * amp;

    float3 colPrimary = max(uPrimary.rgb, float3(0.32, 0.54, 0.96));
    float3 colSecondary = max(uSecondary.rgb, float3(0.98, 0.58, 0.36));
    float3 colWarm = mix(colSecondary, float3(1.0, 0.84, 0.56), 0.45);

    float3 bg = mix(
        float3(0.022, 0.026, 0.052),
        colPrimary * 0.14 + colSecondary * 0.10,
        smoothstep(1.0, 0.0, uv.y) * 0.72
    );

    float3 bokehAccum = float3(0.0);
    for (int layer = 0; layer < 3; ++layer) {
        float fl = float(layer);
        float scale = 3.2 + fl * 2.1;
        float speed = 0.06 + fl * 0.045;
        float2 drift = float2(sin(uTime * 0.18 + fl * 2.1) * 0.25, uTime * speed);
        float2 gridUV = p * scale + drift;
        float2 cell = floor(gridUV);
        float2 local = fract(gridUV) - 0.5;

        for (int oy = -1; oy <= 1; ++oy) {
            for (int ox = -1; ox <= 1; ++ox) {
                float2 nb = cell + float2(float(ox), float(oy));
                float2 rnd = hash22(nb + fl * 37.0);
                float spawn = hash21(nb + fl * 71.0);
                if (spawn >= 0.42) {
                    float2 center = float2(float(ox), float(oy)) + (rnd - 0.5) * 0.74;
                    float2 d = local - center;
                    d.x *= 1.18;
                    float dist = length(d);
                    float pulse = 0.5 + 0.5 * sin(uTime * (1.2 + rnd.x * 2.2) + rnd.y * 12.0);
                    float baseRadius = (0.18 + rnd.y * 0.22) * (1.0 + b * (0.28 - fl * 0.05));
                    float disc = smoothstep(baseRadius, baseRadius * 0.72, dist);
                    float rim = smoothstep(baseRadius, baseRadius * 0.84, dist) * smoothstep(baseRadius * 0.58, baseRadius * 0.86, dist);
                    float orb = (disc * 0.46 + rim * 0.68) * (0.55 + pulse * 0.45);
                    float3 orbCol = mix(colPrimary, colSecondary, rnd.x);
                    orbCol = mix(orbCol, colWarm, step(0.72, rnd.y) * 0.55);
                    float depthWeight = (1.0 - fl * 0.22) * (0.42 + m * 0.38 + b * 0.35);
                    bokehAccum += orbCol * orb * depthWeight;
                }
            }
        }
    }

    float3 rainAccum = float3(0.0);
    for (int rLayer = 0; rLayer < 2; ++rLayer) {
        float rl = float(rLayer);
        float cols = 22.0 + rl * 18.0;
        float2 rp = p + float2(p.y * 0.08, 0.0);
        float colIdx = floor(rp.x * cols);
        float colLocalX = fract(rp.x * cols) - 0.5;
        float colSeed = hash21(float2(colIdx, 11.7 + rl * 19.3));
        float fallSpeed = (1.15 + colSeed * 1.45) * (1.0 + rl * 0.35);
        float streakPhase = rp.y * (1.6 + rl * 0.8) - uTime * fallSpeed + colSeed * 13.0;
        float streakY = fract(streakPhase);
        float head = smoothstep(0.16, 0.0, streakY) * smoothstep(0.0, 0.018, streakY);
        float tail = smoothstep(0.45, 0.02, streakY) * 0.42;
        float widthMask = exp(-abs(colLocalX) * (24.0 + rl * 10.0));
        float activeStreak = step(0.46, hash21(float2(colIdx, floor(streakPhase))));
        float streakIntensity = (head * 1.35 + tail) * widthMask * activeStreak * (0.28 + tr * 0.92 + b * 0.35);
        float3 streakCol = mix(colPrimary, float3(0.92, 0.96, 1.0), 0.55 + 0.3 * colSeed);
        if (colSeed > 0.65) {
            streakCol = mix(colSecondary, float3(1.0, 0.94, 0.88), 0.5);
        }
        rainAccum += streakCol * streakIntensity;
    }

    float vignette = clamp(1.06 - dot(p, p) * 0.46, 0.45, 1.0);
    float3 finalCol = softToneMap((bg + bokehAccum + rainAccum) * vignette * (0.66 + 0.34 * amp));
    return half4(half3(finalCol), 1.0);
}
"""

@RequiresApi(Build.VERSION_CODES.TIRAMISU)
private fun createRuntimeShaderForPreset(preset: AgslShaderPreset): RuntimeShader? {
    val source = when (preset) {
        AgslShaderPreset.OFF -> return null
        AgslShaderPreset.FLUID_AURORA -> FLUID_AURORA_AGSL
        AgslShaderPreset.BLACK_HOLE_NEBULA -> BLACK_HOLE_NEBULA_AGSL
        AgslShaderPreset.SPECTRUM_TERRAIN -> SPECTRUM_TERRAIN_AGSL
        AgslShaderPreset.BOKEH_RAIN -> BOKEH_RAIN_AGSL
    }
    return runCatching { RuntimeShader(source) }.getOrNull()
}

/**
 * Real-time 120Hz-capable audio-reactive shader stage.
 * Uses Android 13+ (API 33+) AGSL [RuntimeShader] matching iOS Metal `AudioVisualShaders.metal`,
 * with a tailored Compose [Canvas] fallback for Android 8–12 (API 26–32).
 */
@Composable
fun AgslAudioShaderStage(
    preset: AgslShaderPreset,
    isPlaying: Boolean,
    primaryColor: Color,
    secondaryColor: Color,
    modifier: Modifier = Modifier,
    spectrumBands: FloatArray? = null,
    intensity: Float = 0.85f,
    highRefreshRate: Boolean = true,
    isActive: Boolean = true,
    simulateWhenPaused: Boolean = false
) {
    if (!preset.isActive) return

    val clampedIntensity = intensity.coerceIn(0.25f, 1.5f)
    var elapsedSec by remember(preset) { mutableFloatStateOf(0f) }
    var uniforms by remember(preset) { mutableStateOf(AudioVisualUniforms()) }

    val shouldAnimate = isActive && (isPlaying || simulateWhenPaused)
    val minFrameIntervalNs = if (highRefreshRate) 8_000_000L else 16_600_000L

    LaunchedEffect(preset, shouldAnimate, highRefreshRate) {
        var lastFrameNs = 0L
        var lastEmitNs = 0L
        while (shouldAnimate) {
            withFrameNanos { frameNs ->
                if (lastFrameNs == 0L) {
                    lastFrameNs = frameNs
                    lastEmitNs = frameNs
                    return@withFrameNanos
                }
                if (frameNs - lastEmitNs < minFrameIntervalNs) return@withFrameNanos
                val dt = ((frameNs - lastFrameNs) / 1_000_000_000f).coerceIn(0f, 0.1f)
                lastFrameNs = frameNs
                lastEmitNs = frameNs
                elapsedSec = (elapsedSec + dt) % 3600f

                val liveBands = spectrumBands
                val effectiveBands = when {
                    isPlaying && liveBands != null && liveBands.any { it > 0.002f } -> liveBands
                    isPlaying -> AudioVisualUniforms.syntheticAmbientBands(elapsedSec, 0.42f)
                    simulateWhenPaused -> AudioVisualUniforms.syntheticAmbientBands(elapsedSec, 0.72f)
                    else -> FloatArray(8)
                }
                uniforms = AudioVisualUniforms.compute(
                    bands = effectiveBands,
                    previous = uniforms,
                    smoothing = 0.28f
                )
            }
        }
    }

    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        val shader = remember(preset) { createRuntimeShaderForPreset(preset) }
        if (shader != null) {
            val brush = remember(shader) { ShaderBrush(shader) }
            Canvas(modifier = modifier.fillMaxSize()) {
                shader.setFloatUniform("uResolution", size.width.coerceAtLeast(1f), size.height.coerceAtLeast(1f))
                shader.setFloatUniform("uTime", elapsedSec)
                shader.setFloatUniform("uBass", uniforms.bass)
                shader.setFloatUniform("uMid", uniforms.mid)
                shader.setFloatUniform("uTreble", uniforms.treble)
                shader.setFloatUniform("uIntensity", clampedIntensity)
                shader.setFloatUniform("uPrimary", primaryColor.red, primaryColor.green, primaryColor.blue, 1f)
                shader.setFloatUniform("uSecondary", secondaryColor.red, secondaryColor.green, secondaryColor.blue, 1f)
                if (preset == AgslShaderPreset.SPECTRUM_TERRAIN) {
                    shader.setFloatUniform("uBandsLow", uniforms.band0, uniforms.band1, uniforms.band2, uniforms.band3)
                    shader.setFloatUniform("uBandsHigh", uniforms.band4, uniforms.band5, uniforms.band6, uniforms.band7)
                }
                drawRect(brush = brush)
            }
            return
        }
    }

    // Smooth Compose Canvas fallback for API 26–32 (or shader compile failure)
    Canvas(modifier = modifier.fillMaxSize()) {
        when (preset) {
            AgslShaderPreset.FLUID_AURORA -> drawFallbackFluidAurora(
                elapsedSec, uniforms, clampedIntensity, primaryColor, secondaryColor
            )
            AgslShaderPreset.BLACK_HOLE_NEBULA -> drawFallbackBlackHole(
                elapsedSec, uniforms, clampedIntensity, primaryColor, secondaryColor
            )
            AgslShaderPreset.SPECTRUM_TERRAIN -> drawFallbackSpectrumTerrain(
                elapsedSec, uniforms, clampedIntensity, primaryColor, secondaryColor
            )
            AgslShaderPreset.BOKEH_RAIN -> drawFallbackBokehRain(
                elapsedSec, uniforms, clampedIntensity, primaryColor, secondaryColor
            )
            AgslShaderPreset.OFF -> Unit
        }
    }
}

private fun DrawScope.drawFallbackFluidAurora(
    t: Float,
    u: AudioVisualUniforms,
    intensity: Float,
    primary: Color,
    secondary: Color
) {
    drawRect(
        Brush.verticalGradient(
            listOf(Color(0xFF070A16), primary.copy(alpha = 0.22f), Color(0xFF0A0E1E))
        )
    )
    val ribbons = listOf(
        Triple(primary, 0.38f, 0f),
        Triple(secondary, 0.54f, 1.8f),
        Triple(Color(0xFF67E8F9), 0.68f, 3.4f)
    )
    ribbons.forEachIndexed { idx, (color, baseRatio, phase) ->
        val path = Path()
        val steps = 32
        val baseY = size.height * baseRatio
        val amp = size.height * (0.08f + u.bass * 0.09f + u.mid * 0.05f) * intensity
        for (i in 0..steps) {
            val f = i.toFloat() / steps
            val x = f * size.width
            val y = baseY + sin(f * 5.2f + t * (0.9f + idx * 0.25f) + phase) * amp +
                cos(f * 3.1f - t * 0.7f) * (amp * 0.45f)
            if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
        }
        drawPath(
            path = path,
            color = color.copy(alpha = (0.34f + u.mid * 0.35f).coerceIn(0.18f, 0.85f)),
            style = Stroke(width = size.minDimension * (0.14f - idx * 0.025f), cap = StrokeCap.Round)
        )
        drawPath(
            path = path,
            color = Color.White.copy(alpha = (0.12f + u.treble * 0.28f).coerceIn(0.08f, 0.45f)),
            style = Stroke(width = 3.dp.toPx(), cap = StrokeCap.Round)
        )
    }
}

private fun DrawScope.drawFallbackBlackHole(
    t: Float,
    u: AudioVisualUniforms,
    intensity: Float,
    primary: Color,
    secondary: Color
) {
    drawRect(Color(0xFF05060D))
    val cx = size.width * 0.5f
    val cy = size.height * 0.5f
    val minDim = size.minDimension
    val horizonR = minDim * (0.14f + u.bass * 0.03f)

    // Outer nebula glow
    drawCircle(
        brush = Brush.radialGradient(
            listOf(
                secondary.copy(alpha = (0.45f * intensity).coerceIn(0.1f, 0.85f)),
                primary.copy(alpha = 0.24f),
                Color.Transparent
            ),
            center = Offset(cx, cy),
            radius = minDim * 0.62f
        ),
        radius = minDim * 0.62f,
        center = Offset(cx, cy)
    )
    // Accretion rings
    for (ring in 0 until 4) {
        val r = horizonR * (1.25f + ring * 0.34f + sin(t * 1.4f + ring) * 0.06f)
        drawCircle(
            color = if (ring % 2 == 0) secondary.copy(alpha = 0.48f - ring * 0.09f) else primary.copy(alpha = 0.42f - ring * 0.08f),
            radius = r,
            center = Offset(cx, cy),
            style = Stroke(width = (10f - ring * 1.8f).dp.toPx())
        )
    }
    // Photon ring + pure black event horizon
    drawCircle(
        color = Color(0xFFFFF4E0).copy(alpha = (0.65f + u.bass * 0.35f).coerceIn(0.4f, 1f)),
        radius = horizonR + 3.dp.toPx(),
        center = Offset(cx, cy),
        style = Stroke(width = 3.dp.toPx())
    )
    drawCircle(color = Color.Black, radius = horizonR, center = Offset(cx, cy))
}

private fun DrawScope.drawFallbackSpectrumTerrain(
    t: Float,
    u: AudioVisualUniforms,
    intensity: Float,
    primary: Color,
    secondary: Color
) {
    val horizonY = size.height * 0.46f
    drawRect(
        Brush.verticalGradient(
            listOf(Color(0xFF060814), primary.copy(alpha = 0.25f), Color(0xFF0B0E20))
        )
    )
    // Retro synthwave sun
    val sunR = size.minDimension * (0.14f + u.bass * 0.025f)
    drawCircle(
        brush = Brush.verticalGradient(listOf(Color(0xFFFDE68A), secondary)),
        radius = sunR,
        center = Offset(size.width * 0.5f, horizonY - sunR * 0.4f)
    )
    // Layered mountain ridges driven by 8 bands
    for (layer in 0 until 4) {
        val path = Path()
        val baseY = horizonY + layer * (size.height * 0.065f)
        val steps = 24
        for (i in 0..steps) {
            val f = i.toFloat() / steps
            val sym = abs(f - 0.5f) * 2f
            val bandIdx = ((sym * 7f).toInt()).coerceIn(0, 7)
            val energy = u.bandAt(bandIdx)
            val ridgeH = (16f + energy * 52f * intensity + sin(f * 10f + t * (0.8f + layer * 0.3f)) * 10f)
            val x = f * size.width
            val y = baseY - ridgeH
            if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
        }
        drawPath(
            path = path,
            color = if (layer % 2 == 0) primary.copy(alpha = 0.85f) else secondary.copy(alpha = 0.78f),
            style = Stroke(width = 2.2.dp.toPx(), cap = StrokeCap.Round)
        )
    }
    // Perspective grid lines below horizon
    val gridRows = 8
    val scroll = (t * 0.9f) % 1f
    for (r in 0 until gridRows) {
        val f = ((r + scroll) / gridRows).pow(1.7f)
        val y = horizonY + f * (size.height - horizonY)
        drawLine(
            color = primary.copy(alpha = 0.18f + f * 0.32f),
            start = Offset(0f, y),
            end = Offset(size.width, y),
            strokeWidth = 1.2.dp.toPx()
        )
    }
}

private fun DrawScope.drawFallbackBokehRain(
    t: Float,
    u: AudioVisualUniforms,
    intensity: Float,
    primary: Color,
    secondary: Color
) {
    drawRect(
        Brush.verticalGradient(
            listOf(Color(0xFF070A16), primary.copy(alpha = 0.18f), Color(0xFF0A0D1B))
        )
    )
    // Out-of-focus bokeh orbs
    for (i in 0 until 14) {
        val seed = i * 1.61803f
        val x = ((sin(seed * 7.3f + t * 0.14f) * 0.5f + 0.5f) * size.width)
        val y = (((seed * 0.37f + t * (0.04f + (i % 3) * 0.02f)) % 1.2f) - 0.1f) * size.height
        val radius = size.minDimension * (0.055f + (i % 4) * 0.022f) * (1f + u.bass * 0.25f * intensity)
        val col = if (i % 3 == 0) secondary else primary
        drawCircle(
            brush = Brush.radialGradient(
                listOf(col.copy(alpha = 0.32f), col.copy(alpha = 0.12f), Color.Transparent),
                center = Offset(x, y),
                radius = radius
            ),
            radius = radius,
            center = Offset(x, y)
        )
    }
    // Rain streaks pulsing with treble
    for (i in 0 until 18) {
        val x = ((i + 0.5f) / 18f) * size.width
        val yStart = (((t * (1.2f + (i % 5) * 0.35f) + i * 0.29f) % 1.2f) - 0.1f) * size.height
        val len = size.height * (0.06f + u.treble * 0.08f)
        drawLine(
            color = Color.White.copy(alpha = (0.14f + u.treble * 0.35f).coerceIn(0.1f, 0.55f)),
            start = Offset(x, yStart),
            end = Offset(x - 4.dp.toPx(), yStart + len),
            strokeWidth = 1.4.dp.toPx(),
            cap = StrokeCap.Round
        )
    }
}

/**
 * Interactive Settings Sheet for choosing the AGSL 120Hz Audio Shader preset,
 * adjusting intensity & high-refresh mode, and previewing the live stage.
 */
@Composable
fun AgslShaderSettingsSheet(
    store: CustomThemeStore,
    primaryColor: Color,
    secondaryColor: Color,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val exp by store.experience.collectAsState()

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        PastelMeshBackground(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .navigationBarsPadding()
        ) {
            Column(Modifier.fillMaxSize()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 18.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(
                            text = "120Hz AGSL 声波着色器舞台",
                            style = MaterialTheme.typography.titleLarge,
                            fontWeight = FontWeight.Bold,
                            color = colors.textPrimary
                        )
                        Text(
                            text = AgslShaderCapabilities.engineSummary,
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.textSecondary
                        )
                    }
                    IconButton(
                        onClick = onDismiss,
                        modifier = Modifier
                            .size(38.dp)
                            .clip(CircleShape)
                            .background(colors.surfacePill)
                    ) {
                        Icon(Icons.Default.Close, contentDescription = "关闭", tint = colors.textPrimary)
                    }
                }

                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(start = 18.dp, end = 18.dp, top = 6.dp, bottom = 32.dp),
                    verticalArrangement = Arrangement.spacedBy(14.dp)
                ) {
                    // Live preview stage
                    item {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(190.dp)
                                .clip(RoundedCornerShape(26.dp))
                                .background(Color(0xFF0A0D18))
                                .border(1.dp, colors.borderHairline, RoundedCornerShape(26.dp)),
                            contentAlignment = Alignment.BottomStart
                        ) {
                            if (exp.agslShaderPreset.isActive) {
                                AgslAudioShaderStage(
                                    preset = exp.agslShaderPreset,
                                    isPlaying = false,
                                    primaryColor = primaryColor,
                                    secondaryColor = secondaryColor,
                                    intensity = exp.agslIntensity,
                                    highRefreshRate = exp.agslHighRefreshRate,
                                    simulateWhenPaused = true
                                )
                            } else {
                                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                                    Text(
                                        text = "着色器已关闭 · 点击下方预设开启实时渲染",
                                        style = MaterialTheme.typography.bodyMedium,
                                        color = Color.White.copy(alpha = 0.65f)
                                    )
                                }
                            }
                            Row(
                                modifier = Modifier
                                    .padding(14.dp)
                                    .clip(CircleShape)
                                    .background(Color.Black.copy(alpha = 0.45f))
                                    .padding(horizontal = 12.dp, vertical = 6.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Icon(
                                    Icons.Default.AutoAwesome,
                                    contentDescription = null,
                                    tint = Color.White,
                                    modifier = Modifier.size(14.dp)
                                )
                                Spacer(Modifier.width(6.dp))
                                Text(
                                    text = "${exp.agslShaderPreset.displayName} · 强度 ${(exp.agslIntensity * 100).toInt()}%",
                                    style = MaterialTheme.typography.labelMedium,
                                    color = Color.White,
                                    fontWeight = FontWeight.SemiBold
                                )
                            }
                        }
                    }

                    // Preset selector list
                    item {
                        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            AgslShaderPreset.entries.forEach { preset ->
                                val selected = exp.agslShaderPreset == preset
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(20.dp))
                                        .background(
                                            if (selected) primaryColor.copy(alpha = 0.18f)
                                            else colors.surfaceGlassStrong
                                        )
                                        .border(
                                            width = if (selected) 1.4.dp else 0.8.dp,
                                            color = if (selected) primaryColor else colors.borderHairline,
                                            shape = RoundedCornerShape(20.dp)
                                        )
                                        .clickable {
                                            store.updateExperience(exp.copy(agslShaderPreset = preset))
                                        }
                                        .padding(horizontal = 16.dp, vertical = 14.dp),
                                    verticalAlignment = Alignment.CenterVertically
                                ) {
                                    Column(Modifier.weight(1f)) {
                                        Text(
                                            text = preset.displayName,
                                            style = MaterialTheme.typography.titleSmall,
                                            fontWeight = FontWeight.Bold,
                                            color = if (selected) primaryColor else colors.textPrimary
                                        )
                                        Text(
                                            text = preset.subtitle,
                                            style = MaterialTheme.typography.bodySmall,
                                            color = colors.textSecondary
                                        )
                                    }
                                    if (selected) {
                                        Icon(Icons.Default.Check, contentDescription = null, tint = primaryColor)
                                    }
                                }
                            }
                        }
                    }

                    // Intensity & 120Hz toggle
                    item {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(24.dp))
                                .background(colors.surfaceGlassStrong)
                                .border(1.dp, colors.borderHairline, RoundedCornerShape(24.dp))
                                .padding(16.dp),
                            verticalArrangement = Arrangement.spacedBy(10.dp)
                        ) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween
                            ) {
                                Text(
                                    text = "音画律动强度",
                                    style = MaterialTheme.typography.titleSmall,
                                    fontWeight = FontWeight.SemiBold,
                                    color = colors.textPrimary
                                )
                                Text(
                                    text = "${(exp.agslIntensity * 100).toInt()}%",
                                    style = MaterialTheme.typography.labelLarge,
                                    fontWeight = FontWeight.Bold,
                                    color = primaryColor
                                )
                            }
                            Slider(
                                value = exp.agslIntensity,
                                onValueChange = { store.updateExperience(exp.copy(agslIntensity = it)) },
                                valueRange = 0.25f..1.5f,
                                colors = SliderDefaults.colors(
                                    thumbColor = primaryColor,
                                    activeTrackColor = primaryColor
                                )
                            )
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Column(Modifier.weight(1f)) {
                                    Text(
                                        text = "高刷流畅模式（120Hz）",
                                        style = MaterialTheme.typography.titleSmall,
                                        fontWeight = FontWeight.SemiBold,
                                        color = colors.textPrimary
                                    )
                                    Text(
                                        text = "关闭后锁定 60fps 以节省电量",
                                        style = MaterialTheme.typography.bodySmall,
                                        color = colors.textSecondary
                                    )
                                }
                                Switch(
                                    checked = exp.agslHighRefreshRate,
                                    onCheckedChange = {
                                        store.updateExperience(exp.copy(agslHighRefreshRate = it))
                                    }
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}
