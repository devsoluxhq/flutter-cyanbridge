// SPDX-License-Identifier: Apache-2.0
package com.devsolux.cyanbridge

import android.content.*
import android.net.ConnectivityManager
import android.net.Network
import android.net.LinkProperties
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.Uri
import android.net.wifi.p2p.*
import android.os.Build
import android.os.Handler
import android.os.SystemClock
import androidx.core.content.ContextCompat
import com.oudmon.ble.base.bluetooth.BleOperateManager
import com.oudmon.ble.base.communication.LargeDataHandler
import java.io.*
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.Proxy
import java.net.URL
import java.nio.charset.CodingErrorAction
import java.util.UUID
import java.util.concurrent.Executors

/** BLE-reported endpoint + matching Wi-Fi Direct peer + network-scoped HTTP. */
internal class HeyCyanMediaTransfer(
    private val context: Context, private val main: Handler,
    private val mac: String, private val name: String?, private val emit: (NativeEvent) -> Unit,
    private val closed: (Throwable?) -> Unit,
    private val deviceMode: Int? = 4,
    private val networkReady: ((Network, String, String) -> Unit)? = null,
) {
    val id = UUID.randomUUID().toString()
    private val p2p = context.getSystemService(Context.WIFI_P2P_SERVICE) as? WifiP2pManager
    private var channel: WifiP2pManager.Channel? = null
    private val connectivity = context.getSystemService(ConnectivityManager::class.java)
    private val worker = Executors.newSingleThreadExecutor()
    private var beginReply: ((Result<NativeTransfer>) -> Unit)? = null
    private var downloadReply: ((Result<NativeMediaFile>) -> Unit)? = null
    private var endReply: ((Result<Unit>) -> Unit)? = null
    private var registered = false
    private var networkRegistered = false
    private val networks = mutableMapOf<Network, LinkProperties>()
    private val networkCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) { main.post {
            if (!cancelled) connectivity.getLinkProperties(network)?.let { networks[network] = it; resolveNetwork() }
        } }
        override fun onLinkPropertiesChanged(network: Network, properties: LinkProperties) { main.post {
            if (!cancelled) { networks[network] = properties; resolveNetwork() }
        } }
        override fun onLost(network: Network) { main.post {
            networks.remove(network)
            if (!cancelled && this@HeyCyanMediaTransfer.network == network) cancel(FlutterError("network_lost", "The transfer network disconnected."))
        } }
    }
    @Volatile private var cancelled = false
    private val cleanupCallbacks = CleanupCallbacks()
    @Volatile private var activeHttp: HttpURLConnection? = null
    private var deadline = 0L
    private var ip: String? = null
    private var network: Network? = null
    private var connectSent = false
    private var groupFormed = false
    private var manifestStarted = false
    private var manifestAttempts = 0
    private var manifestRetry: Runnable? = null
    private var ending = false
    private var files = emptyList<String>()
    private var endTimeout: Runnable? = null
    private val results = mutableMapOf<String, NativeMediaFile>()
    // No-backup storage: personal media must not count against Auto Backup's 25 MB quota.
    private val mediaRoot = File(context.noBackupFilesDir, "cyanbridge")
    private val destination = File(mediaRoot, id)
    private val poll = object : Runnable {
        override fun run() {
            if (cancelled || beginReply == null) return
            if (SystemClock.elapsedRealtime() >= deadline) { cancel(FlutterError("timeout", "Timed out waiting for the glasses Wi-Fi endpoint and network.")); return }
            val ch = channel ?: return
            try {
                p2p?.requestPeers(ch, ::peers)
                p2p?.requestConnectionInfo(ch, ::connectionInfo)
                resolveNetwork()
                main.postDelayed(this, 1000)
            } catch (e: SecurityException) { cancel(FlutterError("permission_denied", "Wi-Fi permission was revoked during transfer.")) }
        }
    }
    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (cancelled) return
            val ch = channel ?: return
            try {
                when (intent.action) {
                    WifiP2pManager.WIFI_P2P_PEERS_CHANGED_ACTION -> p2p?.requestPeers(ch, ::peers)
                    WifiP2pManager.WIFI_P2P_CONNECTION_CHANGED_ACTION -> p2p?.requestConnectionInfo(ch, ::connectionInfo)
                }
            } catch (e: SecurityException) { cancel(FlutterError("permission_denied", "Wi-Fi permission was revoked during transfer.")) }
        }
    }
    fun begin(timeoutMillis: Long, callback: (Result<NativeTransfer>) -> Unit) {
        beginReply = callback
        deadline = SystemClock.elapsedRealtime() + timeoutMillis
        try {
            if (p2p == null) throw FlutterError("unsupported", "Wi-Fi Direct is unavailable on this device.")
            // Only one transfer owns the device session, so no other download is writing here.
            if (networkReady == null) AtomicMediaDownload.sweepPartials(mediaRoot)
            channel = p2p.initialize(context, main.looper) { main.post { cancel(FlutterError("network_lost", "Wi-Fi Direct channel closed.")) } }
            val ch = channel ?: throw FlutterError("network_error", "Cannot initialize Wi-Fi Direct.")
            val filter = IntentFilter().apply {
                addAction(WifiP2pManager.WIFI_P2P_PEERS_CHANGED_ACTION)
                addAction(WifiP2pManager.WIFI_P2P_CONNECTION_CHANGED_ACTION)
            }
            ContextCompat.registerReceiver(context, receiver, filter, ContextCompat.RECEIVER_EXPORTED)
            registered = true
            connectivity.registerNetworkCallback(wifiRequest(), networkCallback)
            networkRegistered = true
            p2p.requestConnectionInfo(ch) { existing ->
                if (cancelled) return@requestConnectionInfo
                if (existing.groupFormed) { cancel(FlutterError("network_in_use", "An existing Wi-Fi Direct group must be closed by its owner first.")); return@requestConnectionInfo }
                try { p2p.discoverPeers(ch, object : WifiP2pManager.ActionListener {
                    override fun onSuccess() {
                        if (cancelled) return
                        if (deviceMode != null) LargeDataHandler.getInstance().glassesControl(byteArrayOf(2, 1, deviceMode.toByte())) { _, rsp -> main.post {
                            if (deviceMode == 5 && (rsp == null || rsp.dataType != 1 || rsp.glassWorkType != 5 || rsp.otaStatus != 1)) { cancel(FlutterError("device_error", "Glasses did not acknowledge OTA readiness.")); return@post }
                            // Some firmware populates the callback's error field before transfer evidence.
                            // The endpoint comes only from the 0x08 BLE notification: the SDK's p2pIp
                            // repeats byte 12 as the last octet and is never a trustworthy address.
                        } }
                        main.post(poll)
                    }
                    override fun onFailure(reason: Int) { cancel(FlutterError("network_error", "Wi-Fi Direct discovery failed ($reason). Check permissions and Location/Wi-Fi settings.")) }
                }) } catch (e: SecurityException) { cancel(FlutterError("permission_denied", "Wi-Fi permission was revoked before discovery.")) }
            }
        } catch (e: Exception) { cancel(e) }
    }
    fun onIp(address: String) {
        if (cancelled || manifestStarted || !DevicePolicy.ipv4(address)) return
        ip = address
        resolveNetwork()
    }
    private fun peers(list: WifiP2pDeviceList) {
        if (cancelled || connectSent) return
        val matches = list.deviceList.filter { DevicePolicy.officialPeer(it.deviceName, name, mac) }
        if (matches.size > 1) { cancel(FlutterError("network_error", "Several Wi-Fi Direct peers claim these glasses; move away from the other device and retry.")); return }
        val peer = matches.singleOrNull() ?: return
        connectSent = true
        val config = WifiP2pConfig().apply { deviceAddress = peer.deviceAddress }
        try {
            p2p?.connect(channel, config, object : WifiP2pManager.ActionListener {
                override fun onSuccess() { /* A request acceptance is not a formed network. */ }
                override fun onFailure(reason: Int) { cancel(FlutterError("network_error", "Wi-Fi Direct connection failed ($reason).")) }
            })
        } catch (e: SecurityException) { cancel(FlutterError("permission_denied", "Wi-Fi permission was revoked before connecting.")) }
    }
    private fun connectionInfo(info: WifiP2pInfo) {
        if (cancelled || !connectSent) return
        if (info.groupFormed) { groupFormed = true; resolveNetwork() }
        else if (groupFormed) cancel(FlutterError("network_lost", "The glasses Wi-Fi Direct group disconnected."))
        // groupOwnerAddress can be the phone and is deliberately not an HTTP endpoint.
    }
    private fun resolveNetwork() {
        val address = ip ?: return
        if (cancelled || !groupFormed || manifestStarted) return
        val target = InetAddress.getByName(address)
        val candidates = networks.entries.filter { (_, links) ->
            val iface = links.interfaceName.orEmpty()
            iface.contains("p2p", true) || iface.contains("wfd", true) ||
                links.linkAddresses.any { DevicePolicy.sameSubnet(it.address, it.prefixLength, target) }
        }
        val direct = candidates.filter { (_, links) -> links.interfaceName.orEmpty().let { it.contains("p2p", true) || it.contains("wfd", true) } }
        network = (direct.singleOrNull() ?: candidates.singleOrNull())?.key
        val route = network ?: return
        manifestStarted = true
        if (networkReady != null) {
            val local = networks[route]?.linkAddresses?.filter { it.address is java.net.Inet4Address && it.address.hostAddress != address && DevicePolicy.ipv4(it.address.hostAddress.orEmpty()) && DevicePolicy.sameSubnet(it.address, it.prefixLength, target) }?.singleOrNull()?.address?.hostAddress
            if (local == null) { cancel(FlutterError("network_error", "Cannot select an unambiguous local device-network address.")); return }
            beginReply = null; main.removeCallbacks(poll)
            networkReady.invoke(route, address, local)
            return
        }
        manifestAttempts++
        worker.execute {
            try {
                val body = open(route, address, "media.config").useResponse { connection ->
                    connection.inputStream.use { input ->
                        val bytes = readBounded(input, 1_048_576)
                        Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT).decode(java.nio.ByteBuffer.wrap(bytes)).toString()
                    }
                }
                val manifest = DevicePolicy.manifest(body)
                main.post {
                    if (cancelled) return@post
                    files = manifest
                    val reply = beginReply; beginReply = null
                    main.removeCallbacks(poll)
                    reply?.invoke(Result.success(NativeTransfer(id, manifest)))
                }
            } catch (e: Exception) { main.post {
                if (cancelled || ending) return@post
                val delay = 1000L shl (manifestAttempts - 1).coerceAtMost(2)
                if (e is IOException && manifestAttempts < 4 && SystemClock.elapsedRealtime() + delay < deadline && !e.message.orEmpty().contains("CLEARTEXT", true)) {
                    manifestRetry = Runnable { manifestStarted = false; resolveNetwork() }.also { main.postDelayed(it, delay) }
                } else cancel(e)
            } }
        }
    }
    fun download(fileName: String, callback: (Result<NativeMediaFile>) -> Unit) {
        if (cancelled || ending || beginReply != null || !files.contains(fileName) || !DevicePolicy.safeName(fileName)) { callback(Result.failure(FlutterError("invalid_argument", "Choose a file from the active media manifest."))); return }
        if (downloadReply != null) { callback(Result.failure(FlutterError("busy", "A file download is already active."))); return }
        results[fileName]?.takeIf { File(it.path).isFile }?.let { callback(Result.success(it)); return }
        val route = network ?: run { callback(Result.failure(FlutterError("network_lost", "Transfer network is unavailable."))); return }
        val address = ip ?: run { callback(Result.failure(FlutterError("network_lost", "Transfer endpoint is unavailable."))); return }
        downloadReply = callback
        val downloadDeadline = SystemClock.elapsedRealtime() + 600_000
        worker.execute {
            val result = runCatching {
                open(route, address, fileName).useResponse { connection ->
                    val expected = connection.contentLengthLong
                    val output = File(destination, fileName)
                    val file = AtomicMediaDownload.write(connection.inputStream, output, expected,
                        cancelled = {
                            if (SystemClock.elapsedRealtime() > downloadDeadline) throw FlutterError("timeout", "Download exceeded ten minutes.")
                            cancelled || Thread.currentThread().isInterrupted
                        },
                        progress = { bytes -> if (!cancelled && !ending) emit(NativeEvent(NativeEventKind.TRANSFER_PROGRESS, transferId = id, fileName = fileName, bytes = bytes, totalBytes = expected.takeIf { it >= 0 })) })
                    NativeMediaFile(fileName, file.absolutePath, file.length())
                }
            }
            main.post {
                val reply = downloadReply; downloadReply = null
                if (cancelled) return@post
                result.getOrNull()?.let { results[fileName] = it }
                reply?.invoke(result)
            }
        }
    }
    private fun open(route: Network, address: String, filename: String): HttpURLConnection {
        if (cancelled) throw FlutterError("cancelled", "Transfer closed.")
        val uri = Uri.Builder().scheme("http").encodedAuthority(address).appendPath("files").appendPath(filename).build()
        // Device URLs never go through a system or network proxy.
        val connection = route.openConnection(URL(uri.toString()), Proxy.NO_PROXY) as HttpURLConnection
        activeHttp = connection
        connection.connectTimeout = 10000
        connection.readTimeout = 60000
        connection.instanceFollowRedirects = false
        connection.setRequestProperty("Accept-Encoding", "identity")
        return connection
    }
    private fun <T> HttpURLConnection.useResponse(block: (HttpURLConnection) -> T): T = try {
        if (responseCode != 200) throw FlutterError("http_error", "Glasses HTTP server returned $responseCode.")
        block(this)
    } finally { disconnect(); if (activeHttp === this) activeHttp = null }
    fun closeNetwork(callback: (Throwable?) -> Unit) { cleanup(null, callback) }
    fun end(callback: (Result<Unit>) -> Unit) {
        if (cancelled || endReply != null) { callback(Result.failure(FlutterError("invalid_transfer", "Transfer is closed or closing."))); return }
        endReply = callback
        ending = true
        stopDownload(FlutterError("cancelled", "Media transfer closed."))
        if (!BleOperateManager.getInstance().isConnected) { finishEnd(DevicePolicy.transferExitError(false)); return }
        endTimeout = Runnable { finishEnd(FlutterError("timeout", "Network released, but the glasses did not acknowledge leaving transfer mode. Reconnect before retrying.")) }.also { main.postDelayed(it, 3000) }
        try {
            LargeDataHandler.getInstance().glassesControl(byteArrayOf(2, 1, 9)) { _, response -> main.post {
                if (endReply == null) return@post
                finishEnd(DevicePolicy.transferExitError(true, response?.dataType, response?.glassWorkType, response?.errorCode))
            } }
        } catch (e: Exception) { finishEnd(e) }
    }
    private fun finishEnd(error: Throwable?) {
        val reply = endReply; endReply = null
        cleanup(error) { finalError ->
            reply?.invoke(if (finalError == null) Result.success(Unit) else Result.failure(finalError))
        }
    }
    fun cancel(error: Throwable) {
        if (cancelled) return
        val reply = beginReply; beginReply = null
        val end = endReply; endReply = null
        cleanup(error) {
            reply?.invoke(Result.failure(error)); end?.invoke(Result.failure(error))
        }
    }
    private fun stopDownload(error: Throwable) {
        activeHttp?.disconnect(); activeHttp = null
        val reply = downloadReply; downloadReply = null
        reply?.invoke(Result.failure(error))
    }
    private fun cleanup(error: Throwable?, completion: (Throwable?) -> Unit) {
        cleanupCallbacks.onComplete(completion)
        if (cancelled) return
        cancelled = true
        stopDownload(error ?: FlutterError("cancelled", "Media transfer closed."))
        main.removeCallbacks(poll)
        manifestRetry?.let(main::removeCallbacks); manifestRetry = null
        endTimeout?.let(main::removeCallbacks); endTimeout = null
        var releaseError: Throwable? = null
        if (registered) { try { context.unregisterReceiver(receiver) } catch (e: Exception) { releaseError = e }; registered = false }
        if (networkRegistered) { try { connectivity.unregisterNetworkCallback(networkCallback) } catch (e: Exception) { releaseError = e }; networkRegistered = false }
        networks.clear()
        worker.shutdownNow()
        val ch = channel
        var finished = false
        var cleanupTimeout: Runnable? = null
        fun complete(cleanupError: Throwable?) {
            if (finished) return
            finished = true
            cleanupTimeout?.let(main::removeCallbacks)
            // Channel.close() exists from API 27; older channels are released with the manager.
            if (Build.VERSION.SDK_INT >= 27) try { ch?.close() } catch (e: Exception) { releaseError = e }
            channel = null
            val finalError = error ?: cleanupError ?: releaseError
            closed(finalError)
            cleanupCallbacks.complete(finalError)
        }
        if (!connectSent || ch == null) { complete(null); return }
        cleanupTimeout = Runnable { complete(FlutterError("network_cleanup", "Wi-Fi Direct cleanup timed out. Check the system network before retrying.")) }.also { main.postDelayed(it, 2000) }
        try {
            p2p?.cancelConnect(ch, null)
            p2p?.removeGroup(ch, object : WifiP2pManager.ActionListener {
                override fun onSuccess() { complete(null) }
                override fun onFailure(reason: Int) {
                    p2p.requestConnectionInfo(ch) { info ->
                        complete(if (info.groupFormed) FlutterError("network_cleanup", "Wi-Fi Direct group could not be released ($reason).") else null)
                    }
                }
            })
        } catch (e: Exception) { complete(e) }
    }
    /** Matches any Wi-Fi network, including P2P groups without internet; clearCapabilities() needs API 30. */
    private fun wifiRequest(): NetworkRequest = NetworkRequest.Builder().apply {
        if (Build.VERSION.SDK_INT >= 30) clearCapabilities()
        else listOf(NetworkCapabilities.NET_CAPABILITY_INTERNET, NetworkCapabilities.NET_CAPABILITY_NOT_RESTRICTED,
            NetworkCapabilities.NET_CAPABILITY_TRUSTED, NetworkCapabilities.NET_CAPABILITY_NOT_VPN).forEach { removeCapability(it) }
    }.addTransportType(NetworkCapabilities.TRANSPORT_WIFI).build()
    private fun readBounded(input: InputStream, limit: Int): ByteArray {
        val output = ByteArrayOutputStream()
        val buffer = ByteArray(8192)
        while (true) {
            if (cancelled) throw FlutterError("cancelled", "Transfer closed.")
            val count = input.read(buffer)
            if (count == -1) break
            if (output.size() + count > limit) throw FlutterError("invalid_manifest", "Manifest exceeds size limit.")
            output.write(buffer, 0, count)
        }
        return output.toByteArray()
    }
}

