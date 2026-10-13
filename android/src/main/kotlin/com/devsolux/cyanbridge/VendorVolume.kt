// SPDX-License-Identifier: Apache-2.0
package com.devsolux.cyanbridge

import com.oudmon.ble.base.communication.bigData.resp.VolumeControlResponse

/** Positional Java API and signed response bytes verified against the supplied AAR. */
internal object VendorVolume {
    fun arguments(v: NativeVolume): IntArray = intArrayOf(
        v.musicMin.toInt(), v.musicMax.toInt(), v.music.toInt(),
        v.callMin.toInt(), v.callMax.toInt(), v.call.toInt(),
        v.systemMin.toInt(), v.systemMax.toInt(), v.system.toInt(), v.mode.toInt(),
    )
    fun read(response: VolumeControlResponse): NativeVolume? {
        if (response.subData == null || response.subData.size < 20) return null
        fun unsigned(value: Int) = (value and 255).toLong()
        return NativeVolume(
            unsigned(response.currVolumeType),
            unsigned(response.minVolumeMusic), unsigned(response.maxVolumeMusic), unsigned(response.currVolumeMusic),
            unsigned(response.minVolumeCall), unsigned(response.maxVolumeCall), unsigned(response.currVolumeCall),
            unsigned(response.minVolumeSystem), unsigned(response.maxVolumeSystem), unsigned(response.currVolumeSystem),
        )
    }
}
