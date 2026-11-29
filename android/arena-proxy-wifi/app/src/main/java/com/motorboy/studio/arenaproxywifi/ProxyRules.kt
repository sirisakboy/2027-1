package com.motorboy.studio.arenaproxywifi

/**
 * กฎทั้งหมดของ Arena Proxy — พอร์ตมาตรงจาก tools/proxy-gui/arena_proxy_core.py
 *
 * คลาสนี้ **ไม่มี Android API เลย** โดยเจตนา เพื่อให้ unit test รันบน JVM ได้
 * (robolectric ไม่ต้อง) และเทียบผลกับฝั่งเดสก์ท็อปได้ตรง ๆ
 */
object ProxyRules {

    /** ค่า no_proxy ที่ปลอดภัย — ต้องเป็น IP จริง ห้าม CIDR */
    val DEFAULT_NO_PROXY: List<String> = listOf(
        "localhost",
        "127.0.0.1",
        "::1",
        "*.local",
        "192.168.43.1",    // Android hotspot
        "192.168.42.129",  // Android USB tethering (บางรุ่น)
        "172.20.10.1",     // iPhone hotspot
        "10.0.0.1",
        "192.168.1.1",
        "192.168.0.1",
        "10.8.0.1",
        "10.9.0.1",
        "10.9.1.1",
    )

    /** เกตเวย์ที่พบบ่อย — ใช้เติมช่อง IP อัตโนมัติ */
    val KNOWN_GATEWAYS: List<String> = listOf(
        "192.168.43.1",
        "172.20.10.1",
        "192.168.42.129",
        "192.168.1.1",
        "10.0.0.1",
    )

    const val KIND_HTTP = "http"
    const val KIND_SOCKS5 = "socks5"

    /**
     * พอร์ตที่แอปจะสแกน — แยกเป็น 2 กลุ่มเพราะความหมายต่างกันมาก
     *
     * ⚠️ กลุ่มที่ 2 (443/8443/80/22) **ไม่ใช่ proxy port ปกติ**
     *    เกตเวย์มือถือ/เราเตอร์มักเปิดพอร์ตเหล่านี้ไว้ (หน้า admin, SSH, HTTPS)
     *    ถ้าเหมารวมกับกลุ่มแรก ผู้ใช้จะเข้าใจผิดว่ามี proxy ทั้งที่ไม่มี
     *    → แสดงผลแยกกลุ่ม + เตือนชัดเจนใน UI
     */
    val PROXY_PORTS = listOf(10809, 10808, 7890, 8080, 1080, 8888, 8118, 1081)

    /** พอร์ตบริการทั่วไป — เปิดได้แต่ไม่ใช่ proxy (อาจเป็นหน้า admin / SSH / HTTPS) */
    val SERVICE_PORTS = listOf(443, 8443, 80, 22)

    /** รวมทั้งหมดที่สแกน (proxy ก่อน แล้วค่อยบริการ) */
    val COMMON_PORTS = PROXY_PORTS + SERVICE_PORTS

    /** true ถ้าพอร์ตนี้ปกติ "ไม่ใช่" proxy — ใช้เตือนผู้ใช้ */
    fun isServicePort(port: Int): Boolean = SERVICE_PORTS.contains(port)

    /**
     * ตรวจว่าใช้พอร์ตนี้เป็น proxy ได้สมเหตุสมผลไหม
     * คืน null = ไม่มีอะไรต้องเตือน, คืนข้อความ = ควรเตือนก่อนใช้
     */
    fun servicePortWarning(port: Int): String? = when (port) {
        443 -> "443 ปกติเป็น HTTPS ของเว็บ ไม่ใช่ proxy — ถ้าเปิดอยู่มักเป็นหน้า admin"
        8443 -> "8443 เป็น HTTPS สำรอง — ใช้เป็น proxy ได้เฉพาะถ้าตั้งไว้จริง"
        80 -> "80 เป็น HTTP ของเว็บ ไม่ใช่ proxy — มักเป็นหน้า admin ของมือถือ"
        22 -> "22 คือ SSH ไม่ใช่ proxy — เปิดอยู่เพราะ SSH ไม่ได้แปลว่า proxy ทำงาน"
        else -> null
    }

    /**
     * ตรวจค่าที่ผู้ใช้กรอก — คืนรายการข้อผิดพลาด (ว่าง = ผ่าน)
     * ตรงกับ ProxyState.validate() ฝั่งเดสก์ท็อป
     */
    fun validate(host: String, portText: String, kind: String): List<String> {
        val errs = mutableListOf<String>()
        val h = host.trim()
        if (h.isEmpty()) {
            errs += "ต้องใส่ IP หรือชื่อเครื่อง"
        } else if (!Regex("^[A-Za-z0-9._\\-\\[\\]:]+$").matches(h)) {
            errs += "IP/ชื่อเครื่องมีอักขระที่ไม่ควรมี"
        }
        val p = portText.trim().toIntOrNull()
        if (p == null) {
            errs += "พอร์ตต้องเป็นตัวเลข"
        } else if (p !in 1..65535) {
            errs += "พอร์ตต้องอยู่ 1–65535"
        }
        if (kind != KIND_HTTP && kind != KIND_SOCKS5) {
            errs += "ชนิด proxy ต้องเป็น http หรือ socks5"
        }
        return errs
    }

