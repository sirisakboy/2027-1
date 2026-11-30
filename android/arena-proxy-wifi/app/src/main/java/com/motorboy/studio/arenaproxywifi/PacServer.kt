package com.motorboy.studio.arenaproxywifi

import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStream
import java.net.ServerSocket
import java.net.Socket
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * HTTP server จิ๋วในเครื่อง — เสิร์ฟ PAC script ให้ระบบ Android ดึงไปใช้
 *
 * ทำไมต้องมี:
 *   Android 10+ ไม่ยอมให้แอปตั้ง Wi-Fi proxy ตรง ๆ (API ถูกถอดออก)
 *   ทางที่เหลือคือผู้ใช้ไปกรอก "PAC URL" ในหน้าตั้งค่า Wi-Fi เอง
 *   → URL นั้นต้องมีอะไรเสิร์ฟจริง จึงต้องมี server ในเครื่อง
 *
 * ข้อจำกัดที่ต้องบอกผู้ใช้: บางรุ่นไม่ยอมรับ PAC ที่เป็น 127.0.0.1
 * (เพราะดึงตอน Wi-Fi ยังไม่พร้อม) — ถ้าไม่ได้ ใช้วิธี Manual แทน
 */
class PacServer {

    private var server: ServerSocket? = null
    private var job: Job? = null

    val port: Int get() = server?.localPort ?: 0
    val isRunning: Boolean get() = server?.isClosed == false

    /** เริ่ม server บนพอร์ตที่กำหนด (0 = ให้ระบบเลือก) */
    fun start(scope: CoroutineScope, preferredPort: Int = 8199, pac: () -> String): Boolean {
        stop()
        val ss = try {
            ServerSocket(preferredPort)
        } catch (_: Exception) {
            try {
                ServerSocket(0)
            } catch (_: Exception) {
                return false
            }
        }
        server = ss
        job = scope.launch(Dispatchers.IO) {
            while (isActive && !ss.isClosed) {
                try {
                    val client = ss.accept()
                    launch(Dispatchers.IO) { handle(client, pac) }
                } catch (_: Exception) {
                    break
                }
            }
        }
        return true
    }

    private fun handle(client: Socket, pac: () -> String) {
        try {
            client.use { c ->
                val reader = BufferedReader(InputStreamReader(c.getInputStream()))
                val requestLine = reader.readLine() ?: return
                // อ่าน header ให้จบ (ไม่ต้องใช้)
                while (true) {
                    val line = reader.readLine() ?: break
                    if (line.isEmpty()) break
                }
                val path = requestLine.split(" ").getOrNull(1) ?: "/"
                val body = if (path.startsWith("/proxy.pac")) {
                    pac()
                } else {
                    "Arena Proxy Wifi — PAC server\nใช้: /proxy.pac\n"
                }
                val type = if (path.startsWith("/proxy.pac"))
                    "application/x-ns-proxy-autoconfig" else "text/plain; charset=utf-8"
                val bytes = body.toByteArray(Charsets.UTF_8)
                val out: OutputStream = c.getOutputStream()
                val head = "HTTP/1.1 200 OK\r\n" +
                    "Content-Type: $type\r\n" +
                    "Content-Length: ${bytes.size}\r\n" +
                    "Connection: close\r\n\r\n"
                out.write(head.toByteArray(Charsets.US_ASCII))
                out.write(bytes)
                out.flush()
            }
        } catch (_: Exception) {
        }
    }

    fun stop() {
        try {
            server?.close()
        } catch (_: Exception) {
        }
        server = null
        job = null
    }
}
