package com.hjz101.music.dsp

import android.content.Context
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File

@Serializable
enum class AudioRouteType(val displayName: String, val priority: Int) {
    USB_DAC("USB DAC / 外置解码器", 100),
    BLUETOOTH_A2DP("蓝牙音频 (A2DP / LE)", 80),
    WIRED_HEADSET("有线耳机 / 3.5mm", 70),
    HDMI_LINE_OUT("线路 / HDMI 输出", 50),
    BUILT_IN_SPEAKER("本机扬声器", 10),
    UNKNOWN("默认音频输出", 0);

    companion object {
        fun fromAndroidDeviceType(deviceType: Int): AudioRouteType = when (deviceType) {
            AudioDeviceInfo.TYPE_USB_DEVICE,
            AudioDeviceInfo.TYPE_USB_HEADSET,
            AudioDeviceInfo.TYPE_USB_ACCESSORY -> USB_DAC

            AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
            AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
            AudioDeviceInfo.TYPE_BLE_HEADSET,
            AudioDeviceInfo.TYPE_BLE_SPEAKER,
            AudioDeviceInfo.TYPE_HEARING_AID -> BLUETOOTH_A2DP

            AudioDeviceInfo.TYPE_WIRED_HEADSET,
            AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> WIRED_HEADSET

            AudioDeviceInfo.TYPE_LINE_ANALOG,
            AudioDeviceInfo.TYPE_LINE_DIGITAL,
            AudioDeviceInfo.TYPE_HDMI,
            AudioDeviceInfo.TYPE_HDMI_ARC,
            AudioDeviceInfo.TYPE_AUX_LINE -> HDMI_LINE_OUT

            AudioDeviceInfo.TYPE_BUILTIN_SPEAKER,
            AudioDeviceInfo.TYPE_BUILTIN_EARPIECE -> BUILT_IN_SPEAKER

            else -> UNKNOWN
        }
    }
}

@Serializable
data class AudioOutputRoute(
    val routeType: AudioRouteType,
    val deviceName: String = routeType.displayName,
    val deviceKey: String = routeType.name
) {
    val canonicalKey: String
        get() = "${routeType.name}::${deviceKey.trim().lowercase().ifEmpty { routeType.name.lowercase() }}"
}

@Serializable
data class DeviceAudioProfile(
    val routeKey: String,
    val routeType: AudioRouteType,
    val displayName: String,
    val dspConfig: DspConfig = DspConfig(),
    val replayGainMode: ReplayGainMode = ReplayGainMode.TRACK,
    val targetLufs: Double = LoudnessSettings.DEFAULT_TARGET_LUFS,
    val updatedAtMs: Long = System.currentTimeMillis()
)

@Serializable
private data class DeviceProfileStorePayload(
    val autoSwitchEnabled: Boolean = true,
    val profiles: Map<String, DeviceAudioProfile> = emptyMap()
)

/**
 * Per-output-device EQ/DSP profile store keyed by AudioDeviceInfo route type & device identity
 * (Bluetooth A2DP, Wired Headset, USB DAC, Built-in Speaker).
 */
class DeviceAudioProfileStore(storageDir: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true }
    private val file = File(storageDir, "device_audio_profiles.json")
    private val lock = Any()

    private val _profiles = MutableStateFlow<List<DeviceAudioProfile>>(emptyList())
    val profiles: StateFlow<List<DeviceAudioProfile>> = _profiles.asStateFlow()

    private val _autoSwitchEnabled = MutableStateFlow(true)
    val autoSwitchEnabled: StateFlow<Boolean> = _autoSwitchEnabled.asStateFlow()

    private val profileMap = LinkedHashMap<String, DeviceAudioProfile>()

    init {
        storageDir.mkdirs()
        if (file.exists()) {
            runCatching {
                val payload = json.decodeFromString<DeviceProfileStorePayload>(file.readText())
                _autoSwitchEnabled.value = payload.autoSwitchEnabled
                profileMap.putAll(payload.profiles)
                publishLocked()
            }
        }
    }

    fun setAutoSwitchEnabled(enabled: Boolean) {
        synchronized(lock) {
            _autoSwitchEnabled.value = enabled
            persistLocked()
        }
    }

    fun saveProfile(
        route: AudioOutputRoute,
        dspConfig: DspConfig,
        replayGainMode: ReplayGainMode = ReplayGainMode.TRACK,
        targetLufs: Double = LoudnessSettings.DEFAULT_TARGET_LUFS
    ): DeviceAudioProfile {
        val profile = DeviceAudioProfile(
            routeKey = route.canonicalKey,
            routeType = route.routeType,
            displayName = route.deviceName.ifBlank { route.routeType.displayName },
            dspConfig = dspConfig,
            replayGainMode = replayGainMode,
            targetLufs = targetLufs.coerceIn(LoudnessSettings.MIN_TARGET_LUFS, LoudnessSettings.MAX_TARGET_LUFS),
            updatedAtMs = System.currentTimeMillis()
        )
        synchronized(lock) {
            profileMap[profile.routeKey] = profile
            publishLocked()
            persistLocked()
        }
        return profile
    }

    /**
     * Looks up a saved profile first by exact routeKey (routeType + device name/id),
     * falling back to any saved profile matching the same [AudioRouteType].
     */
    fun findProfile(route: AudioOutputRoute): DeviceAudioProfile? = synchronized(lock) {
        profileMap[route.canonicalKey]
            ?: profileMap.values.firstOrNull { it.routeType == route.routeType }
    }

    fun findByRouteType(routeType: AudioRouteType): DeviceAudioProfile? = synchronized(lock) {
        profileMap.values.firstOrNull { it.routeType == routeType }
    }

    fun deleteProfile(routeKey: String) {
        synchronized(lock) {
            if (profileMap.remove(routeKey) != null) {
                publishLocked()
                persistLocked()
            }
        }
    }

    private fun publishLocked() {
        _profiles.value = profileMap.values.sortedByDescending { it.updatedAtMs }
    }

    private fun persistLocked() {
        val payload = DeviceProfileStorePayload(
            autoSwitchEnabled = _autoSwitchEnabled.value,
            profiles = profileMap.toMap()
        )
        runCatching { file.writeText(json.encodeToString(payload)) }
    }
}

