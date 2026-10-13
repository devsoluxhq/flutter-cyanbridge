// SPDX-License-Identifier: Apache-2.0
package com.devsolux.cyanbridge

import android.content.Context
import android.util.AtomicFile
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.security.MessageDigest

/** Trust comes from the host's signed app bundle, not caller-supplied Dart booleans. */
internal object MaintenancePolicy {
    const val SDK_HASH = "10b88d83b21a97235e264751362605ce94d3d686395f98cd47a9964aff48f8c3"
    fun profiles(context: Context): List<JSONObject> {
        val bytes = try { context.assets.open("cyanbridge-validation.json").use { bounded(it, 262144) } }
        catch (_: java.io.FileNotFoundException) { return emptyList() }
        if (bytes.size > 262144) fail("validation_invalid", "Validation bundle exceeds 256 KiB.")
        return parse(String(bytes, Charsets.UTF_8), "android", SDK_HASH)
    }
    fun parse(text: String, platform: String, hash: String): List<JSONObject> {
        val root = JSONObject(text)
        if (integer(root, "schemaVersion") != 1L || root.getString("sdkSha256") != hash || root.getString("platform") != platform) fail("validation_invalid", "Validation bundle does not match this SDK/platform.")
        val array = root.getJSONArray("profiles")
        if (array.length() > 100) fail("validation_invalid", "Too many validation profiles.")
        val result = (0 until array.length()).map { array.getJSONObject(it) }
        if (result.map { it.getString("id") }.distinct().size != result.size) fail("validation_invalid", "Duplicate profile ID.")
        return result
    }
    fun profile(context: Context, id: String, feature: String): JSONObject {
        val p = profiles(context).singleOrNull { it.getString("id") == id }
            ?: fail("hardware_validation_required", "Bundle an exact, reviewed cyanbridge-validation.json profile before using $feature.")
        validate(p, feature, System.currentTimeMillis())
        return p
    }
    fun validate(p: JSONObject, feature: String, now: Long) {
        if (!text(p, "id").matches(Regex("[A-Za-z0-9_.-]{1,128}"))) fail("validation_invalid", "Invalid profile ID.")
        text(p, "model"); text(p, "validationEvidence")
        if (integer(p, "expiresAtMillis") <= now) fail("hardware_validation_required", "Hardware validation has expired.")
        val ids = p.getJSONArray("deviceIds")
        if (ids.length() !in 1..100 || (0 until ids.length()).any { !ids.getString(it).matches(Regex("[0-9A-Fa-f]{2}(:[0-9A-Fa-f]{2}){5}")) }) fail("validation_invalid", "Validated physical Android device identifiers are required.")
        val device = p.getJSONObject("device")
        listOf("hardware", "firmware", "wifiHardware", "wifiFirmware").forEach { text(device, it) }
        val f = p.getJSONObject(feature)
        if (feature == "firmware") {
            listOf("recoveryEvidence", "compatibilityEvidence", "authenticityEvidence", "protocolEvidence", "targetWifi", "targetBle").forEach { text(f, it) }
            if (f.getString("targetWifi") == device.getString("wifiFirmware") || f.getString("targetBle") == device.getString("firmware")) fail("validation_invalid", "Both paired target versions must differ from their base versions so readback can distinguish partial updates.")
            for (chip in listOf("wifi", "ble")) {
                if (!f.getString("${chip}Sha256").matches(Regex("[a-f0-9]{64}"))) fail("validation_invalid", "Invalid firmware SHA-256.")
                val limit = if (chip == "ble") 12_288_000L else 512L * 1024 * 1024
                if (integer(f, "${chip}Bytes") !in 1..limit) fail("validation_invalid", "Firmware exceeds supported transport size.")
            }
            if (integer(f, "minimumBattery") !in 1L..100L) fail("validation_invalid", "A vendor-approved battery threshold is required.")
            if (f.get("chargingRequired") !is Boolean) fail("validation_invalid", "Charging policy must be boolean.")
        } else {
            listOf("activationEvidence", "exitEvidence", "networkEvidence").forEach { text(f, it) }
            if (f.getString("activation") != "external" || f.getString("codec") != "H264" || f.getString("transport") != "tcp") fail("unsupported", "Only validated external activation with H264 over RTSP/TCP is supported.")
            val path = f.getString("path")
            if (!path.startsWith('/') || !path.matches(Regex("/[A-Za-z0-9_./-]*")) || path.contains("..") || integer(f, "port") !in 1L..65535L) fail("validation_invalid", "Invalid RTSP endpoint.")
        }
    }
    fun matches(p: JSONObject, v: NativeDeviceInfo, target: Boolean = false): Boolean {
        val d = p.getJSONObject("device")
        return d.getString("hardware") == v.hardware && d.getString("wifiHardware") == v.wifiHardware &&
            (if (target) p.getJSONObject("firmware").getString("targetBle") else d.getString("firmware")) == v.firmware &&
            (if (target) p.getJSONObject("firmware").getString("targetWifi") else d.getString("wifiFirmware")) == v.wifiFirmware
    }
    fun recoveryAcknowledgement(saved: NativeMaintenanceStatus, target: Boolean, id: String?) {
        if (id != null && id != saved.id) fail("invalid_update", "Recovery acknowledgement belongs to another operation.")
        if (saved.requiresRecovery && !target && id == null) fail("recovery_confirmation_required", "Original versions do not prove OTA stopped. Perform the validated recovery procedure, then explicitly acknowledge it.")
    }
    fun requireDevice(p: JSONObject, id: String) {
        val ids = p.getJSONArray("deviceIds")
        if ((0 until ids.length()).none { ids.getString(it).equals(id, ignoreCase = true) }) fail("hardware_validation_required", "This physical device has no acceptance record in the selected profile.")
    }
    fun stage(source: String, target: File, bytes: Long, hash: String) {
        val input = File(source)
        if (!input.isAbsolute || !input.isFile || input.length() != bytes) fail("artifact_invalid", "Artifact is not a regular file with the approved size.")
        val digest = MessageDigest.getInstance("SHA-256")
        try {
            FileInputStream(input).use { src -> target.outputStream().use { out ->
                val buffer = ByteArray(65536); var total = 0L
                while (true) { val n = src.read(buffer); if (n < 0) break; total += n
                    if (total > bytes) fail("artifact_invalid", "Artifact changed while staging.")
                    digest.update(buffer, 0, n); out.write(buffer, 0, n)
                }
                out.fd.sync()
                if (total != bytes || digest.digest().joinToString("") { "%02x".format(it) } != hash) fail("artifact_invalid", "Artifact hash/size does not match approved firmware.")
            } }
        } catch (e: Exception) { target.delete(); throw e }
    }
    fun bounded(input: java.io.InputStream, limit: Int): ByteArray {
        val out = java.io.ByteArrayOutputStream(); val buffer = ByteArray(8192)
        while (true) { val n = input.read(buffer); if (n < 0) break
            if (out.size() + n > limit) fail("invalid_response", "Input exceeds limit.")
            out.write(buffer, 0, n)
        }; return out.toByteArray()
    }
    fun integer(p: JSONObject, key: String): Long {
        val value = p.get(key)
        if (value !is Number || !value.toDouble().isFinite() || value.toDouble() % 1.0 != 0.0 || value.toDouble() >= 9223372036854775808.0) fail("validation_invalid", "Invalid integer $key.")
        return value.toLong()
    }
    fun text(p: JSONObject, key: String): String {
        val value = p.get(key) as? String ?: fail("validation_invalid", "$key must be a string.")
        if (value.isBlank() || value.length > 4096) fail("validation_invalid", "Missing or oversized $key.")
        return value
    }
    fun fail(code: String, message: String): Nothing = throw FlutterError(code, message)
}

