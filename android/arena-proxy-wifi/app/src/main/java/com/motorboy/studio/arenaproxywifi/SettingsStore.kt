package com.motorboy.studio.arenaproxywifi

import android.content.Context
import android.content.SharedPreferences

/** เก็บค่าที่ผู้ใช้กรอก — ใช้ SharedPreferences ตรง ๆ ไม่ต้องมี Room */
class SettingsStore(context: Context) {

    private val sp: SharedPreferences =
        context.applicationContext.getSharedPreferences("arena_proxy_wifi", Context.MODE_PRIVATE)

    var host: String
        get() = sp.getString("host", "") ?: ""
        set(v) = sp.edit().putString("host", v).apply()

    var portText: String
        get() = sp.getString("port", "10809") ?: "10809"
        set(v) = sp.edit().putString("port", v).apply()

    var kind: String
        get() = sp.getString("kind", ProxyRules.KIND_HTTP) ?: ProxyRules.KIND_HTTP
        set(v) = sp.edit().putString("kind", v).apply()

    var noProxy: List<String>
        get() = sp.getStringSet("no_proxy", ProxyRules.DEFAULT_NO_PROXY.toSet())
            ?.sorted() ?: ProxyRules.DEFAULT_NO_PROXY
        set(v) = sp.edit().putStringSet("no_proxy", v.toSet()).apply()

    var enabled: Boolean
        get() = sp.getBoolean("enabled", false)
        set(v) = sp.edit().putBoolean("enabled", v).apply()

    /** true = เครื่องนี้ทำหน้าที่เป็น proxy ให้เครื่องอื่น (ไม่ใช่เครื่องลูก) */
    var asServer: Boolean
        get() = sp.getBoolean("as_server", false)
        set(v) = sp.edit().putBoolean("as_server", v).apply()

    // ค่าที่บันทึกไว้ก่อนเปิด — ใช้คืนค่าเมื่อกด OFF (เหมือนฝั่งเดสก์ท็อป)
    fun savePrevious(host: String, port: String, kind: String) {
        sp.edit()
            .putString("prev_host", host)
            .putString("prev_port", port)
            .putString("prev_kind", kind)
            .apply()
    }

    fun previous(): Triple<String, String, String> =
        Triple(
            sp.getString("prev_host", "") ?: "",
            sp.getString("prev_port", "") ?: "",
            sp.getString("prev_kind", ProxyRules.KIND_HTTP) ?: ProxyRules.KIND_HTTP,
        )

    fun hasPrevious(): Boolean = (sp.getString("prev_host", "") ?: "").isNotEmpty()
}
