// SPDX-License-Identifier: Apache-2.0
package com.devsolux.cyanbridge

import java.util.Locale

/** Device identity, network peer and single-session policies. */
internal object DevicePolicy {
    val supportedCommands: List<NativeCommand> get() = NativeCommand.entries.filterNot {
        it in setOf(NativeCommand.GET_DEVICE_BLUETOOTH_ENABLED, NativeCommand.SET_DEVICE_BLUETOOTH_ENABLED, NativeCommand.SEND_VOICE_HEARTBEAT, NativeCommand.SET_AI_SPEAK_MODE)
    }
    fun macAddress(value: String?): String? = value?.takeIf { it.matches(Regex("[0-9A-Fa-f]{2}(:[0-9A-Fa-f]{2}){5}")) }?.uppercase(Locale.US)
    /**
     * Device modes whose status byte the supplied SDK parses into `errorCode`.
     * For every other mode the SDK leaves its constructor default of 1, so the
     * echoed mode is the only acknowledgement available.
     */
    private val statusModes = setOf(1, 2, 4, 6, 7, 8, 11, 12, 18)
    fun modeAcknowledged(mode: Int, responseType: Int?, workType: Int?, errorCode: Int?): Boolean =
        responseType == 1 && workType == mode && (mode !in statusModes || errorCode == 0)
    fun transferExitError(connected: Boolean, responseType: Int? = null, workType: Int? = null, errorCode: Int? = null): FlutterError? = when {
        !connected -> FlutterError("device_exit_unconfirmed", "Bluetooth disconnected before transfer exit was acknowledged. Reconnect and verify device state.")
        !modeAcknowledged(9, responseType, workType, errorCode) -> FlutterError("device_error", "Device did not acknowledge transfer exit.")
        else -> null
    }
    fun safeName(name: String): Boolean = name.isNotEmpty() && name.toByteArray(Charsets.UTF_8).size <= 255 && name != "." && name != ".." &&
        name.none { it == '/' || it == '\\' || it.code < 32 || it.code == 127 }
    fun manifest(text: String): List<String> {
        if (text.length > 1_048_576) throw FlutterError("invalid_manifest", "Media manifest exceeds 1 MiB.")
        val names = text.lineSequence().map(String::trim).filter(String::isNotEmpty).toList()
        if (names.size > 5000 || names.any { !safeName(it) }) throw FlutterError("invalid_manifest", "Unsafe or excessive media filenames.")
        return names.distinct()
    }
    fun ipv4(value: String): Boolean {
        val parts = value.split('.')
        return parts.size == 4 && parts.all { it.length in 1..3 && it.all(Char::isDigit) && (it == "0" || !it.startsWith('0')) && it.toInt() in 0..255 } &&
            (parts[0] == "10" || (parts[0] == "192" && parts[1] == "168") || (parts[0] == "172" && parts[1].toInt() in 16..31) || (parts[0] == "169" && parts[1] == "254"))
    }
    /** True when [target] lies in [local]'s prefix; API-24-safe replacement for IpPrefix. */
    fun sameSubnet(local: java.net.InetAddress, prefixLength: Int, target: java.net.InetAddress): Boolean {
        val a = local.address; val b = target.address
        if (a.size != b.size || prefixLength !in 0..a.size * 8) return false
        for (bit in 0 until prefixLength) {
            val mask = 0x80 ushr (bit % 8)
            if ((a[bit / 8].toInt() and mask) != (b[bit / 8].toInt() and mask)) return false
        }
        return true
    }
    fun officialPeer(peer: String?, deviceName: String?, mac: String): Boolean {
        val address = mac.replace(":", "").uppercase(Locale.US)
        val name = deviceName.orEmpty()
        val parts = name.split('_')
        val base = if (parts.size > 1) (if (parts.size > 2) parts.last() else parts.first()).take(20) else name
        return !peer.isNullOrBlank() && address.isNotEmpty() &&
            (peer.equals("${base}_$address", true) || peer.endsWith(address, true))
    }
    fun notification(data: ByteArray): DeviceNotification? {
        if (data.size < 7) return null
        fun unsigned(index: Int) = data[index].toInt() and 255
        return when (unsigned(6)) {
            0x05 -> if (data.size >= 9 && unsigned(7) <= 100) DeviceNotification.Battery(unsigned(7), unsigned(8) == 1) else null
            0x08 -> if (data.size >= 11) data.sliceArray(7..10).joinToString(".") { (it.toInt() and 255).toString() }.let { if (ipv4(it)) DeviceNotification.Ip(it) else null } else null
            0x02 -> DeviceNotification.Photo
            0x03 -> if (data.size >= 8) DeviceNotification.Voice(unsigned(7) == 1) else null
            else -> null
        }
    }
}
internal sealed class DeviceNotification {
    data class Battery(val percent: Int, val charging: Boolean) : DeviceNotification()
    data class Ip(val address: String) : DeviceNotification()
    data class Voice(val pressed: Boolean) : DeviceNotification()
    data object Photo : DeviceNotification()
}

/** Identity leases prevent an obsolete callback from releasing a newer operation. */
internal class SessionCoordinator {
    class Lease internal constructor()
    private var active: Lease? = null
    @Synchronized fun acquire(): Lease? = if (active != null) null else Lease().also { active = it }
    @Synchronized fun owns(lease: Lease): Boolean = active === lease
    @Synchronized fun release(lease: Lease): Boolean = if (active === lease) { active = null; true } else false
    @Synchronized fun invalidate() { active = null }
}
internal object VendorOwnership {
    private var owner: Any? = null
    @Synchronized fun acquire(candidate: Any): Boolean = if (owner == null || owner === candidate) { owner = candidate; true } else false
    @Synchronized fun owns(candidate: Any): Boolean = owner === candidate
    @Synchronized fun release(candidate: Any) { if (owner === candidate) owner = null }
}

/** Joins repeated close requests, including reentrant failure cleanup. Main thread only. */
internal class CleanupCallbacks {
    private var finished = false
    private var error: Throwable? = null
    private val waiting = mutableListOf<(Throwable?) -> Unit>()
    fun onComplete(callback: (Throwable?) -> Unit) {
        if (finished) callback(error) else waiting.add(callback)
    }
    fun complete(result: Throwable?) {
        if (finished) return
        finished = true; error = result
        val callbacks = waiting.toList(); waiting.clear()
        callbacks.forEach { it(result) }
    }
}