/** Atomic checkpoints are written BEFORE entering any irreversible device stage. */
internal class MaintenanceJournal(context: Context) {
    private val file = AtomicFile(File(context.noBackupFilesDir, "cyanbridge-maintenance.json"))
    fun read(): NativeMaintenanceStatus? {
        if (!file.baseFile.exists() && !File(file.baseFile.path + ".bak").exists()) return null
        try { return decode(JSONObject(String(file.openRead().use { MaintenancePolicy.bounded(it, 16384) }, Charsets.UTF_8)))
        } catch (e: Exception) { throw FlutterError("recovery_required", "Unreadable maintenance journal; preserve it and use the documented hardware recovery procedure.") }
    }
    companion object {
        internal fun decode(j: JSONObject): NativeMaintenanceStatus {
            fun identity(key: String): String = (j.get(key) as? String)?.takeIf { it.isNotBlank() }
                ?: throw java.io.IOException("Invalid journal identity")
            val id = identity("id")
            if (java.util.UUID.fromString(id).toString() != id.lowercase()) throw java.io.IOException("Invalid journal identity")
            val recovery = j.get("requiresRecovery") as? Boolean ?: throw java.io.IOException("Invalid recovery flag")
            return NativeMaintenanceStatus(id, identity("profileId"), identity("deviceId"), identity("phase"), recovery, false, message = j.optString("message"))
        }
    }
    fun write(s: NativeMaintenanceStatus) {
        val data = JSONObject().put("id", s.id).put("profileId", s.profileId).put("deviceId", s.deviceId).put("phase", s.phase).put("requiresRecovery", s.requiresRecovery).put("message", s.message).toString().toByteArray()
        val out = file.startWrite()
        try { out.write(data); out.fd.sync(); file.finishWrite(out) } catch (e: Exception) { file.failWrite(out); throw e }
    }
    fun clear() {
        file.delete()
        if (file.baseFile.exists() || File(file.baseFile.path + ".bak").exists() || File(file.baseFile.path + ".new").exists()) throw FlutterError("journal_error", "Cannot clear maintenance journal.")
    }
}
