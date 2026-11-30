package com.motorboy.studio.arenaproxywifi.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import android.widget.Toast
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
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.motorboy.studio.arenaproxywifi.BuildConfig
import com.motorboy.studio.arenaproxywifi.ProxyRules

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MainScreen() {
    val ctx = LocalContext.current
    val vm: MainViewModel = viewModel { MainViewModel(ctx) }
    val s by vm.state.collectAsStateWithLifecycle()

    val bg = Color(0xFF0E1512); val card = Color(0xFF16211C)
    val accent = Color(0xFF3DDC97); val danger = Color(0xFFE85D75); val dim = Color(0xFF9AA8A1)

    fun copy(label: String, text: String) {
        val cm = ctx.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        cm.setPrimaryClip(ClipData.newPlainText(label, text))
        Toast.makeText(ctx, "คัดลอก $label แล้ว", Toast.LENGTH_SHORT).show()
    }

    Scaffold(
        containerColor = bg,
        topBar = {
            TopAppBar(
                title = {
                    Column {
                        Text("Arena Proxy Wifi", fontWeight = FontWeight.Bold, fontSize = 19.sp)
                        Text("เครื่องลูก · ตั้งค่า proxy ผ่าน Wi-Fi",
                            fontSize = 12.sp, color = dim)
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(
                    containerColor = Color(0xFF121B17),
                    titleContentColor = Color.White,
                ),
            )
        }
    ) { pad ->
        Column(
            Modifier.padding(pad).fillMaxSize().verticalScroll(rememberScrollState()).padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            // ── สถานะเครื่องนี้ ──
            CardSection(background = card) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    Text("สถานะ", fontWeight = FontWeight.Bold, color = Color.White)
                    Text(
                        if (s.enabled) "เปิด" else "ปิด",
                        color = if (s.enabled) accent else dim,
                        fontWeight = FontWeight.Bold,
                    )
                }
                Spacer(Modifier.height(6.dp))
                Text("Wi-Fi IP: ${s.wifiIp ?: "ไม่ได้ต่อ Wi-Fi"}", fontSize = 13.sp, color = dim)
                Text("เกตเวย์ (เครื่องที่แชร์เน็ต): ${s.gateway ?: "?"}", fontSize = 13.sp, color = dim)
                Spacer(Modifier.height(4.dp))
                Text(
                    ProxyRules.describe(s.enabled, s.host.ifEmpty { "?" }, s.portText.toIntOrNull() ?: 0, s.kind),
                    fontSize = 12.sp,
                    color = if (s.enabled) accent else dim,
                )
            }

            // ── ค่าที่ต้องกรอก ──
            CardSection(background = card) {
                Text("ค่าของ proxy", fontWeight = FontWeight.Bold, color = Color.White)
                Spacer(Modifier.height(8.dp))

                OutlinedTextField(
                    value = s.host, onValueChange = vm::setHost,
                    label = { Text("IP / Host") },
                    placeholder = { Text("192.168.43.1") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
                    modifier = Modifier.fillMaxWidth(),
                    isError = s.errors.any { it.contains("IP") },
                )
                Spacer(Modifier.height(6.dp))
                OutlinedTextField(
                    value = s.portText, onValueChange = vm::setPort,
                    label = { Text("Port") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                    modifier = Modifier.fillMaxWidth(),
                    isError = s.errors.any { it.contains("พอร์ต") },
                )
                val pv = s.portText.toIntOrNull() ?: 0
                Text(
                    ProxyRules.portHint(pv),
                    fontSize = 11.sp,
                    color = if (ProxyRules.isServicePort(pv)) Color(0xFFE9C46A) else dim,
                    modifier = Modifier.padding(top = 2.dp),
                )
                ProxyRules.servicePortWarning(pv)?.let { w ->
                    Text("⚠ $w", fontSize = 11.sp, color = Color(0xFFE9C46A),
                        modifier = Modifier.padding(top = 2.dp))
                }

                Spacer(Modifier.height(8.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    FilterChip(
                        selected = s.kind == ProxyRules.KIND_HTTP,
                        onClick = { vm.setKind(ProxyRules.KIND_HTTP) },
                        label = { Text("HTTP") },
                    )
                    FilterChip(
                        selected = s.kind == ProxyRules.KIND_SOCKS5,
                        onClick = { vm.setKind(ProxyRules.KIND_SOCKS5) },
                        label = { Text("SOCKS5") },
                    )
                }

                if (s.errors.isNotEmpty()) {
                    Spacer(Modifier.height(6.dp))
                    s.errors.forEach { Text("✖ $it", color = danger, fontSize = 12.sp) }
                }

                Spacer(Modifier.height(10.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(onClick = vm::test, modifier = Modifier.weight(1f)) {
                        Icon(Icons.Filled.NetworkCheck, null, Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp)); Text("ทดสอบ")
                    }
                    OutlinedButton(onClick = vm::scan, modifier = Modifier.weight(1f)) {
                        Icon(Icons.Filled.Search, null, Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp)); Text("หาพอร์ต")
                    }
                }
                if (s.probeText.isNotEmpty()) {
                    Spacer(Modifier.height(6.dp))
                    Text(
                        (if (s.probeOk) "✔ " else "✖ ") + s.probeText,
                        color = if (s.probeOk) accent else danger, fontSize = 12.sp,
                    )
                }
                if (s.scannedProxy.isNotEmpty()) {
                    Spacer(Modifier.height(6.dp))
                    Text("พอร์ต proxy ที่เปิด: " + s.scannedProxy.joinToString(", "),
                        fontSize = 12.sp, color = accent)
                }
                if (s.scannedService.isNotEmpty()) {
                    Spacer(Modifier.height(4.dp))
                    Text(
                        "พอร์ตบริการ (ไม่ใช่ proxy): " + s.scannedService.joinToString(", "),
                        fontSize = 12.sp, color = Color(0xFFE9C46A),
                    )
                    Text(
                        "เปิดอยู่เพราะมีหน้า admin/SSH/HTTPS — ไม่ได้แปลว่า proxy ทำงาน",
                        fontSize = 11.sp, color = dim,
                    )
                }
            }

            // ── ปุ่มหลัก ──
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Button(
                    onClick = vm::apply,
                    modifier = Modifier.weight(1f).height(52.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = accent),
                    shape = RoundedCornerShape(12.dp),
                ) { Text("Apply", fontWeight = FontWeight.Bold, color = Color(0xFF0A1410)) }
                Button(
                    onClick = vm::off,
                    modifier = Modifier.weight(1f).height(52.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = danger),
                    shape = RoundedCornerShape(12.dp),
                ) { Text("ปิด (OFF)", fontWeight = FontWeight.Bold) }
            }

            // ── วิธีตั้งค่า (หัวใจของแอป) ──
            CardSection(background = card) {
                Text("ตั้งค่า Wi-Fi ของเครื่องนี้", fontWeight = FontWeight.Bold, color = Color.White)
                Spacer(Modifier.height(6.dp))
                Text(
                    "Android ไม่ให้แอปตั้ง proxy เอง (API ถูกถอดตั้งแต่ Android 10) " +
                        "ต้องกรอกเองในหน้าตั้งค่า — แอปเตรียมค่าให้แล้ว",
                    fontSize = 12.sp, color = dim,
                )
                Spacer(Modifier.height(10.dp))

                CopyRow("Host", s.host.ifEmpty { "-" }) { copy("Host", s.host) }
                CopyRow("Port", s.portText) { copy("Port", s.portText) }
                CopyRow("ชนิด", if (s.kind == "socks5") "SOCKS5" else "HTTP") { copy("ชนิด", s.kind) }
                CopyRow("Bypass", s.noProxy.joinToString(",")) {
                    copy("Bypass", s.noProxy.joinToString(","))
                }

                Spacer(Modifier.height(10.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(
                        onClick = {
                            try {
                                ctx.startActivity(
                                    Intent(Settings.ACTION_WIFI_SETTINGS)
                                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                )
                            } catch (e: Exception) {
                                Toast.makeText(ctx, "เปิดหน้าตั้งค่าไม่ได้: ${e.message}",
                                    Toast.LENGTH_LONG).show()
                            }
                        },
                        modifier = Modifier.weight(1f),
                    ) {
                        Icon(Icons.Filled.Wifi, null, Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp)); Text("ตั้งค่า Wi-Fi")
                    }
                    OutlinedButton(onClick = { copy("Bash block", vm.envBlock()) },
                        modifier = Modifier.weight(1f)) {
                        Icon(Icons.Filled.Terminal, null, Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp)); Text("Copy bash")
                    }
                }
                Spacer(Modifier.height(6.dp))
                Text(
                    "ขั้นตอน: Wi-Fi → กดค้างชื่อเครือข่าย → แก้ไข → Advanced → " +
                        "Proxy = Manual → วาง Host/Port → บันทึก",
                    fontSize = 11.sp, color = dim,
                )
            }

            // ── โหมดเครื่องแม่ (ทำ proxy ให้เครื่องอื่น) ──
            CardSection(background = card) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("เครื่องนี้เป็น proxy ให้เครื่องอื่น", fontWeight = FontWeight.Bold, color = Color.White)
                        Text("เปิดเมื่อแชร์เน็ตและต้องการให้เครื่องลูกผ่าน proxy นี้",
                            fontSize = 11.sp, color = dim)
                    }
                    Switch(checked = s.asServer, onCheckedChange = vm::setServer)
                }
                if (s.asServer) {
                    Spacer(Modifier.height(8.dp))
                    Text(
                        "เครื่องอื่นตั้ง proxy มาที่: ${s.wifiIp ?: "?"}:${s.portText}",
                        fontSize = 13.sp, color = accent,
                    )
                    Text("PAC URL (ถ้ารุ่นรองรับ): http://127.0.0.1:8199/proxy.pac",
                        fontSize = 11.sp, color = dim)
                }
            }

            // ── log ──
            CardSection(background = Color(0xFF0B100E)) {
                Text("บันทึก", fontWeight = FontWeight.Bold, color = Color.White, fontSize = 13.sp)
                Spacer(Modifier.height(4.dp))
                if (s.log.isEmpty()) Text("—", color = dim, fontSize = 12.sp)
                s.log.takeLast(14).forEach { (lvl, msg) ->
                    val c = when (lvl) {
                        "ok" -> accent; "err" -> danger; "warn" -> Color(0xFFE9C46A); else -> dim
                    }
                    Text(
                        (when (lvl) { "ok" -> "✔ "; "err" -> "✖ "; "warn" -> "! "; else -> "· " }) + msg,
                        color = c, fontSize = 11.sp,
                    )
                }
            }

            Text(
                "Arena Proxy Wifi ${BuildConfig.VERSION_NAME} · core ${BuildConfig.CORE_VERSION}",
                fontSize = 10.sp, color = dim, modifier = Modifier.padding(top = 4.dp, bottom = 16.dp),
            )
        }
    }
}

@Composable
private fun CardSection(background: Color, content: @Composable ColumnScope.() -> Unit) {
    Surface(
        color = background,
        shape = RoundedCornerShape(14.dp),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(Modifier.padding(14.dp), content = content)
    }
}

@Composable
private fun CopyRow(label: String, value: String, onCopy: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().padding(vertical = 3.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, fontSize = 12.sp, color = Color(0xFF9AA8A1), modifier = Modifier.width(60.dp))
        Text(value, fontSize = 12.sp, color = Color.White,
            modifier = Modifier.weight(1f), maxLines = 2)
        IconButton(onClick = onCopy, modifier = Modifier.size(30.dp)) {
            Icon(Icons.Filled.ContentCopy, "คัดลอก", Modifier.size(16.dp),
                tint = Color(0xFF3DDC97))
        }
    }
}
