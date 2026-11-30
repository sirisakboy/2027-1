# Arena Proxy Wifi

แอป Android สำหรับ **เครื่องลูก** — ตั้งค่า proxy ให้เครื่องที่รับ Wi-Fi แชร์

| | |
|---|---|
| แพ็กเกจ | `com.motorboy.studio.arenaproxywifi` |
| เวอร์ชัน | 1.0.0 |
| Android | 7.0+ (API 24) |
| Stack | Kotlin + Jetpack Compose (Material3) |

## ดาวน์โหลด APK

**ลิงก์ตรง (ไม่ต้องล็อกอิน — ใช้ได้จากมือถือ):**

```
https://github.com/sirisakboy/2027-1/releases/latest/download/arena-proxy-wifi-latest.apk
```

หน้ารวมทุกเวอร์ชัน: [Releases](../../releases) · ไฟล์ `SHA256SUMS.txt` ใช้ตรวจไฟล์ได้

> ทางสำรอง: **Actions** → `Android — build APK` → run ล่าสุด → **Artifacts**
> → `ArenaProxyWifi-debug-apk` (เป็น .zip — **ต้องล็อกอิน GitHub** ถึงจะโหลดได้)

## Build เอง

```bash
gradle testDebugUnitTest     # 38 เคส
gradle assembleDebug
# → app/build/outputs/apk/debug/app-debug.apk
```

ต้องมี JDK 17 + Android SDK 34

## ⚠️ Android ไม่ให้แอปตั้ง proxy เอง

API ถูกถอดออกหมดตั้งแต่ Android 11 (`WifiManager.setHttpProxy`,
`WifiConfiguration.httpProxy`) — **ไม่มีแอปไหนทำได้** ถ้าไม่ใช้ root/VPN service

แอปนี้จึง: หาค่าให้ → เตรียมให้คัดลอก → พาไปหน้า Settings ที่ถูกต้อง

## โครงสร้าง

```
ProxyRules.kt    ⭐ กฎทั้งหมด (ไม่แตะ Android API → test บน JVM ได้)
WifiProxy.kt     อ่าน IP/เกตเวย์ + สร้าง PAC
ProxyProbe.kt    ตรวจพอร์ต + สแกน 2 กลุ่ม
                 · proxy:    10809 10808 7890 8080 1080 8888 8118 1081
                 · บริการ:   443 8443 80 22  (ไม่ใช่ proxy — แยกให้ผู้ใช้เห็นชัด)
PacServer.kt     PAC server จิ๋ว 127.0.0.1:8199
SettingsStore.kt SharedPreferences
ui/              MainScreen (Compose) + MainViewModel
```

## กฎที่ต้องตรงกับฝั่ง Kali

- `DEFAULT_NO_PROXY` 13 IP จริง (ห้าม CIDR)
- `http_proxy` = `http://` เสมอ
- socks5 → `all_proxy` (`socks5h://`) เท่านั้น

ตรวจอัตโนมัติใน `tests/run.sh` (กลุ่ม Android) — เทียบกับ `arena_proxy_core.py`

## เอกสารเต็ม

[docs/12-android-app.md](../docs/12-android-app.md)
