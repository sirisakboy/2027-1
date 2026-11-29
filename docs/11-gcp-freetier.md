# 11 — เปิด VM ฟรีบน Google Cloud (ทำตามได้จริง)

> เป้าหมาย: ได้เครื่องแม่ VPN 1 ตัว **ไม่มีค่าใช้จ่าย** สำหรับ Arena VPN
> เอกสารนี้เขียนจากการกดตามหน้าจอ Console จริง ไม่ใช่ทฤษฎี

---

## ⚠️ อ่านก่อน (สำคัญที่สุด)

คำว่า "ฟรี" ของ Google Cloud **ไม่ครอบคลุมทุกอย่าง** ที่คุณจะสร้างโดยไม่รู้ตัว

| สิ่งที่คุณสร้าง | ฟรีจริงไหม | ค่าใช้จ่ายถ้าไม่ระวัง |
|---|---|---|
| **e2-micro** 1 เครื่อง | ✅ ฟรี ตลอดชีพ | — |
| **ดิสก์ Standard (HDD) 30 GB** | ✅ ฟรี | Balanced/SSD = **คิดเงิน** (console ตั้ง Balanced เป็นค่าเริ่มต้น!) |
| **Region: us-west1 / us-central1 / us-east1** | ✅ ฟรี | **region อื่น = คิดเงินทันที** แม้ machine type เดียวกัน (Asia/Singapore ไม่อยู่ในฟรี!) |
| **IP ภายนอก (IPv4)** | ❌ **ไม่ฟรี** | **$0.005/ชม. ≈ 130 บาท/เดือน** ทุกกรณี ทั้ง ephemeral และ static |
| **Egress (ข้อมูลออก)** | 1 GB/เดือน จากอเมริกาเหนือ | เกิน = คิดเงิน |

### สรุปที่ต้องจำ

```
ฟรี  = e2-micro + ดิสก์ standard 30GB + 3 region สหรัฐฯ
ไม่ฟรี = IP ภายนอก IPv4 (≈130 บาท/เดือน)  ← ทุกคนพลาดข้อนี้
```

> **ทางเลือกประหยัด:** ถ้าไม่ต้องมี public IP (เช่นใช้แค่ SSH ผ่าน Console
> หรือ IAP) ก็ไม่มีค่า IP — แต่ **VPN ต้องมี public IP** เพื่อให้ client
> ต่อเข้ามาได้ → ยอมจ่าย ~130 บาท/เดือน หรือใช้ IPv6 (ฟรี) ถ้า client รองรับ

$300 credit ที่ได้ตอนสมัคร **ครอบคลุมค่า IP ได้ ~2 ปี** → ในทางปฏิบัติ
ช่วงทดลองฟรีคุณไม่ต้องจ่ายอะไรจริง ๆ แต่ต้องตั้ง **budget alert** ไว้ ไม่งั้น
พอ credit หมดจะถูกเรียกเก็บโดยไม่รู้ตัว

---

## ขั้นที่ 0 — สร้างโปรเจกต์ (หน้าจอที่คุณเห็น)

จากภาพของคุณ:

1. **ชื่อโปรเจกต์** — แก้ `VM-MotorBoy-Studio-AI-TH` เป็นอะไรก็ได้
   เช่น `arena-vpn` (ชื่อสั้น จำง่าย ไม่ต้องมี "-TH")
2. **องค์กร** — `No organization` ✅ ถูกแล้ว (บัญชีส่วนตัว)
3. กด **สร้าง**

> ⚠️ ถ้าขึ้น **"คุณมีโปรเจกต์เหลือน้อย"** (11 โปรเจกต์จากโควต้า) —
> ไม่ต้องกังวลสำหรับงานนี้ 1 โปรเจกต์พอ แต่ถ้าเต็มให้ลบโปรเจกต์เก่าที่ไม่ได้ใช้
> (I AM → Manage Resources → เลือก → Shut down)
> โควต้า 12 โปรเจกต์เป็น **ข้อจำกัดถาวรของ free trial** ไม่ใช่ปัญหาของคุณ

