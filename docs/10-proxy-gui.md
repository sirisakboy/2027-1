# 10 — Arena Proxy GUI (ตั้ง proxy ทั้งเครื่องบน Kali Linux)

> **ปัญหาที่แก้:** บน Kali การตั้ง proxy ให้ "ทั้งเครื่อง" ต้องแก้ทีละที่ —
> `gsettings` ของ GNOME, `xfconf` ของ XFCE, `http_proxy` ในเชลล์, `apt`, และ Firefox
> พิมพ์ผิดที่เดียวก็พัง ตัวนี้ทำทั้งชุดจาก **ช่อง IP + Port เดียว**

![Arena Proxy — ปิดอยู่](images/proxy-gui-off.png)

![Arena Proxy — เปิดใช้งาน (SOCKS5)](images/proxy-gui-on.png)

> ภาพทั้งสองสร้างจาก **widget tree จริง** ที่โค้ดสร้าง (`tests/render_preview.py`)
> ไม่ใช่ภาพวาดมือ — แก้หน้าจอแล้วรันสคริปต์ใหม่ ภาพจะเปลี่ยนตาม
>
> ```bash
> # ต้องมี pillow + ฟอนต์ไทย (ถ้าไม่มีฟอนต์ไทย ภาพจะเป็นภาษาอังกฤษแทนกล่องเปล่า)
> pip install pillow
> git clone --depth 1 https://github.com/sirisakboy/thai-font.git /tmp/thai-font
> THAI_FONT_DIR=/tmp/thai-font python3 tools/proxy-gui/tests/render_preview.py
> ```
>
> สคริปต์เลือกฟอนต์อัตโนมัติ: repo `sirisakboy/thai-font` (CC0) → ฟอนต์ในระบบ
> (Noto Sans Thai / TLWG) → fallback อังกฤษ และทำ **font fallback ระดับตัวอักษร**
> แบบเดียวกับที่ Tk/Pango ทำ (ฟอนต์ไทยไม่มี ✔ ▸ ● จึงสลับไป DejaVu เฉพาะตัวนั้น)

## ติดตั้ง

```bash
# 1) ดึง repo (ครั้งเดียว)
git clone --depth 1 https://github.com/sirisakboy/2027-1.git
cd 2027-1/tools/proxy-gui

# 2) ตรวจความพร้อมก่อน (ไม่แก้อะไร)
bash arena-proxy.sh --check

# 3) ติดตั้ง: วางเมนู + สร้างคำสั่ง `arena-proxy` ใน PATH
bash arena-proxy.sh --install
#    → ~/.local/bin/arena-proxy  (เรียกได้จากทุกที่หลังเปิด terminal ใหม่)

# หรือรันตรง ๆ ไม่ติดตั้ง
bash arena-proxy.sh
```

หลังติดตั้งแล้วใช้จากที่ไหนก็ได้:

```bash
arena-proxy              # เปิด GUI
arena-proxy --doctor     # ตรวจเชิงลึกว่าทำไมเน็ตไม่ทำงาน
arena-proxy --safe-off   # ปลด proxy ทุกชั้น (เมื่อเน็ตพังจนเปิด GUI ไม่ได้)
arena-proxy --uninstall  # ถอนเมนู + คำสั่ง
```

> `--install` **สร้างคำสั่งให้ด้วย** ไม่ใช่แค่เมนู — ก่อนหน้านี้ต้อง `cd` เข้า
> `tools/proxy-gui` ทุกครั้ง ซึ่งเป็นเหตุผลที่หา `arena-proxy` ไม่เจอ

