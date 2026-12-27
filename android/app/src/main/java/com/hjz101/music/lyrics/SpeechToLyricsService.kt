package com.hjz101.music.lyrics

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.core.content.ContextCompat
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.serialization.Serializable
import java.util.Locale
import kotlin.math.max
import kotlin.math.roundToInt

@Serializable
data class TimedSpeechWord(
    val text: String,
    val timestampSec: Double,
    val durationSec: Double = 0.0
) {
    val normalizedTimestampSec: Double get() = if (timestampSec.isFinite()) max(0.0, timestampSec) else 0.0
    val normalizedDurationSec: Double get() = if (durationSec.isFinite()) max(0.0, durationSec) else 0.0
    val endTimeSec: Double get() = normalizedTimestampSec + normalizedDurationSec
}

data class SpeechLyricFormattingOptions(
    val pauseThresholdSec: Double = 0.75,
    val maxCharactersPerLine: Int = 28,
    val maxWordsPerLine: Int = 10,
    val maxLineDurationSec: Double = 7.5
) {
    val safePauseThreshold: Double get() = max(0.15, pauseThresholdSec)
    val safeMaxChars: Int get() = max(8, maxCharactersPerLine)
    val safeMaxWords: Int get() = max(2, maxWordsPerLine)
    val safeMaxDuration: Double get() = max(1.5, maxLineDurationSec)
}

data class SpeechLyricLine(
    val timestampSec: Double,
    val endTimeSec: Double,
    val text: String,
    val words: List<TimedSpeechWord>
)

/**
 * Pure-Kotlin timed speech-to-LRC formatter aligned with iOS `SpeechToLyricsFormatter.swift`.
 */
object SpeechToLyricsFormatter {
    private val strongPunctuation = setOf('。', '！', '？', '.', '!', '?', '\n')
    private val softPunctuation = setOf('，', ',', '；', ';', '、', '：', ':')

    fun groupLines(
        words: List<TimedSpeechWord>,
        options: SpeechLyricFormattingOptions = SpeechLyricFormattingOptions()
    ): List<SpeechLyricLine> {
        val cleaned = words.withIndex()
            .mapNotNull { (idx, w) ->
                val t = w.text.trim()
                if (t.isEmpty()) null else idx to TimedSpeechWord(t, w.normalizedTimestampSec, w.normalizedDurationSec)
            }
            .sortedWith(compareBy<Pair<Int, TimedSpeechWord>> { it.second.timestampSec }.thenBy { it.first })
            .map { it.second }

        if (cleaned.isEmpty()) return emptyList()

        val lines = mutableListOf<SpeechLyricLine>()
        val bucket = mutableListOf<TimedSpeechWord>()
        var currentText = ""

        fun flushBucket() {
            if (bucket.isEmpty()) return
            val trimmedLine = currentText.trim()
            if (trimmedLine.isNotEmpty()) {
                val first = bucket.first()
                val last = bucket.last()
                lines.add(
                    SpeechLyricLine(
                        timestampSec = max(0.0, first.timestampSec),
                        endTimeSec = max(first.timestampSec, last.endTimeSec),
                        text = trimmedLine,
                        words = bucket.toList()
                    )
                )
            }
            bucket.clear()
            currentText = ""
        }

        for (word in cleaned) {
            if (bucket.isNotEmpty()) {
                val prev = bucket.last()
                val first = bucket.first()
                val gap = word.timestampSec - prev.endTimeSec
                val projected = joinText(currentText, word.text)
                val projectedDuration = word.endTimeSec - first.timestampSec
                val prevEndedStrong = prev.text.lastOrNull()?.let { it in strongPunctuation } ?: false
                val prevEndedSoft = prev.text.lastOrNull()?.let { it in softPunctuation } ?: false

                val shouldSplit = gap > options.safePauseThreshold ||
                    prevEndedStrong ||
                    (prevEndedSoft && (currentText.length >= 8 || bucket.size >= 4)) ||
                    projected.length > options.safeMaxChars ||
                    bucket.size >= options.safeMaxWords ||
                    projectedDuration > options.safeMaxDuration

                if (shouldSplit) flushBucket()
            }

            if (word.text.length == 1 && word.text[0] in strongPunctuation) {
                if (bucket.isNotEmpty()) {
                    currentText += word.text
                    bucket.add(word)
                    flushBucket()
                }
                continue
            }

            currentText = joinText(currentText, word.text)
            bucket.add(word)
        }
        flushBucket()
        return lines
    }

    fun formatTimestamp(seconds: Double): String {
        val clamped = if (seconds.isFinite()) max(0.0, seconds) else 0.0
        val totalCs = (clamped * 100.0).roundToInt()
        val cs = totalCs % 100
        val totalSec = totalCs / 100
        val mins = totalSec / 60
        val secs = totalSec % 60
        return String.format(Locale.US, "[%02d:%02d.%02d]", mins, secs, cs)
    }

    fun formatLrc(
        words: List<TimedSpeechWord>,
        title: String? = null,
        artist: String? = null,
        options: SpeechLyricFormattingOptions = SpeechLyricFormattingOptions()
    ): String = formatLrcFromLines(groupLines(words, options), title, artist)

    fun formatLrcFromLines(
        lines: List<SpeechLyricLine>,
        title: String? = null,
        artist: String? = null
    ): String {
        val rows = mutableListOf<String>()
        title?.trim()?.takeIf { it.isNotEmpty() }?.let { rows.add("[ti:$it]") }
        artist?.trim()?.takeIf { it.isNotEmpty() }?.let { rows.add("[ar:$it]") }
        for (line in lines) {
            val trimmed = line.text.trim()
            if (trimmed.isEmpty()) continue
            rows.add(formatTimestamp(line.timestampSec) + trimmed)
        }
        return rows.joinToString("\n")
    }

