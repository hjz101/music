package com.hjz101.music.audiocraft

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import androidx.core.content.ContextCompat
import com.hjz101.music.catalog.CatalogService
import com.hjz101.music.dsp.Radix2Fft
import com.hjz101.music.model.Track
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.coroutines.coroutineContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MultipartBody
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.asRequestBody
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.TimeUnit
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

// ==================== 1. Recognition Models & API Key Security ====================

enum class SongRecognitionMode(
    val displayName: String,
    val subtitle: String
) {
    OFFLINE_FINGERPRINT("离线本地声纹", "零 API Key · 基于本地/缓存曲库声纹星座匹配"),
    ONLINE_AUDD("AudD 云端识曲", "使用个人 AudD API Token 联网识别全网曲目")
}

enum class RecognitionPhase {
    IDLE,
    LISTENING,
    MATCHING,
    MATCHED,
    NO_MATCH,
    ERROR
}

data class RecognizedSongResult(
    val title: String,
    val artist: String,
    val album: String? = null,
    val releaseDate: String? = null,
    val artworkUrl: String? = null,
    val confidencePercent: Int = 0,
    val matchedOffsetSec: Double? = null,
    val mode: SongRecognitionMode,
    val matchedLocalTrackId: String? = null
)

data class SongRecognitionUiState(
    val mode: SongRecognitionMode = SongRecognitionMode.OFFLINE_FINGERPRINT,
    val phase: RecognitionPhase = RecognitionPhase.IDLE,
    val hasMicPermission: Boolean = false,
    val micLevel: Float = 0f,
    val listeningProgress: Float = 0f,
    val indexedTrackCount: Int = 0,
    val isIndexing: Boolean = false,
    val indexProgressText: String? = null,
    val hasAudDApiKey: Boolean = false,
    val maskedAudDApiKey: String = "",
    val result: RecognizedSongResult? = null,
    val playableMatches: List<Track> = emptyList(),
    val isSearchingPlayable: Boolean = false,
    val statusMessage: String? = null
)

/**
 * Redacts API tokens and secrets before any logging or user-facing diagnostics.
 */
object ApiSecretRedactor {
    fun redactApiKey(rawKey: String?): String {
        val trimmed = rawKey?.trim().orEmpty()
        if (trimmed.isEmpty()) return ""
        return when {
            trimmed.length <= 6 -> "***"
            else -> "${trimmed.take(3)}***${trimmed.takeLast(3)}"
        }
    }

    fun redactSecretsInMessage(message: String, secrets: Collection<String>): String {
        var sanitized = message
        for (secret in secrets) {
            val trimmed = secret.trim()
            if (trimmed.length >= 4) {
                sanitized = sanitized.replace(trimmed, redactApiKey(trimmed))
            }
        }
        return sanitized
    }
}

// ==================== 2. Mode A: Pure-Kotlin Constellation Acoustic Fingerprint Index ====================

@Serializable
data class FingerprintedTrackMeta(
    val trackId: String,
    val title: String,
    val artist: String,
    val album: String? = null,
    val artworkUrl: String? = null
)

@Serializable
data class FingerprintLandmark(
    val hash: Long,
    val anchorFrame: Int
)

@Serializable
private data class PersistedFingerprintBucket(
    val hash: Long,
    val trackIndices: List<Int>,
    val anchorFrames: List<Int>
)

@Serializable
private data class PersistedFingerprintDatabase(
    val version: Int = 1,
    val tracks: List<FingerprintedTrackMeta> = emptyList(),
    val buckets: List<PersistedFingerprintBucket> = emptyList()
)

data class FingerprintMatchHit(
    val track: FingerprintedTrackMeta,
    val alignedVotes: Int,
    val rawHashHits: Int,
    val confidencePercent: Int,
    val offsetSec: Double
)

/**
 * Pure-Kotlin Shazam-style spectral-peak constellation acoustic fingerprinter.
 *
 * Works completely offline with zero external dependencies or API keys:
 * 1. Resamples mono PCM to 11,025 Hz.
 * 2. Computes 1024-pt Hann-windowed Radix-2 STFT (hop = 256 frames, ~23.2 ms/frame).
 * 3. Extracts strongest local spectral peak per logarithmic frequency band per frame.
 * 4. Forms combinatorial landmark hashes `(f1, f2, deltaT)` paired with anchor frame `t1`.
 * 5. Matches query snippets via time-offset histogram alignment (`trackAnchor - queryAnchor`).
 */