| คำสั่ง | ทำอะไร |
|---|---|
| `bash arena-proxy.sh` | เปิด GUI (ติดตั้ง `python3-tk` ให้ก่อนถ้ายังไม่มี) |
| `bash arena-proxy.sh --check` | รายงานว่าขาดอะไร (tkinter / gsettings / D-Bus / Firefox) |
| `bash arena-proxy.sh --install` | วาง `.desktop` **+ สร้างคำสั่ง `arena-proxy`** ใน `~/.local/bin` |
| `bash arena-proxy.sh --doctor` | ตรวจว่า proxy ยังทำงาน, no_proxy ใช้ได้, locale/ฟอนต์ปกติ |
| `bash arena-proxy.sh --safe-off` | ปลด proxy ทุกชั้นแบบไม่ต้องเปิด GUI (ใช้เมื่อเน็ตพัง) |
| `bash arena-proxy.sh --snapshot` | ดูค่าสำรองของระบบ (`show` / `restore` / `prune`) |
| `bash arena-proxy.sh --fix` | ซ่อมแคชฟอนต์ / ปลด proxy ที่ค้าง (เพิ่ม `--yes` ให้ทำเลย) |
| `sudo bash arena-proxy.sh --install --system` | วางทั้งเครื่อง (`/usr/share/applications`) |
| `bash arena-proxy.sh --uninstall` | เอาออกจากเมนู + ลบคำสั่ง |
| `bash arena-proxy.sh --cli on 127.0.0.1 8080` | ใช้แบบไม่มีจอ (SSH ได้) |
| `bash arena-proxy.sh --cli off` / `status` | ปิด / ดูสถานะ |

## ใช้โทรศัพท์เป็น Proxy ผ่าน Mobile Hotspot

เมื่อ Android เป็นเครื่องที่รัน Proxy Server และ Kali เป็นเครื่องลูก ให้ต่อ Kali
เข้ากับ Hotspot ของโทรศัพท์ก่อน จากนั้นกด **Auto Gateway** เพื่ออ่าน Default Route
ของเครือข่ายจริง แล้วนำ Gateway ของ Wi-Fi มาใส่ในช่อง IP/Host อัตโนมัติ

ตัวอย่าง (ค่าจริงขึ้นกับโทรศัพท์):

| ค่า | ตัวอย่าง |
|---|---|
| Phone Hotspot Gateway | `192.168.43.1` |
| Proxy Port | `8080` |
| Protocol | `HTTP` |

**อย่าใช้ IP `100.87.58.222` เป็น IP ของ Hotspot โดยอัตโนมัติ**:
มันอยู่ในช่วง Shared Address Space `100.64.0.0/10` ซึ่งอาจเป็น address
จากเครือข่ายผู้ให้บริการหรือ VPN ไม่ได้ยืนยันว่าเป็น IP ที่ Laptop เข้าถึงได้
ผ่าน Wi-Fi Hotspot

ปุ่ม Auto Gateway จะเลือก physical gateway แทน route ที่วิ่งผ่าน interface
ประเภท tunnel (เช่น `tun0`, `wg0`) และเพิ่ม gateway ที่ตรวจพบลง `no_proxy`.

ก่อน Apply โปรแกรมจะลองเปิด TCP ไปยัง Host:Port จริงจาก Kali ก่อน
ถ้าเชื่อมต่อไม่ได้ จะ **ไม่เปลี่ยน Proxy ของระบบ** เพื่อป้องกันการตั้งค่าผิดแล้วทำให้
เบราว์เซอร์/แอปอื่นไม่มีอินเทอร์เน็ต

ถ้า Auto Gateway หาไม่เจอ:
1. ตรวจว่า Kali เชื่อมต่อ Hotspot ของโทรศัพท์อยู่
2. รัน `ip -4 route show default` ใน Terminal
3. ตรวจว่าแอป Proxy บนโทรศัพท์เปิดบริการ HTTP และอนุญาตการเชื่อมต่อจาก LAN
4. ใช้ Host/Port ที่แสดงในแอป Proxy ของโทรศัพท์ แล้วกด **ทดสอบ**

> Gateway detection เป็นการเดาจาก routing table ของ Kali เท่านั้น
> หากเปิด VPN บน Laptop หรือมีหลาย network พร้อมกัน ให้ตรวจ interface ที่แสดงใน log
> และยืนยันผลด้วยปุ่ม **ทดสอบ** ก่อน Apply เสมอ

