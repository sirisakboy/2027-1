#!/usr/bin/env bash
# ==============================================================================
#  ตรวจว่า VM บน Google Cloud ของคุณ "ฟรีจริง" หรือ "กำลังถูกเก็บเงิน"
#
#  ใช้: bash tools/gcp-free-check.sh
#  รันบน VM (ผ่าน SSH) — ไม่ต้องติดตั้งอะไรเพิ่ม ใช้ metadata server
#
#  ที่มา: e2-micro ฟรีจริง แต่มี 3 กับดักที่ทำให้เสียเงินเงียบ ๆ
#    1) region ไม่ใช่ us-central1/us-west1/us-east1
#    2) boot disk เป็น balanced/SSD (ต้อง standard)
#    3) external IPv4 มีค่า $0.005/ชม. ≈ 130 บาท/เดือน (ทุกกรณี)
# ==============================================================================
set -uo pipefail

# เทสต์สามารถตั้ง GCP_MD_STUB=<โฟลเดอร์> เพื่ออ่าน metadata จากไฟล์
# แทนการเรียก curl จริง (ตัดปัญหา curl บน CI/Azure ที่ตอบ 169.254.169.254 ได้)
MD="http://metadata.google.internal/computeMetadata/v1"
HDR="Metadata-Flavor: Google"

C_OK=$'\033[32m'; C_NO=$'\033[31m'; C_WA=$'\033[33m'; C_DI=$'\033[2m'; C_Z=$'\033[0m'
[[ -t 1 ]] || { C_OK=""; C_NO=""; C_WA=""; C_DI=""; C_Z=""; }

ok()   { printf '  %s✔%s %s\n' "$C_OK" "$C_Z" "$*"; }
err()  { printf '  %s✖%s %s\n' "$C_NO" "$C_Z" "$*"; }
warn() { printf '  %s!%s %s\n' "$C_WA" "$C_Z" "$*"; }
info() { printf '  %s·%s %s\n' "$C_DI" "$C_Z" "$*"; }

md() {
  if [[ -n ${GCP_MD_STUB:-} ]]; then
    # stub: อ่านจากไฟล์ เช่น $GCP_MD_STUB/instance/zone
    local f="$GCP_MD_STUB/$1"
    [[ -f $f ]] && cat "$f"
    return 0
  fi
  curl -s -H "$HDR" --max-time 2 "$MD/$1" 2>/dev/null
}

printf '\n%sตรวจ free tier ของ Google Cloud%s\n' "$C_WA" "$C_Z"
printf '%s────────────────────────────────────────%s\n' "$C_DI" "$C_Z"

# ── 0) อยู่บน GCP จริงไหม ──
if ! md "instance/id" | grep -qE '^[0-9]+$'; then
  err "ไม่ได้รันบน Google Cloud VM (metadata server ไม่ตอบ)"
  info "รันคำสั่งนี้ 'บน VM' ไม่ใช่บน Kali: ssh ubuntu@<IP> แล้วรันอีกครั้ง"
  exit 2
fi

issues=0

# ── 1) Region — กับดักข้อ 1 (แพงที่สุด) ──
ZONE="$(md "instance/zone" | sed 's#.*/##')"
REGION="${ZONE%-*}"
case "$REGION" in
  us-central1 | us-west1 | us-east1)
    ok "Region: $REGION (อยู่ใน free tier)" ;;
  *)
    err "Region: $REGION — ไม่อยู่ใน free tier!"
    info "ฟรีเฉพาะ us-central1 (Iowa) · us-west1 (Oregon) · us-east1 (South Carolina)"
    info "เครื่องนี้ถูกเก็บเงิน ~\$6/เดือน (e2-micro ที่อยู่นอก 3 region นี้)"
    info "แก้: ลบแล้วสร้างใหม่ใน us-central1 (ดู docs/11-gcp-freetier.md)"
    issues=$((issues + 1)) ;;
esac

# ── 2) Machine type ──
MT="$(md "instance/machine-type" | sed 's#.*/##')"
if [[ $MT == e2-micro ]]; then
  ok "Machine type: $MT (ฟรี)"
