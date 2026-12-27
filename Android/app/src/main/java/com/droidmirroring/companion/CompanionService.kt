package com.droidmirroring.companion

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.MediaStore
import android.util.Size
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedReader
import java.io.ByteArrayOutputStream
import java.io.InputStreamReader
import java.net.Inet4Address
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.util.UUID

/**
 * Zero-ADB local Wi-Fi companion service.
 * Broadcasts `_droidmirror._tcp.` via NsdManager and serves authenticated
 * `/v1/album`, `/v1/album/thumb/{id}`, `/v1/clipboard`, and `/v1/ping` endpoints.
 */
class CompanionService : Service() {
    companion object {
        const val SERVICE_TYPE = "_droidmirror._tcp."
        const val CHANNEL_ID = "droidmirroring_companion"
        const val PREFS = "companion_prefs"

        val localPortFlow = MutableStateFlow(0)
        val deviceIdFlow = MutableStateFlow("")
        val authTokenFlow = MutableStateFlow("")

        fun localIPv4(): String {
            runCatching {
                val ifaces = NetworkInterface.getNetworkInterfaces()
                while (ifaces.hasMoreElements()) {
                    val iface = ifaces.nextElement()
                    if (!iface.isUp || iface.isLoopback) continue
                    val addrs = iface.inetAddresses
                    while (addrs.hasMoreElements()) {
                        val addr = addrs.nextElement()
                        if (addr is Inet4Address && !addr.isLoopbackAddress) {
                            return addr.hostAddress ?: continue
                        }
                    }
                }
            }
            return "127.0.0.1"
        }
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val mainHandler = Handler(Looper.getMainLooper())
    private var serverSocket: ServerSocket? = null
    private var nsdManager: NsdManager? = null
    private var registrationListener: NsdManager.RegistrationListener? = null
    private lateinit var authToken: String
    private lateinit var deviceId: String

    override fun onCreate() {
        super.onCreate()
        val prefs = getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        deviceId = prefs.getString("device_id", null) ?: UUID.randomUUID().toString().also {
            prefs.edit().putString("device_id", it).apply()
        }
        authToken = prefs.getString("auth_token", null) ?: UUID.randomUUID().toString().replace("-", "").also {
            prefs.edit().putString("auth_token", it).apply()
        }
        deviceIdFlow.value = deviceId
        authTokenFlow.value = authToken
        startForeground(1, buildNotification())
        startServer()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int = START_STICKY
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        unregisterNsd()
        runCatching { serverSocket?.close() }
        localPortFlow.value = 0
        scope.cancel()
        super.onDestroy()
    }

    private fun startServer() {
        scope.launch {
            val socket = ServerSocket(0)
            serverSocket = socket
            localPortFlow.value = socket.localPort
            registerNsd(socket.localPort)
            while (isActive && !socket.isClosed) {
                val client = runCatching { socket.accept() }.getOrNull() ?: break
                launch { handleClient(client) }
            }
        }
    }

    private fun handleClient(socket: Socket) {
        socket.use { s ->
            val reader = BufferedReader(InputStreamReader(s.getInputStream()))
            val requestLine = reader.readLine() ?: return
            val parts = requestLine.split(" ")
            if (parts.size < 2) return
            val method = parts[0]
            val target = parts[1]

            val headers = mutableMapOf<String, String>()
            while (true) {
                val line = reader.readLine() ?: break
                if (line.isEmpty()) break
                val idx = line.indexOf(':')
                if (idx > 0) headers[line.substring(0, idx).trim().lowercase()] = line.substring(idx + 1).trim()
            }

            if (method == "GET" && target == "/v1/ping") {
                writeResponse(s, 200, "application/json", """{"ok":true,"model":"${Build.MODEL}"}""".toByteArray())
                return
            }

            if (headers["authorization"] != "Bearer $authToken") {
                writeResponse(s, 401, "text/plain", "Unauthorized".toByteArray())
                return
            }

            val contentLength = headers["content-length"]?.toIntOrNull() ?: 0
            val bodyChars = CharArray(contentLength)
            if (contentLength > 0) reader.read(bodyChars, 0, contentLength)
            val body = String(bodyChars)

            when {
                method == "GET" && target.startsWith("/v1/album/thumb/") -> {
                    val mediaId = target.removePrefix("/v1/album/thumb/").substringBefore("?").toLongOrNull()
                    val jpeg = mediaId?.let { loadThumbnailJpeg(it) }
                    if (jpeg != null) writeResponse(s, 200, "image/jpeg", jpeg)
                    else writeResponse(s, 404, "text/plain", "Not Found".toByteArray())
                }
                method == "GET" && target.startsWith("/v1/album") -> {
                    val json = queryAlbumJson().toByteArray(Charsets.UTF_8)
                    writeResponse(s, 200, "application/json", json)
                }
                method == "POST" && target == "/v1/clipboard" -> {
                    val text = runCatching { JSONObject(body).optString("text", "") }.getOrDefault("")
                    if (text.isNotEmpty()) {
                        mainHandler.post {
                            val cm = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                            cm.setPrimaryClip(ClipData.newPlainText("DroidMirroring", text))
                        }
                    }
                    writeResponse(s, 200, "application/json", """{"ok":true}""".toByteArray())
                }
                else -> writeResponse(s, 404, "text/plain", "Not Found".toByteArray())
            }
        }
    }

    private fun queryAlbumJson(): String {
        val arr = JSONArray()
        val projection = arrayOf(
            MediaStore.Files.FileColumns._ID,
            MediaStore.Files.FileColumns.DISPLAY_NAME,
            MediaStore.Files.FileColumns.RELATIVE_PATH,
            MediaStore.Files.FileColumns.SIZE,
            MediaStore.Files.FileColumns.DATE_MODIFIED,
            MediaStore.Files.FileColumns.MEDIA_TYPE,
        )
        val selection = "${MediaStore.Files.FileColumns.MEDIA_TYPE}=? OR ${MediaStore.Files.FileColumns.MEDIA_TYPE}=?"
        val selectionArgs = arrayOf(
            MediaStore.Files.FileColumns.MEDIA_TYPE_IMAGE.toString(),
            MediaStore.Files.FileColumns.MEDIA_TYPE_VIDEO.toString(),
        )
        contentResolver.query(
            MediaStore.Files.getContentUri("external"),
            projection, selection, selectionArgs,
            "${MediaStore.Files.FileColumns.DATE_MODIFIED} DESC"
        )?.use { cursor ->
            var count = 0
            while (cursor.moveToNext() && count < 200) {
                val obj = JSONObject()
                obj.put("mediaID", cursor.getLong(0).toString())
                obj.put("name", cursor.getString(1) ?: "")
                obj.put("relativePath", cursor.getString(2) ?: "")
                obj.put("size", cursor.getLong(3))
                obj.put("modified", cursor.getLong(4))
                obj.put("isVideo", cursor.getInt(5) == MediaStore.Files.FileColumns.MEDIA_TYPE_VIDEO)
                arr.put(obj)
                count++
            }
        }
        return arr.toString()
    }

    private fun loadThumbnailJpeg(mediaId: Long): ByteArray? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val uri = MediaStore.Files.getContentUri("external", mediaId)
        val bmp = runCatching { contentResolver.loadThumbnail(uri, Size(320, 320), null) }.getOrNull() ?: return null
        val out = ByteArrayOutputStream()
        bmp.compress(Bitmap.CompressFormat.JPEG, 80, out)
        bmp.recycle()
        return out.toByteArray()
    }

