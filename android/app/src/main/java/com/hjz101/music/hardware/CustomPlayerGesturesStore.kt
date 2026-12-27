package com.hjz101.music.hardware

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File

@Serializable
enum class PlayerGestureTrigger(val displayName: String, val subtitle: String) {
    COVER_DOUBLE_TAP("封面双击", "轻点专辑封面两下"),
    COVER_LONG_PRESS("封面长按", "按住专辑封面 0.5 秒"),
    LEFT_EDGE_SWIPE("左侧边缘滑动", "从屏幕左缘向内轻扫"),
    RIGHT_EDGE_SWIPE("右侧边缘滑动", "从屏幕右缘向内轻扫"),
    SWIPE_UP("向上滑动", "播放页主体上滑"),
    SWIPE_DOWN("向下滑动", "播放页主体下滑"),
    TWO_FINGER_TAP("双指轻触", "播放页任意位置双指点击")
}

@Serializable
enum class PlayerGestureAction(val displayName: String) {
    NONE("无操作"),
    PLAY_PAUSE("播放 / 暂停"),
    NEXT_TRACK("下一首"),
    PREVIOUS_TRACK("上一首"),
    TOGGLE_FAVORITE("收藏 / 取消收藏"),
    SEEK_FORWARD_15S("快进 15 秒"),
    SEEK_BACKWARD_15S("快退 15 秒"),
    OPEN_LYRICS("切换全屏歌词"),
    OPEN_QUEUE("打开播放队列"),
    SHOW_EQUALIZER("打开均衡器 / DSP"),
    TOGGLE_BEDSIDE_CLOCK("进入床头黑胶时钟")
}

@Serializable
data class CustomPlayerGesturesConfig(
    val bindings: Map<PlayerGestureTrigger, PlayerGestureAction> = defaultBindings()
) {
    fun actionFor(trigger: PlayerGestureTrigger): PlayerGestureAction =
        bindings[trigger] ?: defaultBindings()[trigger] ?: PlayerGestureAction.NONE

    companion object {
        fun defaultBindings(): Map<PlayerGestureTrigger, PlayerGestureAction> = mapOf(
            PlayerGestureTrigger.COVER_DOUBLE_TAP to PlayerGestureAction.TOGGLE_FAVORITE,
            PlayerGestureTrigger.COVER_LONG_PRESS to PlayerGestureAction.TOGGLE_BEDSIDE_CLOCK,
            PlayerGestureTrigger.LEFT_EDGE_SWIPE to PlayerGestureAction.PREVIOUS_TRACK,
            PlayerGestureTrigger.RIGHT_EDGE_SWIPE to PlayerGestureAction.NEXT_TRACK,
            PlayerGestureTrigger.SWIPE_UP to PlayerGestureAction.OPEN_QUEUE,
            PlayerGestureTrigger.SWIPE_DOWN to PlayerGestureAction.NONE,
            PlayerGestureTrigger.TWO_FINGER_TAP to PlayerGestureAction.PLAY_PAUSE
        )
    }
}

class CustomPlayerGesturesStore(storageDir: File) {
    private val json = Json { ignoreUnknownKeys = true; prettyPrint = true; encodeDefaults = true }
    private val file = File(storageDir, "custom_player_gestures.json")

    private val _config = MutableStateFlow(CustomPlayerGesturesConfig())
    val config: StateFlow<CustomPlayerGesturesConfig> = _config.asStateFlow()

    init {
        storageDir.mkdirs()
        if (file.exists()) {
            runCatching { _config.value = json.decodeFromString(file.readText()) }
        }
    }

    fun setAction(trigger: PlayerGestureTrigger, action: PlayerGestureAction) {
        val next = _config.value.copy(bindings = _config.value.bindings + (trigger to action))
        _config.value = next
        persist(next)
    }

    fun resetDefaults() {
        val next = CustomPlayerGesturesConfig()
        _config.value = next
        persist(next)
    }

    private fun persist(cfg: CustomPlayerGesturesConfig) {
        runCatching {
            val tmp = File(file.parentFile, "${file.name}.tmp")
            tmp.writeText(json.encodeToString(cfg))
            if (!tmp.renameTo(file)) {
                file.writeText(tmp.readText())
                tmp.delete()
            }
        }
    }
}
