package com.host4.host4_flutter_device_native

import com.host4.platform.kr.response.DPKeyEventRsp
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertSame

internal class BleKeyStateTest {
    private fun parse(hex: String) = DPKeyEventRsp().apply {
        setData(hex.chunked(2).map { it.toInt(16).toByte() }.toByteArray())
    }.modeEvent

    @Test
    fun bleFragmentsProduceOneState() {
        val right = EscalationEventEmitter.bleKeyState(
            parse("1474060003010000020080808080000000000040"),
        )!!
        assertEquals(listOf(0xD2L), right.keys)
        assertEquals(128, right.leftRockerXValue)
        assertEquals(128, right.rightRockerYValue)
        assertEquals(0, right.leftKeyLTwoValue)
        assertEquals(0, right.rightKeyRTwoValue)
        assertNull(EscalationEventEmitter.bleKeyState(parse("1474060003020000000000000000000000000040")))
        assertNull(EscalationEventEmitter.bleKeyState(parse("10740600030300000000000000000040")))
        val release = EscalationEventEmitter.bleKeyState(parse("1474060003010000000080808080000000000041"))!!
        assertEquals(emptyList(), release.keys)
    }

    @Test
    fun digitalTriggersAndFaceButtonsKeepTheirOwnBits() {
        for ((bits, key) in mapOf("0004" to 0xA5L, "0008" to 0xA8L, "1000" to 0xA0L, "2000" to 0xA1L)) {
            val state = EscalationEventEmitter.bleKeyState(parse("147406000301${bits}000080808080000000000042"))!!
            assertEquals(listOf(key), state.keys)
            assertEquals(if (bits == "0004") 255 else 0, state.leftKeyLTwoValue)
            assertEquals(if (bits == "0008") 255 else 0, state.rightKeyRTwoValue)
        }
        val full = parse("2774060000000200808080800000" + "00".repeat(25))
        assertSame(full, EscalationEventEmitter.bleKeyState(full))
    }
}