    private fun writeResponse(socket: Socket, code: Int, contentType: String, payload: ByteArray) {
        val out = socket.getOutputStream()
        val header = "HTTP/1.1 $code OK\r\nContent-Type: $contentType\r\nContent-Length: ${payload.size}\r\nConnection: close\r\n\r\n"
        out.write(header.toByteArray(Charsets.US_ASCII))
        out.write(payload)
        out.flush()
    }

    private fun registerNsd(port: Int) {
        val info = NsdServiceInfo().apply {
            serviceName = "DroidMirroring-${Build.MODEL}"
            serviceType = SERVICE_TYPE
            this.port = port
            setAttribute("id", deviceId)
            setAttribute("name", Build.MODEL)
            setAttribute("ver", "1")
        }
        val listener = object : NsdManager.RegistrationListener {
            override fun onServiceRegistered(serviceInfo: NsdServiceInfo) {}
            override fun onRegistrationFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {}
            override fun onServiceUnregistered(serviceInfo: NsdServiceInfo) {}
            override fun onUnregistrationFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {}
        }
        registrationListener = listener
        nsdManager = (getSystemService(Context.NSD_SERVICE) as NsdManager).also {
            it.registerService(info, NsdManager.PROTOCOL_DNS_SD, listener)
        }
    }

    private fun unregisterNsd() {
        val listener = registrationListener ?: return
        runCatching { nsdManager?.unregisterService(listener) }
        registrationListener = null
    }

    private fun buildNotification(): Notification {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(CHANNEL_ID) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "DroidMirroring 局域网互联", NotificationManager.IMPORTANCE_LOW)
            )
        }
        return Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("DroidMirroring 免调试互联已就绪")
            .setContentText("同一 Wi-Fi 下 Mac 将自动发现此设备")
            .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
            .build()
    }
}