## ปุ่มต่าง ๆ ทำอะไร

### Auto Gateway

ค้นหา gateway ของ physical network จาก `ip -4 route show default`
โดยจัดลำดับ Wi-Fi ก่อน tunnel/VPN route แล้วใส่ IP ที่พบลง Host
ไม่เปิด Proxy ให้อัตโนมัติ

### Apply

ใส่ IP + Port แล้วกด **Apply** — จะทำตามลำดับนี้ (ข้ามได้ด้วย checkbox)

1. **สำรองค่าเดิม** ของ `gsettings` ไว้ครั้งแรกครั้งเดียว → กด OFF แล้วคืนได้
2. **GNOME** — `gsettings` ทั้งชุด:
   ```bash
   gsettings set org.gnome.system.proxy mode manual
   gsettings set org.gnome.system.proxy.http  host 127.0.0.1
   gsettings set org.gnome.system.proxy.http  port 8080
   gsettings set org.gnome.system.proxy.https host 127.0.0.1
   gsettings set org.gnome.system.proxy.https port 8080
   gsettings set org.gnome.system.proxy ignore-hosts "['localhost','127.0.0.1',...]"
   ```
3. **XFCE** — ค่าเริ่มต้นของ Kali (ถ้าติดตั้ง `xfconf-query`)
4. **http_proxy / https_proxy** — เขียน `~/.config/arena-proxy/env.sh` แล้วใส่บล็อก
   `source` ลง `~/.zshrc` / `~/.bashrc` / `~/.profile` (มี marker กันซ้ำ)
5. **apt / sudo** — เขียน `/etc/apt/apt.conf.d/95arena-proxy` (ต้อง root)

> **ต้องเปิด terminal ใหม่** (หรือ `source ~/.config/arena-proxy/env.sh`)
> เพราะตัวแปรสภาพแวดล้อมของ shell ที่เปิดอยู่แล้วแก้ไม่ได้จากข้างนอก

### Sync from Firefox

อ่าน `prefs.js` / `user.js` ของทุกโปรไฟล์ แล้วเติมค่าให้:

| ใน Firefox | ได้มาเป็น |
|---|---|
| `network.proxy.type = 1` (manual) | ใช้ได้ |
| `network.proxy.http` + `_port` | host/port ชนิด `http` |
| `network.proxy.socks` + `_port` | host/port ชนิด `socks5` (ถ้าตั้ง `socks_version` 4/5) |
| `network.proxy.no_proxies_on` | รวมกับ `no_proxy` ที่จำเป็น (ไม่ทิ้ง localhost) |
| `type = 0` (ไม่มี proxy) | เตือน ไม่ทับค่าที่พิมพ์ไว้ |
| `type = 5` (ใช้ system proxy) | เตือนว่าค่าจริงอยู่ใน gsettings |

ค้นหาใน `~/.mozilla/firefox`, `~/snap/firefox/common/.mozilla/firefox`,
`~/.var/app/org.mozilla.firefox/...` — รองรับทั้ง apt / snap / flatpak

> **Sync ไม่ได้เปิด proxy ให้เอง** — แค่เติมช่องให้ ต้องกด Apply ต่อ (กันตั้งค่าพลาด)

### ON / OFF (สวิตช์)

- **OFF** → `gsettings ... mode none`, `xfconf ... mode none`,
  `env.sh` เป็น `unset`, ลบ `apt.conf`, **คืนค่า gsettings เดิมจาก snapshot**
- **ON** → เหมือนกด Apply ด้วยค่าที่กรอกไว้

### ทดสอบ

1. เปิด TCP ไปที่ IP:Port (ตรวจว่า proxy/VPN ตื่นอยู่)
2. ยิง `curl -x http://IP:Port https://ifconfig.me/ip` (ถ้าไม่มี curl ข้าม)
3. รายงานในช่องบันทึก

## no_proxy ที่ใส่มาให้ (สำคัญ — เคยผิด)

