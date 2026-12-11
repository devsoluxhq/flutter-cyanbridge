// SPDX-License-Identifier: Apache-2.0
package com.devsolux.cyanbridge

import android.Manifest
import android.app.Activity
import android.app.Application
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.le.ScanResult
import android.content.*
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.localbroadcastmanager.content.LocalBroadcastManager
import com.oudmon.ble.base.bluetooth.*
import com.oudmon.ble.base.communication.LargeDataHandler
import com.oudmon.ble.base.communication.bigData.resp.*
import com.oudmon.ble.base.scan.*
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.*
import java.io.ByteArrayOutputStream

class CyanBridgePlugin : FlutterPlugin, MethodChannel.MethodCallHandler, CyanBridgeHostApi,
    ActivityAware, PluginRegistry.RequestPermissionsResultListener {
    private var channel: MethodChannel? = null
    private lateinit var context: Context
    private var events: CyanBridgeFlutterApi? = null
    private val main = Handler(Looper.getMainLooper())
    private var activityBinding: ActivityPluginBinding? = null
    private var permissionsReply: ((Result<NativeAvailability>) -> Unit)? = null
    private var permissionMedia = false
    private var initialized = false
    private var bleRegistered = false
    private var bluetoothRegistered = false
    private var disconnectDeadline: Runnable? = null
    private var state = NativeConnectionState.DISCONNECTED
    private var deviceId: String? = null
    private var deviceName: String? = null
    private var scanning = false
    private var scanDeadline: Runnable? = null
    private var connectReply: ((Result<Unit>) -> Unit)? = null
    private var connectDeadline: Runnable? = null
    private val sessions = SessionCoordinator()
    private var commandLease: SessionCoordinator.Lease? = null
    private var commandReply: ((Result<NativeCommandReply>) -> Unit)? = null
    private var commandDeadline: Runnable? = null
    private var transferLease: SessionCoordinator.Lease? = null
    private var transfer: HeyCyanMediaTransfer? = null
    private lateinit var textures: io.flutter.view.TextureRegistry
    private var firmware: HeyCyanFirmwareUpdate? = null
    private var preview: HeyCyanPreview? = null
    private var maintenanceLease: SessionCoordinator.Lease? = null
    private var maintenanceWindow: android.view.Window? = null
    private var screenWasKeptOn = false
    private var maintenanceReconnect = false
    private var maintenanceCancel: ((Throwable) -> Unit)? = null
    private var maintenanceDeadline: Runnable? = null
    private val devices = mutableMapOf<String, NativeDevice>()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        textures = binding.textureRegistry
        context = binding.applicationContext
        events = CyanBridgeFlutterApi(binding.binaryMessenger)
        CyanBridgeHostApi.setUp(binding.binaryMessenger, this)
        channel = MethodChannel(binding.binaryMessenger, "com.devsolux.cyanbridge/methods").also { it.setMethodCallHandler(this) }
    }
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getPlatformVersion" -> result.success("Android ${Build.VERSION.RELEASE}")
            else -> result.notImplemented()
        }
    }
    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        dispose()
        detachActivity()
        CyanBridgeHostApi.setUp(binding.binaryMessenger, null)
        channel?.setMethodCallHandler(null)
        channel = null
        events = null
    }
    private fun onMain(block: () -> Unit) { if (Looper.myLooper() == Looper.getMainLooper()) block() else main.post(block) }
    private fun emit(event: NativeEvent) { main.post {
        if (event.kind == NativeEventKind.TRANSFER_PROGRESS && transfer?.id != event.transferId) return@post
        events?.onEvent(event) { /* No Dart subscriber may exist during engine shutdown. */ }
    } }
    private fun connection(value: NativeConnectionState) {
        state = value
        emit(NativeEvent(NativeEventKind.CONNECTION, connection = value))
    }
    private fun missing(media: Boolean): List<String> {
        val permissions = buildList {
            if (Build.VERSION.SDK_INT >= 31) {
                add(Manifest.permission.BLUETOOTH_SCAN); add(Manifest.permission.BLUETOOTH_CONNECT)
            } else add(Manifest.permission.ACCESS_FINE_LOCATION)
            if (media) add(if (Build.VERSION.SDK_INT >= 33) Manifest.permission.NEARBY_WIFI_DEVICES else Manifest.permission.ACCESS_FINE_LOCATION)
        }
        return permissions.distinct().filter { ContextCompat.checkSelfPermission(context, it) != PackageManager.PERMISSION_GRANTED }
    }
    private fun availability(media: Boolean = false): NativeAvailability {
        val adapter = context.getSystemService(BluetoothManager::class.java)?.adapter
        val bluetooth = if (adapter == null) "unsupported" else try { if (adapter.isEnabled) "poweredOn" else "poweredOff" } catch (_: SecurityException) { "unauthorized" }
        return NativeAvailability(true, bluetooth, missing(media), DevicePolicy.supportedCommands, true)
    }
    override fun getAvailability() = availability()
    override fun requestPermissions(mediaTransfer: Boolean, callback: (Result<NativeAvailability>) -> Unit) {
        if (permissionsReply != null) { callback(Result.failure(FlutterError("busy", "A permission request is already pending."))); return }
        val required = missing(mediaTransfer)
        if (required.isEmpty()) { callback(Result.success(availability(mediaTransfer))); return }
        val activity = activityBinding?.activity
        if (activity == null) { callback(Result.failure(FlutterError("activity_unavailable", "Request permissions from a foreground Flutter activity."))); return }
        permissionsReply = callback
        permissionMedia = mediaTransfer
        // Android 12+ ignores a FINE location request that does not also ask for COARSE.
        val request = if (Manifest.permission.ACCESS_FINE_LOCATION in required) required + Manifest.permission.ACCESS_COARSE_LOCATION else required
        try { ActivityCompat.requestPermissions(activity, request.distinct().toTypedArray(), PERMISSION_REQUEST) }
        catch (e: Exception) { permissionsReply = null; callback(Result.failure(FlutterError("permission_request", e.message))) }
    }
    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray): Boolean {
        if (requestCode != PERMISSION_REQUEST || permissionsReply == null) return false
        val reply = permissionsReply; permissionsReply = null
        reply?.invoke(Result.success(availability(permissionMedia)))
        return true
    }
    private fun requireReady(media: Boolean = false) {
        if (missing(media).isNotEmpty()) throw FlutterError("permission_denied", "Required permissions have not been granted.", missing(media))
        if (availability().bluetoothState != "poweredOn") throw FlutterError("bluetooth_unavailable", "Bluetooth must be powered on.")
    }
    override fun initialize() {
        requireReady()
        if (initialized) return
        if (!VendorOwnership.acquire(this)) throw FlutterError("bridge_in_use", "Another Flutter engine owns the HeyCyan SDK.")
        try {
            val application = context.applicationContext as Application
            BleOperateManager.getInstance(application).apply { setApplication(application); init(); setNeedConnect(false) }
            BleBaseControl.getInstance(context).apply { setmContext(context); setNeedReconnect(false) }
            LocalBroadcastManager.getInstance(context).registerReceiver(bleReceiver, BleAction.getIntentFilter())
            bleRegistered = true
            ContextCompat.registerReceiver(context, bluetoothReceiver, IntentFilter(android.bluetooth.BluetoothAdapter.ACTION_STATE_CHANGED), ContextCompat.RECEIVER_EXPORTED)
            bluetoothRegistered = true
            LargeDataHandler.getInstance().addOutDeviceListener(LISTENER_ID, notifyListener)
            initialized = true
        } catch (e: Exception) {
            unregisterReceivers()
            VendorOwnership.release(this)
            throw FlutterError("sdk_initialization", e.message)
        }
    }
    private fun maintenanceGuard() {
        if (maintenanceLease != null) throw FlutterError("busy", "A maintenance session owns the device.")
        if (MaintenanceJournal(context).read() != null) throw FlutterError("recovery_required", "Reconcile the interrupted update or confirm external preview exit first.")
    }
    private fun readyDevice() {
        maintenanceGuard()
        initialize()
        if (state != NativeConnectionState.CONNECTED || !BleOperateManager.getInstance().isReady) throw FlutterError("not_connected", "Connect to HeyCyan glasses first.")
        if (transfer != null) throw FlutterError("busy", "A media transfer is active or cleaning up.")
    }
    override fun startScan(timeoutMillis: Long) {
        maintenanceGuard(); timeout(timeoutMillis); initialize()
        if (state != NativeConnectionState.DISCONNECTED || transfer != null) throw FlutterError("busy", "A connection or transfer is active.")
        stopScan(); devices.clear(); scanning = true
        BleScannerHelper.getInstance().scanDevice(context, null, scanCallback)
        scanDeadline = Runnable { stopScan() }.also { main.postDelayed(it, timeoutMillis) }
    }
    override fun stopScan() = finishScan()
    private fun finishScan(failure: FlutterError? = null) {
        scanDeadline?.let(main::removeCallbacks); scanDeadline = null
        if (!scanning) return
        scanning = false
        var error = failure
        try { BleScannerHelper.getInstance().stopScan(context) }
        catch (e: SecurityException) { error = error ?: FlutterError("permission_denied", "Bluetooth permission was revoked during discovery.") }
        error?.let { emit(NativeEvent(NativeEventKind.ERROR, code = it.code, message = it.message)) }
        emit(NativeEvent(NativeEventKind.SCAN_STOPPED))
    }
    private val scanCallback = object : ScanWrapperCallback {
        override fun onStart() {}
        override fun onStop() { main.post { if (scanning) stopScan() } }
        override fun onLeScan(device: BluetoothDevice, rssi: Int, data: ByteArray?) {
            main.post {
                if (!scanning) return@post
                try {
                    val found = NativeDevice(device.address, device.name, rssi.toLong())
                    if (devices[found.id] != found) { devices[found.id] = found; emit(NativeEvent(NativeEventKind.DISCOVERED, device = found)) }
                } catch (e: SecurityException) {
                    finishScan(FlutterError("permission_denied", "Bluetooth permission was revoked during discovery."))
                }
            }
        }
        override fun onScanFailed(code: Int) { main.post { stopScan(); emit(NativeEvent(NativeEventKind.ERROR, code = "scan_failed", message = "Bluetooth scan failed ($code).")) } }
        override fun onParsedData(device: BluetoothDevice, record: ScanRecord) {}
        override fun onBatchScanResults(results: MutableList<ScanResult>?) { results?.forEach { onLeScan(it.device, it.rssi, it.scanRecord?.bytes) } }
    }
    override fun connect(deviceId: String, timeoutMillis: Long, callback: (Result<Unit>) -> Unit) = connectDevice(deviceId, timeoutMillis, false, callback)
    private fun connectDevice(deviceId: String, timeoutMillis: Long, internalMaintenance: Boolean, callback: (Result<Unit>) -> Unit) {
        try {
            if (!internalMaintenance && maintenanceLease != null) throw FlutterError("busy", "Maintenance owns the device.")
            timeout(timeoutMillis); initialize()
            if (!android.bluetooth.BluetoothAdapter.checkBluetoothAddress(deviceId)) throw FlutterError("invalid_argument", "Invalid Android device identifier.")
            if (state != NativeConnectionState.DISCONNECTED) throw FlutterError("busy", "Disconnect the current session before connecting.")
            stopScan(); this.deviceId = deviceId
            deviceName = devices[deviceId]?.name
            connectReply = callback
            connection(NativeConnectionState.CONNECTING)
            connectDeadline = Runnable {
                failConnection(FlutterError("timeout", "HeyCyan connection timed out."))
                disconnect()
            }.also { main.postDelayed(it, timeoutMillis) }
            DeviceManager.getInstance().deviceAddress = deviceId
            BleOperateManager.getInstance().apply { setNeedConnect(false); setReConnectMac(deviceId); connectDirectly(deviceId) }
            BleBaseControl.getInstance().setNeedReconnect(false)
        } catch (e: Exception) {
            if (connectReply === callback) { failConnection(e); disconnected(e) } else callback(Result.failure(e))
        }
    }
    private fun failConnection(error: Throwable?) {
        connectDeadline?.let(main::removeCallbacks); connectDeadline = null
        val reply = connectReply; connectReply = null
        reply?.invoke(if (error == null) Result.success(Unit) else Result.failure(error))
    }
    private val bleReceiver = object : QCBluetoothCallbackCloneReceiver() {
        override fun connectStatue(device: BluetoothDevice?, connected: Boolean) {
            main.post {
                if (!initialized || device?.address != deviceId) return@post
                if (connected) {
                    if (state == NativeConnectionState.DISCONNECTING) BleOperateManager.getInstance().disconnect()
                    else deviceName = try { device?.name } catch (_: SecurityException) { null }
                } else disconnected(FlutterError("disconnected", "The glasses disconnected."))
            }
        }
        override fun onServiceDiscovered() {
            main.post {
                if (!initialized || state != NativeConnectionState.CONNECTING) return@post
                LargeDataHandler.getInstance().initEnable()
                BleOperateManager.getInstance().isReady = true
                BleOperateManager.getInstance().setNeedConnect(false)
                BleBaseControl.getInstance().setNeedReconnect(false)
                connection(NativeConnectionState.CONNECTED)
                failConnection(null)
            }
        }
    }
    private val bluetoothReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val bluetooth = availability().bluetoothState
            emit(NativeEvent(NativeEventKind.BLUETOOTH, message = bluetooth))
            if (bluetooth != "poweredOn") disconnected(FlutterError("bluetooth_unavailable", "Bluetooth became unavailable."))
        }
    }
    private val notifyListener = object : GlassesDeviceNotifyListener() {
        override fun parseData(cmdType: Int, response: GlassesDeviceNotifyRsp) {
            val notification = DevicePolicy.notification(response.loadData ?: return) ?: return
            main.post {
                if (!initialized || state != NativeConnectionState.CONNECTED) return@post
                when (notification) {
                    is DeviceNotification.Battery -> emit(NativeEvent(NativeEventKind.BATTERY, battery = NativeBattery(notification.percent.toLong(), notification.charging)))
                    is DeviceNotification.Ip -> { transfer?.onIp(notification.address); preview?.onIp(notification.address) }
                    is DeviceNotification.Photo -> emit(NativeEvent(NativeEventKind.PHOTO_READY))
                    is DeviceNotification.Voice -> emit(NativeEvent(NativeEventKind.VOICE_BUTTON, code = if (notification.pressed) "pressed" else "released"))
                }
            }
        }
    }
    override fun disconnect() {
        if (!VendorOwnership.owns(this) || state == NativeConnectionState.DISCONNECTING) return
        stopScan()
        if (state == NativeConnectionState.DISCONNECTED) return
        val error = FlutterError("cancelled", "Session disconnected by the application.")
        connection(NativeConnectionState.DISCONNECTING)
        cancelOperations(error)
        try {
            BleOperateManager.getInstance().apply { setNeedConnect(false); setReConnectMac(""); disconnect(); isReady = false }
            BleBaseControl.getInstance().setNeedReconnect(false)
        } catch (e: SecurityException) {
            disconnected(error)
            throw FlutterError("permission_denied", "Bluetooth permission was revoked during disconnect.")
        }
        disconnectDeadline = Runnable {
            if (!BleOperateManager.getInstance().isConnected) disconnected(error)
            else emit(NativeEvent(NativeEventKind.ERROR, code = "timeout", message = "Bluetooth is still disconnecting. Wait for disconnected before reconnecting."))
        }.also { main.postDelayed(it, 3000) }
    }
    private fun cancelOperations(error: Throwable) {
        if (!maintenanceReconnect) {
            maintenanceCancel?.invoke(error)
            firmware?.interrupted(error); preview?.interrupted(error)
        }
        failConnection(error)
        transfer?.cancel(error)
        commandLease?.let { finish(it, Result.failure(error)) }
        if (!maintenanceReconnect && firmware == null && preview == null) sessions.invalidate()
    }
    private fun disconnected(error: Throwable) {
        state = NativeConnectionState.DISCONNECTING
        disconnectDeadline?.let(main::removeCallbacks); disconnectDeadline = null
        cancelOperations(error)
        if (initialized) { LargeDataHandler.getInstance().cleanMap(); BleOperateManager.getInstance().isReady = false }
        deviceId = null; deviceName = null
        connection(NativeConnectionState.DISCONNECTED)
    }
    private fun finish(lease: SessionCoordinator.Lease, value: Result<NativeCommandReply>) { onMain {
        if (!sessions.release(lease)) return@onMain
        commandDeadline?.let(main::removeCallbacks); commandDeadline = null
        LargeDataHandler.getInstance().removeBatteryCallBack(BATTERY_KEY)
        LargeDataHandler.getInstance().removeGlassesControlCallback()
        commandLease = null
        val reply = commandReply; commandReply = null
        reply?.invoke(value)
    } }
    override fun execute(request: NativeCommandRequest, callback: (Result<NativeCommandReply>) -> Unit) {
        var lease: SessionCoordinator.Lease? = null
        try {
            readyDevice()
            lease = sessions.acquire() ?: throw FlutterError("busy", "A device command or media transfer is active.")
            val current = lease
            commandLease = current; commandReply = callback
            commandDeadline = Runnable {
                finish(current, Result.failure(FlutterError("timeout", "Device command timed out; reconnect before retrying.")))
                main.post { disconnect() }
            }.also { main.postDelayed(it, if (request.command == NativeCommand.THUMBNAIL) 30000 else 15000) }
            val sdk = LargeDataHandler.getInstance()
            fun ok(reply: NativeCommandReply = NativeCommandReply()) = finish(current, Result.success(reply))
            fun bad(message: String) = finish(current, Result.failure(FlutterError("device_error", message)))
            fun control(bytes: ByteArray, expected: Int, convert: (GlassModelControlResponse) -> NativeCommandReply = { NativeCommandReply() }) {
                sdk.glassesControl(bytes) { _, rsp ->
                    if (rsp == null || rsp.dataType != expected) bad("Unexpected command response.")
                    else if (expected == 1 && rsp.glassWorkType != bytes[2].toInt()) bad("Unexpected command response.")
                    else if (expected == 1 && !DevicePolicy.modeAcknowledged(bytes[2].toInt(), rsp.dataType, rsp.glassWorkType, rsp.errorCode)) bad("Device rejected command (code=${rsp.errorCode}, mode=${rsp.workTypeIng}).")
                    else try { ok(convert(rsp)) } catch (e: FlutterError) { finish(current, Result.failure(e)) }
                }
            }
            when (request.command) {
                NativeCommand.GET_DEVICE_BLUETOOTH_ENABLED, NativeCommand.SET_DEVICE_BLUETOOTH_ENABLED,
                NativeCommand.SEND_VOICE_HEARTBEAT, NativeCommand.SET_AI_SPEAK_MODE -> throw FlutterError("unsupported", "The supplied Android SDK has no verified acknowledged contract for this operation.")
                NativeCommand.DEVICE_INFO -> sdk.syncDeviceInfo { _, rsp -> if (rsp == null) bad("No device information.") else ok(NativeCommandReply(info = NativeDeviceInfo(rsp.hardwareVersion ?: "", rsp.firmwareVersion ?: "", rsp.wifiHardwareVersion ?: "", rsp.wifiFirmwareVersion ?: ""))) }
                NativeCommand.BATTERY -> { sdk.addBatteryCallBack(BATTERY_KEY) { _, rsp ->
                    if (!sessions.owns(current)) return@addBatteryCallBack
                    if (rsp == null || rsp.battery !in 0..100) bad("Invalid battery response.") else {
                        val battery = NativeBattery(rsp.battery.toLong(), rsp.isCharging)
                        emit(NativeEvent(NativeEventKind.BATTERY, battery = battery)); ok(NativeCommandReply(battery = battery))
                    }
                }; sdk.syncBattery() }
                NativeCommand.DEVICE_MAC_ADDRESS -> sdk.syncClassicBluetooth { _, rsp ->
                    val address = DevicePolicy.macAddress(rsp?.btAddress)
                    if (address == null) bad("Invalid vendor Bluetooth MAC address.") else ok(NativeCommandReply(address = address))
                }
                NativeCommand.SYNC_TIME -> sdk.syncTime { _, rsp -> if (rsp == null) bad("Time synchronization failed.") else ok() }
                NativeCommand.MEDIA_SUMMARY -> control(byteArrayOf(2, 4), 4) { rsp ->
                    NativeCommandReply(media = NativeMediaSummary(rsp.imageCount.toLong(), rsp.videoCount.toLong(), rsp.recordCount.toLong()))
                }
                NativeCommand.TAKE_PHOTO, NativeCommand.START_VIDEO, NativeCommand.STOP_VIDEO,
                NativeCommand.START_AUDIO, NativeCommand.STOP_AUDIO, NativeCommand.TAKE_AI_PHOTO,
                NativeCommand.FIND_DEVICE, NativeCommand.START_SPEECH_RECOGNITION, NativeCommand.STOP_SPEECH_RECOGNITION,
                NativeCommand.START_SPEAKING, NativeCommand.STOP_SPEAKING, NativeCommand.START_TRANSLATION, NativeCommand.STOP_TRANSLATION -> {
                    val mode = when (request.command) {
                        NativeCommand.TAKE_PHOTO -> 1; NativeCommand.START_VIDEO -> 2; NativeCommand.STOP_VIDEO -> 3
                        NativeCommand.START_AUDIO -> 8; NativeCommand.STOP_AUDIO -> 12; NativeCommand.TAKE_AI_PHOTO -> 6
                        NativeCommand.FIND_DEVICE -> 13; NativeCommand.START_SPEECH_RECOGNITION -> 7; NativeCommand.STOP_SPEECH_RECOGNITION -> 11
                        NativeCommand.START_SPEAKING -> 16; NativeCommand.STOP_SPEAKING -> 17; NativeCommand.START_TRANSLATION -> 18
                        NativeCommand.STOP_TRANSLATION -> 19; else -> throw FlutterError("unsupported", "Unsupported device mode.")
                    }
                    control(byteArrayOf(2, 1, mode.toByte()), 1)
                }
                NativeCommand.THUMBNAIL -> {
                    val bytes = ByteArrayOutputStream()
                    sdk.getPictureThumbnails { _, complete, chunk -> synchronized(bytes) {
                        if (!sessions.owns(current)) return@synchronized
                        if (bytes.size() + (chunk?.size ?: 0) > 8 * 1024 * 1024) { bad("Thumbnail exceeds 8 MiB."); return@synchronized }
                        if (chunk != null) bytes.write(chunk)
                        if (complete) { if (bytes.size() == 0) bad("Empty thumbnail.") else ok(NativeCommandReply(image = bytes.toByteArray())) }
                    } }
                }
                NativeCommand.GET_VOLUME -> sdk.getVolumeControl { _, rsp ->
                    val value = rsp?.let(VendorVolume::read)
                    if (value == null) bad("Invalid volume response.") else ok(NativeCommandReply(volume = value))
                }
                NativeCommand.SET_VOLUME -> {
                    val v = request.volume ?: throw FlutterError("invalid_argument", "Volume is required.")
                    validateVolume(v)
                    val a = VendorVolume.arguments(v)
                    sdk.setVolumeControl(a[0], a[1], a[2], a[3], a[4], a[5], a[6], a[7], a[8], a[9])
                    sdk.getVolumeControl { _, rsp ->
                        val value = rsp?.let(VendorVolume::read)
                        if (value != v) bad("Volume readback did not match the requested ranges, values and mode.") else ok()
                    }
                }
                NativeCommand.GET_VIDEO_SETTINGS, NativeCommand.GET_AUDIO_SETTINGS, NativeCommand.SET_VIDEO_SETTINGS, NativeCommand.SET_AUDIO_SETTINGS -> {
                    val audio = request.command == NativeCommand.GET_AUDIO_SETTINGS || request.command == NativeCommand.SET_AUDIO_SETTINGS
                    val setting = request.command == NativeCommand.SET_AUDIO_SETTINGS || request.command == NativeCommand.SET_VIDEO_SETTINGS
                    val type = if (audio) 6 else 2
                    val bytes = if (setting) {
                        val r = request.recording ?: throw FlutterError("invalid_argument", "Recording settings are required.")
                        val angle = r.angle ?: 0
                        if (r.durationSeconds !in 1..65535 || angle !in 0..255) throw FlutterError("invalid_argument", "Invalid recording settings.")
                        if (audio && angle != 0L) throw FlutterError("unsupported", "The Android SDK supports only the default audio angle.")
                        byteArrayOf(2, type.toByte(), angle.toByte(), r.durationSeconds.toByte(), (r.durationSeconds shr 8).toByte())
                    } else byteArrayOf(1, type.toByte())
                    fun recording(rsp: GlassModelControlResponse) = NativeRecordingSettings((if (audio) rsp.recordAudioDuration else rsp.videoDuration).toLong(), if (audio) null else (rsp.videoAngle and 255).toLong())
                    if (!setting) control(bytes, type) { rsp -> NativeCommandReply(recording = recording(rsp)) }
                    else sdk.glassesControl(bytes) { _, written ->
                        if (written == null || written.dataType != type) { bad("Unexpected command response."); return@glassesControl }
                        // A write acknowledgement is not proof: read the settings back, as SET_VOLUME does.
                        main.post {
                            if (!sessions.owns(current)) return@post
                            val r = request.recording!!
                            control(byteArrayOf(1, type.toByte()), type) { rsp ->
                                val value = recording(rsp)
                                if (value.durationSeconds != r.durationSeconds || (!audio && value.angle != (r.angle ?: 0L))) throw FlutterError("device_error", "Recording settings readback differs.")
                                NativeCommandReply(recording = value)
                            }
                        }
                    }
                }
                NativeCommand.GET_VOICE_WAKEUP, NativeCommand.SET_VOICE_WAKEUP -> {
                    val setting = request.command == NativeCommand.SET_VOICE_WAKEUP
                    if (setting && request.enabled == null) throw FlutterError("invalid_argument", "Enabled is required.")
                    sdk.aiVoiceWake(setting, request.enabled ?: false) { _, rsp -> if (rsp == null) bad("No voice wakeup response.") else if (setting && rsp.isOpen != request.enabled) bad("Voice wakeup readback differs.") else ok(NativeCommandReply(enabled = rsp.isOpen)) }
                }
                NativeCommand.GET_WEARING_DETECTION, NativeCommand.SET_WEARING_DETECTION -> {
                    val setting = request.command == NativeCommand.SET_WEARING_DETECTION
                    if (setting && request.enabled == null) throw FlutterError("invalid_argument", "Enabled is required.")
                    sdk.wearCheck(setting, request.enabled ?: false) { _, rsp -> if (rsp == null) bad("No wearing detection response.") else if (setting && rsp.isOpen != request.enabled) bad("Wearing detection readback differs.") else ok(NativeCommandReply(enabled = rsp.isOpen)) }
                }
            }
        } catch (e: Exception) { if (lease == null) callback(Result.failure(e)) else finish(lease, Result.failure(e)) }
    }
    override fun beginMediaTransfer(timeoutMillis: Long, callback: (Result<NativeTransfer>) -> Unit) {
        var acquired: SessionCoordinator.Lease? = null
        try {
            timeout(timeoutMillis); readyDevice(); requireReady(true)
            val lease = sessions.acquire() ?: throw FlutterError("busy", "A device command or media transfer is active.")
            acquired = lease
            transferLease = lease
            val manager = HeyCyanMediaTransfer(context, main, deviceId!!, deviceName, ::emit, closed = { error ->
                if (transferLease !== lease) return@HeyCyanMediaTransfer
                transfer = null; transferLease?.let(sessions::release); transferLease = null
                if (error != null && state == NativeConnectionState.CONNECTED) disconnect()
            })
            transfer = manager
            manager.begin(timeoutMillis, callback)
        } catch (e: Exception) {
            acquired?.let(sessions::release); transferLease = null
            callback(Result.failure(e))
        }
    }
    override fun downloadMedia(transferId: String, fileName: String, callback: (Result<NativeMediaFile>) -> Unit) {
        val active = transfer
        if (active == null || active.id != transferId) callback(Result.failure(FlutterError("invalid_transfer", "No matching media session.")))
        else active.download(fileName, callback)
    }
    override fun endMediaTransfer(transferId: String, callback: (Result<Unit>) -> Unit) {
        val active = transfer
        if (active == null || active.id != transferId) { callback(Result.failure(FlutterError("invalid_transfer", "No matching media session."))); return }
        active.end(callback)
    }
    override fun getValidationProfiles() = MaintenancePolicy.profiles(context).map { it.getString("id") }
    override fun getRecoveryStatus() = MaintenanceJournal(context).read()
    private fun foreground() {
        if (activityBinding?.activity?.hasWindowFocus() != true) throw FlutterError("foreground_required", "Start maintenance from the resumed foreground Activity.")
    }
    override fun prepareFirmwareUpdate(profileId: String, wifiPath: String, blePath: String, callback: (Result<NativeMaintenanceStatus>) -> Unit) {
        try {
            val profile = MaintenancePolicy.profile(context, profileId, "firmware")
            readyDevice(); requireReady(true); foreground()
            MaintenancePolicy.requireDevice(profile, deviceId!!)
            val lease = sessions.acquire() ?: throw FlutterError("busy", "The device is in use.")
            maintenanceLease = lease
            val manager = HeyCyanFirmwareUpdate(context, main, deviceId!!, deviceName, profile, ::emit, ::reconnectMaintenance) { _ ->
                if (maintenanceLease === lease) { restoreScreen(); firmware = null; sessions.release(lease); maintenanceLease = null }
            }
            firmware = manager; manager.prepare(wifiPath, blePath, callback)
        } catch (e: Exception) { callback(Result.failure(e)) }
    }
    override fun startFirmwareUpdate(id: String, callback: (Result<NativeMaintenanceStatus>) -> Unit) {
        try { foreground(); requireReady(true)
            val active = firmware?.takeIf { it.id == id } ?: throw FlutterError("invalid_update", "No matching prepared update.")
            if (maintenanceWindow == null) {
                val window = activityBinding!!.activity.window
                screenWasKeptOn = window.attributes.flags and android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON != 0
                maintenanceWindow = window; window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }
            active.start(callback)
        } catch (e: Exception) { callback(Result.failure(e)) }
    }
    private fun restoreScreen() {
        if (!screenWasKeptOn) maintenanceWindow?.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        maintenanceWindow = null
    }
    override fun cancelFirmwareUpdate(id: String, callback: (Result<NativeMaintenanceStatus>) -> Unit) {
        val active = firmware?.takeIf { it.id == id }
        if (active == null) callback(Result.failure(FlutterError("invalid_update", "No matching update."))) else active.cancel(callback)
    }
    private fun reconnectMaintenance(callback: (Result<Unit>) -> Unit) {
        val expected = firmware?.id ?: return
        val address = firmware?.device
        if (address.isNullOrBlank()) { callback(Result.failure(FlutterError("not_connected", "Lost update device identity."))); return }
        maintenanceReconnect = true
        try { disconnect() } catch (e: Exception) { maintenanceReconnect = false; callback(Result.failure(e)); return }
        val expires = android.os.SystemClock.elapsedRealtime() + 10000
        fun poll() {
            if (firmware?.id != expected) { maintenanceReconnect = false; return }
            if (state == NativeConnectionState.DISCONNECTED) {
                connectDevice(address, 30000, true) { result -> maintenanceReconnect = false; callback(result) }
            } else if (android.os.SystemClock.elapsedRealtime() >= expires) {
                maintenanceReconnect = false; callback(Result.failure(FlutterError("timeout", "BLE did not disconnect before firmware verification.")))
            } else main.postDelayed({ poll() }, 100)
        }
        poll()
    }
    private fun freshMaintenanceInfo(lease: SessionCoordinator.Lease, callback: (Result<NativeDeviceInfo>) -> Unit) {
        var done = false
        fun finish(result: Result<NativeDeviceInfo>) {
            if (done || maintenanceLease !== lease) return
            done = true; maintenanceDeadline?.let(main::removeCallbacks); maintenanceDeadline = null; maintenanceCancel = null
            callback(result)
        }
        maintenanceCancel = { finish(Result.failure(it)) }
        maintenanceDeadline = Runnable { finish(Result.failure(FlutterError("timeout", "Fresh maintenance versions timed out."))); disconnect() }.also { main.postDelayed(it, 15000) }
        try { LargeDataHandler.getInstance().syncDeviceInfo { _, rsp -> main.post {
            if (rsp == null) finish(Result.failure(FlutterError("invalid_response", "Fresh maintenance versions unavailable.")))
            else finish(Result.success(NativeDeviceInfo(rsp.hardwareVersion.orEmpty(), rsp.firmwareVersion.orEmpty(), rsp.wifiHardwareVersion.orEmpty(), rsp.wifiFirmwareVersion.orEmpty())))
        } } } catch (e: Exception) { finish(Result.failure(e)) }
    }
    private fun reconcile(previewExit: String?, recoveryId: String?, callback: (Result<NativeMaintenanceStatus>) -> Unit) {
        try {
            initialize()
            if (state != NativeConnectionState.CONNECTED || maintenanceLease != null || transfer != null) throw FlutterError("busy", "Reconnect the same device before reconciliation.")
            val saved = MaintenanceJournal(context).read() ?: throw FlutterError("invalid_update", "No recovery record.")
            if (deviceId != saved.deviceId) throw FlutterError("wrong_device", "Recovery belongs to another device.")
            val feature = if (previewExit != null) "preview" else "firmware"
            if ((previewExit != null && (previewExit != saved.id || saved.phase != "preview_external_exit_required")) || (previewExit == null && saved.phase.startsWith("preview"))) throw FlutterError("invalid_update", "Use the matching recovery/preview acknowledgement.")
            val profile = MaintenancePolicy.profile(context, saved.profileId, feature)
            MaintenancePolicy.requireDevice(profile, saved.deviceId)
            val lease = sessions.acquire() ?: throw FlutterError("busy", "Device is in use.")
            maintenanceLease = lease
            freshMaintenanceInfo(lease) { result ->
                try {
                    val info = result.getOrThrow()
                    val target = previewExit == null && MaintenancePolicy.matches(profile, info, true)
                    if (!target && !MaintenancePolicy.matches(profile, info)) throw FlutterError("recovery_required", "Partial or unknown firmware pair; use the validated recovery procedure.")
                    if (previewExit == null) MaintenancePolicy.recoveryAcknowledgement(saved, target, recoveryId)
                    MaintenanceJournal(context).clear()
                    java.io.File(context.noBackupFilesDir, "cyanbridge-ota/${saved.id}").deleteRecursively()
                    val result = NativeMaintenanceStatus(saved.id, saved.profileId, saved.deviceId, if (previewExit != null) "preview_exit_acknowledged" else if (target) "completed" else "reconciled_original", false, false,
                        message = if (previewExit != null) "Host operator acknowledged external exit; versions match. Device idle was not independently observed." else "Fresh versions reconciled; recovery was acknowledged when required. Idle was not independently observed; no flash replayed.")
                    emit(NativeEvent(NativeEventKind.MAINTENANCE, maintenance = result)); callback(Result.success(result))
                } catch (e: Exception) { callback(Result.failure(e)) }
                finally { if (maintenanceLease === lease) { sessions.release(lease); maintenanceLease = null } }
            }
        } catch (e: Exception) { callback(Result.failure(e)) }
    }
    override fun reconcileFirmwareUpdate(callback: (Result<NativeMaintenanceStatus>) -> Unit) = reconcile(null, null, callback)
    override fun confirmFirmwareRecovery(id: String, callback: (Result<NativeMaintenanceStatus>) -> Unit) = reconcile(null, id, callback)
    override fun confirmPreviewExit(id: String, callback: (Result<NativeMaintenanceStatus>) -> Unit) = reconcile(id, null, callback)
    override fun beginPreview(profileId: String, ssid: String?, password: String?, timeoutMillis: Long, callback: (Result<NativePreview>) -> Unit) {
        try {
            timeout(timeoutMillis); val profile = MaintenancePolicy.profile(context, profileId, "preview")
            readyDevice(); requireReady(true); foreground()
            MaintenancePolicy.requireDevice(profile, deviceId!!)
            val lease = sessions.acquire() ?: throw FlutterError("busy", "The device is in use.")
            maintenanceLease = lease
            val expectedDevice = deviceId!!
            freshMaintenanceInfo(lease) { result ->
                try {
                    val info = result.getOrThrow()
                    if (deviceId != expectedDevice || !MaintenancePolicy.matches(profile, info)) throw FlutterError("firmware_incompatible", "Preview requires exact validated device versions.")
                    foreground()
                val manager = HeyCyanPreview(context, main, deviceId!!, deviceName, profile, textures, ::emit) { _ ->
                    if (maintenanceLease === lease) { preview = null; sessions.release(lease); maintenanceLease = null }
                }
                preview = manager; manager.begin(timeoutMillis, callback)
                } catch (e: Exception) { sessions.release(lease); maintenanceLease = null; callback(Result.failure(e)) }
            }
        } catch (e: Exception) { callback(Result.failure(e)) }
    }
    override fun endPreview(id: String, callback: (Result<Unit>) -> Unit) {
        val active = preview?.takeIf { it.id == id }
        if (active == null) callback(Result.failure(FlutterError("invalid_preview", "No matching preview."))) else active.end(callback)
    }
    override fun dispose() {
        val pendingPermissions = permissionsReply; permissionsReply = null
        pendingPermissions?.invoke(Result.failure(FlutterError("cancelled", "Bridge disposed during permission request.")))
        if (!VendorOwnership.owns(this)) return
        firmware?.interrupted(FlutterError("cancelled", "Bridge disposed."), true); preview?.interrupted(FlutterError("cancelled", "Bridge disposed."))
        try { disconnect() } catch (e: FlutterError) { emit(NativeEvent(NativeEventKind.ERROR, code = e.code, message = e.message)) }
        disconnected(FlutterError("cancelled", "Bridge disposed."))
        unregisterReceivers()
        if (initialized) {
            LargeDataHandler.getInstance().removeOutDeviceListener(LISTENER_ID)
            LargeDataHandler.getInstance().removeBatteryCallBack(BATTERY_KEY)
            initialized = false
        }
        VendorOwnership.release(this)
    }
    private fun unregisterReceivers() {
        if (bleRegistered) { LocalBroadcastManager.getInstance(context).unregisterReceiver(bleReceiver); bleRegistered = false }
        if (bluetoothRegistered) { context.unregisterReceiver(bluetoothReceiver); bluetoothRegistered = false }
    }
    private val lifecycle = object : Application.ActivityLifecycleCallbacks {
        override fun onActivityStopped(activity: Activity) {
            if (activityBinding?.activity !== activity) return
            val error = FlutterError("foreground_required", "Activity stopped during maintenance; reconcile before retrying.")
            maintenanceCancel?.invoke(error); firmware?.interrupted(error, true); preview?.interrupted(error)
        }
        override fun onActivityCreated(activity: Activity, state: android.os.Bundle?) {}
        override fun onActivityStarted(activity: Activity) {}
        override fun onActivityResumed(activity: Activity) {}
        override fun onActivityPaused(activity: Activity) {}
        override fun onActivitySaveInstanceState(activity: Activity, state: android.os.Bundle) {}
        override fun onActivityDestroyed(activity: Activity) {}
    }
    private fun detachActivity() {
        val error = FlutterError("activity_unavailable", "Activity detached during maintenance.")
        maintenanceCancel?.invoke(error); firmware?.interrupted(error, true); preview?.interrupted(error)
        activityBinding?.activity?.application?.unregisterActivityLifecycleCallbacks(lifecycle)
        activityBinding?.removeRequestPermissionsResultListener(this); activityBinding = null
        val reply = permissionsReply; permissionsReply = null
        reply?.invoke(Result.failure(FlutterError("activity_unavailable", "Activity detached during permission request.")))
    }
    override fun onAttachedToActivity(binding: ActivityPluginBinding) { activityBinding = binding; binding.activity.application.registerActivityLifecycleCallbacks(lifecycle); binding.addRequestPermissionsResultListener(this) }
    override fun onDetachedFromActivityForConfigChanges() { detachActivity() }
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) { onAttachedToActivity(binding) }
    override fun onDetachedFromActivity() { detachActivity() }
    private fun timeout(ms: Long) { if (ms !in 1000..120000) throw FlutterError("invalid_argument", "Timeout must be 1–120 seconds.") }
    private fun validateVolume(v: NativeVolume) {
        if (v.mode !in 1..3 || listOf(Triple(v.musicMin, v.musicMax, v.music), Triple(v.callMin, v.callMax, v.call), Triple(v.systemMin, v.systemMax, v.system)).any { (min, max, current) -> min < 0 || max > 255 || max < min || current !in min..max }) throw FlutterError("invalid_argument", "Invalid volume range.")
    }
    companion object { private const val PERMISSION_REQUEST = 0xCB01; private const val LISTENER_ID = 0xCB01; private const val BATTERY_KEY = "flutter_cyanbridge" }
}
