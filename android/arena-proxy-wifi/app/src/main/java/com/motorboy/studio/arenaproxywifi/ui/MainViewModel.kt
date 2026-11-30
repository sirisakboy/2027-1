package com.motorboy.studio.arenaproxywifi.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.provider.Settings
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.motorboy.studio.arenaproxywifi.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

private val Bg = Color(0xFF0E1512)
private val Card = Color(0xFF16211C)
private val Accent = Color(0xFF3DDC97)
private val Danger = Color(0xFFE85D75)
private val Dim = Color(0xFF9AA8A1)

data class UiState(
    val host: String = "",
    val portText: String = "10809",
    val kind: String = ProxyRules.KIND_HTTP,
    val noProxy: List<String> = ProxyRules.DEFAULT_NO_PROXY,
    val enabled: Boolean = false,
    val asServer: Boolean = false,
    val wifiIp: String? = null,
    val gateway: String? = null,
    val probeText: String = "",
    val probeOk: Boolean = false,
    val errors: List<String> = emptyList(),
    val log: List<Pair<String, String>> = emptyList(),
    val scannedProxy: List<Int> = emptyList(),
    val scannedService: List<Int> = emptyList(),
)

class MainViewModel(context: Context) : ViewModel() {

    private val store = SettingsStore(context)
    private val wifi = WifiProxy()
    private val appCtx = context.applicationContext
    private val _s = MutableStateFlow(UiState())
    val state: StateFlow<UiState> = _s.asStateFlow()

    init {
        _s.value = _s.value.copy(
            host = store.host,
            portText = store.portText,
            kind = store.kind,
            noProxy = store.noProxy,
            enabled = store.enabled,
            asServer = store.asServer,
            wifiIp = wifi.wifiIp(),
            gateway = wifi.gateway(appCtx),
        )
        if (store.host.isEmpty()) {
            // เติมเกตเวย์ให้ก่อน — ผู้ใช้มักไม่รู้ว่าต้องใส่ IP อะไร
            val gw = wifi.gateway(appCtx) ?: wifi.wifiIp()
            if (gw != null) _s.value = _s.value.copy(host = gw)
        }
        log("info", "เครื่องนี้: Wi-Fi ${_s.value.wifiIp ?: "<ไม่ได้ต่อ>"} · เกตเวย์ ${_s.value.gateway ?: "?"}")
    }

    fun log(level: String, msg: String) {
        _s.value = _s.value.copy(log = (_s.value.log + (level to msg)).takeLast(60))
    }

    fun setHost(v: String) { _s.value = _s.value.copy(host = v); store.host = v; clearProbe() }
    fun setPort(v: String) { _s.value = _s.value.copy(portText = v); store.portText = v; clearProbe() }
    fun setKind(v: String) { _s.value = _s.value.copy(kind = v); store.kind = v; clearProbe() }
    fun setServer(v: Boolean) { _s.value = _s.value.copy(asServer = v); store.asServer = v }

    private fun clearProbe() {
        _s.value = _s.value.copy(probeText = "", probeOk = false, errors = emptyList())
    }

    private fun port(): Int? = _s.value.portText.trim().toIntOrNull()

    fun validate(): Boolean {
        val errs = ProxyRules.validate(_s.value.host, _s.value.portText, _s.value.kind)
        _s.value = _s.value.copy(errors = errs)
        return errs.isEmpty()
    }

    fun test() {
        if (!validate()) return
        val h = _s.value.host.trim(); val p = port() ?: return
        viewModelScope.launch {
            log("info", "ตรวจ $h:$p …")
            when (val r = ProxyProbe.probe(h, p)) {
                is ProxyProbe.Result.Ok -> {
                    _s.value = _s.value.copy(probeOk = true, probeText = "มีอะไรฟังอยู่ที่ $h:$p")
                    log("ok", "มีอะไรฟังอยู่ที่ $h:$p")
                }
                is ProxyProbe.Result.Fail -> {
                    _s.value = _s.value.copy(probeOk = false, probeText = r.reason)
                    log("err", r.reason)
                }
            }
        }
    }

    fun scan() {
        val h = _s.value.host.trim()
        if (h.isEmpty()) { log("warn", "ใส่ IP ก่อนสแกน"); return }
        viewModelScope.launch {
            log("info", "สแกนพอร์ตบน $h …")
            val r = ProxyProbe.scan(h)
            _s.value = _s.value.copy(scannedProxy = r.proxyPorts, scannedService = r.servicePorts)
            if (r.proxyPorts.isNotEmpty()) {
                log("ok", "พอร์ต proxy ที่เปิด: ${r.proxyPorts.joinToString(", ")}")
                // เติมพอร์ตให้อัตโนมัติถ้าผู้ใช้ยังไม่ได้แก้
                if (r.proxyPorts.size == 1) {
                    val only = r.proxyPorts.first()
                    _s.value = _s.value.copy(portText = only.toString(), kind = ProxyRules.guessKind(only))
                    store.portText = only.toString()
                    log("info", "เติมพอร์ต $only ให้ (เปิดอยู่พอร์ตเดียว)")
                }
            } else {
                log("warn", "ไม่พบพอร์ต proxy บน $h")
            }
            if (r.servicePorts.isNotEmpty()) {
                log("info", "พอร์ตบริการ (ไม่ใช่ proxy): ${r.servicePorts.joinToString(", ")}")
            }
        }
    }

    fun apply() {
        if (!validate()) return
        val p = port() ?: return
        // บันทึกค่าก่อนหน้าไว้คืนเมื่อ OFF (เหมือนฝั่งเดสก์ท็อป)
        if (!_s.value.enabled) {
            store.savePrevious(_s.value.host, _s.value.portText, _s.value.kind)
        }
        store.host = _s.value.host
        store.portText = _s.value.portText
        store.kind = _s.value.kind
        store.noProxy = _s.value.noProxy
        store.enabled = true
        _s.value = _s.value.copy(enabled = true)
        log("ok", "พร้อมใช้: ${ProxyRules.proxyUrl(_s.value.host, p, _s.value.kind)}")
        log("info", "ขั้นต่อไป: กด 'ตั้งค่า Wi-Fi' แล้วกรอกค่าที่แสดง")
    }

    fun off() {
        store.enabled = false
        _s.value = _s.value.copy(enabled = false, probeText = "", probeOk = false)
        if (store.hasPrevious()) {
            val (h, pt, k) = store.previous()
            _s.value = _s.value.copy(host = h, portText = pt, kind = k)
            log("info", "คืนค่าก่อนหน้า: $h:$pt")
        }
        log("ok", "ปิดแล้ว — อย่าลืมตั้ง Wi-Fi proxy กลับเป็น None")
    }

    suspend fun findGateway() {
        val gw = wifi.gateway(appCtx)
        _s.value = _s.value.copy(
            gateway = gw,
            wifiIp = wifi.wifiIp(),
            host = if (_s.value.host.isEmpty() && gw != null) gw else _s.value.host,
        )
        log("info", "เกตเวย์ปัจจุบัน: ${gw ?: "?"}")
    }

    fun pac(): String = wifi.buildPac(
        _s.value.host.trim(),
        port() ?: 10809,
        _s.value.kind,
        _s.value.noProxy,
    )

    fun envBlock(): String {
        val p = port() ?: 0
        return ProxyRules.buildExportBlock(_s.value.host.trim(), p, _s.value.kind, _s.value.noProxy)
    }
}