class AcousticFingerprintIndex {

    companion object {
        const val ANALYSIS_SAMPLE_RATE = 11_025
        const val FFT_SIZE = 1024
        const val HOP_SIZE = 256
        private const val TARGET_TIME_MIN = 2
        private const val TARGET_TIME_MAX = 24
        private const val FAN_OUT_LIMIT = 5
        private const val MAX_BUCKET_POSTINGS = 256

        // 6 sub-bands spanning ~150 Hz .. 4,500 Hz in 1024-pt FFT @ 11,025 Hz (~10.77 Hz/bin)
        private val BAND_RANGES = arrayOf(
            14..28,    // ~150 - 300 Hz
            29..56,    // ~310 - 600 Hz
            57..110,   // ~615 - 1185 Hz
            111..190,  // ~1195 - 2045 Hz
            191..295,  // ~2055 - 3175 Hz
            296..420   // ~3185 - 4520 Hz
        )

        fun packHash(f1: Int, f2: Int, deltaT: Int): Long {
            val a = (f1 and 0x3FF).toLong()
            val b = (f2 and 0x3FF).toLong()
            val dt = (deltaT and 0x3FF).toLong()
            return (a shl 20) or (b shl 10) or dt
        }

        /**
         * Generates deterministic constellation landmark hashes from mono float PCM samples.
         */
        fun extractLandmarks(
            monoSamples: FloatArray,
            sampleRateHz: Int
        ): List<FingerprintLandmark> {
            if (monoSamples.size < 256 || sampleRateHz <= 0) return emptyList()
            val resampled = resampleLinear(monoSamples, sampleRateHz, ANALYSIS_SAMPLE_RATE)
            if (resampled.size < FFT_SIZE) return emptyList()

            val hann = FloatArray(FFT_SIZE) { n ->
                (0.5 * (1.0 - cos(2.0 * PI * n / (FFT_SIZE - 1)))).toFloat()
            }
            val frameCount = ((resampled.size - FFT_SIZE) / HOP_SIZE) + 1
            val real = FloatArray(FFT_SIZE)
            val imag = FloatArray(FFT_SIZE)
            val half = FFT_SIZE / 2

            // Extract up to 6 band peaks per frame above local spectral floor
            data class ConstellationPoint(val frame: Int, val bin: Int)
            val points = ArrayList<ConstellationPoint>(frameCount * 4)
            val mags = FloatArray(half)

            for (frame in 0 until frameCount) {
                val start = frame * HOP_SIZE
                for (i in 0 until FFT_SIZE) {
                    real[i] = resampled[start + i] * hann[i]
                    imag[i] = 0f
                }
                Radix2Fft.fftInPlace(real, imag, inverse = false)

                var frameMagSum = 0.0
                for (b in 14..420) {
                    val m = sqrt(real[b] * real[b] + imag[b] * imag[b])
                    mags[b] = m
                    frameMagSum += m
                }
                val frameMean = (frameMagSum / (420 - 14 + 1)).toFloat()
                val threshold = max(frameMean * 1.45f, 0.02f)

                for (range in BAND_RANGES) {
                    var bestBin = -1
                    var bestMag = threshold
                    for (b in range) {
                        val m = mags[b]
                        if (m > bestMag && m >= mags[b - 1] && m >= mags[b + 1]) {
                            bestMag = m
                            bestBin = b
                        }
                    }
                    if (bestBin >= 0) {
                        points.add(ConstellationPoint(frame, bestBin))
                    }
                }
            }

            if (points.size < 2) return emptyList()

            val landmarks = ArrayList<FingerprintLandmark>(points.size * 3)
            for (i in points.indices) {
                val anchor = points[i]
                var paired = 0
                var j = i + 1
                while (j < points.size && paired < FAN_OUT_LIMIT) {
                    val target = points[j]
                    val dt = target.frame - anchor.frame
                    if (dt > TARGET_TIME_MAX) break
                    if (dt >= TARGET_TIME_MIN) {
                        landmarks.add(
                            FingerprintLandmark(
                                hash = packHash(anchor.bin, target.bin, dt),
                                anchorFrame = anchor.frame
                            )
                        )
                        paired++
                    }
                    j++
                }
            }
            return landmarks
        }

        internal fun resampleLinear(input: FloatArray, srcRate: Int, dstRate: Int): FloatArray {
            if (srcRate == dstRate) return input
            val ratio = srcRate.toDouble() / dstRate.toDouble()
            val outLen = (input.size / ratio).toInt().coerceAtLeast(1)
            val out = FloatArray(outLen)
            val lastIdx = input.lastIndex
            for (i in 0 until outLen) {
                val srcPos = i * ratio
                val idx0 = srcPos.toInt().coerceIn(0, lastIdx)
                val idx1 = min(idx0 + 1, lastIdx)
                val frac = (srcPos - idx0).toFloat()
                out[i] = input[idx0] * (1f - frac) + input[idx1] * frac
            }
            return out
        }
    }

