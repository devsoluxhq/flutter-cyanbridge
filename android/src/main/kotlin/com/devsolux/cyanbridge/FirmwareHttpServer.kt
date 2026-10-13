// SPDX-License-Identifier: Apache-2.0
package com.devsolux.cyanbridge

import java.io.Closeable
import java.io.File
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.UUID

/** One staged image, exact unguessable path, one verified device-network peer. */
internal class FirmwareHttpServer(private val file: File, private val local: String,
    private val peer: String, private val failed: (Throwable) -> Unit) : Closeable {
    private val path = "/${UUID.randomUUID().toString().replace("-", "")}.swu"
    @Volatile private var running = false
    @Volatile private var active: Socket? = null
    private var listener: ServerSocket? = null
    fun start(): String {
        require(DevicePolicy.ipv4(local) && DevicePolicy.ipv4(peer) && local != peer)
        val server = ServerSocket().apply { reuseAddress = true; bind(InetSocketAddress(InetAddress.getByName(local), 0)) }
        listener = server; running = true
        Thread({
            try {
                var requests = 0
                while (running) {
                    val client = server.accept(); active = client
                    client.use {
                        if (it.inetAddress.hostAddress != peer) return@use
                        if (++requests > 16) throw java.io.IOException("OTA request limit exceeded.")
                        it.soTimeout = 10000
                        val input = it.getInputStream(); val headers = java.io.ByteArrayOutputStream()
                        while (true) {
                            val byte = input.read(); if (byte < 0) throw java.io.EOFException("Incomplete HTTP headers")
                            headers.write(byte)
                            if (headers.size() > 16384) throw java.io.IOException("Oversized HTTP request")
                            val data = headers.toByteArray(); val n = data.size
                            if (n >= 4 && data[n-4] == 13.toByte() && data[n-3] == 10.toByte() && data[n-2] == 13.toByte() && data[n-1] == 10.toByte()) break
                        }
                        val text = headers.toString("US-ASCII")
                        val output = it.getOutputStream()
                        val allowed = requestAllowed(text, path)
                        val status = if (allowed) "200 OK" else "404 Not Found"
                        output.write("HTTP/1.1 $status\r\nContent-Length: ${if (allowed) file.length() else 0}\r\nContent-Type: application/octet-stream\r\nConnection: close\r\n\r\n".toByteArray(Charsets.US_ASCII))
                        if (allowed) file.inputStream().use { src -> src.copyTo(output, 65536) }
                        output.flush()
                    }; active = null
                }
            } catch (error: Exception) { if (running) failed(error) }
        }, "CyanBridgeFirmwareHttp").apply { isDaemon = true; start() }
        return "http://$local:${server.localPort}$path"
    }
    override fun close() {
        running = false
        try { active?.close() } finally { try { listener?.close() } finally { active = null; listener = null } }
    }
    companion object {
        fun requestAllowed(headers: String, path: String): Boolean {
            val lines = headers.split("\r\n")
            return lines.firstOrNull() in listOf("GET $path HTTP/1.1", "GET $path HTTP/1.0") &&
                lines.drop(1).none { it.startsWith("Range:", true) || it.startsWith("Transfer-Encoding:", true) || (it.startsWith("Content-Length:", true) && it.substringAfter(':').trim() != "0") }
        }
    }
}