```
localhost, 127.0.0.1, ::1, *.local,
192.168.43.1, 192.168.42.129, 172.20.10.1,   ← เกตเวย์มือถือ
10.0.0.1, 192.168.1.1, 192.168.0.1,          ← เกตเวย์บ้าน/ออฟฟิศ
10.8.0.1, 10.9.0.1, 10.9.1.1                 ← DNS ของ Arena VPN
```

### ⚠️ ทำไมไม่มี CIDR แล้ว

เวอร์ชันก่อนใส่ `10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 100.64.0.0/10`
ซึ่ง **ไม่มีผลเลย** — `no_proxy` ไม่รองรับ CIDR ตามสเปก (RFC 7230) และ
`getproxies()`/`proxy_bypass()` ของ Python ก็ไม่รองรับ

พิสูจน์แล้ว:

```python
os.environ["NO_PROXY"] = "localhost,127.0.0.1,10.0.0.0/8,192.168.0.0/16"
proxy_bypass("192.168.43.1")   # → False  (ควรเป็น True!)
```

**ผลจริง**: ตอนแชร์เน็ตจากมือถือ แอปจะยิงเกตเวย์ `192.168.43.1` ผ่าน proxy
ที่ไม่มีอะไรฟัง → timeout เงียบ ๆ → *"บางทีก็ใช้ไม่ได้"*

จึงเปลี่ยนเป็น **IP จริงของเกตเวย์** ที่พบได้บ่อย (ดูตารางด้านบน)

| รายการ | ทำไมต้องมี |
|---|---|
| `127.0.0.1`, `localhost` | **ห้ามตัดออก** — ถ้า proxy อยู่เครื่องเดียวกันจะ loop และ portal/VPN API พัง |
| `192.168.43.1` | Android hotspot — ต้องเข้า hotsport config ได้โดยไม่ผ่าน proxy |
| `172.20.10.1` | iPhone hotspot |
| `10.8.0.1` | DNS ในอุโมงค์ WireGuard ของ Arena VPN |
| `10.9.0.1`, `10.9.1.1` | DNS ในอุโมงค์ OpenVPN |

## http_proxy กับ SOCKS5 (เคยพัง)

`http_proxy` **ต้องเป็น `http://` เท่านั้น** — curl, wget, apt, git ไม่รู้จัก
`socks5h://` ในตัวแปรนี้ (เดิมสคริปต์เขียน `http_proxy='socks5h://…'` → apt พังทันที)

| ตัวแปร | ค่าที่ถูกต้อง |
|---|---|
| `http_proxy` / `https_proxy` | `http://127.0.0.1:8080` (HTTP proxy เท่านั้น) |
| `all_proxy` | `socks5h://127.0.0.1:1080` (SOCKS5 ใช้ช่องนี้) |

GUI จึงไม่ตั้ง `http_proxy` เลยเมื่อเลือกชนิด `socks5` — ตั้งแค่ `all_proxy`

## สำรองค่าเดิมของระบบ + คืนค่าอัตโนมัติ

### ก่อนแก้ไขอะไร → สำรองทุกชั้นให้ก่อน

กด **Apply** ครั้งแรก โปรแกรมจะเก็บค่าเดิมของระบบไว้ที่
`~/.config/arena-proxy/original.json` — **ไม่ทับของเดิม** (เพราะค่าเดิมจริง
ต้องเป็นค่า "ก่อน" proxy ของเรา ถ้าทับทุกครั้งจะสำรองค่า proxy ของตัวเอง)

| ชั้น | เก็บอะไร |
|---|---|
| **GNOME** | `mode`, `ignore-hosts`, `use-same-proxy`, `http/https/socks` host+port (9 ค่า) |
| **XFCE** | `/system/proxy/*` ทุกคีย์ รวม `mode`, host, port, `ignore-hosts` |
| **env** | `http_proxy`, `https_proxy`, `no_proxy`, `all_proxy`, … (10 ตัว) |
| **env.sh** | เดิมมีไฟล์นี้ไหม + เนื้อหาทั้งไฟล์ |
| **apt** | เดิมมี `/etc/apt/apt.conf.d/95arena-proxy` ไหม |