    private data class Posting(val trackIndex: Int, val anchorFrame: Int)

    private val lock = Any()
    private val tracks = mutableListOf<FingerprintedTrackMeta>()
    private val trackIdToIndex = HashMap<String, Int>()
    private val invertedIndex = HashMap<Long, MutableList<Posting>>()
    private val json = Json { ignoreUnknownKeys = true }

    val indexedCount: Int
        get() = synchronized(lock) { tracks.size }

    fun clear() = synchronized(lock) {
        tracks.clear()
        trackIdToIndex.clear()
        invertedIndex.clear()
    }

    /**
     * Indexes a track's mono PCM audio directly (usable on JVM and Android).
     * Returns number of landmarks indexed.
     */
    fun indexTrackPcm(
        meta: FingerprintedTrackMeta,
        monoSamples: FloatArray,
        sampleRateHz: Int
    ): Int {
        val landmarks = extractLandmarks(monoSamples, sampleRateHz)
        if (landmarks.isEmpty()) return 0
        synchronized(lock) {
            val trackIdx = trackIdToIndex[meta.trackId] ?: run {
                val idx = tracks.size
                tracks.add(meta)
                trackIdToIndex[meta.trackId] = idx
                idx
            }
            for (lm in landmarks) {
                val bucket = invertedIndex.getOrPut(lm.hash) { ArrayList(4) }
                if (bucket.size < MAX_BUCKET_POSTINGS) {
                    bucket.add(Posting(trackIdx, lm.anchorFrame))
                }
            }
        }
        return landmarks.size
    }

    /**
     * Decodes a local WAV/audio file on [Dispatchers.IO] and indexes its acoustic landmarks.
     */
    suspend fun indexAudioFile(
        meta: FingerprintedTrackMeta,
        audioFile: File
    ): Int = withContext(Dispatchers.IO) {
        if (!audioFile.exists() || audioFile.length() < 44) return@withContext 0
        val decoded = if (audioFile.extension.equals("wav", ignoreCase = true) ||
            LosslessSpectrogramAnalyzer.looksLikeWav(audioFile)
        ) {
            LosslessSpectrogramAnalyzer.readWavAsMono(audioFile, maxFramesToLoad = 48_000 * 90)
        } else {
            return@withContext 0
        }
        indexTrackPcm(meta, decoded.samples, decoded.sampleRateHz)
    }