### ต้องเปิด Billing หรือไม่?

**ต้อง** — แม้จะใช้แค่ free tier Google บังคับให้ผูกบัตรก่อนใช้ Compute Engine
แต่มี guard: ถ้าไม่กด **"อัปเกรด"** (Activate) บัญชีจะยังเป็น *free trial*
→ **Google ไม่ตัดเงินจริงเมื่อ credit หมด** (แค่หยุดให้บริการ)

> ในภาพที่ 2 มีปุ่ม **"อัปเกรด"** มุมขวา — **อย่าเพิ่งกด**
> กดเมื่อคุณแน่ใจแล้วว่าจะใช้ยาว และตั้ง budget alert เรียบร้อย

---

## ขั้นที่ 1 — เปิด Compute Engine API

ครั้งแรกที่เข้า Compute Engine จะขึ้นให้กด **Enable**
(หรือไปที่ APIs & Services → Library → ค้น "Compute Engine" → Enable)

รอ ~1 นาที

---

## ขั้นที่ 2 — สร้าง VM (จุดที่พลาดง่ายสุด)

**Compute Engine → VM instances → Create instance**

### 2.1 ชื่อและ region

| ช่อง | ใส่อะไร |
|---|---|
| Name | `arena-vpn` |
| Region | **`us-central1`** (Iowa) หรือ `us-west1` (Oregon) หรือ `us-east1` |
| Zone | อะไรก็ได้ใน region นั้น เช่น `us-central1-a` |

> 🔴 **ห้ามเลือก asia-southeast1 (Singapore) หรือ asia-east1 (Taiwan)**
> แม้จะใกล้ไทยกว่าและ ping ต่ำกว่า — **ไม่อยู่ใน free tier** และจะถูกเรียกเก็บ
> ค่าเครื่อง ~$6/เดือนทันที
>
> ยอมแลก ping สูง (~250ms จากไทย) เพื่อความฟรี — สำหรับ VPN ใช้ดูเว็บ
> 250ms รู้สึกได้ แต่ใช้งานได้

### 2.2 Machine type — **จุดตายข้อที่ 1**

กด **Machine type** → เลือก **E2** → **e2-micro**

```
Series: E2
Machine type: e2-micro   (2 vCPU shared, 1 GB RAM)
```

> ✅ ถ้าเลือกถูก จะเห็นข้อความเขียวใต้ช่องว่า
> **"Your first 744 hours of e2-micro instance usage are free this month"**
>
> ❌ ถ้าไม่เห็นข้อความนี้ = คุณเลือกผิด (e2-small, n1-standard-1, ฯลฯ)
> → **กลับไปแก้ก่อนกด Create**

**1 GB RAM พอไหม?** พอสำหรับ WireGuard + Portal เบา ๆ แต่ `apt upgrade`
พร้อมกันหลายอย่างอาจ OOM → เพิ่ม swap (ดูขั้นที่ 5)

### 2.3 Boot disk — **จุดตายข้อที่ 2**

กด **Boot disk** → **Change**

| ช่อง | ต้องเป็น |
|---|---|
| Operating system | **Ubuntu** |
| Version | **Ubuntu 24.04 LTS** (หรือ 22.04 LTS) |
| Boot disk type | 🔴 **Standard persistent disk** |
| Size (GB) | **30** (ห้ามเกิน) |

> 🔴 **Boot disk type ค่าเริ่มต้นคือ "Balanced persistent disk" ซึ่งคิดเงิน!**
> ต้องเปลี่ยนเป็น **Standard persistent disk** เองทุกครั้ง
> ค่า Balanced 30GB ≈ $3/เดือน — ถูกเก็บเงียบ ๆ

### 2.4 Firewall — **จุดตายข้อที่ 3**

ในส่วน **Firewall** ติ๊ก:

- ☑ **Allow HTTP traffic** — ไม่จำเป็น (ข้ามได้)
- ☑ **Allow HTTPS traffic** — ไม่จำเป็น (ข้ามได้)

