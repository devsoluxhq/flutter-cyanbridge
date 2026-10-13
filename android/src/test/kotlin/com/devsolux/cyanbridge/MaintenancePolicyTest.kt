package com.devsolux.cyanbridge

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.security.MessageDigest
import javax.net.SocketFactory

class MaintenancePolicyTest {
    private fun fixture() = JSONObject("""{
      "id":"synthetic-test-only", "model":"fixture", "deviceIds":["AA:BB:CC:DD:EE:FF"], "validationEvidence":"fixture", "expiresAtMillis":2000,
      "device":{"hardware":"h","firmware":"b0","wifiHardware":"w","wifiFirmware":"w0"},
      "firmware":{"recoveryEvidence":"fixture","compatibilityEvidence":"fixture","authenticityEvidence":"fixture","protocolEvidence":"fixture",
        "targetWifi":"w1","targetBle":"b1","wifiSha256":"${"a".repeat(64)}","bleSha256":"${"b".repeat(64)}","wifiBytes":10,"bleBytes":10,"minimumBattery":50,"chargingRequired":true},
      "preview":{"activation":"external","codec":"H264","transport":"tcp","activationEvidence":"fixture","exitEvidence":"fixture","networkEvidence":"fixture","path":"/validated","port":554}
    }""")
    private fun reject(block: () -> Unit) { try { block(); fail("Expected rejection") } catch (_: FlutterError) {} }
    @Test fun validationRejectsExpiryMissingRecoveryAndOversizedImages() {
        MaintenancePolicy.validate(fixture(), "firmware", 1000)
        reject { MaintenancePolicy.validate(fixture(), "firmware", 2000) }
        val recovery = fixture(); recovery.getJSONObject("firmware").remove("recoveryEvidence")
        try { MaintenancePolicy.validate(recovery,"firmware",1000); fail() } catch (_: Exception) {}
        val size = fixture(); size.getJSONObject("firmware").put("bleBytes",12288001)
        reject { MaintenancePolicy.validate(size,"firmware",1000) }
    }
    @Test fun stringPowerThresholdsCannotCoerceIntoApproval() {
        val p=fixture(); p.getJSONObject("firmware").put("minimumBattery","50")
        reject { MaintenancePolicy.validate(p,"firmware",1000) }
        val b=fixture(); b.getJSONObject("firmware").put("chargingRequired","true")
        reject { MaintenancePolicy.validate(b,"firmware",1000) }
    }
    @Test fun originalVersionsCannotUnlockAnUnsafeInterruptedUpdateWithoutAcknowledgement() {
        val saved = NativeMaintenanceStatus("operation", "fixture", "device", "interrupted", true, false)
        reject { MaintenancePolicy.recoveryAcknowledgement(saved, false, null) }
        reject { MaintenancePolicy.recoveryAcknowledgement(saved, false, "other") }
        MaintenancePolicy.recoveryAcknowledgement(saved, false, "operation")
        MaintenancePolicy.recoveryAcknowledgement(saved, true, null)
        MaintenancePolicy.recoveryAcknowledgement(saved.copy(requiresRecovery = false), false, null)
    }
    @Test fun exactPairsRejectPartialUpdates() {
        val p=fixture()
        assertTrue(MaintenancePolicy.matches(p,NativeDeviceInfo("h","b0","w","w0")))
        assertTrue(MaintenancePolicy.matches(p,NativeDeviceInfo("h","b1","w","w1"),true))
        val partial=NativeDeviceInfo("h","b0","w","w1")
        assertFalse(MaintenancePolicy.matches(p,partial)); assertFalse(MaintenancePolicy.matches(p,partial,true))
        assertFalse(MaintenancePolicy.matches(p,NativeDeviceInfo("other","b1","w","w1"),true))
    }
    @Test fun previewRejectsGuessedActivationTraversalAndUdp() {
        MaintenancePolicy.validate(fixture(),"preview",1000)
        for ((key,value) in listOf("activation" to "ble", "transport" to "udp", "path" to "/../reset")) {
            val p=fixture(); p.getJSONObject("preview").put(key,value)
            reject { MaintenancePolicy.validate(p,"preview",1000) }
        }
    }
    @Test fun acceptanceBelongsToTheRecordedPhysicalUnit() {
        MaintenancePolicy.requireDevice(fixture(), "AA:BB:CC:DD:EE:FF")
        reject { MaintenancePolicy.requireDevice(fixture(), "11:22:33:44:55:66") }
    }
    @Test fun bundlePinsPlatformAndSdk() {
        val text=JSONObject().put("schemaVersion",1).put("sdkSha256",MaintenancePolicy.SDK_HASH).put("platform","android").put("profiles", org.json.JSONArray()).toString()
        assertTrue(MaintenancePolicy.parse(text,"android",MaintenancePolicy.SDK_HASH).isEmpty())
        reject { MaintenancePolicy.parse(text,"ios",MaintenancePolicy.SDK_HASH) }
        reject { MaintenancePolicy.parse(text,"android","wrong") }
    }
    @Test fun stagingCopiesApprovedBytesAndRemovesWrongDigest() {
        val input=File.createTempFile("firmware-", ".bin"); val target=File(input.parentFile,"${input.name}.staged")
        try {
            input.writeBytes(byteArrayOf(1,2,3,4)); val hash=MessageDigest.getInstance("SHA-256").digest(input.readBytes()).joinToString("") { "%02x".format(it) }
            MaintenancePolicy.stage(input.absolutePath,target,4,hash); assertArrayEquals(input.readBytes(),target.readBytes())
            reject { MaintenancePolicy.stage(input.absolutePath,target,4,"0".repeat(64)) }; assertFalse(target.exists())
            reject { MaintenancePolicy.stage(input.absolutePath,target,5,hash) }
        } finally { input.delete(); target.delete() }
    }
    @Test fun httpOnlyServesExactPathAndWholeImage() {
        val path="/private.swu"
        assertTrue(FirmwareHttpServer.requestAllowed("GET $path HTTP/1.1\r\nHost: local\r\n\r\n",path))
        for (request in listOf("GET /other HTTP/1.1\r\n\r\n","POST $path HTTP/1.1\r\n\r\n","GET $path HTTP/1.1\r\nRange: bytes=0-1\r\n\r\n","GET $path HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n")) assertFalse(FirmwareHttpServer.requestAllowed(request,path))
    }
    @Test fun redirectedPreviewCannotOpenAnotherPeerOrPort() {
        val socket=PeerSocketFactory(SocketFactory.getDefault(),"192.168.49.2",554)
        for ((host,port) in listOf("example.com" to 554,"192.168.49.1" to 554,"192.168.49.2" to 80)) {
            try { socket.createSocket(host,port); fail() } catch (_: java.net.SocketException) {}
        }
    }
}
