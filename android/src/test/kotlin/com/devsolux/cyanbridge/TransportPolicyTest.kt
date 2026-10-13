package com.devsolux.cyanbridge

import org.junit.Assert.*
import org.junit.Test
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import java.net.SocketAddress
import java.net.SocketException
import java.net.SocketTimeoutException
import javax.net.SocketFactory

/** Test-only sockets; the documentation address is never contacted. */
class TransportPolicyTest {
    private val peer = "203.0.113.10"
    private class RecordingSocket : Socket() {
        var timeout = 0
        var endpoint: SocketAddress? = null
        var released = false
        var failConnect = false
        override fun connect(address: SocketAddress, milliseconds: Int) {
            endpoint = address; timeout = milliseconds
            if (failConnect) throw SocketTimeoutException("Synthetic timeout")
        }
        override fun bind(address: SocketAddress?) {}
        override fun close() { released = true }
    }
    private class BoundFactory(val socket: RecordingSocket) : SocketFactory() {
        var allocations = 0
        override fun createSocket(): Socket { allocations++; return socket }
        private fun connected(host: String, port: Int): Socket = createSocket().also {
            // Connected convenience overloads offer no caller-selected deadline.
            it.connect(InetSocketAddress(host, port), 0)
        }
        override fun createSocket(host: String, port: Int) = connected(host, port)
        override fun createSocket(host: InetAddress, port: Int) = connected(host.hostAddress!!, port)
        override fun createSocket(host: String, port: Int, local: InetAddress, localPort: Int) = connected(host, port)
        override fun createSocket(host: InetAddress, port: Int, local: InetAddress, localPort: Int) = connected(host.hostAddress!!, port)
    }
    @Test fun pinnedConnectionsHaveAnExplicitFiniteDeadline() {
        for (variant in 0..3) {
            val socket = RecordingSocket(); val bound = BoundFactory(socket)
            val factory = PeerSocketFactory(bound, peer, 554)
            val address = InetAddress.getByName(peer)
            when (variant) {
                0 -> factory.createSocket(peer, 554)
                1 -> factory.createSocket(address, 554)
                2 -> factory.createSocket(peer, 554, address, 0)
                else -> factory.createSocket(address, 554, address, 0)
            }
            assertEquals(15000, socket.timeout)
            assertEquals(InetSocketAddress(address, 554), socket.endpoint)
            assertEquals(1, bound.allocations)
        }
    }
    @Test fun aFailedBoundedConnectReleasesItsSocket() {
        val socket = RecordingSocket().apply { failConnect = true }
        val factory = PeerSocketFactory(BoundFactory(socket), peer, 554)
        try { factory.createSocket(peer, 554); fail("Expected timeout") }
        catch (_: SocketTimeoutException) {}
        assertTrue(socket.released)
    }
    @Test fun rejectedPeersAndPortsNeverAllocateNetworkSockets() {
        val bound = BoundFactory(RecordingSocket())
        val factory = PeerSocketFactory(bound, peer, 554)
        for ((host, port) in listOf("203.0.113.11" to 554, peer to 80)) {
            try { factory.createSocket(host, port); fail("Expected pin rejection") }
            catch (_: SocketException) {}
        }
        try { factory.createSocket(); fail("Expected unpinned rejection") }
        catch (_: SocketException) {}
        assertEquals(0, bound.allocations)
    }
}