> ⚠️ **2 ช่องนี้ไม่เพียงพอสำหรับ VPN** — มันเปิดแค่ TCP 80/443
> VPN ต้องการ **UDP 51820** (WireGuard) ซึ่ง **ไม่มีช่องให้ติ๊ก**
> → ต้องสร้าง firewall rule เองในขั้นที่ 3

### 2.5 Networking — ประหยัดค่า egress

กด **Networking** → **Network Service Tier** → เลือก **Standard**

> Premium (ค่าเริ่มต้น) ฟรีแค่ 1 GB/เดือน และแพงกว่าเมื่อเกิน
> Standard tier ถูกกว่าและเพียงพอ

### 2.6 External IP — ตัดสินใจตรงนี้

**Networking → Network interfaces → External IPv4 address**

| ตัวเลือก | ค่าใช้จ่าย | เหมาะกับ |
|---|---|---|
| **Ephemeral** (ค่าเริ่มต้น) | ~$3.65/เดือน ตอนเปิดเครื่อง | ✅ **แนะนำ** — เหมาะกับ VPN ทดลอง |
| **Static** (จองไว้) | ~$3.65/เดือน **ตลอดเวลา** แม้ปิดเครื่อง | ใช้เมื่อต้องมี IP คงที่ (เช่น DDNS) |
| **None** | ฟรี | ❌ VPN ใช้ไม่ได้ (ต่อเข้ามาไม่ได้) |

> 💡 **Ephemeral + อย่าปิดเครื่อง** = จ่ายเท่า static แต่ IP ไม่เปลี่ยน
> ตราบใดที่ยังไม่ stop/start
> ถ้า stop → IP เปลี่ยน → client config เก่าใช้ไม่ได้ → ต้อง export ใหม่
> (สคริปต์รองรับ `AVPN_PUBLIC_HOST` และ DDNS แล้ว)

### 2.7 กด Create

รอ ~30 วินาที

---

## ขั้นที่ 3 — เปิดพอร์ต (VPC Firewall) ← ลืมบ่อยที่สุด

**นี่คือจุดที่คนพลาดมากที่สุด:** `ufw` บน VM **ไม่ใช่ด่านเดียว**
Google มี firewall ชั้นนอกแยกต่างหาก

**VPC network → Firewall → Create firewall rule**

| ช่อง | ค่า |
|---|---|
| Name | `allow-arena-vpn` |
| Direction | **Ingress** |
| Targets | **All instances in the network** |
| Source IPv4 ranges | `0.0.0.0/0` |
| Protocols and ports | ติ๊ก **Specified protocols and ports** → ใส่ด้านล่าง |

ช่อง TCP: `443, 8443`
ช่อง UDP: `51820`

กด **Create**

> 🔴 **ถ้าข้ามขั้นนี้:** SSH เข้า VM ได้ (ผ่าน Console) แต่ VPN ต่อไม่ติดเลย
> และ `arena-vpn doctor` จะบอกว่า "PUBLIC_IP แต่พอร์ตไม่ตอบ"

### ตรวจว่าพอร์ตเปิดจริง (จากเครื่อง Kali ของคุณ)

```bash
# ติดตั้งถ้ายังไม่มี
sudo apt install -y netcat-openbsd

# ตรวจ UDP 51820 (WireGuard) — ต้องได้ "open|filtered"
nc -vzu <EXTERNAL_IP> 51820

# ตรวจ TCP 443 (OpenVPN)
nc -vz <EXTERNAL_IP> 443

# หรือใช้สคริปต์ใน repo
bash tools/port-check.sh <EXTERNAL_IP>
```

> ⚠️ **อย่ารัน `nc` จากใน VM เอง** — จะได้ผลลัพธ์ปลอม (loopback ไม่ผ่าน firewall)

---

## ขั้นที่ 4 — เข้า VM

### วิธีที่ง่ายที่สุด: SSH จากเบราว์เซอร์

Compute Engine → VM instances → คอลัมน์ **Connect** → **SSH**