    /** URL ที่ใช้จริง — socks5 ใช้ scheme socks5h:// (ให้ DNS ฝั่ง proxy) */
    fun proxyUrl(host: String, port: Int, kind: String): String {
        val scheme = if (kind == KIND_SOCKS5) "socks5h" else "http"
        return "$scheme://${host.trim()}:$port"
    }

    /**
     * env ที่ต้องตั้งบนเครื่องลูก (Termux / แอปที่อ่าน env)
     * ⚠️ http_proxy ต้องเป็น http:// เท่านั้น — curl/wget ไม่รู้จัก socks5h://
     */
    fun buildEnv(host: String, port: Int, kind: String, noProxy: List<String>): Map<String, String> {
        val url = proxyUrl(host, port, kind)
        val np = noProxy.joinToString(",")
        return if (kind == KIND_SOCKS5) {
            linkedMapOf(
                "all_proxy" to url,
                "ALL_PROXY" to url,
                "no_proxy" to np,
                "NO_PROXY" to np,
            )
        } else {
            linkedMapOf(
                "http_proxy" to url,
                "https_proxy" to url,
                "HTTP_PROXY" to url,
                "HTTPS_PROXY" to url,
                "no_proxy" to np,
                "NO_PROXY" to np,
            )
        }
    }

    /** บล็อก export สำหรับวางใน ~/.bashrc บน Termux */
    fun buildExportBlock(host: String, port: Int, kind: String, noProxy: List<String>): String {
        val sb = StringBuilder()
        sb.append("# >>> arena-proxy >>>\n")
        sb.append("# สร้างโดย Arena Proxy Wifi (Android) — ห้ามแก้มือ\n")
        buildEnv(host, port, kind, noProxy).forEach { (k, v) ->
            sb.append("export ").append(k).append("='").append(v).append("'\n")
        }
        sb.append("# <<< arena-proxy <<<\n")
        return sb.toString()
    }

    /**
     * ตรวจว่า no_proxy ผิดรูปแบบไหม (CIDR ใช้ไม่ได้จริง)
     * คืนรายการ CIDR ที่พบ — ว่าง = ไม่มีปัญหา
     */
    fun findCidr(noProxy: List<String>): List<String> =
        noProxy.filter { Regex("^\\d+\\.\\d+\\.\\d+\\.\\d+/\\d+$").matches(it.trim()) }

    /**
     * เดาชนิด proxy จากพอร์ต — ช่วยผู้ใช้ที่จำไม่ได้ว่า v2rayNG ใช้พอร์ตไหน
     * 10808 = SOCKS ของ v2rayNG, 10809 = HTTP
     */
    fun guessKind(port: Int): String = when (port) {
        10808, 1080 -> KIND_SOCKS5
        else -> KIND_HTTP
    }

    /** คำแนะนำสั้น ๆ ตามพอร์ต — ตรงกับของจริงในแอป v2rayNG/Clash */
    fun portHint(port: Int): String = when (port) {
        10809 -> "v2rayNG HTTP inbound (ค่าเริ่มต้น) — ต้องเปิด Allow LAN"
        10808 -> "v2rayNG SOCKS inbound — ต้องเปิด Allow LAN"
        7890 -> "Clash / Clash Meta HTTP"
        8080 -> "HTTP proxy ทั่วไป"
        1080 -> "SOCKS5 ทั่วไป"
        1081 -> "SOCKS/HTTP สำรอง (v2rayN, xray)"
        8888 -> "HTTP proxy อื่น ๆ (Charles / Fiddler / ProxyDroid)"
        8118 -> "Privoxy HTTP"
        443 -> "HTTPS เว็บ — ไม่ใช่ proxy (มักเป็นหน้า admin ของมือถือ)"
        8443 -> "HTTPS สำรอง — ใช้เป็น proxy ได้ถ้าตั้งไว้เอง"
        80 -> "HTTP เว็บ — ไม่ใช่ proxy (มักเป็นหน้า admin)"
        22 -> "SSH — ไม่ใช่ proxy (แต่ใช้ -D สร้าง SOCKS ได้)"
        else -> "ตรวจให้ตรงกับที่ตั้งไว้ในแอปบนมือถือ"
    }

    /** ตรวจว่า IP นี้เป็นเกตเวย์ที่รู้จักไหม (เพื่อบอกผู้ใช้ว่าถูก) */
    fun isKnownGateway(host: String): Boolean = KNOWN_GATEWAYS.contains(host.trim())

    /**
     * สรุปสถานะแบบภาษาคน — ใช้แสดงบนหน้าจอ
     */
    fun describe(enabled: Boolean, host: String, port: Int, kind: String): String =
        if (!enabled) "ปิดอยู่ — ระบบใช้เน็ตปกติ"
        else "เปิด: ${proxyUrl(host, port, kind)}"
}