ดูว่าสำรองอะไรไว้บ้าง:

```bash
arena-proxy --snapshot
```

```
ค่าสำรองของระบบ
────────────────────────────────────────
  สำรองเมื่อ     2026-11-29T01:45:12Z
  GNOME          9 ค่า
  XFCE           9 ค่า
  env            3 ตัวแปร
  env.sh เดิม    no
  apt proxy เดิม no
────────────────────────────────────────
```

### คืนค่าเดิมอัตโนมัติ 4 จังหวะ

| จังหวะ | กลไก | ต้องติดตั้งอะไร |
|---|---|---|
| กดปุ่ม **OFF** | `clear_state(restore=True)` | ไม่ต้อง |
| **ปิดหน้าต่างโปรแกรม** | `WM_DELETE_WINDOW` → `on_close()` | ไม่ต้อง |
| **รีบูทเครื่อง** | systemd user unit (`arena-proxy-restore.service`) | `arena-proxy --install` |
| **โปรแกรมถูก kill / เครื่องดับ** | path unit เห็น flag `needs-restore` | `arena-proxy --install` |

#### 1) กด OFF — คืนทุกชั้น

เดิมคืนค่าแค่ GNOME ส่วน XFCE ตั้งแค่ `mode=none` แล้ว `host`/`port` ค้างอยู่
ตอนนี้คืนค่าจริงจาก snapshot ทุกชั้น

#### 2) ปิดหน้าต่างโปรแกรม

มี checkbox **"คืนค่าเดิมเมื่อปิด"** (เปิดเป็นค่าเริ่มต้น) — ถ้าเปิด proxy ค้างอยู่
แล้วปิดหน้าต่าง โปรแกรมจะคืนค่าเดิมให้ก่อนปิด

> ทำไมต้องทำ: proxy ที่ตั้งไว้จะค้างใน gsettings/xfconf ตลอดไป ถ้าปิดโปรแกรม
> แอปทั้งหมดยังชี้ไปที่ proxy ที่อาจตายแล้ว → **เน็ตหายจนต้องรีบูต**

ถ้า **ปิดตัวเลือกนี้** โปรแกรมจะเขียน flag `needs-restore` ไว้แทน
เพื่อให้ path unit คืนค่าให้ถ้าโปรแกรมตายแบบไม่ทันรันโค้ด

#### 3) รีบูท — systemd user unit

```bash
bash arena-proxy.sh --install        # ติดตั้งให้อัตโนมัติ
```

สร้าง 3 ไฟล์:

```
~/.config/systemd/user/arena-proxy-restore.service
~/.config/systemd/user/arena-proxy-restore.path
~/.config/arena-proxy/restore.py
~/.config/arena-proxy/arena_proxy_core.py   ← copy ไปด้วย (ให้ import ได้ตอนบูต)
```

service รันตอน boot **เฉพาะเมื่อ** `config.json` มีอยู่ และตรวจว่า
`enabled=true` หรือ flag ค้างอยู่จริง — ถ้าไม่มีอะไรค้างจะไม่ทำอะไรเลย

> **ต้องเปิด linger** ถ้าจะให้รันตอนบูตโดยไม่ต้องล็อกอิน:
> `sudo loginctl enable-linger $USER`
> (`--install` จะบอกให้ถ้ายังไม่ได้เปิด)

#### 4) โปรแกรมถูก kill — path unit

`arena-proxy-restore.path` เฝ้าไฟล์ `needs-restore` อยู่ ถ้าโปรแกรมถูก
`kill -9` หรือเครื่องดับกลางคัน ไฟล์จะยังอยู่ → systemd เห็น → เรียก service คืนค่าให้

### คำสั่งจัดการ