    private fun joinText(existing: String, next: String): String {
        if (existing.isEmpty()) return next
        val last = existing.last()
        val first = next.first()
        if (first in softPunctuation || first in strongPunctuation) return existing + next
        if (isCjkOrKana(last) && isCjkOrKana(first)) return existing + next
        if (last.isWhitespace() || first.isWhitespace()) return existing + next
        return "$existing $next"
    }

    private fun isCjkOrKana(ch: Char): Boolean {
        val c = ch.code
        return c in 0x4E00..0x9FFF ||
            c in 0x3400..0x4DBF ||
            c in 0x3040..0x30FF ||
            c in 0xAC00..0xD7AF
    }
}

/**
 * Android [SpeechRecognizer] wrapper that captures timestamped phrases aligned to playback position
 * and formats them into synced `.lrc` lyrics via [SpeechToLyricsFormatter].
 */
class SpeechToLyricsService(private val context: Context) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var recognizer: SpeechRecognizer? = null

    private val _isListening = MutableStateFlow(false)
    val isListening: StateFlow<Boolean> = _isListening.asStateFlow()

    private val _partialTranscript = MutableStateFlow("")
    val partialTranscript: StateFlow<String> = _partialTranscript.asStateFlow()

    private val _words = MutableStateFlow<List<TimedSpeechWord>>(emptyList())
    val words: StateFlow<List<TimedSpeechWord>> = _words.asStateFlow()

    private val _errorMessage = MutableStateFlow<String?>(null)
    val errorMessage: StateFlow<String?> = _errorMessage.asStateFlow()

    private var positionProvider: () -> Double = { 0.0 }
    private var phraseStartSec: Double = 0.0

    fun isRecognitionAvailable(): Boolean =
        runCatching { SpeechRecognizer.isRecognitionAvailable(context) }.getOrDefault(false)

    fun hasAudioPermission(): Boolean =
        ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    fun startListening(
        localeTag: String = Locale.CHINA.toLanguageTag(),
        playbackPositionProvider: () -> Double = { 0.0 }
    ) {
        if (!hasAudioPermission()) {
            _errorMessage.value = "缺少麦克风权限（RECORD_AUDIO），请先在系统设置中授权"
            return
        }
        if (!isRecognitionAvailable()) {
            _errorMessage.value = "当前设备未安装系统语音识别服务"
            return
        }
        positionProvider = playbackPositionProvider
        _errorMessage.value = null

        mainHandler.post {
            runCatching {
                recognizer?.destroy()
                val sr = SpeechRecognizer.createSpeechRecognizer(context)
                recognizer = sr
                sr.setRecognitionListener(object : RecognitionListener {
                    override fun onReadyForSpeech(params: Bundle?) {
                        _isListening.value = true
                        phraseStartSec = max(0.0, positionProvider())
                    }

                    override fun onBeginningOfSpeech() {
                        phraseStartSec = max(0.0, positionProvider())
                    }

                    override fun onRmsChanged(rmsdB: Float) = Unit
                    override fun onBufferReceived(buffer: ByteArray?) = Unit
                    override fun onEndOfSpeech() {
                        _isListening.value = false
                    }

                    override fun onError(error: Int) {
                        _isListening.value = false
                        _errorMessage.value = mapSpeechError(error)
                    }

                    override fun onResults(results: Bundle?) {
                        _isListening.value = false
                        val matches = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                        val best = matches?.firstOrNull()?.trim().orEmpty()
                        if (best.isNotEmpty()) {
                            val endSec = max(phraseStartSec, positionProvider())
                            val dur = max(0.4, endSec - phraseStartSec)
                            appendRecognizedPhrase(best, phraseStartSec, dur)
                        }
                        _partialTranscript.value = ""
                    }

                    override fun onPartialResults(partialResults: Bundle?) {
                        val matches = partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                        _partialTranscript.value = matches?.firstOrNull().orEmpty()
                    }

                    override fun onEvent(eventType: Int, params: Bundle?) = Unit
                })

                val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                    putExtra(RecognizerIntent.EXTRA_LANGUAGE, localeTag)
                    putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                    putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
                }
                sr.startListening(intent)
            }.onFailure { err ->
                _isListening.value = false
                _errorMessage.value = err.message ?: "无法启动语音识别"
            }
        }
    }

    fun stopListening() {
        mainHandler.post {
            runCatching { recognizer?.stopListening() }
            _isListening.value = false
        }
    }

    fun appendRecognizedPhrase(phrase: String, startSec: Double, durationSec: Double = 1.5) {
        val cleaned = phrase.trim()
        if (cleaned.isEmpty()) return
        val word = TimedSpeechWord(text = cleaned, timestampSec = startSec, durationSec = durationSec)
        _words.update { it + word }
    }

    fun clear() {
        _words.value = emptyList()
        _partialTranscript.value = ""
        _errorMessage.value = null
    }

    fun exportLrc(
        title: String? = null,
        artist: String? = null,
        options: SpeechLyricFormattingOptions = SpeechLyricFormattingOptions()
    ): String = SpeechToLyricsFormatter.formatLrc(_words.value, title, artist, options)

    fun release() {
        mainHandler.post {
            runCatching { recognizer?.destroy() }
            recognizer = null
            _isListening.value = false
        }
    }

    private fun mapSpeechError(code: Int): String = when (code) {
        SpeechRecognizer.ERROR_AUDIO -> "音频录制出错"
        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "缺少麦克风权限"
        SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> "语音识别网络超时"
        SpeechRecognizer.ERROR_NO_MATCH -> "未识别到清晰人声"
        SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "未检测到说话内容"
        else -> "语音识别出错（代码 $code）"
    }
}
