package com.hjz101.music.audiocraft

import android.Manifest
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.Key
import androidx.compose.material.icons.filled.LibraryMusic
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import com.hjz101.music.dsp.DspBottomSheetShell
import com.hjz101.music.dsp.DspPillChip
import com.hjz101.music.model.Track
import com.hjz101.music.ui.theme.LocalXinranColors
import java.io.File

@Composable
fun SongRecognitionSheet(
    service: SongRecognitionService,
    indexableLocalTracks: List<Pair<Track, File>> = emptyList(),
    onPlayTracks: (List<Track>) -> Unit = {},
    onSearchQuery: (String) -> Unit = {},
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val state by service.uiState.collectAsState()
    var showApiKeyPanel by remember { mutableStateOf(false) }
    var apiKeyDraft by remember { mutableStateOf("") }

    val permissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission()
    ) { granted ->
        service.refreshPermissionState()
        if (granted) {
            service.startListening()
        }
    }

    DisposableEffect(Unit) {
        onDispose {
            service.stopListening()
        }
    }

    fun triggerListenOrStop() {
        if (state.phase == RecognitionPhase.LISTENING || state.phase == RecognitionPhase.MATCHING) {
            service.stopListening()
            return
        }
        if (service.refreshPermissionState()) {
            service.startListening()
        } else {
            permissionLauncher.launch(Manifest.permission.RECORD_AUDIO)
        }
    }

    DspBottomSheetShell(
        title = "听歌识曲",
        subtitle = "离线本地声纹星座匹配 · 可选 AudD 云端识曲",
        heightFraction = 0.88f,
        onDismiss = onDismiss
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState()),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            // Dual-mode selector
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                SongRecognitionMode.entries.forEach { mode ->
                    DspPillChip(
                        label = mode.displayName,
                        selected = state.mode == mode,
                        onClick = { service.setMode(mode) }
                    )
                }
            }

            // Pulsing Radar Scanner Orb
            PulsingRadarScannerOrb(
                isListening = state.phase == RecognitionPhase.LISTENING,
                isMatching = state.phase == RecognitionPhase.MATCHING,
                micLevel = state.micLevel,
                accentPrimary = colors.accentPrimary,
                accentSecondary = colors.accentSecondary,
                onClick = { triggerListenOrStop() }
            )

            // Status Headline & Progress
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(4.dp)
            ) {
                Text(
                    text = when (state.phase) {
                        RecognitionPhase.IDLE -> "轻点雷达开始识曲"
                        RecognitionPhase.LISTENING -> "正在聆听周围音乐…"
                        RecognitionPhase.MATCHING -> "正在比对声纹特征…"
                        RecognitionPhase.MATCHED -> "识别成功"
                        RecognitionPhase.NO_MATCH -> "暂未识别到匹配曲目"
                        RecognitionPhase.ERROR -> "识曲未就绪"
                    },
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.Bold,
                    color = colors.textPrimary
                )
                Text(
                    text = state.statusMessage ?: state.mode.subtitle,
                    style = MaterialTheme.typography.bodySmall,
                    color = if (state.phase == RecognitionPhase.ERROR) Color(0xFFF43F5E) else colors.textSecondary,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.padding(horizontal = 12.dp)
                )
            }

            if (state.phase == RecognitionPhase.LISTENING) {
                LinearProgressIndicator(
                    progress = { state.listeningProgress.coerceIn(0f, 1f) },
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 24.dp)
                )
            }

            // Matched Result Card
            val hit = state.result
            if (hit != null) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(18.dp))
                        .background(colors.accentPrimary.copy(alpha = 0.12f))
                        .border(0.9.dp, colors.accentPrimary.copy(alpha = 0.38f), RoundedCornerShape(18.dp))
                        .padding(14.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Box(
                            modifier = Modifier
                                .size(54.dp)
                                .clip(RoundedCornerShape(12.dp))
                                .background(colors.accentPrimary.copy(alpha = 0.2f)),
                            contentAlignment = Alignment.Center
                        ) {
                            if (!hit.artworkUrl.isNullOrBlank()) {
                                AsyncImage(
                                    model = hit.artworkUrl,
                                    contentDescription = hit.title,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier.fillMaxSize()
                                )
                            } else {
                                Icon(Icons.Default.MusicNote, contentDescription = null, tint = colors.accentPrimary)
                            }
                        }
                        Spacer(Modifier.width(12.dp))
                        Column(Modifier.weight(1f)) {
                            Text(
                                text = hit.title,
                                style = MaterialTheme.typography.titleMedium,
                                fontWeight = FontWeight.Bold,
                                color = colors.textPrimary,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                            Text(
                                text = listOfNotNull(hit.artist, hit.album).joinToString(" · "),
                                style = MaterialTheme.typography.bodySmall,
                                color = colors.textSecondary,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                            Text(
                                text = "${hit.mode.displayName} · 置信度 ${hit.confidencePercent}%",
                                style = MaterialTheme.typography.labelSmall,
                                color = colors.accentSecondary
                            )
                        }
                    }

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        if (state.playableMatches.isNotEmpty()) {
                            Button(
                                onClick = {
                                    onPlayTracks(state.playableMatches)
                                    onDismiss()
                                },
                                modifier = Modifier.weight(1f)
                            ) {
                                Icon(Icons.Default.PlayArrow, contentDescription = null, modifier = Modifier.size(18.dp))
                                Spacer(Modifier.width(4.dp))
                                Text("立即播放")
                            }
                        } else if (state.isSearchingPlayable) {
                            Row(
                                modifier = Modifier.weight(1f),
                                horizontalArrangement = Arrangement.Center,
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp)
                                Spacer(Modifier.width(6.dp))
                                Text("匹配可播音源…", style = MaterialTheme.typography.labelMedium, color = colors.textSecondary)
                            }
                        }
                        OutlinedButton(
                            onClick = {
                                onSearchQuery("${hit.title} ${hit.artist}".trim())
                                onDismiss()
                            },
                            modifier = Modifier.weight(1f)
                        ) {
                            Icon(Icons.Default.Search, contentDescription = null, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(4.dp))
                            Text("全网搜索")
                        }
                    }
                }
            }

            // Mode-specific Configuration Card
            if (state.mode == SongRecognitionMode.OFFLINE_FINGERPRINT) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(16.dp))
                        .background(colors.surfacePill)
                        .border(0.8.dp, colors.borderHairline, RoundedCornerShape(16.dp))
                        .padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Default.LibraryMusic, contentDescription = null, tint = colors.accentPrimary, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text(
                            text = "本地离线声纹库：已索引 ${state.indexedTrackCount} 首曲目",
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.SemiBold,
                            color = colors.textPrimary
                        )
                    }
                    if (!state.indexProgressText.isNullOrBlank()) {
                        Text(
                            text = state.indexProgressText!!,
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.accentPrimary
                        )
                    }
                    OutlinedButton(
                        onClick = { service.indexLocalTracks(indexableLocalTracks) },
                        enabled = !state.isIndexing,
                        modifier = Modifier.fillMaxWidth()
                    ) {
                        Text(
                            if (state.isIndexing) "正在提取声纹…"
                            else "建立 / 更新本地声纹库（可索引 ${indexableLocalTracks.size} 首）"
                        )
                    }
                }
            } else {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(16.dp))
                        .background(colors.surfacePill)
                        .border(0.8.dp, colors.borderHairline, RoundedCornerShape(16.dp))
                        .padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { showApiKeyPanel = !showApiKeyPanel },
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Icon(Icons.Default.Key, contentDescription = null, tint = colors.accentPrimary, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Column(Modifier.weight(1f)) {
                            Text(
                                text = "AudD API Token 设置",
                                style = MaterialTheme.typography.bodyMedium,
                                fontWeight = FontWeight.SemiBold,
                                color = colors.textPrimary
                            )
                            Text(
                                text = if (state.hasAudDApiKey) {
                                    "已配置密钥：${state.maskedAudDApiKey}（仅存本地私有目录，日志自动脱敏）"
                                } else {
                                    "点击填写个人 AudD API Token"
                                },
                                style = MaterialTheme.typography.labelSmall,
                                color = colors.textSecondary
                            )
                        }
                    }

                    if (showApiKeyPanel || !state.hasAudDApiKey) {
                        OutlinedTextField(
                            value = apiKeyDraft,
                            onValueChange = { apiKeyDraft = it },
                            label = { Text("AudD API Token") },
                            placeholder = { Text("输入 api.audd.io 密钥") },
                            visualTransformation = PasswordVisualTransformation(),
                            singleLine = true,
                            modifier = Modifier.fillMaxWidth()
                        )
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp)
                        ) {
                            Button(
                                onClick = {
                                    service.saveAudDApiKey(apiKeyDraft)
                                    apiKeyDraft = ""
                                    showApiKeyPanel = false
                                },
                                enabled = apiKeyDraft.isNotBlank(),
                                modifier = Modifier.weight(1f)
                            ) {
                                Text("保存密钥")
                            }
                            if (state.hasAudDApiKey) {
                                OutlinedButton(
                                    onClick = {
                                        service.clearAudDApiKey()
                                        apiKeyDraft = ""
                                    }
                                ) {
                                    Text("清除")
                                }
                            }
                        }
                    }
                }
            }
            Spacer(Modifier.height(10.dp))
        }
    }
}

