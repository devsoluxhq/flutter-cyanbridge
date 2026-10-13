// SPDX-License-Identifier: Apache-2.0
package com.devsolux.cyanbridge

import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import java.net.SocketException
import javax.net.SocketFactory

/** Pins RTSP connections, including server redirects, to the BLE-reported peer. */
internal class PeerSocketFactory(private val delegate: SocketFactory, private val peer: String, private val port: Int) : SocketFactory() {
    private fun check(host: String?, requestedPort: Int) {
        if (host != peer || requestedPort != port) throw SocketException("Cross-device RTSP endpoint rejected")
    }
    override fun createSocket(): Socket = throw SocketException("Unpinned RTSP socket rejected")
    private fun connect(host: String?, port: Int, local: InetAddress? = null, localPort: Int = 0): Socket {
        check(host, port)
        // Network.socketFactory binds this unconnected socket to the validated route.
        // Its connected convenience overload has no caller-selected timeout.
        val socket = delegate.createSocket()
        try {
            if (local != null) socket.bind(InetSocketAddress(local, localPort))
            socket.connect(InetSocketAddress(InetAddress.getByName(peer), port), 15000)
            return socket
        } catch (error: Exception) {
            try { socket.close() } catch (cleanup: Exception) { error.addSuppressed(cleanup) }
            throw error
        }
    }
    override fun createSocket(host: String, port: Int) = connect(host, port)
    override fun createSocket(host: InetAddress, port: Int) = connect(host.hostAddress, port)
    override fun createSocket(host: String, port: Int, local: InetAddress, localPort: Int) = connect(host, port, local, localPort)
    override fun createSocket(host: InetAddress, port: Int, local: InetAddress, localPort: Int) = connect(host.hostAddress, port, local, localPort)
}
