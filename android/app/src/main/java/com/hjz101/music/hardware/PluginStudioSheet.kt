package com.hjz101.music.hardware

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.Button
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Tab
import androidx.compose.material3.TabRow
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.hjz101.music.model.PluginProtocolKind
import com.hjz101.music.ui.theme.LocalXinranColors
import kotlinx.coroutines.launch

/**
 * Built-in JS Plugin Studio IDE:
 * - Multi-protocol starter templates (MusicFree / LX / QT / CR3)
 * - Live protocol & QuickJS syntax validator
 * - Live QuickJS step test runner
 * - Redacted HTTP Trace Inspector with cURL snippet export
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun PluginStudioSheet(
    studioService: PluginStudioService,
    onInstallValidatedScript: ((name: String, code: String) -> Unit)? = null,
    onNotify: (String) -> Unit,
    onDismiss: () -> Unit
) {
    val colors = LocalXinranColors.current
    val scope = rememberCoroutineScope()

    var activeTab by remember { mutableIntStateOf(0) } // 0: Editor, 1: Diagnostics & Test, 2: HTTP Traces
    var code by remember { mutableStateOf(PluginStudioService.starterTemplate(PluginProtocolKind.MUSICFREE)) }
    var testQuery by remember { mutableStateOf("晴天") }
    var report by remember { mutableStateOf<PluginValidationReport?>(null) }
    var stepResult by remember { mutableStateOf<PluginStudioStepResult?>(null) }
    var running by remember { mutableStateOf(false) }

    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp),
            shape = RoundedCornerShape(26.dp),
            color = MaterialTheme.colorScheme.surface
        ) {
            Column(Modifier.padding(16.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        "Plugin Studio · 内置 JS 音源工坊",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.Bold,
                        color = colors.textPrimary,
                        modifier = Modifier.weight(1f)
                    )
                    IconButton(onClick = onDismiss) {
                        Icon(Icons.Default.Close, "关闭", tint = colors.textSecondary)
                    }
                }

                TabRow(selectedTabIndex = activeTab) {
                    Tab(selected = activeTab == 0, onClick = { activeTab = 0 }, text = { Text("编辑器") })
                    Tab(selected = activeTab == 1, onClick = { activeTab = 1 }, text = { Text("校验与实测") })
                    Tab(
                        selected = activeTab == 2,
                        onClick = { activeTab = 2 },
                        text = { Text("HTTP 抓包 (${stepResult?.traces?.size ?: 0})") }
                    )
                }

                Spacer(Modifier.height(10.dp))

                Column(
                    modifier = Modifier
                        .heightIn(max = 520.dp)
                        .verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    when (activeTab) {
                        0 -> {
                            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                PluginProtocolKind.entries.forEach { proto ->
                                    FilterChip(
                                        selected = false,
                                        onClick = {
                                            code = PluginStudioService.starterTemplate(proto)
                                            onNotify("已加载 ${proto.name} 模板")
                                        },
                                        label = { Text("${proto.name} 模板") }
                                    )
                                }
                            }
                            OutlinedTextField(
                                value = code,
                                onValueChange = { code = it },
                                label = { Text("插件 JavaScript 源码") },
                                textStyle = TextStyle(fontFamily = FontFamily.Monospace, fontSize = 12.sp),
                                minLines = 12,
                                maxLines = 18,
                                modifier = Modifier.fillMaxWidth()
                            )
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                OutlinedButton(
                                    enabled = !running,
                                    onClick = {
                                        scope.launch {
                                            running = true
                                            report = PluginProtocolValidator.validate(code)
                                            activeTab = 1
                                            running = false
                                        }
                                    },
                                    modifier = Modifier.weight(1f)
                                ) { Text("校验协议") }

                                Button(
                                    enabled = !running,
                                    onClick = {
                                        scope.launch {
                                            running = true
                                            report = PluginProtocolValidator.validate(code)
                                            stepResult = studioService.runLoadAndTestStep(code, query = testQuery)
                                            activeTab = 1
                                            running = false
                                        }
                                    },
                                    modifier = Modifier.weight(1f)
                                ) { Text("QuickJS 实测") }
                            }
                        }

                        1 -> {
                            OutlinedTextField(
                                value = testQuery,
                                onValueChange = { testQuery = it },
                                label = { Text("测试关键词 / 曲目名") },
                                singleLine = true,
                                modifier = Modifier.fillMaxWidth()
                            )
                            Button(
                                enabled = !running,
                                onClick = {
                                    scope.launch {
                                        running = true
                                        report = PluginProtocolValidator.validate(code)
                                        stepResult = studioService.runLoadAndTestStep(code, query = testQuery)
                                        running = false
                                    }
                                },
                                modifier = Modifier.fillMaxWidth()
                            ) { Text(if (running) "正在运行 QuickJS 沙箱..." else "重新运行校验与单步测试") }

                            report?.let { rep ->
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(14.dp))
                                        .background(colors.surfaceGlass)
                                        .border(1.dp, colors.borderHairline, RoundedCornerShape(14.dp))
                                        .padding(12.dp),
                                    verticalArrangement = Arrangement.spacedBy(4.dp)
                                ) {
                                    Text(
                                        "协议：${rep.detectedFormat?.name ?: "未识别"} · ${if (rep.isInstallable) "可安装" else "存在阻断错误"}",
                                        fontWeight = FontWeight.Bold,
                                        color = if (rep.isInstallable) colors.accentSecondary else MaterialTheme.colorScheme.error
                                    )
                                    Text(
                                        "名称：${rep.pluginName ?: "未命名"} · 版本：${rep.version ?: "0.0.0"} · 能力：${rep.declaredCapabilities.joinToString().ifEmpty { "无" }}",
                                        style = MaterialTheme.typography.bodySmall,
                                        color = colors.textSecondary
                                    )
                                    rep.diagnostics.forEach { d ->
                                        Text(
                                            "[${d.severity.name}] ${d.code}: ${d.message}",
                                            style = MaterialTheme.typography.bodySmall,
                                            color = if (d.severity == PluginValidationSeverity.ERROR) MaterialTheme.colorScheme.error else colors.textPrimary
                                        )
                                    }
                                    if (rep.isInstallable && onInstallValidatedScript != null) {
                                        Spacer(Modifier.height(4.dp))
                                        Button(
                                            onClick = {
                                                onInstallValidatedScript(rep.pluginName ?: "StudioPlugin", code)
                                                onNotify("已安装插件：${rep.pluginName ?: "StudioPlugin"}")
                                            }
                                        ) { Text("安装到音源库") }
                                    }
                                }
                            }

                            stepResult?.let { res ->
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(14.dp))
                                        .background(colors.surfaceGlass)
                                        .padding(12.dp),
                                    verticalArrangement = Arrangement.spacedBy(4.dp)
                                ) {
                                    Text(
                                        "${res.stepName} · ${if (res.success) "成功" else "失败"} (${res.durationMs} ms)",
                                        fontWeight = FontWeight.SemiBold,
                                        color = if (res.success) colors.accentPrimary else MaterialTheme.colorScheme.error
                                    )
                                    Text(res.summary, style = MaterialTheme.typography.bodySmall, color = colors.textPrimary)
                                    res.resolvedUrl?.let {
                                        Text("解析直链（已脱敏）：$it", style = MaterialTheme.typography.bodySmall, color = colors.accentSecondary)
                                    }
                                }
                            }
                        }

                        2 -> {
                            val traces = stepResult?.traces.orEmpty()
                            if (traces.isEmpty()) {
                                Text("暂无 HTTP 请求记录。请先执行 QuickJS 实测。", style = MaterialTheme.typography.bodySmall, color = colors.textSecondary)
                            } else {
                                traces.forEach { t ->
                                    Column(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clip(RoundedCornerShape(14.dp))
                                            .background(colors.surfaceGlass)
                                            .border(1.dp, colors.borderHairline, RoundedCornerShape(14.dp))
                                            .padding(10.dp),
                                        verticalArrangement = Arrangement.spacedBy(4.dp)
                                    ) {
                                        Text(
                                            "${t.method} ${t.statusCode ?: "ERR"} · ${t.latencyMs}ms · ${t.hostAndPath}",
                                            fontWeight = FontWeight.SemiBold,
                                            color = colors.textPrimary
                                        )
                                        Text(t.url, style = MaterialTheme.typography.bodySmall, color = colors.accentPrimary)
                                        if (t.requestHeaders.isNotEmpty()) {
                                            Text(
                                                "Headers: ${t.requestHeaders.entries.joinToString { "${it.key}=${it.value}" }}",
                                                style = MaterialTheme.typography.labelSmall,
                                                color = colors.textSecondary
                                            )
                                        }
                                        if (t.responseBodyPreview.isNotBlank()) {
                                            Text(
                                                t.responseBodyPreview.take(400),
                                                style = TextStyle(fontFamily = FontFamily.Monospace, fontSize = 11.sp),
                                                color = colors.textSecondary
                                            )
                                        }
                                        t.errorDescription?.let {
                                            Text("错误：$it", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