```bash
arena-proxy --snapshot            # ดูว่าสำรองอะไรไว้
arena-proxy --snapshot restore    # คืนค่าจากที่สำรองไว้ (ทุกชั้น)
arena-proxy --snapshot prune      # ลบทิ้ง (จะสำรองใหม่ตอน Apply ครั้งถัดไป)
arena-proxy --safe-off            # ปลด proxy ทันที (ไม่พึ่ง snapshot)
```

### GUI

![ปุ่ม OFF และ checkbox คืนค่า](images/proxy-gui-off.png)

## ใช้ร่วมกับ Arena VPN

GUI นี้ออกแบบให้ใช้คู่กับ SOCKS5 ของ Arena VPN (ดู [03-platforms.md](03-platforms.md))

```bash
# 1) เปิด SOCKS5 ผ่าน SSH (จากเครื่องที่ไม่มี TUN ก็ได้)
arena-vpn proxy start ubuntu@<vm-ip>

# 2) เปิด Arena Proxy → IP = 127.0.0.1, Port = 1080, ชนิด = socks5 → Apply

# 3) ทุกอย่างในเครื่อง (GUI app, Firefox, curl, apt) ออกผ่าน VPN
```

> ถ้าตั้ง proxy ชี้ไปที่ SOCKS5 ของ VPN แล้วอยากให้ **Firefox** ใช้ด้วย
> ให้ตั้ง Firefox เป็น `type=5` (Use system proxy) — จะอ่าน `gsettings` อัตโนมัติ
> หรือกด **Sync from Firefox** กลับทาง (Firefox → GUI) ก็ได้

## แก้ปัญหา

| อาการ | สาเหตุ | วิธีแก้ |
|---|---|---|
| `ModuleNotFoundError: tkinter` | Kali ไม่ลง `python3-tk` มาให้ | `sudo apt install python3-tk` (สคริปต์ทำให้อัตโนมัติ) |
| `ไม่พบ DISPLAY` | รันผ่าน SSH | `ssh -X` หรือใช้ `--cli` |
| GNOME ไม่เปลี่ยน | ไม่มี D-Bus (รันด้วย sudo/ssh) | เปิดจาก terminal ในเดสก์ท็อป ไม่ต้อง sudo |
| `gsettings` ขึ้น error | ไม่มี GNOME (Kali = XFCE) | ปกติ — ใช้ XFCE แทน ติ๊กออกที่ GNOME |
| `apt` ไม่เปลี่ยน | ไม่ได้เป็น root | เปิดผ่านไอคอนเมนู (ใช้ `pkexec`) หรือ `sudo -E` |
| ตั้งแล้ว curl ยังไม่เปลี่ยน | shell เก่ายังถือค่าเดิม | เปิด terminal ใหม่ / `source ~/.config/arena-proxy/env.sh` |
| Sync ไม่เจอโปรไฟล์ | ยังไม่เคยเปิด Firefox | เปิด Firefox หนึ่งครั้งก่อน |
| เน็ตหายหลัง Apply | proxy ตาย/IP ผิด | `arena-proxy --safe-off` (ไม่ต้องเปิด GUI) หรือกด **OFF** |
| ขึ้น `[Errno 111] Connection refused` | ยังไม่ได้เปิด proxy (v2ray/xray/tor) | เปิด proxy ก่อน — GUI จะเตือนก่อน Apply แล้ว |
| **เดสก์ท็อปภาษาเพี้ยน อ่านไม่ออกทั้งจอ** | fontconfig cache เสีย / ดิสก์เต็ม / locale ไม่ใช่ UTF-8 | ดูหัวข้อถัดไป |

### เดสก์ท็อปอ่านไม่ออก (ชื่อแอปเป็นอักขระมั่ว)

อาการ: เมนู/ชื่อหน้าต่าง/ป้ายปุ่มแสดงอักขระแปลก แม้แต่ภาษาไทยที่เคยอ่านได้
ต้องรีสตาร์ทเครื่องถึงจะหาย

