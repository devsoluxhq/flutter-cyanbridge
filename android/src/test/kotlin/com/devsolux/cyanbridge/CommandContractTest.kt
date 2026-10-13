package com.devsolux.cyanbridge

import com.oudmon.ble.base.communication.bigData.resp.ClassBluetoothResponse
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
        assertNotNull(DevicePolicy.transferExitError(true, 2, 0))
        assertNotNull(DevicePolicy.transferExitError(true, 1, 1))
        assertNull(DevicePolicy.transferExitError(true, 1, 0))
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