    /**
     * Matches a query audio snippet against all indexed tracks via offset-aligned landmark voting.
     */
    fun matchPcm(
        querySamples: FloatArray,
        sampleRateHz: Int,
        minAlignedVotes: Int = 5
    ): FingerprintMatchHit? {
        val queryLandmarks = extractLandmarks(querySamples, sampleRateHz)
        if (queryLandmarks.isEmpty()) return null

        // Map of trackIndex -> (offsetDelta -> voteCount)
        val offsetHistograms = HashMap<Int, HashMap<Int, Int>>()
        val rawHitCounts = HashMap<Int, Int>()

        synchronized(lock) {
            if (tracks.isEmpty()) return null
            for (qlm in queryLandmarks) {
                val postings = invertedIndex[qlm.hash] ?: continue
                for (p in postings) {
                    // Quantize offset to 2-frame buckets (~46 ms) to tolerate minor timing jitter
                    val deltaBucket = (p.anchorFrame - qlm.anchorFrame) / 2
                    val hist = offsetHistograms.getOrPut(p.trackIndex) { HashMap() }
                    hist[deltaBucket] = (hist[deltaBucket] ?: 0) + 1
                    rawHitCounts[p.trackIndex] = (rawHitCounts[p.trackIndex] ?: 0) + 1
                }
            }

            var bestTrackIdx = -1
            var bestAligned = 0
            var bestDeltaBucket = 0
            for ((trackIdx, hist) in offsetHistograms) {
                for ((delta, votes) in hist) {
                    if (votes > bestAligned) {
                        bestAligned = votes
                        bestTrackIdx = trackIdx
                        bestDeltaBucket = delta
                    }
                }
            }

            if (bestTrackIdx < 0 || bestAligned < minAlignedVotes) return null

            val trackMeta = tracks[bestTrackIdx]
            val rawHits = rawHitCounts[bestTrackIdx] ?: bestAligned
            val frameSec = HOP_SIZE.toDouble() / ANALYSIS_SAMPLE_RATE.toDouble()
            val offsetSec = (bestDeltaBucket * 2) * frameSec
            val normalizedRatio = bestAligned.toDouble() / max(10.0, queryLandmarks.size * 0.25)
            val confidence = (normalizedRatio * 100.0).roundToInt().coerceIn(15, 99)

            return FingerprintMatchHit(
                track = trackMeta,
                alignedVotes = bestAligned,
                rawHashHits = rawHits,
                confidencePercent = confidence,
                offsetSec = offsetSec
            )
        }
    }

    suspend fun saveToFile(file: File) = withContext(Dispatchers.IO) {
        val snapshot = synchronized(lock) {
            PersistedFingerprintDatabase(
                version = 1,
                tracks = tracks.toList(),
                buckets = invertedIndex.entries.map { (hash, postings) ->
                    PersistedFingerprintBucket(
                        hash = hash,
                        trackIndices = postings.map { it.trackIndex },
                        anchorFrames = postings.map { it.anchorFrame }
                    )
                }
            )
        }
        file.parentFile?.mkdirs()
        val tmp = File(file.parentFile, "${file.name}.tmp")
        tmp.writeText(json.encodeToString(snapshot))
        if (!tmp.renameTo(file)) {
            file.writeText(tmp.readText())
            tmp.delete()
        }
    }

    suspend fun loadFromFile(file: File) = withContext(Dispatchers.IO) {
        if (!file.exists()) return@withContext
        val db = runCatching {
            json.decodeFromString<PersistedFingerprintDatabase>(file.readText())
        }.getOrNull() ?: return@withContext

        synchronized(lock) {
            tracks.clear()
            trackIdToIndex.clear()
            invertedIndex.clear()
            db.tracks.forEachIndexed { idx, meta ->
                tracks.add(meta)
                trackIdToIndex[meta.trackId] = idx
            }
            for (bucket in db.buckets) {
                val len = min(bucket.trackIndices.size, bucket.anchorFrames.size)
                val list = ArrayList<Posting>(len)
                for (i in 0 until len) {
                    list.add(Posting(bucket.trackIndices[i], bucket.anchorFrames[i]))
                }
                invertedIndex[bucket.hash] = list
            }
        }
    }
}

// ==================== 3. Mode B: Optional AudD Cloud Recognition Client ====================

/**
 * Pure-Kotlin AudD JSON parser + OkHttp multipart client (strictly redacts API key in any error text).
 */
object AudDCloudRecognizer {
    private const val AUDD_ENDPOINT = "https://api.audd.io/"
    private val json = Json { ignoreUnknownKeys = true; isLenient = true }