จะเปิด terminal ในเบราว์เซอร์ (ไม่ต้องตั้ง key)

### หรือ SSH จาก Kali

**1) สร้าง key บน Kali**

```bash
ssh-keygen -t ed25519 -f ~/.ssh/gcp-arena -N '' -C arena-gcp
cat ~/.ssh/gcp-arena.pub
```

**2) วาง public key ใน VM**

ในหน้า VM → **Edit** → เลื่อนลง **SSH Keys** → **Add item** → วางทั้งบรรทัด → Save

**3) ต่อ**

```bash
ssh -i ~/.ssh/gcp-arena ubuntu@<EXTERNAL_IP>
```

---

## ขั้นที่ 5 — เพิ่ม swap (กัน OOM บน RAM 1 GB)

```bash
# ใน VM
sudo fallocate -l 1G /swapfile
sudo chmod 600 /swapfile
sudo mkswap /swapfile
sudo swapon /swapfile
echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab

free -h    # ต้องเห็น Swap: 1.0Gi
```

> e2-micro มี RAM 1 GB — `apt upgrade` พร้อมการ compile อาจ OOM ได้
> swap ทำให้ช้าแต่ไม่ตาย

---

## ขั้นที่ 6 — ติดตั้ง Arena VPN

```bash
# ใน VM (ผ่าน SSH)
curl -fsSL https://raw.githubusercontent.com/sirisakboy/2027-1/main/arena-vpn \
  | sudo bash -s -- init --portal --yes
```

สคริปต์จะ:
- ตรวจแพลตฟอร์ม → เจอ **GCP** → ตั้ง MTU **1360** ให้อัตโนมัติ (การ์ด GCE = 1460)
- เปิด `ufw` + เพิ่มกฎ (แต่ VPC firewall ยังต้องเปิดเองตามขั้นที่ 3)
- สร้าง WireGuard peer เริ่มต้น

---

## ขั้นที่ 7 — เพิ่มเครื่องของคุณเป็น peer

```bash
# ใน VM
sudo arena-vpn peer add kali
sudo arena-vpn peer export kali kali.conf
cat kali.conf      # คัดลอกเนื้อหา
```

บน Kali:

```bash
# วางไฟล์
sudo mkdir -p /etc/wireguard
sudo tee /etc/wireguard/arena.conf > /dev/null <<'EOF'
<วางเนื้อหา kali.conf ที่นี่>
EOF
sudo chmod 600 /etc/wireguard/arena.conf

# ต่อ
sudo wg-quick up arena

# ตรวจ
curl -s https://ifconfig.me/ip     # ต้องเป็น IP ของ VM
```

---

## ขั้นที่ 8 — กันเงินหาย (ทำทันที)

### 8.1 Budget alert

**Billing → Budgets & alerts → Create budget**

| ช่อง | ค่า |
|---|---|
| Name | `arena-alert` |
| Budget type | Specified amount |
| Target amount | **$1** |
| Alert thresholds | 50% / 90% / 100% |

ตั้ง $1 → ถ้ามีอะไรผิดพลาด จะได้อีเมลก่อนบิลจริง

> 💡 ค่า IP ~$3.65/เดือน จะทำให้เกิน $1 → **จะได้อีเมลทุกเดือน**
> ซึ่งดี — เป็นการยืนยันว่าไม่มีค่าใช้จ่ายอื่นโผล่มา

### 8.2 ตรวจว่าฟรีจริง

**Billing → Reports** → กรอง **Service: Compute Engine**

ดูรายการ:
- `e2-micro` → ควรเป็น $0
- `External IP address` → **จะมีเงิน** (~$3.65/เดือน, หักจาก credit)
- `Storage PD Capacity` → ควรเป็น $0 ถ้าเลือก Standard

> ถ้าเห็น `Balanced PD` หรือ `N1 Predefined` → **คุณเลือกผิด** ให้ลบ VM แล้วสร้างใหม่

---

## กับดักสรุป (ตารางเดียว)

