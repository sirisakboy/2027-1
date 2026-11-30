package com.motorboy.studio.arenaproxywifi

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * ตรวจกฎให้ตรงกับฝั่งเดสก์ท็อป (tools/proxy-gui/arena_proxy_core.py)
 * ถ้าแก้ที่ Python ต้องแก้ที่นี่ด้วย ไม่งั้นสองฝั่งจะให้ผลต่างกัน
 */
class ProxyRulesTest {

    // ── validate ──
    @Test fun `host ว่าง ต้องไม่ผ่าน`() {
        assertTrue(ProxyRules.validate("", "8080", "http").isNotEmpty())
    }

    @Test fun `host มีช่องว่าง ต้องไม่ผ่าน`() {
        assertTrue(ProxyRules.validate("192.168.1.1 x", "8080", "http").isNotEmpty())
    }

    @Test fun `port ไม่ใช่ตัวเลข ต้องไม่ผ่าน`() {
        assertTrue(ProxyRules.validate("1.2.3.4", "abc", "http").any { it.contains("ตัวเลข") })
    }

    @Test fun `port 0 และ 65536 ต้องไม่ผ่าน`() {
        assertTrue(ProxyRules.validate("1.2.3.4", "0", "http").isNotEmpty())
        assertTrue(ProxyRules.validate("1.2.3.4", "65536", "http").isNotEmpty())
    }

    @Test fun `kind แปลก ต้องไม่ผ่าน`() {
        assertTrue(ProxyRules.validate("1.2.3.4", "8080", "https").isNotEmpty())
    }

    @Test fun `ค่าถูกต้อง ต้องผ่าน`() {
        assertTrue(ProxyRules.validate("192.168.43.1", "10809", "http").isEmpty())
        assertTrue(ProxyRules.validate("localhost", "8080", "socks5").isEmpty())
    }

    @Test fun `IPv6 ในวงเล็บ ผ่าน`() {
        assertTrue(ProxyRules.validate("[::1]", "8080", "http").isEmpty())
    }

    // ── proxyUrl: http_proxy ต้องเป็น http:// เสมอ ──
    @Test fun `http ใช้ scheme http`() {
        assertEquals("http://10.0.0.5:3128", ProxyRules.proxyUrl("10.0.0.5", 3128, "http"))
    }

    @Test fun `socks5 ใช้ socks5h เพื่อให้ DNS อยู่ฝั่ง proxy`() {
        assertEquals("socks5h://10.0.0.5:1080", ProxyRules.proxyUrl("10.0.0.5", 1080, "socks5"))
    }

    @Test fun `ตัดช่องว่างหัวท้ายของ host`() {
        assertEquals("http://1.2.3.4:80", ProxyRules.proxyUrl("  1.2.3.4  ", 80, "http"))
    }

    // ── buildEnv: บั๊กเดิมที่ห้ามกลับมา ──
    @Test fun `socks5 ต้องไม่อยู่ใน http_proxy (curl ใช้ไม่ได้)`() {
        val env = ProxyRules.buildEnv("1.2.3.4", 1080, "socks5", listOf("localhost"))
        assertNull(env["http_proxy"])
        assertNull(env["https_proxy"])
        assertEquals("socks5h://1.2.3.4:1080", env["all_proxy"])
    }

    @Test fun `http ตั้งทั้ง 4 ตัวพิมพ์`() {
        val env = ProxyRules.buildEnv("1.2.3.4", 8080, "http", listOf("localhost"))
        assertEquals("http://1.2.3.4:8080", env["http_proxy"])
        assertEquals("http://1.2.3.4:8080", env["https_proxy"])
        assertEquals("http://1.2.3.4:8080", env["HTTP_PROXY"])
        assertEquals("http://1.2.3.4:8080", env["HTTPS_PROXY"])
    }

    @Test fun `no_proxy ถูกใส่ทั้งตัวพิมพ์เล็กและใหญ่`() {
        val env = ProxyRules.buildEnv("1.2.3.4", 8080, "http", listOf("localhost", "10.0.0.1"))
        assertEquals("localhost,10.0.0.1", env["no_proxy"])
        assertEquals("localhost,10.0.0.1", env["NO_PROXY"])
    }

    // ── no_proxy: ห้าม CIDR ──
    @Test fun `ค่าเริ่มต้นไม่มี CIDR`() {
        assertTrue(ProxyRules.findCidr(ProxyRules.DEFAULT_NO_PROXY).isEmpty())
    }

