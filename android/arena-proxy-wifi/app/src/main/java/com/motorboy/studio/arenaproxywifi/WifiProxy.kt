package com.motorboy.studio.arenaproxywifi

import android.content.Context
import android.net.wifi.WifiManager
import java.net.Inet4Address
import java.net.NetworkInterface

/**
 * ตั้งค่า proxy ให้ Wi-Fi ของเครื่องลูก
 *
 * ⚠️ ข้อจำกัดจริงของ Android ที่ต้องบอกผู้ใช้ตรง ๆ (ไม่โกหก):
 *
 *  1) Android **ไม่มี API สาธารณะ** ให้แอปตั้ง Wi-Fi proxy เองแบบเงียบ ๆ
 *     (WifiManager.setHttpProxy / WifiConfiguration.httpProxy ถูกจำกัดสิทธิ์
 *      ตั้งแต่ Android 10 และถูกถอดออกใน API 31+)
 *     → แอปทำได้คือ "เปิดหน้าตั้งค่าให้" + "คัดลอกค่าให้" ไม่ใช่ตั้งให้เอง
 *
 *  2) บน Android 10+ วิธีที่ใช้ได้จริงและถาวรคือ **PAC URL**
 *     แต่ PAC ต้องโฮสต์บน HTTP ที่เครื่องเข้าถึงได้ → ต้องเปิด server ในเครื่อง
 *     (ทำได้เพราะเป็น 127.0.0.1 แต่ PAC ของ Wi-Fi ต้องเข้าจากระบบ ซึ่งยอมรับ
 *      http://127.0.0.1 ในบางรุ่นเท่านั้น)
 *
 *  3) วิธีที่ **ได้ผล 100% ทุกเครื่อง** คือ: คัดลอกค่า → วางในหน้า
 *     Settings → Network → Wi-Fi → (แก้ไขเครือข่าย) → Advanced → Proxy → Manual
 *
 * แอปนี้จึงทำ 3 อย่าง:
 *   - แสดง IP ของเครื่องนี้ (ให้เครื่องอื่นตั้ง proxy มาที่นี่)
 *   - แสดงค่าที่ต้องกรอก พร้อมปุ่มคัดลอกแยกช่อง
 *   - เปิดหน้า Wi-Fi settings ให้ และมี PAC server ไว้ใช้ถ้ารุ่นรองรับ
 */
class WifiProxy {

    data class LocalAddress(val name: String, val ip: String, val isWifi: Boolean)

    /** IP ของเครื่องนี้บน LAN — ใช้เมื่อทำตัวเป็น proxy ให้เครื่องอื่น */
    fun localAddresses(): List<LocalAddress> {
        val out = mutableListOf<LocalAddress>()
        try {
            for (nif in NetworkInterface.getNetworkInterfaces()) {
                if (!nif.isUp || nif.isLoopback) continue
                for (addr in nif.inetAddresses) {
                    if (addr is Inet4Address && !addr.isLoopbackAddress) {
                        val n = nif.name ?: ""
                        out += LocalAddress(n, addr.hostAddress ?: "", n.startsWith("wlan"))
                    }
                }
            }
        } catch (_: Exception) {
        }
        return out
    }

    /** IP ของ Wi-Fi โดยเฉพาะ (wlan0) — null ถ้าไม่ได้ต่อ Wi-Fi */
    fun wifiIp(): String? = localAddresses().firstOrNull { it.isWifi }?.ip

    /**
     * เกตเวย์ของ Wi-Fi ปัจจุบัน = DHCP server = เครื่องที่แชร์เน็ต
     * Android ไม่เปิด API ให้อ่าน DHCP gateway ตรง ๆ จึงใช้ dhcpInfo
     */
    fun gateway(context: Context): String? {
        return try {
            @Suppress("DEPRECATION")
            val dhcp = (context.applicationContext
                .getSystemService(Context.WIFI_SERVICE) as WifiManager).dhcpInfo
            @Suppress("DEPRECATION")
            val gw = dhcp?.gateway
            if (gw == null || gw == 0) null else intToIp(gw)
        } catch (_: Exception) {
            null
        }
    }

    /** แปลง int (little-endian) ที่ dhcpInfo คืนมาเป็น dotted-quad */
    fun intToIp(i: Int): String =
        "${i and 0xff}.${(i shr 8) and 0xff}.${(i shr 16) and 0xff}.${(i shr 24) and 0xff}"

    /**
     * PAC script สำหรับ proxy แบบ HTTP
     * ใช้เฉพาะเมื่อเครื่องรองรับ PAC URL (Android 10+ ส่วนใหญ่)
     */
    fun buildPac(host: String, port: Int, kind: String, noProxy: List<String>): String {
        val bypass = noProxy.map { it.trim() }.filter { it.isNotEmpty() }
            .joinToString(" || ") { p ->
                if (p.startsWith("*.")) "shExpMatch(host, \"$p\")"
                else "host == \"$p\""
            }
        val pair = if (kind == ProxyRules.KIND_SOCKS5)
            "SOCKS5 $host:$port; DIRECT" else "PROXY $host:$port; DIRECT"
        return buildString {
            append("function FindProxyForURL(url, host) {\n")
            append("  if (isPlainHostName(host) || dnsDomainIs(host, \".local\")) return \"DIRECT\";\n")
            if (bypass.isNotEmpty()) append("  if ($bypass) return \"DIRECT\";\n")
            append("  return \"$pair\";\n")
            append("}\n")
        }
    }
}
