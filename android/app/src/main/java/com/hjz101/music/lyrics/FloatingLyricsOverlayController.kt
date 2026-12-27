package com.hjz101.music.lyrics

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import kotlin.math.roundToInt

@Serializable
data class FloatingLyricsConfig(
    val enabled: Boolean = false,
    val locked: Boolean = false,
    val opacity: Float = 0.86f,
    val fontSizeSp: Float = 18f,
    val showTranslation: Boolean = true,
    val yOffsetPx: Int = 180
)

/**
 * Android `SYSTEM_ALERT_WINDOW` floating desktop lyrics overlay manager.
 * Provides overlay permission check, touch-lock passthrough, drag-to-reposition,
 * opacity & font-size controls, and persistent config storage.
 */
class FloatingLyricsOverlayController(
    private val context: Context,
    private val storageDir: File
) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true; encodeDefaults = true }
    private val configFile = File(storageDir, "floating_lyrics_config.json")
    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private val _config = MutableStateFlow(FloatingLyricsConfig())
    val config: StateFlow<FloatingLyricsConfig> = _config.asStateFlow()

    private val _isShowing = MutableStateFlow(false)
    val isShowing: StateFlow<Boolean> = _isShowing.asStateFlow()

    private var overlayContainer: LinearLayout? = null
    private var primaryTextView: TextView? = null
    private var translationTextView: TextView? = null
    private var layoutParams: WindowManager.LayoutParams? = null
    private var latestPrimaryText: String = "欣然音乐 · 桌面歌词"
    private var latestTranslationText: String? = null

    init {
        storageDir.mkdirs()
        if (configFile.exists()) {
            runCatching {
                val loaded = json.decodeFromString<FloatingLyricsConfig>(configFile.readText(Charsets.UTF_8))
                _config.value = loaded.copy(
                    opacity = loaded.opacity.coerceIn(0.30f, 1.0f),
                    fontSizeSp = loaded.fontSizeSp.coerceIn(13f, 28f)
                )
            }
        }
    }

    fun hasOverlayPermission(): Boolean =
        runCatching { Settings.canDrawOverlays(context) }.getOrDefault(false)

    fun createOverlayPermissionIntent(): Intent =
        Intent(
            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
            Uri.parse("package:${context.packageName}")
        ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

    suspend fun setEnabled(enabled: Boolean): Boolean {
        if (enabled && !hasOverlayPermission()) {
            updateConfig(_config.value.copy(enabled = false))
            hide()
            return false
        }
        updateConfig(_config.value.copy(enabled = enabled))
        if (enabled) show() else hide()
        return true
    }

    suspend fun setLocked(locked: Boolean) {
        updateConfig(_config.value.copy(locked = locked))
        applyVisualConfigOnMain()
    }

    suspend fun setOpacity(opacity: Float) {
        updateConfig(_config.value.copy(opacity = opacity.coerceIn(0.30f, 1.0f)))
        applyVisualConfigOnMain()
    }

    suspend fun setFontSizeSp(fontSizeSp: Float) {
        updateConfig(_config.value.copy(fontSizeSp = fontSizeSp.coerceIn(13f, 28f)))
        applyVisualConfigOnMain()
    }

    suspend fun setShowTranslation(show: Boolean) {
        updateConfig(_config.value.copy(showTranslation = show))
        applyVisualConfigOnMain()
    }

    fun updateLyric(primaryText: String, translationText: String? = null) {
        latestPrimaryText = primaryText.ifBlank { "♪" }
        latestTranslationText = translationText?.trim()?.takeIf { it.isNotEmpty() }
        mainHandler.post {
            primaryTextView?.text = latestPrimaryText
            val tv = translationTextView
            if (tv != null) {
                val shouldShow = _config.value.showTranslation && !latestTranslationText.isNullOrBlank()
                tv.visibility = if (shouldShow) View.VISIBLE else View.GONE
                tv.text = latestTranslationText.orEmpty()
            }
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    fun show() {
        if (!hasOverlayPermission()) return
        mainHandler.post {
            if (overlayContainer != null) {
                applyVisualConfigInternal()
                return@post
            }
            val wm = context.getSystemService(Context.WINDOW_SERVICE) as? WindowManager ?: return@post
            val cfg = _config.value

            val container = LinearLayout(context).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER_HORIZONTAL
                setPadding(dp(18), dp(10), dp(18), dp(10))
                background = buildPillDrawable(cfg.opacity)
            }
            val primary = TextView(context).apply {
                text = latestPrimaryText
                setTextColor(Color.WHITE)
                setTextSize(TypedValue.COMPLEX_UNIT_SP, cfg.fontSizeSp)
                gravity = Gravity.CENTER
                setShadowLayer(4f, 0f, 1f, Color.argb(170, 0, 0, 0))
            }
            val translation = TextView(context).apply {
                text = latestTranslationText.orEmpty()
                setTextColor(Color.argb(210, 230, 236, 255))
                setTextSize(TypedValue.COMPLEX_UNIT_SP, (cfg.fontSizeSp * 0.78f).coerceAtLeast(11f))
                gravity = Gravity.CENTER
                visibility = if (cfg.showTranslation && !latestTranslationText.isNullOrBlank()) View.VISIBLE else View.GONE
            }
            container.addView(primary)
            container.addView(translation)

            val params = WindowManager.LayoutParams(
                WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                buildWindowFlags(cfg.locked),
                PixelFormat.TRANSLUCENT
            ).apply {
                gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
                y = cfg.yOffsetPx
            }

            var dragStartY = 0
            var touchStartRawY = 0f
            container.setOnTouchListener { _, event ->
                if (_config.value.locked) return@setOnTouchListener false
                when (event.actionMasked) {
                    MotionEvent.ACTION_DOWN -> {
                        dragStartY = params.y
                        touchStartRawY = event.rawY
                        true
                    }
                    MotionEvent.ACTION_MOVE -> {
                        val dy = (event.rawY - touchStartRawY).roundToInt()
                        params.y = (dragStartY + dy).coerceAtLeast(0)
                        runCatching { wm.updateViewLayout(container, params) }
                        true
                    }
                    MotionEvent.ACTION_UP -> {
                        val updated = _config.value.copy(yOffsetPx = params.y)
                        _config.value = updated
                        ioScope.launch { persistConfigSync(updated) }
                        true
                    }
                    else -> false
                }
            }

            runCatching {
                wm.addView(container, params)
                overlayContainer = container
                primaryTextView = primary
                translationTextView = translation
                layoutParams = params
                _isShowing.value = true
            }
        }
    }

    fun hide() {
        mainHandler.post {
            val container = overlayContainer ?: return@post
            val wm = context.getSystemService(Context.WINDOW_SERVICE) as? WindowManager
            runCatching { wm?.removeView(container) }
            overlayContainer = null
            primaryTextView = null
            translationTextView = null
            layoutParams = null
            _isShowing.value = false
        }
    }

    private fun applyVisualConfigOnMain() {
        mainHandler.post { applyVisualConfigInternal() }
    }

    private fun applyVisualConfigInternal() {
        val container = overlayContainer ?: return
        val params = layoutParams ?: return
        val wm = context.getSystemService(Context.WINDOW_SERVICE) as? WindowManager ?: return
        val cfg = _config.value

        container.background = buildPillDrawable(cfg.opacity)
        primaryTextView?.setTextSize(TypedValue.COMPLEX_UNIT_SP, cfg.fontSizeSp)
        translationTextView?.apply {
            setTextSize(TypedValue.COMPLEX_UNIT_SP, (cfg.fontSizeSp * 0.78f).coerceAtLeast(11f))
            visibility = if (cfg.showTranslation && !latestTranslationText.isNullOrBlank()) View.VISIBLE else View.GONE
        }
        params.flags = buildWindowFlags(cfg.locked)
        runCatching { wm.updateViewLayout(container, params) }
    }

    private fun buildWindowFlags(locked: Boolean): Int {
        var flags = WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
        if (locked) {
            flags = flags or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
        }
        return flags
    }

    private fun buildPillDrawable(opacity: Float): GradientDrawable {
        val bgAlpha = (opacity.coerceIn(0.30f, 1.0f) * 210f).roundToInt()
        return GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = dp(20).toFloat()
            setColor(Color.argb(bgAlpha, 16, 20, 36))
            setStroke(dp(1), Color.argb(70, 255, 255, 255))
        }
    }

    private fun dp(value: Int): Int =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value.toFloat(), context.resources.displayMetrics).roundToInt()

    private suspend fun updateConfig(next: FloatingLyricsConfig) {
        _config.value = next
        withContext(Dispatchers.IO) { persistConfigSync(next) }
    }

    private fun persistConfigSync(cfg: FloatingLyricsConfig) {
        runCatching {
            storageDir.mkdirs()
            val tmp = File(storageDir, "${configFile.name}.tmp")
            tmp.writeText(json.encodeToString(cfg), Charsets.UTF_8)
            if (!tmp.renameTo(configFile)) {
                configFile.writeText(tmp.readText(Charsets.UTF_8), Charsets.UTF_8)
                tmp.delete()
            }
        }
    }
}
