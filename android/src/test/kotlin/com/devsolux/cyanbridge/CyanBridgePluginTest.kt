package com.devsolux.cyanbridge

import android.os.Build
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class CyanBridgePluginTest {
    @Test
    fun platformVersionCompletesExactlyOnce() {
        val result = RecordingResult()
        CyanBridgePlugin().onMethodCall(MethodCall("getPlatformVersion", null), result)
        assertEquals("Android ${Build.VERSION.RELEASE}", result.value)
        assertEquals(1, result.completions)
    }

    @Test
    fun unknownMethodIsNotImplemented() {
        val result = RecordingResult()
        CyanBridgePlugin().onMethodCall(MethodCall("unknown", null), result)
        assertTrue(result.notImplemented)
        assertEquals(1, result.completions)
    }

    private class RecordingResult : MethodChannel.Result {
        var value: Any? = null
        var notImplemented = false
        var completions = 0

        override fun success(result: Any?) {
            value = result
            completions++
        }
        override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
            throw AssertionError("Unexpected native error: $errorCode")
        }
        override fun notImplemented() {
            notImplemented = true
            completions++
        }
    }
}