else
  err "Machine type: $MT — ฟรีเฉพาะ e2-micro"
  info "e2-small/n1-standard-1 ฯลฯ คิดเงินทันที (~\$12–25/เดือน)"
  issues=$((issues + 1))
fi

# ── 3) Boot disk type — กับดักข้อ 2 ──
# metadata ระบุ type เป็นตัวเลข: 0=standard, 1=ssd, 2=balanced, 3=standard?, 4=?
DT="$(md "instance/attributes/")"   # ไม่มี — ใช้ lsblk + device model แทน
BOOT="$(lsblk -dno NAME,TYPE,SIZE 2>/dev/null | awk '$2=="disk"{print $1; exit}')"
if [[ -n $BOOT ]]; then
  # persistent-disk vs local-ssd แยกได้จาก rotational/model
  MODEL="$(cat "/sys/block/$BOOT/device/model" 2>/dev/null || echo "")"
  ROT="$(cat "/sys/block/$BOOT/queue/rotational" 2>/dev/null || echo "?")"
  if [[ $ROT == 1 ]]; then
    ok "Boot disk ($BOOT): ดูเหมือน standard PD (rotational=1)"
  elif [[ $ROT == 0 ]]; then
    warn "Boot disk ($BOOT): rotational=0 — อาจเป็น balanced หรือ SSD (คิดเงิน)"
    info "ตรวจชัดเจน: ไปที่ Console → Compute Engine → Disks → ดูคอลัมน์ Type"
    info "ต้องเป็น 'Standard persistent disk' (Balanced ≈ \$0.10/GB/เดือน)"
    issues=$((issues + 1))
  fi
fi
info "ตรวจ disk type ที่ชัดเจน: Console → Compute Engine → Disks → Type"

# ── 4) External IP — กับดักข้อ 3 (ทุกคนพลาด) ──
EXT="$(md "instance/network-interfaces/0/access-configs/0/external-ip")"
INT="$(md "instance/network-interfaces/0/ip")"
if [[ -n $EXT ]]; then
  warn "External IPv4: $EXT — มีค่าใช้จ่าย \$0.005/ชม. ≈ \$3.65/เดือน (~130 บาท)"
  info "Google ฟรี IP ภายนอกแค่ 1 ชม./เดือน/บัญชี (ไม่ใช่ต่อเครื่อง)"
  info "external IPv6 ฟรี — แต่ client ส่วนใหญ่ในไทยยังไม่มี IPv6"
  info "ยอมรับค่าใช้จ่ายนี้ หรือใช้ Oracle Cloud (IP ฟรี) แทน"
  # ไม่นับเป็น issue — จำเป็นสำหรับ VPN
else
  ok "ไม่มี External IPv4 (ฟรี) — แต่ VPN ต้องมี จึงต่อเข้ามาไม่ได้"
  info "ถ้าตั้งใจใช้ IAP tunnel / Cloudflare Tunnel ก็ไม่ต้องมี"
fi
[[ -n $INT ]] && info "Internal IP: $INT"

# ── 5) Egress ที่ใช้ไป (1 GB/เดือน) ──
info "Egress ฟรี 1 GB/เดือน (จากอเมริกาเหนือ, ยกเว้นจีน/ออสเตรเลีย)"
info "ดูที่ใช้จริง: Console → Billing → Reports → กรอง 'Network Egress'"

# ── 6) Service account key ที่ค้าง (ค่าความเสี่ยง ไม่ใช่เงิน) ──
info "ความปลอดภัย: อย่าสร้าง service account key ถ้าไม่จำเป็น"

printf '%s────────────────────────────────────────%s\n' "$C_DI" "$C_Z"
if ((issues == 0)); then
  ok "ไม่ได้อยู่นอก free tier — ค่าใช้จ่ายที่เหลือคือ IP ภายนอกเท่านั้น"
  info "ตั้ง budget alert \$1: Console → Billing → Budgets & alerts"
  exit 0
else
  err "พบ $issues จุดที่ทำให้ถูกเก็บเงิน — แก้ก่อนใช้งานจริง"
  info "รายละเอียด: docs/11-gcp-freetier.md"
  exit 1
fi