**นี่ไม่ใช่บั๊กของ Arena Proxy** — โปรแกรมนี้ไม่แตะ locale/ฟอนต์/ธีมเลย
(ตรวจแล้ว: ไม่มี `localectl`, `update-locale`, `fc-cache`, `Net/ThemeName`)

สาเหตุที่พบบ่อย เรียงตามความน่าเป็น:

| สาเหตุ | ตรวจ | แก้ |
|---|---|---|
| **fontconfig cache ถูกสร้างใหม่ระหว่าง `apt install/upgrade`** | `ls -la ~/.cache/fontconfig` | `arena-proxy --fix` แล้ว `xfce4-panel -r` |
| แคชเสีย (มีไฟล์ 0 ไบต์) | `find ~/.cache/fontconfig -size 0` | `arena-proxy --fix` (ล้าง+สร้างใหม่) |
| ฟอนต์ไทยถูกถอน | `fc-list :lang=th \| wc -l` (ต้อง > 0) | `sudo apt install -y fonts-thai-tlwg fonts-noto-core` |
| locale ไม่ใช่ UTF-8 | `locale \| head -3` | `export LANG=th_TH.UTF-8` |
| ดิสก์เต็ม → สร้างแคชไม่ได้ | `df -h ~` | ลบ log: `sudo journalctl --vacuum-size=200M` |

### ⚠️ `--doctor` v1.0.0 เตือนหลอกเรื่อง fontconfig

ถ้าคุณเห็นแบบนี้:

```
✖ fontconfig มี error — ทำให้เดสก์ท็อปอ่านไม่ออกได้
· usage: fc-cache [-EfrsvVh] ...
```

**นี่คือบั๊กของ `--doctor` เอง ไม่ใช่ปัญหาฟอนต์ของคุณ**

สาเหตุ: โค้ดเดิมเรียก `fc-cache -n` แต่ **`-n` ไม่มีอยู่จริง** ใน fontconfig
ของ Debian/Kali (ดู usage: `[-EfrsvVh]`) → โปรแกรมพิมพ์ usage แล้ว exit 1
แล้ว grep ไปโดนคำว่า `error` ใน `--error-on-no-fonts` → เข้าใจผิดว่าเป็น error

รุ่นใหม่ตรวจจาก **ไฟล์แคชจริง** แทน:

```
สุขภาพฟอนต์และภาษา:
  ✔ ฟอนต์ไทย: 4 ตัว
  ✔ แคชฟอนต์: 47 ไฟล์ (ปกติ)
  ✔ locale: th_TH.UTF-8
  ✔ ดิสก์ใช้ 83%
```

### `arena-proxy --fix` — ซ่อมให้เลย ไม่ต้องพิมพ์เอง

```bash
arena-proxy --fix          # ถามก่อนทำ
arena-proxy --fix --yes    # ทำเลย (ใช้ในสคริปต์)
```

ทำ 3 อย่าง:

1. **แคชฟอนต์เสีย/ว่าง** → `rm -rf ~/.cache/fontconfig` + `fc-cache -f`
2. **proxy ค้างที่ไม่มีอะไรฟัง** → `--safe-off` ให้
3. รายงานว่าเหลืออะไรต้องทำเอง (เช่นติดตั้ง `fontconfig`)

หลัง `--fix` ถ้าจอเดสก์ท็อปยังเพี้ยน:

```bash
xfce4-panel -r && xfwm4 --replace &
```

### `--doctor` อ่านค่าอย่างไร (รุ่นใหม่)

```
ตรวจว่า proxy ทำงานอยู่จริง:
  ! 100.65.200.33:8080 ไม่มีอะไรฟัง — ยังไม่ได้เปิดใช้ (enabled=false) จึงไม่พังตอนนี้
  · แต่ถ้าไปกด Apply โดยไม่เปิด v2ray/xray/tor ก่อน เน็ตจะพังทั้งเครื่อง
  · ไม่พบ proxy ตัวไหนฟังบนพอร์ตมาตรฐาน (1080/7890/8080/9050)
  · 100.65.200.33 ไม่ใช่เครื่องนี้ — ต้องมีเครื่อง/มือถือที่รัน proxy อยู่จริง
  · เช็ก: ping 100.65.200.33   หรือ   nc -vz 100.65.200.33 8080
```

