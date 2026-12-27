package com.droidmirroring.companion

import android.Manifest
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

class MainActivity : ComponentActivity() {
    private val permissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions()
    ) {}

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        startForegroundService(Intent(this, CompanionService::class.java))
        requestNeededPermissions()

        setContent {
            MaterialTheme {
                CompanionHome(
                    context = this,
                    onRequestPermissions = { requestNeededPermissions() }
                )
            }
        }
    }

    private fun requestNeededPermissions() {
        val perms = mutableListOf<String>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            perms.add(Manifest.permission.POST_NOTIFICATIONS)
            perms.add(Manifest.permission.READ_MEDIA_IMAGES)
            perms.add(Manifest.permission.READ_MEDIA_VIDEO)
        }
        if (perms.isNotEmpty()) permissionLauncher.launch(perms.toTypedArray())
    }
}

@Composable
private fun CompanionHome(context: Context, onRequestPermissions: () -> Unit) {
    val scope = rememberCoroutineScope()
    val localPort by CompanionService.localPortFlow.collectAsState()
    val deviceId by CompanionService.deviceIdFlow.collectAsState()
    val authToken by CompanionService.authTokenFlow.collectAsState()

    val prefs = remember { context.getSharedPreferences(CompanionService.PREFS, Context.MODE_PRIVATE) }
    var macHost by remember { mutableStateOf(prefs.getString("mac_host", "") ?: "") }
    var macPort by remember { mutableStateOf(prefs.getString("mac_port", "") ?: "") }
    var pairCode by remember { mutableStateOf("") }
    var pairedMacName by remember { mutableStateOf(prefs.getString("mac_name", "") ?: "") }
    var statusMessage by remember { mutableStateOf("在 Mac 上打开「添加无线设备 → 免调试伴侣」获取配对地址与配对码。") }
    var busy by remember { mutableStateOf(false) }

    Surface(modifier = Modifier.fillMaxSize()) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            Text("DroidMirroring Companion", style = MaterialTheme.typography.headlineSmall)
            Text(
                "免开发者选项 · 同一 Wi-Fi 局域网互通剪贴板、相册与文件。",
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )

            ElevatedCard(modifier = Modifier.fillMaxWidth()) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(
                        if (localPort > 0) "局域网服务运行中" else "正在启动服务…",
                        style = MaterialTheme.typography.titleMedium
                    )
                    Text(
                        "本机地址：${CompanionService.localIPv4()}:$localPort",
                        style = MaterialTheme.typography.bodySmall
                    )
                    if (pairedMacName.isNotEmpty()) {
                        Text(
                            "已配对 Mac：$pairedMacName ($macHost:$macPort)",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.primary
                        )
                    }
                }
            }

            ElevatedCard(modifier = Modifier.fillMaxWidth()) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("配对 Mac", style = MaterialTheme.typography.titleMedium)
                    OutlinedTextField(
                        value = macHost,
                        onValueChange = { macHost = it.trim() },
                        label = { Text("Mac Wi-Fi IP（如 192.168.31.35）") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth()
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        OutlinedTextField(
                            value = macPort,
                            onValueChange = { macPort = it.filter(Char::isDigit).take(5) },
                            label = { Text("端口") },
                            singleLine = true,
                            modifier = Modifier.weight(1f)
                        )
                        OutlinedTextField(
                            value = pairCode,
                            onValueChange = { pairCode = it.trim() },
                            label = { Text("配对码") },
                            singleLine = true,
                            modifier = Modifier.weight(1.4f)
                        )
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Button(
                            enabled = !busy && macHost.isNotEmpty() && macPort.isNotEmpty() && pairCode.isNotEmpty() && localPort > 0,
                            onClick = {
                                busy = true
                                statusMessage = "正在与 Mac 配对…"
                                scope.launch {
                                    val result = pairWithMac(
                                        macHost = macHost,
                                        macPort = macPort.toIntOrNull() ?: 0,
                                        token = pairCode,
                                        deviceId = deviceId,
                                        localPort = localPort,
                                        authToken = authToken
                                    )
                                    busy = false
                                    result.onSuccess { name ->
                                        pairedMacName = name
                                        prefs.edit()
                                            .putString("mac_host", macHost)
                                            .putString("mac_port", macPort)
                                            .putString("mac_name", name)
                                            .apply()
                                        statusMessage = "已成功配对 $name！"
                                    }.onFailure { err ->
                                        statusMessage = "配对失败：${err.message}"
                                    }
                                }
                            }
                        ) {
                            Text(if (busy) "配对中…" else "配对连接 Mac")
                        }
                        OutlinedButton(onClick = {
                            val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                            val clip = cm.primaryClip?.getItemAt(0)?.coerceToText(context)?.toString()?.trim() ?: ""
                            if (clip.startsWith("dm://pair")) {
                                val uri = Uri.parse(clip)
                                macHost = uri.getQueryParameter("host") ?: macHost
                                macPort = uri.getQueryParameter("port") ?: macPort
                                pairCode = uri.getQueryParameter("tok") ?: pairCode
                                statusMessage = "已从剪贴板解析配对信息，点击「配对连接 Mac」即可。"
                            } else {
                                statusMessage = "剪贴板中没有 dm://pair 配对链接。"
                            }
                        }) {
                            Text("粘贴配对链接")
                        }
                    }
                    Text(statusMessage, style = MaterialTheme.typography.bodySmall)
                }
            }

            if (pairedMacName.isNotEmpty()) {
                ElevatedCard(modifier = Modifier.fillMaxWidth()) {
                    Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Text("快捷互通", style = MaterialTheme.typography.titleMedium)
                        Button(onClick = {
                            val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                            val text = cm.primaryClip?.getItemAt(0)?.coerceToText(context)?.toString() ?: ""
                            if (text.isEmpty()) {
                                statusMessage = "手机剪贴板为空"
                                return@Button
                            }
                            scope.launch {
                                val ok = sendClipboardToMac(macHost, macPort.toIntOrNull() ?: 0, text)
                                statusMessage = if (ok) "已发送手机剪贴板到 $pairedMacName" else "发送失败，请确认 Mac 在线"
                            }
                        }) {
                            Text("发送当前剪贴板到 Mac")
                        }
                    }
                }
            }

            TextButton(onClick = onRequestPermissions) {
                Text("检查相册与通知权限")
            }
        }
    }
}