    @Test fun `จับ CIDR ได้`() {
        val found = ProxyRules.findCidr(listOf("localhost", "10.0.0.0/8", "192.168.0.0/16"))
        assertEquals(listOf("10.0.0.0/8", "192.168.0.0/16"), found)
    }

    @Test fun `ค่าเริ่มต้นมีเกตเวย์มือถือครบ`() {
        listOf("192.168.43.1", "172.20.10.1", "192.168.42.129").forEach {
            assertTrue("ขาด $it", ProxyRules.DEFAULT_NO_PROXY.contains(it))
        }
    }

    // ── export block ──
    @Test fun `export block มีหัวท้ายและ escapes ถูก`() {
        val b = ProxyRules.buildExportBlock("192.168.43.1", 10809, "http", listOf("localhost"))
        assertTrue(b.startsWith("# >>> arena-proxy >>>"))
        assertTrue(b.trimEnd().endsWith("# <<< arena-proxy <<<"))
        assertTrue(b.contains("export http_proxy='http://192.168.43.1:10809'"))
        assertTrue(b.contains("export no_proxy='localhost'"))
    }

    @Test fun `export block ของ socks5 ไม่มี http_proxy`() {
        val b = ProxyRules.buildExportBlock("1.2.3.4", 1080, "socks5", listOf("localhost"))
        assertFalse(b.contains("export http_proxy"))
        assertTrue(b.contains("export all_proxy='socks5h://1.2.3.4:1080'"))
    }

    // ── เดาชนิดจากพอร์ต ──
    @Test fun `10808 เป็น socks และ 10809 เป็น http`() {
        assertEquals("socks5", ProxyRules.guessKind(10808))
        assertEquals("http", ProxyRules.guessKind(10809))
        assertEquals("http", ProxyRules.guessKind(7890))
    }

    @Test fun `คำใบ้พอร์ตไม่ว่าง`() {
        listOf(10809, 10808, 7890, 8080, 1080, 1234).forEach {
            assertTrue(ProxyRules.portHint(it).isNotEmpty())
        }
    }

    // ── พอร์ตที่สแกน: ต้องครบตามที่ผู้ใช้ขอ ──
    @Test fun `สแกนพอร์ต 443_8443_22_80_8080 ครบ`() {
        listOf(443, 8443, 22, 80, 8080).forEach {
            assertTrue("ขาดพอร์ต $it", ProxyRules.COMMON_PORTS.contains(it))
        }
    }

    @Test fun `พอร์ต proxy เดิมยังอยู่`() {
        listOf(10809, 10808, 7890, 8080, 1080, 8888).forEach {
            assertTrue("ขาด $it", ProxyRules.PROXY_PORTS.contains(it))
        }
    }

    @Test fun `443_8443_80_22 เป็น service ไม่ใช่ proxy`() {
        listOf(443, 8443, 80, 22).forEach {
            assertTrue("$it ควรเป็น service port", ProxyRules.isServicePort(it))
        }
        listOf(10809, 10808, 7890, 8080, 1080).forEach {
            assertFalse("$it ไม่ควรเป็น service port", ProxyRules.isServicePort(it))
        }
    }

    @Test fun `service port ทุกตัวมีคำเตือน`() {
        ProxyRules.SERVICE_PORTS.forEach {
            val w = ProxyRules.servicePortWarning(it)
            assertTrue("$it ควรมีคำเตือน", w != null && w.isNotEmpty())
        }
    }

    @Test fun `พอร์ต proxy ไม่มีคำเตือน`() {
        ProxyRules.PROXY_PORTS.forEach {
            assertNull("$it ไม่ควรเตือน", ProxyRules.servicePortWarning(it))
        }
    }

    @Test fun `คำใบ้ของพอร์ตใหม่ไม่ว่างและบอกว่าไม่ใช่ proxy`() {
        assertTrue(ProxyRules.portHint(443).contains("ไม่ใช่ proxy"))
        assertTrue(ProxyRules.portHint(80).contains("ไม่ใช่ proxy"))
        assertTrue(ProxyRules.portHint(22).contains("ไม่ใช่ proxy"))
        assertTrue(ProxyRules.portHint(8443).isNotEmpty())
    }