/** Same-directory temporary file; existing completed files survive errors and cancellation. */
internal object AtomicMediaDownload {
    fun write(input: InputStream, output: File, expected: Long, cancelled: () -> Boolean, progress: (Long) -> Unit): File {
        if (expected > MAX_BYTES) throw FlutterError("file_too_large", "Media exceeds the 2 GiB download limit.")
        if (!output.parentFile!!.isDirectory && !output.parentFile!!.mkdirs()) throw IOException("Cannot create media directory.")
        val temporary = File.createTempFile(PARTIAL_PREFIX, PARTIAL_SUFFIX, output.parentFile)
        try {
            var count = 0L
            var lastProgress = 0L
            input.use { source -> temporary.outputStream().buffered(128 * 1024).use { destination ->
                val buffer = ByteArray(128 * 1024)
                while (true) {
                    if (cancelled()) throw FlutterError("cancelled", "Download cancelled.")
                    val read = source.read(buffer)
                    if (read == -1) break
                    count += read
                    if (count > MAX_BYTES) throw FlutterError("file_too_large", "Media exceeds the 2 GiB download limit.")
                    destination.write(buffer, 0, read)
                    val now = System.nanoTime()
                    if (now - lastProgress >= 100_000_000) { progress(count); lastProgress = now }
                }
            } }
            if (cancelled()) throw FlutterError("cancelled", "Download cancelled.")
            if (count == 0L || (expected >= 0 && expected != count)) throw FlutterError("incomplete_download", "Downloaded length does not match the device response.")
            if (!temporary.renameTo(output)) throw IOException("Cannot finalize downloaded media.")
            progress(count)
            return output
        } finally { temporary.delete() }
    }
    /** Removes partial files a killed process left behind; completed media is kept. */
    fun sweepPartials(root: File) {
        root.listFiles()?.filter(File::isDirectory)?.forEach { dir ->
            dir.listFiles()?.filter { it.isFile && it.name.startsWith(PARTIAL_PREFIX) && it.name.endsWith(PARTIAL_SUFFIX) }?.forEach { it.delete() }
        }
    }
    const val MAX_BYTES = 2L * 1024 * 1024 * 1024
    private const val PARTIAL_PREFIX = ".download-"
    private const val PARTIAL_SUFFIX = ".part"
}