private suspend fun pairWithMac(
    macHost: String,
    macPort: Int,
    token: String,
    deviceId: String,
    localPort: Int,
    authToken: String
): Result<String> = withContext(Dispatchers.IO) {
    runCatching {
        val url = URL("http://$macHost:$macPort/pair")
        val conn = (url.openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = 5000
            readTimeout = 5000
            doOutput = true
            setRequestProperty("Content-Type", "application/json")
        }
        val payload = JSONObject().apply {
            put("token", token)
            put("deviceID", deviceId)
            put("name", Build.MODEL)
            put("host", CompanionService.localIPv4())
            put("port", localPort)
            put("authToken", authToken)
        }.toString()
        conn.outputStream.use { it.write(payload.toByteArray(Charsets.UTF_8)) }
        val code = conn.responseCode
        val resp = (if (code in 200..299) conn.inputStream else conn.errorStream)
            ?.bufferedReader()?.readText() ?: ""
        if (code !in 200..299) error("HTTP $code $resp")
        JSONObject(resp).optString("macName", "Mac")
    }
}

private suspend fun sendClipboardToMac(macHost: String, macPort: Int, text: String): Boolean =
    withContext(Dispatchers.IO) {
        runCatching {
            val url = URL("http://$macHost:$macPort/clipboard")
            val conn = (url.openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = 4000
                readTimeout = 4000
                doOutput = true
                setRequestProperty("Content-Type", "application/json")
            }
            val payload = JSONObject().put("text", text).toString()
            conn.outputStream.use { it.write(payload.toByteArray(Charsets.UTF_8)) }
            conn.responseCode in 200..299
        }.getOrDefault(false)
    }
