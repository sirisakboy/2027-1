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

    /** ผลสแกน แยกกลุ่มเพื่อไม่ให้ผู้ใช้เข้าใจผิด */
    data class ScanResult(
        val proxyPorts: List<Int>,
        val servicePorts: List<Int>,
    ) {
        val all: List<Int> get() = proxyPorts + servicePorts
        val isEmpty: Boolean get() = all.isEmpty()
    }

    /**
     * สแกนพอร์ตบน host เดียวกัน — ช่วยผู้ใช้ที่จำพอร์ตผิด
     *
     * สแกน 2 กลุ่ม:
     *   proxyPorts   — 10809/10808/7890/8080/1080/8888/8118/1081 (คาดว่าเป็น proxy)
     *   servicePorts — 443/8443/80/22 (บริการทั่วไป **ไม่ใช่ proxy**)
     *
     * ⚠️ การที่ 443/80 เปิดอยู่ไม่ได้แปลว่ามี proxy — เกตเวย์มือถือมักมีหน้า admin
     *    UI จึงต้องแสดงแยกกลุ่ม ไม่รวมเป็น "พบพอร์ตเปิด" ก้อนเดียว
     */
    suspend fun scan(host: String, timeoutMs: Int = 700): ScanResult =
        withContext(Dispatchers.IO) {
            ScanResult(
                proxyPorts = probeAll(host, ProxyRules.PROXY_PORTS, timeoutMs),
                servicePorts = probeAll(host, ProxyRules.SERVICE_PORTS, timeoutMs),
            )
        }

    private fun probeAll(host: String, ports: List<Int>, timeoutMs: Int): List<Int> =
        ports.filter { p ->
            try {
                Socket().use { s -> s.connect(InetSocketAddress(host, p), timeoutMs); true }
            } catch (_: Exception) {
                false
            }
        }
}
