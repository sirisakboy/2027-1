package com.motorboy.studio.arenaproxywifi

import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * ตรวจว่า proxy ปลายทางฟังอยู่จริงไหม — ตรงกับ probe_port() ฝั่งเดสก์ท็อป
 *
 * ⚠️ นี่คือการตรวจที่สำคัญที่สุด: ถ้าตั้ง proxy ที่ไม่มีอะไรฟัง
 *    เน็ตทั้งเครื่องจะพัง (ทุกแอปจะค้าง/timeout)
 */
object ProxyProbe {

    sealed class Result {
        object Ok : Result()
        data class Fail(val reason: String) : Result()
    }

    suspend fun probe(host: String, port: Int, timeoutMs: Int = 2000): Result =
        withContext(Dispatchers.IO) {
            Socket().use { s ->
                try {
                    s.connect(InetSocketAddress(host, port), timeoutMs)
                    Result.Ok
                } catch (e: IOException) {
                    val msg = when {
                        e.message?.contains("refused", true) == true ->
                            "$host:$port ปฏิเสธการเชื่อมต่อ — ยังไม่ได้เปิด proxy"
                        e.message?.contains("timed out", true) == true ||
                            e.message?.contains("timeout", true) == true ->
                            "$host:$port ไม่ตอบสนอง — ตรวจ IP/พอร์ต และ Wi-Fi"
                        else -> "$host:$port ต่อไม่ได้: ${e.message ?: e.javaClass.simpleName}"
                    }
                    Result.Fail(msg)
                }
            }
        }

    /**
     * สแกนพอร์ตที่พบบ่อยบน host เดียวกัน — ช่วยผู้ใช้ที่จำพอร์ตผิด
     * (v2rayNG 10809 HTTP / 10808 SOCKS · Clash 7890 · ทั่วไป 8080/1080)
     */
    suspend fun scan(host: String, timeoutMs: Int = 600): List<Int> =
        withContext(Dispatchers.IO) {
            ProxyRules.COMMON_PORTS.filter { p ->
                try {
                    Socket().use { s -> s.connect(InetSocketAddress(host, p), timeoutMs); true }
                } catch (_: Exception) {
                    false
                }
            }
        }
}
