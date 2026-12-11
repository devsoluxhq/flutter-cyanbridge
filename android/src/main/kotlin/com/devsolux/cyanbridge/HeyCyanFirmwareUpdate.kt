// SPDX-License-Identifier: Apache-2.0
package com.devsolux.cyanbridge

import android.content.Context
import android.os.Handler
import android.os.PowerManager
import com.oudmon.ble.base.communication.LargeDataHandler
import com.oudmon.ble.base.communication.bigData.resp.GlassesDeviceNotifyListener
import com.oudmon.ble.base.communication.bigData.resp.GlassesDeviceNotifyRsp
import org.json.JSONObject
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

internal class HeyCyanFirmwareUpdate(
    private val context: Context, private val main: Handler,
    val device: String, private val name: String?, val profile: JSONObject,
    private val emit: (NativeEvent) -> Unit,
    private val reconnect: ((Result<Unit>) -> Unit) -> Unit,
    private val closed: (Throwable?) -> Unit,
) {
    val id = UUID.randomUUID().toString()
    var reconnecting = false; private set
    private var terminal = false
    private var unsafe = false
    private var phase = "preparing"
    private var deadline: Runnable? = null
    private var overall: Runnable? = null
    private var reply: ((Result<NativeMaintenanceStatus>) -> Unit)? = null
    private var network: HeyCyanMediaTransfer? = null
    private var server: FirmwareHttpServer? = null
    private var dfu: BleDfuManager? = null
    private var wake: PowerManager.WakeLock? = null
    private var progressMark = -1
    private val journal = MaintenanceJournal(context)
    private val directory = File(context.noBackupFilesDir, "cyanbridge-ota/$id")
    private val wifi = File(directory, "firmware.swu")
    private val ble = File(directory, "firmware.bin")
    private val worker = Executors.newSingleThreadExecutor()
    private val spec get() = profile.getJSONObject("firmware")
    private fun status(message: String? = null, progress: Int? = null) = NativeMaintenanceStatus(id, profile.getString("id"), device, phase, unsafe, !unsafe && !terminal, progress?.toLong(), message)
    private fun stage(value: String, timeout: Long = 15000, action: () -> Unit) {
        if (terminal) return
        try {
        phase = value
        progressMark = -1
        journal.write(status())
        emit(NativeEvent(NativeEventKind.MAINTENANCE, maintenance = status()))
        deadline?.let(main::removeCallbacks)
        deadline = Runnable { fail(FlutterError("timeout", "$value timed out; device outcome may require recovery.")) }.also { main.postDelayed(it, timeout) }
        action() } catch (e: Exception) { fail(e) }
    }
    private fun readInfo(callback: (NativeDeviceInfo) -> Unit) {
        val expected = phase
        LargeDataHandler.getInstance().syncDeviceInfo { _, rsp -> main.post {
            if (terminal || phase != expected) return@post
            if (rsp == null) { fail(FlutterError("invalid_response", "Missing fresh firmware versions.")); return@post }
            callback(NativeDeviceInfo(rsp.hardwareVersion.orEmpty(), rsp.firmwareVersion.orEmpty(), rsp.wifiHardwareVersion.orEmpty(), rsp.wifiFirmwareVersion.orEmpty()))
        } }
    }
    private fun checkBattery(action: () -> Unit) {
        val expected = phase
        val sdk = LargeDataHandler.getInstance()
        sdk.addBatteryCallBack(id) { _, rsp -> main.post {
            if (terminal || phase != expected) return@post
            sdk.removeBatteryCallBack(id)
            if (rsp == null || rsp.battery !in spec.getInt("minimumBattery")..100 || (spec.getBoolean("chargingRequired") && !rsp.isCharging)) {
                fail(FlutterError("insufficient_power", "Fresh battery/charging state does not meet this validated firmware policy.")); return@post
            }; action()
        } }; sdk.syncBattery()
    }
    fun prepare(wifiPath: String, blePath: String, callback: (Result<NativeMaintenanceStatus>) -> Unit) {
        reply = callback
        stage("preparing") { readInfo { info ->
            if (!MaintenancePolicy.matches(profile, info)) { fail(FlutterError("firmware_incompatible", "Exact hardware/base firmware pair does not match.")); return@readInfo }
            checkBattery {
                stage("staging", 120000) {
                    worker.execute {
                        try {
                            if (!directory.mkdirs()) throw java.io.IOException("Cannot create private firmware staging directory.")
                            MaintenancePolicy.stage(wifiPath, wifi, spec.getLong("wifiBytes"), spec.getString("wifiSha256"))
                            MaintenancePolicy.stage(blePath, ble, spec.getLong("bleBytes"), spec.getString("bleSha256"))
                            main.post {
                                if (terminal) { directory.deleteRecursively(); return@post }
                                try {
                                    phase = "prepared"; deadline?.let(main::removeCallbacks); journal.write(status())
                                    val result = reply; reply = null; result?.invoke(Result.success(status()))
                                    deadline = Runnable { fail(FlutterError("timeout", "Prepared firmware session expired.")) }.also { main.postDelayed(it, 120000) }
                                } catch (e: Exception) { fail(e) }
                            }
                        } catch (e: Exception) { main.post { fail(e) } }
                    }
                }
            }
        } }
    }
    fun start(callback: (Result<NativeMaintenanceStatus>) -> Unit) {
        if (terminal || phase != "prepared" || reply != null) { callback(Result.failure(FlutterError("invalid_update", "No prepared firmware session."))); return }
        reply = callback
        try { MaintenancePolicy.validate(profile, "firmware", System.currentTimeMillis()) }
        catch (e: Exception) { fail(e); return }
        stage("rechecking") { readInfo { info ->
            if (!MaintenancePolicy.matches(profile, info)) { fail(FlutterError("firmware_incompatible", "Device versions changed after preflight.")); return@readInfo }
            checkBattery { startWifi() }
        } }
    }
    private fun startWifi() {
        try {
            wake = context.getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "CyanBridge:Firmware").apply { setReferenceCounted(false); acquire(WAKE_MILLIS) }
            armOverall()
            // A mode transition is conservatively considered unsafe until reconciled.
            unsafe = true
            stage("wifi_starting", 60000) {
                LargeDataHandler.getInstance().addOutDeviceListener(OTA_SLOT, listener)
                network = HeyCyanMediaTransfer(context, main, device, name, emit,
                    { error -> if (error != null) fail(error) }, deviceMode = 5,
                    networkReady = { _, glassesIp, local ->
                        stage("wifi_flashing", WIFI_FLASH_MILLIS) {
                            val service = FirmwareHttpServer(wifi, local, glassesIp) { error -> main.post { if (phase == "wifi_flashing") fail(error) } }
                            server = service
                            val url = service.start()
                            LargeDataHandler.getInstance().writeIpToSoc(url) { _, rsp -> main.post {
                                if (!terminal && phase == "wifi_flashing" && rsp == null) fail(FlutterError("device_error", "Missing OTA URL acknowledgement."))
                            } }
                        }
                    }).also { it.begin(60000) { result -> result.exceptionOrNull()?.let(::fail) } }
            }
        } catch (e: Exception) { fail(e) }
    }
    private val listener = object : GlassesDeviceNotifyListener() {
        override fun parseData(cmdType: Int, response: GlassesDeviceNotifyRsp) {
            val data = response.loadData?.clone() ?: return
            main.post {
                if (terminal || data.size < 7) return@post
                when (data[6].toInt() and 255) {
                    8 -> if (data.size >= 11) network?.onIp((7..10).joinToString(".") { (data[it].toInt() and 255).toString() })
                    4 -> if (phase == "wifi_flashing" && data.size >= 10) {
                        val percent = (data[7].toInt() and 255).coerceAtMost(100)
                        progressed(percent, WIFI_FLASH_MILLIS)
                        emit(NativeEvent(NativeEventKind.MAINTENANCE, maintenance = status(progress = percent)))
                    }
                    7 -> if (phase == "wifi_flashing") {
                        if (data.size < 8 || (data[7].toInt() and 255) != 1) fail(FlutterError("device_error", "Device reported unsuccessful Wi-Fi OTA."))
                        else afterWifi()
                    }
                    9 -> if (data.size >= 8 && (data[7].toInt() and 255) != 255) fail(FlutterError("device_error", "Device reported Wi-Fi failure."))
                }
            }
        }
    }
    private fun afterWifi() {
        stage("wifi_teardown", 10000) {
            server?.close(); server = null
            val active = network; network = null
            active?.closeNetwork { error ->
                if (error != null) fail(error) else {
                    LargeDataHandler.getInstance().removeOutDeviceListener(OTA_SLOT)
                    reconnectAndRead(false)
                }
            } ?: reconnectAndRead(false)
        }
    }
    private fun reconnectAndRead(final: Boolean) {
        reconnecting = true
        stage(if (final) "verifying" else "ble_readiness", 45000) {
            reconnect { result -> main.post {
                if (terminal) return@post
                reconnecting = false
                result.fold(onSuccess = { readInfo { info ->
                    if (final) {
                        if (!MaintenancePolicy.matches(profile, info, true)) fail(FlutterError("version_mismatch", "Both target versions were not observed after update.")) else finish()
                    } else {
                        val d = profile.getJSONObject("device")
                        if (info.hardware != d.getString("hardware") || info.wifiHardware != d.getString("wifiHardware") || info.wifiFirmware != spec.getString("targetWifi") || info.firmware != d.getString("firmware")) fail(FlutterError("version_mismatch", "Unexpected intermediate chip versions; BLE DFU was not started."))
                        else checkBattery { startBle() }
                    }
                } }, onFailure = ::fail)
            } }
        }
    }
    private fun startBle() {
        stage("ble_flashing", BLE_FLASH_MILLIS) {
            val manager = BleDfuManager(); dfu = manager
            manager.startDfu(ble, { percent -> main.post { if (!terminal && phase == "ble_flashing") { progressed(percent, BLE_FLASH_MILLIS); emit(NativeEvent(NativeEventKind.MAINTENANCE, maintenance = status(progress = percent))) } } },
                { main.post { if (!terminal && phase == "ble_flashing") { dfu = null; reconnectAndRead(true) } } },
                { message -> main.post { fail(FlutterError("dfu_error", message)) } })
        }
    }
    fun cancel(callback: (Result<NativeMaintenanceStatus>) -> Unit) {
        if (unsafe) { callback(Result.failure(FlutterError("cancellation_unsafe", "No verified mid-flash abort. Keep power and connection; reconcile any interruption."))); return }
        if (terminal) { callback(Result.failure(FlutterError("invalid_update", "Update session has ended."))); return }
        phase = "cancelled"; terminal = true; val value = status(); val pending = reply; reply = null
        cleanup {
            try { journal.clear(); pending?.invoke(Result.failure(FlutterError("cancelled", "Preflight cancelled."))); callback(Result.success(value)); closed(null) }
            catch (e: Exception) { pending?.invoke(Result.failure(e)); callback(Result.failure(e)); closed(e) }
        }
    }
    fun interrupted(error: Throwable, force: Boolean = false) {
        val expectedReboot = phase == "wifi_teardown" && (error as? FlutterError)?.code == "disconnected"
        if (force || (!reconnecting && !expectedReboot)) fail(error)
    }
    private fun finish() {
        phase = "completed"; unsafe = false; terminal = true
        val result = reply; reply = null
        cleanup {
            try { journal.clear(); emit(NativeEvent(NativeEventKind.MAINTENANCE, maintenance = status())); result?.invoke(Result.success(status())); closed(null) }
            catch (e: Exception) { result?.invoke(Result.failure(e)); closed(e) }
        }
    }
    private fun fail(error: Throwable) {
        if (terminal) return
        terminal = true; phase = if (unsafe) "interrupted" else "failed"
        val value = status(error.message)
        try { if (unsafe) journal.write(value) else journal.clear() } catch (e: Exception) { emit(NativeEvent(NativeEventKind.ERROR, code = "journal_error", message = e.message)) }
        val result = reply; reply = null
        cleanup { emit(NativeEvent(NativeEventKind.MAINTENANCE, maintenance = value)); result?.invoke(Result.failure(error)); closed(error) }
    }
    private fun cleanup(done: () -> Unit) {
        deadline?.let(main::removeCallbacks); overall?.let(main::removeCallbacks)
        server?.close(); server = null; dfu?.cancel(); dfu = null
        LargeDataHandler.getInstance().removeBatteryCallBack(id)
        LargeDataHandler.getInstance().removeOutDeviceListener(OTA_SLOT)
        worker.shutdown()
        if (wake?.isHeld == true) wake?.release(); wake = null
        val active = network; network = null
        fun complete() { if (!unsafe) directory.deleteRecursively(); done() }
        if (active == null) complete() else active.closeNetwork { error ->
            if (error != null) emit(NativeEvent(NativeEventKind.ERROR, code = "network_cleanup", message = error.message))
            complete()
        }
    }
    private fun armOverall() {
        overall?.let(main::removeCallbacks)
        overall = Runnable { fail(FlutterError("timeout", "Overall update deadline exceeded.")) }.also { main.postDelayed(it, OVERALL_MILLIS) }
    }
    /**
     * Advancing flash progress proves the device is still writing. A fixed budget
     * would abort a slow but healthy flash mid-write, so new progress re-arms the
     * phase deadline as an inactivity limit, the overall deadline and the wake lock.
     * Deadlines only ever lengthen while progress advances; a stall still fails.
     */
    private fun progressed(percent: Int, inactivity: Long) {
        if (percent <= progressMark) return
        progressMark = percent
        val current = phase
        deadline?.let(main::removeCallbacks)
        deadline = Runnable { fail(FlutterError("timeout", "$current timed out; device outcome may require recovery.")) }.also { main.postDelayed(it, inactivity) }
        armOverall()
        wake?.acquire(WAKE_MILLIS)
    }
    companion object {
        const val OTA_SLOT = 1
        private const val OVERALL_MILLIS = 590_000L
        private const val WAKE_MILLIS = 600_000L
        private const val WIFI_FLASH_MILLIS = 300_000L
        private const val BLE_FLASH_MILLIS = 180_000L
    }
}