    private val httpClient: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .connectTimeout(12, TimeUnit.SECONDS)
            .readTimeout(25, TimeUnit.SECONDS)
            .writeTimeout(25, TimeUnit.SECONDS)
            .build()
    }

    /**
     * Uploads a 6-second mic WAV sample to AudD API on [Dispatchers.IO].
     * API token is transmitted only in HTTPS POST body and redacted from any exception messages.
     */
    suspend fun recognizeWavFile(
        wavFile: File,
        apiToken: String
    ): Result<RecognizedSongResult?> = withContext(Dispatchers.IO) {
        val cleanToken = apiToken.trim()
        if (cleanToken.isEmpty()) {
            return@withContext Result.failure(IllegalArgumentException("请先在设置中配置 AudD API Token"))
        }
        if (!wavFile.exists() || wavFile.length() <= 44L) {
            return@withContext Result.failure(IllegalArgumentException("录音样本无效"))
        }

        return@withContext try {
            val body = MultipartBody.Builder()
                .setType(MultipartBody.FORM)
                .addFormDataPart("api_token", cleanToken)
                .addFormDataPart("return", "apple_music,spotify")
                .addFormDataPart(
                    "file",
                    "sample.wav",
                    wavFile.asRequestBody("audio/wav".toMediaType())
                )
                .build()

            val request = Request.Builder()
                .url(AUDD_ENDPOINT)
                .post(body)
                .build()

            httpClient.newCall(request).execute().use { response ->
                val rawBody = response.body?.string().orEmpty()
                if (!response.isSuccessful) {
                    val safeMsg = ApiSecretRedactor.redactSecretsInMessage(
                        "AudD 服务响应异常 (HTTP ${response.code})",
                        listOf(cleanToken)
                    )
                    return@withContext Result.failure(IllegalStateException(safeMsg))
                }
                Result.success(parseAudDResponse(rawBody))
            }
        } catch (c: CancellationException) {
            throw c
        } catch (t: Throwable) {
            val safeMsg = ApiSecretRedactor.redactSecretsInMessage(
                t.message ?: "AudD 网络请求失败",
                listOf(cleanToken)
            )
            Result.failure(IllegalStateException(safeMsg))
        }
    }

    /**
     * Parses AudD JSON payload into a [RecognizedSongResult] (returns null if no match found).
     */
    fun parseAudDResponse(rawJson: String): RecognizedSongResult? {
        val root = runCatching { json.parseToJsonElement(rawJson).jsonObject }.getOrNull() ?: return null
        val status = root["status"]?.jsonPrimitive?.contentOrNull.orEmpty()
        if (status.equals("error", ignoreCase = true)) {
            val errObj = root["error"] as? JsonObject
            val errMsg = errObj?.get("error_message")?.jsonPrimitive?.contentOrNull ?: "AudD API 返回错误"
            throw IllegalStateException(errMsg)
        }
        val resObj = root["result"] as? JsonObject ?: return null
        val title = resObj["title"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
        if (title.isEmpty()) return null
        val artist = resObj["artist"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
        val album = resObj["album"]?.jsonPrimitive?.contentOrNull?.trim()?.ifBlank { null }
        val releaseDate = resObj["release_date"]?.jsonPrimitive?.contentOrNull?.trim()?.ifBlank { null }

        // Extract artwork from apple_music or spotify enrichment if available
        val appleArtwork = ((resObj["apple_music"] as? JsonObject)
            ?.get("artwork") as? JsonObject)
            ?.get("url")?.jsonPrimitive?.contentOrNull
            ?.replace("{w}", "400")
            ?.replace("{h}", "400")

        val spotifyArtwork = (((resObj["spotify"] as? JsonObject)
            ?.get("album") as? JsonObject)
            ?.get("images"))?.let { el ->
            runCatching {
                (el as? kotlinx.serialization.json.JsonArray)
                    ?.firstOrNull()?.jsonObject?.get("url")?.jsonPrimitive?.contentOrNull
            }.getOrNull()
        }

        return RecognizedSongResult(
            title = title,
            artist = artist.ifBlank { "未知歌手" },
            album = album,
            releaseDate = releaseDate,
            artworkUrl = appleArtwork ?: spotifyArtwork,
            confidencePercent = 96,
            mode = SongRecognitionMode.ONLINE_AUDD
        )
    }
}

// ==================== 4. Unified Dual-Mode Song Recognition Service ====================

class SongRecognitionService(
    private val context: Context,
    private val catalogService: CatalogService? = null
) {
    companion object {
        private const val PREFS_NAME = "xinran_song_recognition_private"
        private const val KEY_AUDD_TOKEN = "audd_api_token"
        private const val CAPTURE_SAMPLE_RATE = 16_000
        private const val CAPTURE_DURATION_SEC = 6

        fun hasRecordAudioPermission(context: Context): Boolean =
            ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.RECORD_AUDIO
            ) == PackageManager.PERMISSION_GRANTED
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    private val indexFile = File(context.filesDir, "acoustic_fingerprint_index.json")
    private val fingerprintIndex = AcousticFingerprintIndex()

    private val _uiState = MutableStateFlow(
        SongRecognitionUiState(
            hasMicPermission = hasRecordAudioPermission(context),
            hasAudDApiKey = !loadAudDToken().isNullOrBlank(),
            maskedAudDApiKey = ApiSecretRedactor.redactApiKey(loadAudDToken())
        )
    )
    val uiState: StateFlow<SongRecognitionUiState> = _uiState.asStateFlow()

    private var listenJob: Job? = null
    private var indexJob: Job? = null

    init {
        scope.launch(Dispatchers.IO) {
            fingerprintIndex.loadFromFile(indexFile)
            _uiState.value = _uiState.value.copy(indexedTrackCount = fingerprintIndex.indexedCount)
        }
    }

    fun refreshPermissionState(): Boolean {
        val granted = hasRecordAudioPermission(context)
        _uiState.value = _uiState.value.copy(hasMicPermission = granted)
        return granted
    }

    fun setMode(mode: SongRecognitionMode) {
        if (_uiState.value.phase == RecognitionPhase.LISTENING) {
            stopListening()
        }
        _uiState.value = _uiState.value.copy(
            mode = mode,
            phase = RecognitionPhase.IDLE,
            statusMessage = null
        )
    }

    fun saveAudDApiKey(rawToken: String) {
        val trimmed = rawToken.trim()
        prefs.edit().putString(KEY_AUDD_TOKEN, trimmed).apply()
        _uiState.value = _uiState.value.copy(
            hasAudDApiKey = trimmed.isNotEmpty(),
            maskedAudDApiKey = ApiSecretRedactor.redactApiKey(trimmed),
            statusMessage = if (trimmed.isNotEmpty()) {
                "AudD API Token 已安全保存（${ApiSecretRedactor.redactApiKey(trimmed)}）"
            } else {
                "已清除 AudD API Token"
            }
        )
    }

    fun clearAudDApiKey() {
        saveAudDApiKey("")
    }

    /**
     * Indexes a list of `(Track, File)` pairs into the offline [AcousticFingerprintIndex].
     */
    fun indexLocalTracks(items: List<Pair<Track, File>>) {
        if (items.isEmpty()) {
            _uiState.value = _uiState.value.copy(
                statusMessage = "当前暂无可索引的本地或缓存 WAV 音频文件"
            )
            return
        }
        indexJob?.cancel()
        indexJob = scope.launch(Dispatchers.IO) {
            _uiState.value = _uiState.value.copy(
                isIndexing = true,
                indexProgressText = "正在构建本地声纹索引 (0/${items.size})…"
            )
            var indexed = 0
            items.forEachIndexed { idx, (track, file) ->
                if (!isActive) return@launch
                _uiState.value = _uiState.value.copy(
                    indexProgressText = "正在提取声纹 (${idx + 1}/${items.size})：${track.title}"
                )
                val landmarks = fingerprintIndex.indexAudioFile(
                    meta = FingerprintedTrackMeta(
                        trackId = track.stableKey,
                        title = track.title,
                        artist = track.artist,
                        album = track.album,
                        artworkUrl = track.artworkUrl
                    ),
                    audioFile = file
                )
                if (landmarks > 0) indexed++
            }
            fingerprintIndex.saveToFile(indexFile)
            _uiState.value = _uiState.value.copy(
                isIndexing = false,
                indexProgressText = null,
                indexedTrackCount = fingerprintIndex.indexedCount,
                statusMessage = "本地声纹库已更新：成功索引 $indexed 首，共 ${fingerprintIndex.indexedCount} 首。"
            )
        }
    }

    /**
     * Starts a 6-second microphone capture & recognition run (Offline Fingerprint or Online AudD).
     * Strictly checks `RECORD_AUDIO` permission first and never crashes if denied.
     */
    fun startListening() {
        if (!refreshPermissionState()) {
            _uiState.value = _uiState.value.copy(
                phase = RecognitionPhase.ERROR,
                statusMessage = "需要麦克风权限才能进行听歌识曲，请先授予录音权限。"
            )
            return
        }

        val currentMode = _uiState.value.mode
        if (currentMode == SongRecognitionMode.ONLINE_AUDD && loadAudDToken().isNullOrBlank()) {
            _uiState.value = _uiState.value.copy(
                phase = RecognitionPhase.ERROR,
                statusMessage = "请先在右上角或设置区填入您的 AudD API Token，或切换为免费离线声纹识曲。"
            )
            return
        }
        if (currentMode == SongRecognitionMode.OFFLINE_FINGERPRINT && fingerprintIndex.indexedCount == 0) {
            _uiState.value = _uiState.value.copy(
                phase = RecognitionPhase.ERROR,
                statusMessage = "本地声纹库尚未建立，请先点击「建立本地声纹库」或切换至 AudD 云端模式。"
            )
            return
        }

        val previousJob = listenJob
        stopListening()
        _uiState.value = _uiState.value.copy(
            phase = RecognitionPhase.LISTENING,
            micLevel = 0f,
            listeningProgress = 0f,
            result = null,
            playableMatches = emptyList(),
            statusMessage = "请将手机靠近音源，正在采集 ${CAPTURE_DURATION_SEC} 秒声音片段…"
        )

        val newJob = scope.launch(Dispatchers.IO, start = CoroutineStart.LAZY) {
            previousJob?.cancelAndJoin()
            executeCaptureAndRecognize(currentMode)
        }
        listenJob = newJob
        newJob.start()
    }

    fun stopListening() {
        listenJob?.cancel()
        if (_uiState.value.phase == RecognitionPhase.LISTENING || _uiState.value.phase == RecognitionPhase.MATCHING) {
            _uiState.value = _uiState.value.copy(
                phase = RecognitionPhase.IDLE,
                micLevel = 0f,
                listeningProgress = 0f
            )
        }
    }

    fun release() {
        stopListening()
        indexJob?.cancel()
        scope.cancel()
    }

    private fun loadAudDToken(): String? =
        prefs.getString(KEY_AUDD_TOKEN, null)?.trim()?.ifBlank { null }

    @SuppressLint("MissingPermission")
    private suspend fun executeCaptureAndRecognize(mode: SongRecognitionMode) {
        if (!hasRecordAudioPermission(context)) {
            _uiState.value = _uiState.value.copy(
                hasMicPermission = false,
                phase = RecognitionPhase.ERROR,
                statusMessage = "未获得麦克风权限"
            )
            return
        }

        val totalTargetSamples = CAPTURE_SAMPLE_RATE * CAPTURE_DURATION_SEC
        val minBuf = AudioRecord.getMinBufferSize(
            CAPTURE_SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        )
        if (minBuf <= 0) {
            _uiState.value = _uiState.value.copy(
                phase = RecognitionPhase.ERROR,
                statusMessage = "当前设备无法打开 16kHz 麦克风采集"
            )
            return
        }

        val captured = ShortArray(totalTargetSamples)
        var capturedCount = 0
        var recorder: AudioRecord? = null

        try {
            recorder = AudioRecord(
                MediaRecorder.AudioSource.MIC,
                CAPTURE_SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                max(minBuf * 2, 4096)
            )
            if (recorder.state != AudioRecord.STATE_INITIALIZED) {
                _uiState.value = _uiState.value.copy(
                    phase = RecognitionPhase.ERROR,
                    statusMessage = "麦克风初始化失败，可能正被其他应用占用"
                )
                return
            }

            recorder.startRecording()
            val chunk = ShortArray(1024)
            while (coroutineContext.isActive && capturedCount < totalTargetSamples) {
                val read = recorder.read(chunk, 0, min(chunk.size, totalTargetSamples - capturedCount))
                if (read <= 0) continue
                System.arraycopy(chunk, 0, captured, capturedCount, read)
                capturedCount += read

                var sumSq = 0.0
                for (i in 0 until read) {
                    val v = chunk[i] / 32768.0
                    sumSq += v * v
                }
                val rms = sqrt(sumSq / read.toDouble())
                val db = (20.0 * log10(max(rms, 1e-4))).toFloat().coerceIn(-60f, 0f)
                val level = ((db + 54f) / 54f).coerceIn(0f, 1f)
                val progress = (capturedCount.toFloat() / totalTargetSamples.toFloat()).coerceIn(0f, 1f)

                _uiState.value = _uiState.value.copy(
                    micLevel = level,
                    listeningProgress = progress
                )
            }
        } catch (c: CancellationException) {
            throw c
        } catch (t: Throwable) {
            _uiState.value = _uiState.value.copy(
                phase = RecognitionPhase.ERROR,
                micLevel = 0f,
                statusMessage = "录音采集失败：${t.message ?: "请重试"}"
            )
            return
        } finally {
            runCatching { recorder?.stop() }
            runCatching { recorder?.release() }
        }

        if (capturedCount < CAPTURE_SAMPLE_RATE * 2) {
            _uiState.value = _uiState.value.copy(
                phase = RecognitionPhase.NO_MATCH,
                micLevel = 0f,
                statusMessage = "采集声音过短，请靠近音源重试。"
            )
            return
        }

        _uiState.value = _uiState.value.copy(
            phase = RecognitionPhase.MATCHING,
            micLevel = 0f,
            listeningProgress = 1f,
            statusMessage = if (mode == SongRecognitionMode.OFFLINE_FINGERPRINT) {
                "正在离线匹配本地声纹星座…"
            } else {
                "正在上传 6 秒音频片段至 AudD 云端识别…"
            }
        )

        val finalShort = if (capturedCount == captured.size) captured else captured.copyOf(capturedCount)
        val recognized: RecognizedSongResult? = when (mode) {
            SongRecognitionMode.OFFLINE_FINGERPRINT -> {
                val floatSamples = FloatArray(finalShort.size) { finalShort[it] / 32768f }
                val hit = fingerprintIndex.matchPcm(floatSamples, CAPTURE_SAMPLE_RATE)
                hit?.let {
                    RecognizedSongResult(
                        title = it.track.title,
                        artist = it.track.artist,
                        album = it.track.album,
                        artworkUrl = it.track.artworkUrl,
                        confidencePercent = it.confidencePercent,
                        matchedOffsetSec = it.offsetSec,
                        mode = SongRecognitionMode.OFFLINE_FINGERPRINT,
                        matchedLocalTrackId = it.track.trackId
                    )
                }
            }

            SongRecognitionMode.ONLINE_AUDD -> {
                val token = loadAudDToken().orEmpty()
                val tmpWav = File(context.cacheDir, "audd_sample_${System.currentTimeMillis()}.wav")
                try {
                    AudioClipExporter.writePcm16Wav(tmpWav, finalShort, CAPTURE_SAMPLE_RATE, 1)
                    val res = AudDCloudRecognizer.recognizeWavFile(tmpWav, token)
                    res.getOrElse { err ->
                        _uiState.value = _uiState.value.copy(
                            phase = RecognitionPhase.ERROR,
                            statusMessage = ApiSecretRedactor.redactSecretsInMessage(
                                err.message ?: "AudD 识曲失败",
                                listOf(token)
                            )
                        )
                        return
                    }
                } finally {
                    runCatching { tmpWav.delete() }
                }
            }
        }

        if (recognized == null) {
            _uiState.value = _uiState.value.copy(
                phase = RecognitionPhase.NO_MATCH,
                statusMessage = "暂未识别到匹配歌曲，请靠近播放设备再试一次。"
            )
            return
        }

        _uiState.value = _uiState.value.copy(
            phase = RecognitionPhase.MATCHED,
            result = recognized,
            isSearchingPlayable = catalogService != null,
            statusMessage = "识别成功：${recognized.title} - ${recognized.artist}"
        )

        // Automatically resolve playable tracks via CatalogService if provided
        val catalog = catalogService
        if (catalog != null) {
            val query = "${recognized.title} ${recognized.artist}".trim()
            val hits = runCatching { catalog.searchAll(query) }.getOrDefault(emptyList())
            _uiState.value = _uiState.value.copy(
                playableMatches = hits.take(8),
                isSearchingPlayable = false
            )
        }
    }
}