    @Test fun `COMMON_PORTS รวมทั้งสองกลุ่มและไม่ซ้ำ`() {
        assertEquals(ProxyRules.PROXY_PORTS + ProxyRules.SERVICE_PORTS, ProxyRules.COMMON_PORTS)
        assertEquals(ProxyRules.COMMON_PORTS.size, ProxyRules.COMMON_PORTS.toSet().size)
    }

    // ── PAC ──
    @Test fun `PAC มี DIRECT และ PROXY ถูกต้อง`() {
        val w = WifiProxy()
        val pac = w.buildPac("192.168.43.1", 10809, "http", listOf("localhost", "*.local"))
        assertTrue(pac.contains("function FindProxyForURL"))
        assertTrue(pac.contains("PROXY 192.168.43.1:10809; DIRECT"))
        assertTrue(pac.contains("host == \"localhost\""))
        assertTrue(pac.contains("shExpMatch(host, \"*.local\")"))
        assertTrue(pac.contains("return \"DIRECT\""))
    }

    @Test fun `PAC ของ socks5 ใช้ SOCKS5`() {
        val w = WifiProxy()
        val pac = w.buildPac("1.2.3.4", 1080, "socks5", emptyList())
        assertTrue(pac.contains("SOCKS5 1.2.3.4:1080; DIRECT"))
    }

    @Test fun `PAC ไม่มี no_proxy ก็ยังถูกต้อง`() {
        val w = WifiProxy()
        val pac = w.buildPac("1.2.3.4", 80, "http", emptyList())
        assertTrue(pac.contains("PROXY 1.2.3.4:80; DIRECT"))
        assertFalse(pac.contains("if ()"))
    }

    // ── dhcpInfo int → IP ──
    @Test fun `แปลง dhcp int เป็น IP ถูก`() {
        val w = WifiProxy()
        // 192.168.43.1 แบบ little-endian = 0x012BA8C0
        assertEquals("192.168.43.1", w.intToIp(0x012BA8C0))
        assertEquals("172.20.10.1", w.intToIp(0x010A14AC))
        assertEquals("10.0.0.1", w.intToIp(0x0100000A))
    }

    // ── describe ──
    @Test fun `describe บอกปิดเมื่อยังไม่เปิด`() {
        assertTrue(ProxyRules.describe(false, "1.2.3.4", 80, "http").contains("ปิด"))
    }

    @Test fun `describe แสดง URL เมื่อเปิด`() {
        assertEquals(
            "เปิด: http://1.2.3.4:80",
            ProxyRules.describe(true, "1.2.3.4", 80, "http"),
        )
    }

    // ── buildEnv ของ socks5 ต้องมีทั้งตัวพิมพ์เล็ก/ใหญ่ ──
    @Test fun `socks5 ตั้ง all_proxy ทั้ง 2 ตัวพิมพ์`() {
        val env = ProxyRules.buildEnv("1.2.3.4", 1080, "socks5", listOf("x"))
        assertEquals(env["all_proxy"], env["ALL_PROXY"])
        assertTrue(env["all_proxy"]!!.startsWith("socks5h://"))
    }

    @Test fun `buildEnv ไม่ทิ้ง no_proxy ว่างให้เป็น null`() {
        val env = ProxyRules.buildEnv("1.2.3.4", 80, "http", emptyList())
        assertEquals("", env["no_proxy"])
        assertEquals("", env["NO_PROXY"])
    }

    // ── validate ต้องไม่ระเบิดกับค่าประหลาด ──
    @Test fun `host ที่มีอักขระพิเศษ ต้องไม่ผ่าน`() {
        listOf("1.2.3.4;rm -rf /", "a b", "1.2.3.4|x").forEach {
            assertTrue("ควรไม่ผ่าน: $it", ProxyRules.validate(it, "80", "http").isNotEmpty())
        }
    }

    @Test fun `port ติดลบและมีช่องว่าง`() {
        assertTrue(ProxyRules.validate("1.2.3.4", "-1", "http").isNotEmpty())
        assertTrue(ProxyRules.validate("1.2.3.4", " 8080 ", "http").isEmpty()) // trim ได้
    }

    // ── เกตเวย์ที่รู้จัก ──
    @Test fun `รู้จักเกตเวย์มือถือ`() {
        assertTrue(ProxyRules.isKnownGateway("192.168.43.1"))
        assertTrue(ProxyRules.isKnownGateway("  172.20.10.1  "))
        assertFalse(ProxyRules.isKnownGateway("8.8.8.8"))
    }
}
