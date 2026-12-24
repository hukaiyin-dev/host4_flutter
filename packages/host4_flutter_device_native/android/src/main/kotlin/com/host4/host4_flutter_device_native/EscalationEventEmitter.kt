package com.host4.host4_flutter_device_native

import com.host4.platform.kr.model.TestModeEvent
import com.host4.platform.kr.response.DPKeyEventRsp
import com.host4.platform.kr.response.DeviceAlignRsp
import com.host4.platform.kr.response.EscalationRsp
import com.host4.platform.kr.response.TestModeEventRsp
import com.host4.platform.util.DPKeyManager

internal object EscalationEventEmitter {
    fun emit(handler: QueuedEventStreamHandler?, message: EscalationRsp, ble: Boolean = false) {
        val target = handler ?: return
        if (ble && message is DPKeyEventRsp) {
            val event = bleKeyState(message.modeEvent) ?: return
            target.emit(DpKeyEventMapper.map(event))
            return
        }
        GmacroEscalationMapper.toEvent(message)?.let(target::emit)
    }

    // platformlib 1.1.34 按完整 0x74/06 包解码每个 BLE 分片，03 01/02/03
    // 落入 keyValue 低两字节。首片已包含全部按键、摇杆和数字扳机，
    // 后两片不能再作为按下或松开发出。SDK 未暴露分片的原始字节。
    internal fun bleKeyState(event: TestModeEvent): TestModeEvent? {
        // 完整包才有原始轴值，避免把 M1 + M2 + 肩键组合当成分片头。
        if (event.leftRockerXOriginalValue != 0 || event.leftRockerYOriginalLValue != 0 ||
            event.rightRockerXOriginalValue != 0 || event.rightRockerYOriginalValue != 0
        ) return event
        when ((event.keyValue and 0xffff).toInt()) {
            0x0103 -> Unit
            0x0203, 0x0303 -> return null
            else -> return event
        }
        val mask = (event.keyValue ushr 16) or
            (event.leftRockerXValue.toLong() shl 16) or
            (event.leftRockerYValue.toLong() shl 24)
        return TestModeEvent().apply {
            keyValue = mask
            keys = DPKeyManager.initFocusList().filter { mask and it != 0L }
                .map { DPKeyManager.getLatestCode(it) }
            leftRockerXValue = event.rightRockerXValue
            leftRockerYValue = event.rightRockerYValue
            rightRockerXValue = event.leftKeyLTwoValue
            rightRockerYValue = event.rightKeyRTwoValue
            leftKeyLTwoValue = if (mask and DPKeyManager.KEY_LT != 0L) 255 else 0
            rightKeyRTwoValue = if (mask and DPKeyManager.KEY_RT != 0L) 255 else 0
        }
    }
}

/** Shared active-report mapping for direct USB/BLE and brokered UART transports. */
object GmacroEscalationMapper {
    fun toEvent(message: EscalationRsp): Map<String, Any?>? {
        return when (message) {
            is DPKeyEventRsp -> {
                val modeEvent = message.modeEvent ?: return null
                DpKeyEventMapper.map(modeEvent)
            }
            is TestModeEventRsp -> {
                val modeEvent = message.testModeEvent ?: return null
                DpKeyEventMapper.map(modeEvent, type = "testModeEvent")
            }
            is DeviceAlignRsp -> DeviceAlignEventMapper.map(message)
            else -> null
        }
    }
}
