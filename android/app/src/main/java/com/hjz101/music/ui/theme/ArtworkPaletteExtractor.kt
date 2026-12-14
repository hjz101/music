package com.hjz101.music.ui.theme

import android.graphics.Bitmap
import android.graphics.Color as AndroidColor
import android.util.LruCache
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import coil.ImageLoader
import coil.request.ImageRequest
import coil.request.SuccessResult
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

data class ArtworkPalette(
    val dominant: Color,
    val vibrant: Color,
    val muted: Color,
    val deep: Color
)

object ArtworkPaletteExtractor {
    private val cache = LruCache<String, ArtworkPalette>(64)

    fun getCached(url: String?): ArtworkPalette? {
        if (url.isNullOrBlank()) return null
        return cache.get(url)
    }

    fun extractFromBitmap(bitmap: Bitmap): ArtworkPalette {
        val scaled = Bitmap.createScaledBitmap(bitmap, 24, 24, true)
        val pixels = IntArray(24 * 24)
        scaled.getPixels(pixels, 0, 24, 0, 0, 24, 24)
        if (scaled !== bitmap) scaled.recycle()

        var rSum = 0L
        var gSum = 0L
        var bSum = 0L
        var count = 0L

        var bestVibrant = AndroidColor.rgb(122, 162, 247)
        var bestVibrantScore = -1f
        var bestMuted = AndroidColor.rgb(156, 178, 214)
        var bestMutedScore = -1f

        val hsv = FloatArray(3)
        for (px in pixels) {
            val alpha = AndroidColor.alpha(px)
            if (alpha < 128) continue
            val r = AndroidColor.red(px)
            val g = AndroidColor.green(px)
            val b = AndroidColor.blue(px)
            rSum += r
            gSum += g
            bSum += b
            count++

            AndroidColor.RGBToHSV(r, g, b, hsv)
            val sat = hsv[1]
            val value = hsv[2]

            // Vibrant score favors rich saturation and medium-high brightness
            val vibrantScore = sat * 1.4f + (1f - kotlin.math.abs(value - 0.68f)) * 0.6f
            if (sat > 0.22f && value > 0.25f && vibrantScore > bestVibrantScore) {
                bestVibrantScore = vibrantScore
                bestVibrant = px
            }

            // Muted score favors gentle pastel saturation and higher lightness
            val mutedScore = (1f - kotlin.math.abs(sat - 0.30f)) + (1f - kotlin.math.abs(value - 0.72f))
            if (value > 0.30f && mutedScore > bestMutedScore) {
                bestMutedScore = mutedScore
                bestMuted = px
            }
        }

        val avgColor = if (count > 0) {
            AndroidColor.rgb((rSum / count).toInt(), (gSum / count).toInt(), (bSum / count).toInt())
        } else {
            AndroidColor.rgb(122, 162, 247)
        }

        val deepHsv = FloatArray(3)
        AndroidColor.colorToHSV(bestVibrant, deepHsv)
        deepHsv[1] = (deepHsv[1] * 0.85f).coerceIn(0.25f, 0.75f)
        deepHsv[2] = 0.20f
        val deepColor = AndroidColor.HSVToColor(deepHsv)

        return ArtworkPalette(
            dominant = Color(avgColor),
            vibrant = Color(bestVibrant),
            muted = Color(bestMuted),
            deep = Color(deepColor)
        )
    }

    suspend fun extractFromUrl(context: android.content.Context, url: String?): ArtworkPalette? {
        if (url.isNullOrBlank()) return null
        cache.get(url)?.let { return it }
        return withContext(Dispatchers.IO) {
            runCatching {
                val loader = ImageLoader(context)
                val req = ImageRequest.Builder(context)
                    .data(url)
                    .allowHardware(false)
                    .size(96)
                    .build()
                val result = loader.execute(req)
                val drawable = (result as? SuccessResult)?.drawable ?: return@runCatching null
                val bmp = (drawable as? android.graphics.drawable.BitmapDrawable)?.bitmap
                    ?: return@runCatching null
                extractFromBitmap(bmp).also { cache.put(url, it) }
            }.getOrNull()
        }
    }
}

@Composable
fun rememberArtworkPalette(artworkUrl: String?): ArtworkPalette? {
    val context = LocalContext.current
    var palette by remember(artworkUrl) { mutableStateOf(ArtworkPaletteExtractor.getCached(artworkUrl)) }
    LaunchedEffect(artworkUrl) {
        if (artworkUrl.isNullOrBlank()) {
            palette = null
        } else {
            palette = ArtworkPaletteExtractor.extractFromUrl(context, artworkUrl)
        }
    }
    return palette
}
