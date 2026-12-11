package com.devsolux.cyanbridge

import com.oudmon.ble.base.communication.bigData.resp.ClassBluetoothResponse
import com.oudmon.ble.base.communication.bigData.resp.GlassModelControlResponse
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class CommandContractTest {
    @Test fun journalRejectsCoercibleRecoveryFlagsAndNonStringIdentities() {
        fun fixture() = JSONObject("""{"id":"00000000-0000-0000-0000-000000000001","profileId":"fixture","deviceId":"device","phase":"interrupted","requiresRecovery":true}""")
        assertTrue(MaintenanceJournal.decode(fixture()).requiresRecovery)
        assertFalse(MaintenanceJournal.decode(fixture().put("requiresRecovery", false)).requiresRecovery)
        for (bad in listOf("false", "true", 0, 1, JSONObject.NULL)) {
            assertThrows(Exception::class.java) { MaintenanceJournal.decode(fixture().put("requiresRecovery", bad)) }
        }
        for (key in listOf("id", "profileId", "deviceId", "phase")) {
            for (bad in listOf("", " ", 42, JSONObject.NULL)) {
                assertThrows(Exception::class.java) { MaintenanceJournal.decode(fixture().put(key, bad)) }
            }
        }
    }
    @Test fun capabilitiesDoNotAdvertiseUnacknowledgedIosOnlyOperations() {
        val unsupported = setOf(NativeCommand.GET_DEVICE_BLUETOOTH_ENABLED, NativeCommand.SET_DEVICE_BLUETOOTH_ENABLED, NativeCommand.SEND_VOICE_HEARTBEAT, NativeCommand.SET_AI_SPEAK_MODE)
        assertTrue(DevicePolicy.supportedCommands.none { it in unsupported })
        assertEquals(NativeCommand.entries.filterNot { it in unsupported }, DevicePolicy.supportedCommands)
    }
    @Test fun realVendorMacParserPreservesUnsignedBytesAndRejectsMissingData() {
        val response = ClassBluetoothResponse()
        val data = ByteArray(13)
        byteArrayOf(0xc4.toByte(), 0xe3.toByte(), 0xbf.toByte(), 0xc3.toByte(), 0xa4.toByte(), 2).copyInto(data, 6)
        response.acceptData(data)
        assertEquals("C4:E3:BF:C3:A4:02", DevicePolicy.macAddress(response.btAddress))
        for (bad in listOf(null, "", "C4:E3:BF:C3:A4", "C4:E3:BF:C3:A4:02\n")) assertNull(DevicePolicy.macAddress(bad))
    }
    @Test fun transferExitRequiresAnActualDeviceAcknowledgement() {
        assertEquals("device_exit_unconfirmed", DevicePolicy.transferExitError(false)?.code)
        assertNotNull(DevicePolicy.transferExitError(true))
        assertNotNull(DevicePolicy.transferExitError(true, 2, 9, 0))
        assertNotNull(DevicePolicy.transferExitError(true, 1, 4, 0))
        assertNotNull(DevicePolicy.transferExitError(true, 1, null, 0))
        assertNull(DevicePolicy.transferExitError(true, 1, 9, 1))
    }
    @Test fun realVendorParserReportsStatusOnlyForListedModes() {
        fun response(mode: Int, status: Int) = GlassModelControlResponse().apply {
            acceptData(ByteArray(12).also { it[7] = 1; it[8] = mode.toByte(); it[9] = status.toByte() })
        }
        fun acknowledged(mode: Int, rsp: GlassModelControlResponse) = DevicePolicy.modeAcknowledged(mode, rsp.dataType, rsp.glassWorkType, rsp.errorCode)
        for (mode in listOf(1, 2, 6, 7, 8, 11, 12, 18)) {
            assertTrue(acknowledged(mode, response(mode, 0)))
            assertFalse(acknowledged(mode, response(mode, 3)))
        }
        // The SDK leaves errorCode at its default 1 for these modes; only the echoed mode acknowledges them.
        for (mode in listOf(3, 9, 13, 16, 17, 19)) {
            val rsp = response(mode, 0)
            assertEquals(1, rsp.errorCode)
            assertTrue(acknowledged(mode, rsp))
            assertFalse(acknowledged(mode, response(1, 0)))
        }
        assertFalse(acknowledged(3, GlassModelControlResponse().apply { acceptData(ByteArray(12).also { it[7] = 2; it[8] = 3 }) }))
    }
    @Test fun sameVersionTargetsCannotMakeAnIntermediatePairLookComplete() {
        fun fixture() = JSONObject("""{
          "id":"synthetic-test-only","model":"fixture","deviceIds":["AA:BB:CC:DD:EE:FF"],"validationEvidence":"fixture","expiresAtMillis":2000,
          "device":{"hardware":"h","firmware":"b0","wifiHardware":"w","wifiFirmware":"w0"},
          "firmware":{"targetWifi":"w1","targetBle":"b1","wifiSha256":"${"a".repeat(64)}","bleSha256":"${"b".repeat(64)}","wifiBytes":10,"bleBytes":10,"minimumBattery":50,"chargingRequired":true,
          "recoveryEvidence":"fixture","compatibilityEvidence":"fixture","authenticityEvidence":"fixture","protocolEvidence":"fixture"}
        }""")
        MaintenancePolicy.validate(fixture(), "firmware", 1000)
        for ((key, value) in listOf("targetWifi" to "w0", "targetBle" to "b0")) {
            val profile = fixture(); profile.getJSONObject("firmware").put(key, value)
            assertThrows(FlutterError::class.java) { MaintenancePolicy.validate(profile, "firmware", 1000) }
        }
    }
}
