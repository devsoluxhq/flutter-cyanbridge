// SPDX-License-Identifier: Apache-2.0
package com.devsolux.cyanbridge

import java.io.ByteArrayInputStream
import java.io.File
import org.junit.Assert.*
import org.junit.Test

class DevicePolicyTest {
    @Test fun `truncated notifications are ignored at every byte boundary`() {
        for (size in 0..10) {
            val bytes = ByteArray(size)
            if (size >= 7) bytes[6] = 8
            assertNull(DevicePolicy.notification(bytes))
        }
    }
    @Test fun `IP bytes are unsigned and battery is bounded`() {
        assertEquals(DeviceNotification.Ip("192.168.49.2"), DevicePolicy.notification(byteArrayOf(0, 0, 0, 0, 0, 0, 8, 192.toByte(), 168.toByte(), 49, 2)))
        assertNull(DevicePolicy.notification(byteArrayOf(0, 0, 0, 0, 0, 0, 5, 255.toByte(), 1)))
    }
    @Test fun `manifest preserves order and rejects traversal and control characters`() {
        assertEquals(listOf("one.jpg", "two.mp4"), DevicePolicy.manifest("one.jpg\r\ntwo.mp4\none.jpg\n"))
        for (bad in listOf("../a.jpg", "/a.jpg", "..", "a\\b", "a\u0000b")) {
            assertThrows(FlutterError::class.java) { DevicePolicy.manifest(bad) }
        }
    }
    @Test fun `peer matching follows the device identity rather than unrelated names`() {
        assertTrue(DevicePolicy.officialPeer("M01_C4E3BFC3A402", "Hey_Cyan_M01", "C4:E3:BF:C3:A4:02"))
        assertFalse(DevicePolicy.officialPeer("Samsung TV", "Hey_Cyan_M01", "C4:E3:BF:C3:A4:02"))
    }
    @Test fun `IPv4 endpoints are canonical private addresses`() {
        for (good in listOf("10.0.0.1", "192.168.49.2", "172.16.0.1", "169.254.1.1", "192.168.0.10")) assertTrue(good, DevicePolicy.ipv4(good))
        for (bad in listOf("010.0.0.1", "192.168.049.2", "10.0.0.01", "10.0.0.0001", "8.8.8.8", "10.0.0", "10.0.0.256", "10.0.0.-1", " 10.0.0.1")) assertFalse(bad, DevicePolicy.ipv4(bad))
    }
    @Test fun `subnet matching masks only the prefix bits`() {
        fun ip(value: String) = java.net.InetAddress.getByName(value)
        assertTrue(DevicePolicy.sameSubnet(ip("192.168.49.1"), 24, ip("192.168.49.200")))
        assertFalse(DevicePolicy.sameSubnet(ip("192.168.49.1"), 24, ip("192.168.50.1")))
        assertTrue(DevicePolicy.sameSubnet(ip("192.168.49.1"), 23, ip("192.168.48.7")))
        assertFalse(DevicePolicy.sameSubnet(ip("192.168.49.129"), 25, ip("192.168.49.1")))
        assertTrue(DevicePolicy.sameSubnet(ip("10.1.2.3"), 0, ip("172.16.0.1")))
        assertFalse(DevicePolicy.sameSubnet(ip("10.1.2.3"), 33, ip("10.1.2.3")))
        assertFalse(DevicePolicy.sameSubnet(ip("fe80::1"), 64, ip("192.168.49.1")))
    }
    @Test fun `partial downloads left by a killed process are swept`() {
        val root = kotlin.io.path.createTempDirectory("cyanbridge-media").toFile()
        try {
            val transfer = File(root, "a").apply { mkdirs() }
            val partial = File(transfer, ".download-123.part").apply { writeText("x") }
            val photo = File(transfer, "photo.jpg").apply { writeText("x") }
            val other = File(transfer, ".download-123.tmp").apply { writeText("x") }
            AtomicMediaDownload.sweepPartials(root)
            assertFalse(partial.exists()); assertTrue(photo.exists()); assertTrue(other.exists())
            AtomicMediaDownload.sweepPartials(File(root, "missing"))
        } finally { root.deleteRecursively() }
    }
    @Test fun `stale leases cannot release newer operations`() {
        val session = SessionCoordinator()
        val old = session.acquire()!!
        assertNull(session.acquire())
        session.invalidate()
        val next = session.acquire()!!
        assertFalse(session.release(old))
        assertTrue(session.owns(next))
        assertTrue(session.release(next))
    }
    @Test fun `exclusive SDK ownership cannot be stolen or released by another engine`() {
        val first = Any(); val second = Any()
        try {
            assertTrue(VendorOwnership.acquire(first)); assertFalse(VendorOwnership.acquire(second))
            VendorOwnership.release(second); assertTrue(VendorOwnership.owns(first))
            VendorOwnership.release(first); assertTrue(VendorOwnership.acquire(second))
        } finally { VendorOwnership.release(first); VendorOwnership.release(second) }
    }
    @Test fun `truncated downloads preserve existing files and remove partial output`() {
        val directory = java.nio.file.Files.createTempDirectory("cyanbridge-test").toFile()
        try {
            val output = File(directory, "photo.jpg").apply { writeText("original") }
            assertThrows(FlutterError::class.java) {
                AtomicMediaDownload.write(ByteArrayInputStream(byteArrayOf(1, 2)), output, 3, { false }, {})
            }
            assertEquals("original", output.readText())
            assertEquals(listOf("photo.jpg"), directory.listFiles()!!.map { it.name })
        } finally { directory.deleteRecursively() }
    }
    @Test fun `cancelled downloads preserve existing files`() {
        val directory = java.nio.file.Files.createTempDirectory("cyanbridge-test").toFile()
        try {
            val output = File(directory, "photo.jpg").apply { writeText("original") }
            assertThrows(FlutterError::class.java) { AtomicMediaDownload.write(ByteArrayInputStream(byteArrayOf(1)), output, 1, { true }, {}) }
            assertEquals("original", output.readText())
        } finally { directory.deleteRecursively() }
    }
    @Test fun `completed download finalizes complete bytes and progress`() {
        val directory = java.nio.file.Files.createTempDirectory("cyanbridge-test").toFile()
        try {
            val progress = mutableListOf<Long>()
            val output = File(directory, "photo.jpg")
            AtomicMediaDownload.write(ByteArrayInputStream(byteArrayOf(1, 2, 3)), output, 3, { false }, progress::add)
            assertArrayEquals(byteArrayOf(1, 2, 3), output.readBytes())
            assertEquals(3L, progress.last())
        } finally { directory.deleteRecursively() }
    }
    @Test fun `volume arguments follow vendor music call system mode order`() {
        val value = NativeVolume(3, 1, 9, 4, 2, 10, 5, 3, 11, 6)
        assertArrayEquals(intArrayOf(1, 9, 4, 2, 10, 5, 3, 11, 6, 3), VendorVolume.arguments(value))
    }
    @Test fun `real vendor volume response normalizes signed bytes`() {
        val response = com.oudmon.ble.base.communication.bigData.resp.VolumeControlResponse()
        val bytes = ByteArray(20)
        bytes[9] = 255.toByte(); bytes[10] = 200.toByte()
        bytes[13] = 255.toByte(); bytes[14] = 180.toByte()
        bytes[17] = 255.toByte(); bytes[18] = 160.toByte(); bytes[19] = 3
        response.acceptData(bytes)
        val value = VendorVolume.read(response)!!
        assertEquals(255L, value.musicMax); assertEquals(200L, value.music)
        assertEquals(180L, value.call); assertEquals(160L, value.system)
        assertNull(VendorVolume.read(com.oudmon.ble.base.communication.bigData.resp.VolumeControlResponse()))
    }

}