/**
 * Monitors Android AudioManager output devices and automatically applies saved
 * per-device EQ/DSP profiles into [XinranAudioProcessor] when the route changes.
 */
class AudioDeviceAutoSwitchHelper(
    private val context: Context,
    private val profileStore: DeviceAudioProfileStore,
    private val audioProcessor: XinranAudioProcessor,
    private val onProfileApplied: (AudioOutputRoute, DeviceAudioProfile?) -> Unit = { _, _ -> }
) {
    private val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager

    private val _activeRoute = MutableStateFlow(AudioOutputRoute(AudioRouteType.BUILT_IN_SPEAKER))
    val activeRoute: StateFlow<AudioOutputRoute> = _activeRoute.asStateFlow()

    private val _lastAppliedProfile = MutableStateFlow<DeviceAudioProfile?>(null)
    val lastAppliedProfile: StateFlow<DeviceAudioProfile?> = _lastAppliedProfile.asStateFlow()

    private var registered = false

    private val callback = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>?) {
            refreshActiveRouteAndApply()
        }

        override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) {
            refreshActiveRouteAndApply()
        }
    }

    fun startMonitoring() {
        refreshActiveRouteAndApply()
        if (!registered && audioManager != null) {
            audioManager.registerAudioDeviceCallback(callback, Handler(Looper.getMainLooper()))
            registered = true
        }
    }

    fun stopMonitoring() {
        val mgr = audioManager
        if (registered && mgr != null) {
            runCatching { mgr.unregisterAudioDeviceCallback(callback) }
            registered = false
        }
    }

    fun detectCurrentOutputRoute(): AudioOutputRoute {
        val devices = audioManager?.getDevices(AudioManager.GET_DEVICES_OUTPUTS).orEmpty()
        if (devices.isEmpty()) {
            return AudioOutputRoute(AudioRouteType.BUILT_IN_SPEAKER)
        }
        val best = devices
            .map { info ->
                val routeType = AudioRouteType.fromAndroidDeviceType(info.type)
                val name = info.productName?.toString()?.trim().orEmpty().ifBlank { routeType.displayName }
                val addr = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.address.orEmpty() else ""
                val key = addr.ifBlank { name }
                routeType to AudioOutputRoute(routeType = routeType, deviceName = name, deviceKey = key)
            }
            .maxByOrNull { it.first.priority }
            ?.second
        return best ?: AudioOutputRoute(AudioRouteType.BUILT_IN_SPEAKER)
    }

    fun applyProfileForRoute(route: AudioOutputRoute): DeviceAudioProfile? {
        _activeRoute.value = route
        if (!profileStore.autoSwitchEnabled.value) {
            onProfileApplied(route, null)
            return null
        }
        val matched = profileStore.findProfile(route)
        _lastAppliedProfile.value = matched
        if (matched != null) {
            audioProcessor.updateConfig { current -> mergeDeviceProfile(current, matched.dspConfig) }
        }
        onProfileApplied(route, matched)
        return matched
    }

    fun refreshActiveRouteAndApply() {
        applyProfileForRoute(detectCurrentOutputRoute())
    }

    companion object {
        /**
         * Merges only device-specific EQ, AutoEQ, Crossfeed, balance, mono, preamp, limiter, and
         * convolver fields onto [current], preserving live per-track ReplayGain, silence trimmer,
         * and spatial head-tracking settings.
         */
        fun mergeDeviceProfile(current: DspConfig, profileConfig: DspConfig): DspConfig =
            current.copy(
                enabled = current.enabled || profileConfig.enabled,
                eqEnabled = profileConfig.eqEnabled,
                eqPreset = profileConfig.eqPreset,
                bands = profileConfig.bands,
                autoEqProfile = profileConfig.autoEqProfile,
                crossfeedPreset = profileConfig.crossfeedPreset,
                channelBalance = profileConfig.channelBalance,
                monoDownmix = profileConfig.monoDownmix,
                preampDb = profileConfig.preampDb,
                softLimiterEnabled = profileConfig.softLimiterEnabled,
                convolverPreset = profileConfig.convolverPreset,
                convolverWetMix = profileConfig.convolverWetMix,
                customIrPath = profileConfig.customIrPath
            )
    }
}