@Composable
private fun PulsingRadarScannerOrb(
    isListening: Boolean,
    isMatching: Boolean,
    micLevel: Float,
    accentPrimary: Color,
    accentSecondary: Color,
    onClick: () -> Unit
) {
    val infiniteTransition = rememberInfiniteTransition(label = "radar_pulse")
    val pulsePhase by infiniteTransition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 1800, easing = LinearEasing),
            repeatMode = RepeatMode.Restart
        ),
        label = "radar_ring_phase"
    )

    Box(
        modifier = Modifier
            .size(196.dp)
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center
    ) {
        Canvas(modifier = Modifier.fillMaxSize()) {
            val center = Offset(size.width / 2f, size.height / 2f)
            val baseRadius = size.minDimension * 0.27f
            val maxRadius = size.minDimension * 0.48f

            if (isListening || isMatching) {
                for (i in 0 until 3) {
                    val p = (pulsePhase + i / 3f) % 1f
                    val boost = micLevel * 18f
                    val radius = baseRadius + (maxRadius - baseRadius) * p + boost * (1f - p)
                    val alpha = (1f - p) * 0.55f
                    drawCircle(
                        color = if (i % 2 == 0) accentPrimary.copy(alpha = alpha) else accentSecondary.copy(alpha = alpha),
                        radius = radius,
                        center = center,
                        style = Stroke(width = 3f)
                    )
                }
            } else {
                drawCircle(
                    color = accentPrimary.copy(alpha = 0.18f),
                    radius = baseRadius * 1.28f,
                    center = center,
                    style = Stroke(width = 2f)
                )
            }
        }

        Box(
            modifier = Modifier
                .size(104.dp)
                .clip(CircleShape)
                .background(
                    Brush.linearGradient(
                        listOf(accentPrimary, accentSecondary)
                    )
                ),
            contentAlignment = Alignment.Center
        ) {
            if (isMatching) {
                CircularProgressIndicator(
                    color = Color.White,
                    strokeWidth = 3.dp,
                    modifier = Modifier.size(36.dp)
                )
            } else {
                Icon(
                    imageVector = if (isListening) Icons.Default.GraphicEq else Icons.Default.Mic,
                    contentDescription = if (isListening) "停止识曲" else "开始识曲",
                    tint = Color.White,
                    modifier = Modifier.size(42.dp)
                )
            }
        }
    }
}
