// SPDX-License-Identifier: Apache-2.0
package com.devsolux.cyanbridge

import android.content.Context
import android.os.Handler
import android.net.Uri
import androidx.media3.common.*
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.rtsp.RtspMediaSource
import io.flutter.view.TextureRegistry
import org.json.JSONObject
import java.util.UUID

/** Passive, validated RTSP/TCP playback. Never sends a BLE mode/reset command. */
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
internal class HeyCyanPreview(private val context: Context, private val main: Handler,
    private val device: String, private val name: String?, private val profile: JSONObject,
    private val textures: TextureRegistry, private val emit: (NativeEvent) -> Unit,
    private val closed: (Throwable?) -> Unit) {
    val id = UUID.randomUUID().toString()
    private var network: HeyCyanMediaTransfer? = null
    private var player: ExoPlayer? = null
    private var texture: TextureRegistry.SurfaceProducer? = null
    private var reply: ((Result<NativePreview>) -> Unit)? = null
    private var timer: Runnable? = null
    private var terminal = false
    @Volatile private var lastFrame = 0L
    private val journal = MaintenanceJournal(context)
    private fun status(phase: String, message: String? = null) = NativeMaintenanceStatus(id, profile.getString("id"), device, phase, true, false, message = message)
    fun begin(timeout: Long, callback: (Result<NativePreview>) -> Unit) {
        reply = callback
        try {
            journal.write(status("preview_external_exit_required", "Perform the validated external exit procedure, then explicitly confirm it."))
            timer = Runnable { finish(FlutterError("timeout", "No decoded preview frame before deadline.")) }.also { main.postDelayed(it, timeout) }
            network = HeyCyanMediaTransfer(context, main, device, name, emit,
                { error -> if (error != null) finish(error) }, deviceMode = null,
                networkReady = { route, address, _ ->
                    if (terminal) return@HeyCyanMediaTransfer
                    val spec = profile.getJSONObject("preview")
                    val surface = textures.createSurfaceProducer(); texture = surface; surface.setSize(1280, 720)
                    val engine = ExoPlayer.Builder(context).build(); player = engine
                    surface.setCallback(object : TextureRegistry.SurfaceProducer.Callback {
                        override fun onSurfaceAvailable() {}
                        override fun onSurfaceCleanup() { main.post { finish(FlutterError("surface_lost", "Preview surface was released.")) } }
                    })
                    engine.setVideoSurface(surface.surface)
                    engine.setVideoFrameMetadataListener { _, _, _, _ -> lastFrame = android.os.SystemClock.elapsedRealtime() }
                    engine.trackSelectionParameters = engine.trackSelectionParameters.buildUpon().setTrackTypeDisabled(C.TRACK_TYPE_AUDIO, true).build()
                    engine.addListener(object : Player.Listener {
                        override fun onRenderedFirstFrame() {
                            if (terminal || reply == null) return
                            timer?.let(main::removeCallbacks)
                            val done = reply; reply = null
                            emit(NativeEvent(NativeEventKind.MAINTENANCE, maintenance = status("preview_playing")))
                            done?.invoke(Result.success(NativePreview(id, surface.id())))
                            monitor()
                        }
                        override fun onTracksChanged(tracks: Tracks) {
                            for (group in tracks.groups) if (group.type == C.TRACK_TYPE_VIDEO) for (index in 0 until group.length) {
                                val format = group.getTrackFormat(index)
                                if (group.isTrackSelected(index) && (format.sampleMimeType != MimeTypes.VIDEO_H264 || format.width > 4096 || format.height > 4096)) {
                                    finish(FlutterError("unsupported", "Validated preview supports bounded H264 video only.")); return
                                }
                            }
                        }
                        override fun onVideoSizeChanged(size: VideoSize) { if (!terminal && size.width in 1..4096 && size.height in 1..4096) surface.setSize(size.width, size.height) }
                        override fun onPlayerError(error: PlaybackException) = finish(FlutterError("preview_error", error.errorCodeName))
                        override fun onPlaybackStateChanged(state: Int) { if (state == Player.STATE_ENDED) finish(FlutterError("preview_ended", "RTSP stream ended.")) }
                    })
                    val uri = Uri.Builder().scheme("rtsp").encodedAuthority("$address:${spec.getInt("port")}").path(spec.getString("path")).build()
                    val source = RtspMediaSource.Factory().setSocketFactory(PeerSocketFactory(route.socketFactory, address, spec.getInt("port"))).setForceUseRtpTcp(true).setTimeoutMs(15000).createMediaSource(MediaItem.fromUri(uri))
                    engine.setMediaSource(source); engine.prepare(); engine.playWhenReady = true
                }).also { it.begin(timeout) { result -> result.exceptionOrNull()?.let(::finish) } }
        } catch (e: Exception) { finish(e) }
    }
    private fun monitor() {
        timer = Runnable {
            if (terminal) return@Runnable
            if (android.os.SystemClock.elapsedRealtime() - lastFrame > 15000) finish(FlutterError("timeout", "Decoded preview frames stalled.")) else monitor()
        }.also { main.postDelayed(it, 5000) }
    }
    fun onIp(ip: String) = network?.onIp(ip)
    fun end(callback: (Result<Unit>) -> Unit) = finish(null, callback)
    fun interrupted(error: Throwable) = finish(error)
    private fun finish(error: Throwable?, completion: ((Result<Unit>) -> Unit)? = null) {
        if (terminal) { completion?.invoke(Result.success(Unit)); return }
        terminal = true; timer?.let(main::removeCallbacks)
        player?.release(); player = null; texture?.release(); texture = null
        val pending = reply; reply = null
        val active = network; network = null
        fun complete(cleanupError: Throwable?) {
            val finalError = error ?: cleanupError
            if (finalError != null) emit(NativeEvent(NativeEventKind.ERROR, code = (finalError as? FlutterError)?.code ?: "preview_error", message = finalError.message))
            pending?.invoke(Result.failure(finalError ?: FlutterError("cancelled", "Preview closed.")))
            emit(NativeEvent(NativeEventKind.MAINTENANCE, maintenance = status("preview_external_exit_required", "Local playback stopped; device idle requires external confirmation.")))
            completion?.invoke(if (finalError == null) Result.success(Unit) else Result.failure(finalError)); closed(finalError)
        }
        if (active == null) complete(null) else active.closeNetwork(::complete)
    }
}