| # | กับดัก | อาการ | แก้ |
|---|---|---|---|
| 1 | **Region ไม่ใช่ US** | บิลขึ้น $6/เดือน | ลบ VM สร้างใหม่ใน us-central1/us-west1/us-east1 |
| 2 | **Boot disk = Balanced** | บิลขึ้น $3/เดือน | เปลี่ยนเป็น Standard ตอนสร้าง |
| 3 | **ไม่สร้าง VPC firewall rule** | VPN ต่อไม่ติด แต่ SSH ได้ | สร้าง rule UDP 51820 + TCP 443 |
| 4 | **IP ภายนอกมีค่าใช้จ่าย** | ~130 บาท/เดือน | ยอมรับ หรือใช้ IPv6 (แต่ client ต้องรองรับ) |
| 5 | **Stop/Start → IP เปลี่ยน** | client config เก่าใช้ไม่ได้ | อย่าปิดเครื่อง หรือจอง static IP |
| 6 | **กด "อัปเกรด" ก่อนพร้อม** | credit หมด → ตัดบัตรจริง | อย่ากดจนกว่าจะตั้ง budget alert |
| 7 | **RAM 1 GB OOM** | `apt upgrade` ค้าง/ตาย | เพิ่ม swap 1 GB |

---

## ทางเลือก: ถ้าไม่อยากจ่ายค่า IP เลย

| ทางเลือก | ข้อดี | ข้อเสีย |
|---|---|---|
| **Oracle Cloud Always Free** | A1.Flex แรงกว่า 10 เท่า · egress 10 TB · **IP ฟรี** | สมัครยาก · เครื่องอาจถูกเรียกคืน · กับดัก iptables เยอะ (ดู docs/03) |
| **Cloudflare Tunnel** | ไม่ต้องมี IP เลย | ไม่เหมาะกับ WireGuard UDP |
| **IPv6 เท่านั้น** | ฟรี | มือถือ/เน็ตบ้านไทยส่วนใหญ่ไม่มี IPv6 |
| **GCP + ยอมจ่าย 130 บาท** | ตั้งง่าย เสถียร | เสียเงินเล็กน้อย |

> สำหรับผู้ใช้ในไทย: **Oracle Cloud** มักคุ้มกว่าเพราะได้ IP ฟรี + egress 10 TB
> แต่สมัครยาก (ต้องมีบัตรเครดิตจริง + อาจถูกปฏิเสธ)
> GCP ง่ายกว่าแต่มีค่า IP — เลือกตามความสะดวก

---

## เช็กลิสต์ก่อนกด Create

- [ ] Region = `us-central1` / `us-west1` / `us-east1` (สหรัฐฯ เท่านั้น)
- [ ] Machine type = `e2-micro` และเห็นข้อความ "744 hours free"
- [ ] Boot disk type = **Standard persistent disk** (ไม่ใช่ Balanced)
- [ ] Boot disk size = 30 GB
- [ ] Network Service Tier = **Standard**
- [ ] รู้ว่า IP ภายนอกมีค่า ~130 บาท/เดือน
- [ ] สร้าง VPC firewall rule (UDP 51820, TCP 443/8443) **หลัง**สร้าง VM

---

## เอกสารที่เกี่ยวข้อง

| ไฟล์ | เนื้อหา |
|---|---|
| `docs/03-platforms.md` | ภาพรวมทุกแพลตฟอร์ม + กับดัก AWS/Oracle |
| `docs/01-เริ่มต้น.md` | ติดตั้ง Arena VPN ครั้งแรก |
| `docs/05-แก้ปัญหา.md` | เมื่อต่อไม่ติด / DNS พัง |
| `tools/port-check.sh` | ตรวจพอร์ตจากภายนอก |

## แหล่งอ้างอิง

- Free Tier (e2-micro, 30 GB standard, 1 GB egress): `docs.cloud.google.com/free/docs/free-cloud-features`
- ค่า External IPv4 ($0.005/ชม., ฟรี 1 ชม./เดือน/บัญชี): `cloud.google.com/vpc/network-pricing`