จุดที่ต่างจากเดิม:

- **แยก `enabled=false` กับ `enabled=true`** — เดิมขึ้น "เน็ตทั้งเครื่องจะพัง"
  ทั้งที่ยังไม่ได้เปิดใช้ (ไม่จริง)
- **สแกนหาพอร์ต 1080/7890/8080/9050** — ถ้าคุณเปิด v2ray ไว้แต่จำพอร์ตผิด
  จะบอกว่ามีอะไรฟังอยู่จริง
- **เตือนถ้า IP ไม่ใช่เครื่องนี้** — `100.65.x.x` (Tailscale/CGNAT) ต้องมี
  เครื่องปลายทางรัน proxy อยู่ ไม่ใช่แค่เปิดบนเครื่องนี้

**ตรวจทั้งหมดในคำสั่งเดียว:**

```bash
arena-proxy --doctor
```

`--doctor` ตรวจให้ทั้ง: proxy ยังทำงานไหม · `no_proxy` มี CIDR ที่ใช้ไม่ได้ไหม ·
`http_proxy` เป็น `socks5h` (ทำให้ apt พัง) ไหม · ฟอนต์ไทยเหลือกี่ตัว ·
fontconfig มี error ไหม · locale เป็น UTF-8 ไหม · ดิสก์เต็มไหม

**ถ้าจอเพี้ยนและไม่อยากรีสตาร์ทเครื่อง** — ลองตามลำดับ:

```bash
# 1) รีสตาร์ทเฉพาะ panel + window manager (ไม่ต้อง logout)
xfce4-panel -r
xfwm4 --replace &

# 2) ถ้ายังไม่หาย — รีสตาร์ท session (logout/login)

# 3) ถ้ายังไม่หาย — สร้างแคชฟอนต์ใหม่
fc-cache -f -v
```

## ความปลอดภัย

- คำสั่งทั้งหมดเรียกผ่าน `subprocess.run(list)` — **ไม่มี `shell=True`, ไม่มี `os.system`**
- IP/Host ถูกตรวจด้วย allowlist อักขระ → กัน `; rm -rf /`, `$(...)`, backtick, ขึ้นบรรทัดใหม่
- ไฟล์ config เป็น `0600`
- **ไม่เก็บรหัสผ่าน proxy** — ถ้า proxy ต้องใช้ user:pass ให้ตั้งในโปรแกรมเอง
  (การฝังรหัสใน env เป็นที่รู้กันว่าไม่ปลอดภัย)
- `apt.conf` เขียนเฉพาะเมื่อเป็น root และเป็นไฟล์ชื่อเฉพาะ (`95arena-proxy`) ลบง่าย

## เทสต์

```bash
python3 tools/proxy-gui/tests/test_gui.py      # 174 checks, ไม่ต้องมีจอ/ไม่ต้องมี Kali
```

เทสต์ครอบ: คำสั่ง `gsettings`/`xfconf` ที่สร้าง · env.sh ที่ `source` ได้จริง ·
snapshot/คืนค่า · อ่าน `prefs.js` (รวม escape `\u002C` แบบที่ Firefox เขียนจริง) ·
snap/flatpak · **กดทุกปุ่มจริง** บน tkinter stub · ค่าอันตราย · dry-run

## เอกสารที่เกี่ยวข้อง

- [03-platforms.md](03-platforms.md) — สร้าง VPN server (Cloud Shell / GCP / AWS / Oracle / บ้าน)
- [05-แก้ปัญหา.md](05-แก้ปัญหา.md) — ปัญหา VPN
- [02-คำสั่งทั้งหมด.md](02-คำสั่งทั้งหมด.md) — คำสั่ง `arena-vpn` ทั้งหมด
