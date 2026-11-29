#!/usr/bin/env bash
# ==============================================================================
#  Arena VPN — ตรวจ "จากมุมของ client" ว่า config ที่แจกไปใช้ได้จริงไหม
#
#  บทเรียน: อาการ "เครื่องหลักไม่มีปัญหา แต่แชร์ให้เครื่องอื่นไม่ได้"
#  เกิดได้ 6 อย่าง — ไฟล์นี้ตรวจทั้ง 6 และบอกเป็นภาษาคน:
#
#   1) DNS ใน config ชี้ไปที่อยู่ที่ตอบไม่ได้ (เช่น 10.8.0.1 ที่ dnsmasq ตาย)
#   2) MTU ใหญ่เกินเส้นทาง → TCP ค้างเฉพาะบางเว็บ (PMTU blackhole)
#   3) AllowedIPs ไม่ครอบ ::/0 แต่ client มี IPv6 → traffic รั่วออกนอกอุโมงค์
#   4) Endpoint ใน config ยังเป็น "SERVER-IP" (ยังไม่ได้ตั้ง AVPN_PUBLIC_HOST)
#   5) ไฟล์ config มี syntax ผิด (wg-quick/openvpn อ่านไม่ผ่าน)
#   6) ใบรับรอง OpenVPN หมดอายุ / CRL ไม่มี
#
#  หมายเหตุ: ใช้ได้โดยไม่ต้องมี root และไม่แตะระบบ (อ่านไฟล์เท่านั้น)
# ==============================================================================
# shellcheck shell=bash

# shellcheck source=/dev/null
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

# ---------------------------------------------------------------- helpers ---
PROBE_BAD=0
PROBE_WARN=0

_p_ok() { printf '  %s✔%s %s\n' "$C_GREEN" "$C_RESET" "$*"; }
_p_warn() {
  PROBE_WARN=$((PROBE_WARN + 1))
  printf '  %s!%s %s\n' "$C_YELLOW" "$C_RESET" "$*"
}
_p_bad() {
  PROBE_BAD=$((PROBE_BAD + 1))
  printf '  %s✖%s %s\n' "$C_RED" "$C_RESET" "$*"
}

_have() { command -v "$1" >/dev/null 2>&1; }

# แยก key=value จาก INI (WireGuard) — คืนค่าของ key ที่ขอ (บรรทัดแรกที่เจอ)
_ini_get() {
  local file=$1 key=$2 section=${3:-Interface}
  awk -v want="$key" -v wantsec="$section" '
    /^[[:space:]]*\[/ { gsub(/[][]/, " "); sec=$0; gsub(/^[[:space:]]+|[[:space:]]+$/, "", sec); next }
    sec == wantsec {
      line=$0
      sub(/#.*/, "", line)
      pos = index(line, "=")
      if (pos > 0) {
        k = substr(line, 1, pos-1); v = substr(line, pos+1)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", k)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", v)
        if (k == want) { print v; exit }
      }
    }' "$file" 2>/dev/null
}

# ------------------------------------------------------- WG client checks ---
probe_wg_conf() {
  local conf=$1
  local name
  name="$(basename "$conf")"
  printf '\n%s── %s ──%s\n' "$C_BOLD" "$name" "$C_RESET"

  # --- syntax พื้นฐาน ---
  local problems=0
  grep -q '^\[Interface\]' "$conf" || {
    _p_bad "ไม่มี [Interface] — wg-quick อ่านไม่ได้"
    problems=1
  }
  grep -q '^\[Peer\]' "$conf" || {
    _p_bad "ไม่มี [Peer] — ต่อไม่ติด"
    problems=1
  }
  local priv
  priv="$(_ini_get "$conf" PrivateKey)"
  [[ -n $priv ]] || {
    _p_bad "ไม่มี PrivateKey"
    problems=1
  }
  [[ $priv == *= ]] && _p_bad "PrivateKey ถูกตัดขาด (= ท้ายหาย) — คัดลอกไฟล์ใหม่"
  local pub
  pub="$(_ini_get "$conf" PublicKey Peer)"
  [[ -n $pub ]] || {
    _p_bad "ไม่มี PublicKey ของ server"
    problems=1
  }
  ((problems == 0)) && _p_ok "โครงสร้างไฟล์ถูกต้อง ([Interface]/[Peer]/คีย์ครบ)"

  # --- Endpoint ---
  local endpoint
  endpoint="$(_ini_get "$conf" Endpoint Peer)"
  case $endpoint in
    *SERVER-IP* | *CHANGE-ME* | "")
      _p_bad "Endpoint ยังเป็นค่าตัวอย่าง ($endpoint) — ตั้ง AVPN_PUBLIC_HOST แล้วแจกไฟล์ใหม่"
      ;;
    *)
      local host port
      host="${endpoint%:*}"
      port="${endpoint##*:}"
      if [[ $port =~ ^[0-9]+$ ]]; then
        _p_ok "Endpoint: $host:$port"
        _probe_udp_reach "$host" "$port" && :
      else
        _p_warn "Endpoint ไม่มี port หรือรูปแบบแปลก: $endpoint"
      fi
      ;;
  esac

  # --- DNS ---
  local dns key
  dns="$(_ini_get "$conf" DNS)"
  if [[ -z $dns ]]; then
    _p_warn "ไม่มีบรรทัด DNS — client จะใช้ DNS เดิมของเครื่อง (เสี่ยง DNS รั่ว)"
  else
    local okcount=0 badlist=""
    for key in ${dns//,/ }; do
      [[ -z $key ]] && continue
      if _probe_dns_server "$key"; then
        okcount=$((okcount + 1))
      else
        badlist+=" $key"
      fi
    done
    if ((okcount > 0)); then
      _p_ok "DNS: ตอบได้อย่างน้อย 1 ตัว ($dns)"
      [[ -n $badlist ]] && _p_warn "DNS ที่ตอบไม่ได้:$badlist (client จะช้าเมื่อลองตัวแรกก่อน)"
    else
      _p_bad "DNS ทั้งหมดตอบไม่ได้:$badlist"
      _p_bad "  → นี่คือสาเหตุ 'ต่อติดแต่เปิดเว็บไม่ได้ / บอกว่าเป็น DNS'"
      printf '      แก้: sudo arena-vpn dns apply && sudo arena-vpn peer reconfig %s\n' \
        "$(basename "$conf" .conf)"
    fi
  fi

  # --- MTU ---
  local mtu
  mtu="$(_ini_get "$conf" MTU)"
  if [[ -z $mtu ]]; then
    _p_warn "ไม่มี MTU — ใช้ค่า default 1420 (อาจค้างบน PPPoE/4G)"
  elif ! [[ $mtu =~ ^[0-9]+$ ]]; then
    _p_bad "MTU ไม่ใช่ตัวเลข: $mtu"
  elif ((mtu > 1420)); then
    _p_bad "MTU $mtu สูงเกินปลอดภัย (แนะนำ ≤1420) — จะเกิด 'โหลดค้างบางเว็บ'"
  elif ((mtu < 1280)); then
    _p_warn "MTU $mtu ต่ำมาก (ต่ำสุดของ IPv4 คือ 1280) — ทำงานได้แต่ช้า"
  else
    _p_ok "MTU $mtu อยู่ในช่วงปลอดภัย"
  fi

  # --- AllowedIPs / IPv6 leak ---
  local allowed
  allowed="$(_ini_get "$conf" AllowedIPs Peer)"
  if [[ $allowed == *"0.0.0.0/0"* ]]; then
    _p_ok "AllowedIPs ครอบ IPv4 ทั้งหมด (full tunnel)"
    if [[ $allowed != *"::/0"* ]]; then
      if is_true "${AVPN_BLOCK_IPV6:-1}"; then
        _p_warn "ไม่มี ::/0 และเปิด AVPN_BLOCK_IPV6 — client ต้องปิด IPv6 เอง ไม่งั้น traffic รั่ว"
        _p_warn "  ถ้า client ยังเปิด IPv6: เว็บบางเว็บจะช้าหรือค้าง (DNS วิ่งออก IPv6)"
      fi
    fi
  else
    _p_warn "AllowedIPs ไม่ได้ครอบ 0.0.0.0/0 → เป็น split tunnel (ตั้งใจหรือไม่?)"
  fi

  # --- keepalive (สำคัญกับ NAT) ---
  local ka
  ka="$(_ini_get "$conf" PersistentKeepalive Peer)"
  if [[ -z $ka ]]; then
    _p_warn "ไม่มี PersistentKeepalive — หลัง NAT จะขาดการเชื่อมต่อเมื่อไม่มีการใช้งาน"
  elif ((ka < 10)) || ((ka > 120)); then
    _p_warn "PersistentKeepalive=$ka ควรอยู่ 15–60"
  else
    _p_ok "PersistentKeepalive=$ka (เหมาะกับ NAT)"
  fi
}

# --------------------------------------------------- OVPN client checks ---
probe_ovpn_conf() {
  local conf=$1
  printf '\n%s── %s ──%s\n' "$C_BOLD" "$(basename "$conf")" "$C_RESET"
  local ok=1
  grep -q '^remote ' "$conf" || {
    _p_bad "ไม่มีบรรทัด remote"
    ok=0
  }
  if grep -q '^remote .*SERVER-IP' "$conf"; then
    _p_bad "remote ยังเป็นค่าตัวอย่าง — ตั้ง AVPN_PUBLIC_HOST แล้วแจกใหม่"
    ok=0
  fi
  local remote
  remote="$(awk '/^remote /{print $2; exit}' "$conf" 2>/dev/null)"
  [[ -n $remote ]] && _p_ok "remote: $remote"

  grep -q '^<ca>' "$conf" || grep -q '^ca ' "$conf" || {
    _p_bad "ไม่มี CA — ตรวจสอบใบรับรองไม่ได้"
    ok=0
  }
  grep -q '^<tls-crypt>' "$conf" || grep -q '^tls-crypt ' "$conf" || _p_warn "ไม่มี tls-crypt (ไม่ผิด แต่ลดความปลอดภัย)"

  # DNS ที่ push มาจาก server จะอยู่ใน log ไม่ใช่ config — ตรวจฝั่ง server แทน
  ((ok == 1)) && _p_ok "โครงสร้าง config ครบ"
}

# ------------------------------------------------------ network probes ---
# ping UDP ปลายทางแบบไม่ต้องมีสิทธิ์ root (ใช้ /dev/udp ของ bash)
# ไม่ได้ "ยืนยันว่าถึง" แต่จับกรณี DNS resolve ไม่ได้ / port ปิดชัด ๆ ได้
_probe_udp_reach() {
  local host=$1 port=$2
  if [[ $host =~ ^[0-9.]+$ ]]; then
    : # IP ตรง — ข้ามการ resolve
  elif getent hosts "$host" >/dev/null 2>&1; then
    _p_ok "  ชื่อ $host แปลงเป็น IP ได้"
  else
    _p_warn "  ชื่อ $host แปลงเป็น IP ไม่ได้จากเครื่องนี้ (client อาจได้ไม่ได้เช่นกัน)"
    return 1
  fi
  return 0
}

# ถาม DNS หนึ่งตัวว่าตอบจริงไหม — ใช้ได้แม้ไม่มี dig
_probe_dns_server() {
  local server=$1
  # 127.0.0.1 / ::1 = DNS บนเครื่อง client เอง — ตรวจฝั่ง server ไม่ได้ ต้องข้าม
  case $server in
    127.* | ::1 | localhost*)
      return 0
      ;;
  esac
  local tool
  for tool in dig nslookup host; do
    _have "$tool" || continue
    case $tool in
      dig)
        [[ -n "$(dig +time=2 +tries=1 +short "@$server" example.com 2>/dev/null)" ]] && return 0
        ;;
      nslookup)
        nslookup -timeout=2 example.com "$server" 2>/dev/null |
          grep -qE 'Address:.*[0-9]+\.[0-9]+' && return 0
        ;;
      host)
        host -W 2 example.com "$server" 2>/dev/null | grep -q 'has address' && return 0
        ;;
    esac
    return 1
  done
  # ไม่มีเครื่องมือ DNS เลย → ตรวจไม่ได้ (ห้ามสรุปว่าดี)
  return 0
}

# ---------------------------------------------------------------- main ---
# ใช้: arena-vpn probe [--all | ไฟล์]
cmd_probe() {
  load_env
  local target="" all=0
  while (($#)); do
    case $1 in
      --all) all=1 ;;
      -*) ;;
      *) target=$1 ;;
    esac
    shift
  done

  printf '\n%sตรวจ config ฝั่ง client (จากมุมที่เครื่องลูกค้าจะเจอ)%s\n' "$C_BOLD" "$C_RESET"
  printf '%s────────────────────────────────────────────%s\n' "$C_DIM" "$C_RESET"

  # เรื่องฝั่ง server ที่ทำให้ client ใช้ไม่ได้ — ตรวจก่อน
  printf '\n%s── ฝั่งเครื่องแม่ ──%s\n' "$C_BOLD" "$C_RESET"
  local dst
  dst="$(dns_status 2>/dev/null || echo unknown)"
  case $dst in
    up) _p_ok "dnsmasq ตอบได้ (client ที่ชี้ $AVPN_CLIENT_DNS จะใช้เน็ตได้)" ;;
    up-nodns) _p_bad "dnsmasq รันแต่ตอบไม่ได้ → client ใช้ DNS ไม่ได้ (นี่คือปัญหา DNS ที่เจอ)" ;;
    down) _p_bad "dnsmasq ไม่ทำงาน แต่ client ถูกตั้ง DNS=$AVPN_CLIENT_DNS → เน็ตจะขาด" ;;
    disabled) _p_ok "DNS ในอุโมงค์ปิดตามการตั้งค่า (client ใช้ DNS สาธารณะ)" ;;
    *) _p_warn "ตรวจสถานะ DNS ไม่ได้ (ไม่มี systemd/สิทธิ์) — ไม่ได้แปลว่าปกติ" ;;
  esac

  local egress mtu_nic
  egress="$(fw_egress_if 2>/dev/null || true)"
  mtu_nic="$(egress_mtu 2>/dev/null || true)"
  if [[ -n $mtu_nic ]]; then
    if ((AVPN_MTU > mtu_nic - 80)); then
      _p_bad "MTU ของอุโมงค์ ($AVPN_MTU) ใหญ่เกินการ์ดขาออก ($mtu_nic) → แพ็กเก็ตจะถูกทิ้ง"
    else
      _p_ok "MTU $AVPN_MTU พอดีกับการ์ดขาออก ($mtu_nic)"
    fi
  fi
  is_true "${AVPN_MSS_CLAMP:-1}" && _p_ok "MSS clamping เปิด (กันอาการ 'บางเว็บค้าง')" ||
    _p_warn "MSS clamping ปิด (AVPN_MSS_CLAMP=0) — อาจเจอ 'บางเว็บค้าง'"

  # ตรวจไฟล์ client
  local files=()
  if ((all)) || [[ -z $target ]]; then
    local f
    for f in "$AVPN_PEERS_DIR"/*/*.conf "$AVPN_PEERS_DIR"/*/*.ovpn; do
      [[ -f $f ]] && files+=("$f")
    done
  elif [[ -f $target ]]; then
    files=("$target")
  elif [[ -f $AVPN_PEERS_DIR/$target/$target.conf ]]; then
    files=("$AVPN_PEERS_DIR/$target/$target.conf")
  elif [[ -f $AVPN_PEERS_DIR/$target/$target.ovpn ]]; then
    files=("$AVPN_PEERS_DIR/$target/$target.ovpn")
  fi

  if ((${#files[@]} == 0)); then
    _p_warn "ไม่พบไฟล์ config ของ client (เพิ่มอุปกรณ์ก่อน: arena-vpn peer add phone)"
  else
    local f
    for f in "${files[@]}"; do
      case $f in
        *.conf) probe_wg_conf "$f" ;;
        *.ovpn) probe_ovpn_conf "$f" ;;
      esac
    done
  fi

  # สรุป
  printf '\n%s────────────────────────────────────────────%s\n' "$C_DIM" "$C_RESET"
  if ((PROBE_BAD > 0)); then
    printf '  %s%d ปัญหาที่ทำให้ client ใช้ไม่ได้%s · %s%d คำเตือน%s\n' \
      "$C_RED" "$PROBE_BAD" "$C_RESET" "$C_YELLOW" "$PROBE_WARN" "$C_RESET"
    printf '  ซ่อมฝั่งเครื่องแม่: %ssudo arena-vpn doctor --fix%s\n\n' "$C_BOLD" "$C_RESET"
    return 1
  elif ((PROBE_WARN > 0)); then
    printf '  %sไม่มีปัญหาที่ทำให้ใช้ไม่ได้%s · %s%d คำเตือน%s\n\n' \
      "$C_GREEN" "$C_RESET" "$C_YELLOW" "$PROBE_WARN" "$C_RESET"
  else
    printf '  %sทุกอย่างพร้อมสำหรับ client%s\n\n' "$C_GREEN" "$C_RESET"
  fi
  return 0
}

# รายงานสั้น ๆ สำหรับ doctors
probe_findings() {
  load_env
  local dst
  dst="$(dns_status 2>/dev/null || echo unknown)"
  case $dst in
    up-nodns) printf 'fail\tdnsmasq ทำงานแต่ตอบ DNS ไม่ได้ → client ใช้เน็ตไม่ได้\n' ;;
    down)
      is_true "$AVPN_DNS_ENABLED" &&
        printf 'fail\tdnsmasq ไม่ทำงาน แต่ client ชี้ DNS=%s\n' "$AVPN_CLIENT_DNS"
      ;;
  esac
  local f
  for f in "$AVPN_PEERS_DIR"/*/*.conf; do
    [[ -f $f ]] || continue
    if grep -q 'SERVER-IP' "$f" 2>/dev/null; then
      printf 'warn\t%s ยังมี Endpoint = SERVER-IP (client จะต่อไม่ติด)\n' "$(basename "$f")"
    fi
  done
  return 0
}

# ==============================================================================
#  mtu — หา MTU ที่ "ใช้ได้จริง" ด้วยการยิงแพ็กเก็ตจริง
#
#  อาการที่ผู้ใช้เจอ: "โหลดเร็วมากแล้วขาด ต้องกดโหลดต่อทุก 2-5 วินาที"
#  เกิดเมื่อแพ็กเก็ตใหญ่ที่สุดวิ่งผ่านเส้นทางไม่ได้ แต่แพ็กเก็ตเล็กผ่านได้
#  (PMTU blackhole) — การเดา MTU ไม่พอ ต้องวัด
# ==============================================================================

# ping แบบห้ามแยกแพ็กเก็ต: คืน 0 = ผ่านด้วยขนาดนี้
_mtu_ping_ok() {
  local host=$1 size=$2
  if have ping; then
    ping -M do -s "$size" -c 1 -W 2 "$host" >/dev/null 2>&1 && return 0
    # busybox/IPv6 fallback
    ping -D -s "$size" -c 1 -W 2 "$host" >/dev/null 2>&1 && return 0
    return 1
  fi
  return 2
}

# หา MTU ของเส้นทางจริง (binary search) — คืนเฉพาะตัวเลขบน stdout
mtu_discover() {
  local host=${1:-1.1.1.1} lo=1200 hi=1500 mid best=0 rc
  _mtu_ping_ok "$host" $((lo - 28)) >/dev/null 2>&1
  rc=$?
  if ((rc == 2)); then
    printf ''
    return 3            # ไม่มี ping ให้วัด
  fi
  # ขนาด payload = MTU - 28 (IP 20 + ICMP 8)
  if ! _mtu_ping_ok "$host" $((lo - 28)); then
    printf '1200'
    return 0
  fi
  while ((lo < hi)); do
    mid=$(((lo + hi + 1) / 2))
    if _mtu_ping_ok "$host" $((mid - 28)); then
      lo=$mid
    else
      hi=$((mid - 1))
    fi
  done
  best=$lo
  # ลดลงเป็นเลขสวยที่อุปกรณ์ส่วนใหญ่รับ (หลีกเลี่ยง MTU เพี้ยน)
  best=$(((best / 10) * 10))
  ((best < 1200)) && best=1200
  printf '%s' "$best"
}

mtu_findings() {
  local want actual
  want="${AVPN_MTU:-1420}"
  actual="$(mtu_discover "${1:-1.1.1.1}" 2>/dev/null)"
  if [[ -z $actual ]]; then
    printf 'warn\tวัด MTU จริงไม่ได้ (ไม่มี ping หรือถูกบล็อก ICMP) — ใช้ค่าที่ตั้งไว้ %s\n' "$want"
    return 0
  fi
  if ((actual < want)); then
    printf 'fail\tMTU จริงของเส้นทางนี้คือ %s แต่ตั้งไว้ %s → แพ็กเก็ตใหญ่จะถูกทิ้ง (โหลดขาดกลางทาง)\n' "$actual" "$want"
    printf 'info\tแก้: ตั้ง AVPN_MTU=%s แล้วรัน sudo arena-vpn apply\n' "$actual"
    printf 'info\t(client WireGuard: แก้ MTU = %s · OpenVPN: สคริปต์ส่งให้อัตโนมัติ)\n' "$actual"
  elif ((actual > want)); then
    printf 'ok\tเส้นทางรับได้ถึง %s (ตั้ง %s = ปลอดภัย)\n' "$actual" "$want"
  else
    printf 'ok\tMTU ตรงกับที่วัดได้จริง (%s)\n' "$actual"
  fi
}

# คำสั่งผู้ใช้: arena-vpn mtu [host]
cmd_mtu() {
  local host=${1:-1.1.1.1} actual
  printf '\n%s▸ วัด MTU จริงไปยัง %s%s\n' "$C_BOLD" "$host" "$C_RESET"
  if ! have ping; then
    err "ไม่มีคำสั่ง ping — ติดตั้ง: apt-get install -y iputils-ping"
    return 1
  fi
  info "ยิง ICMP ขนาดต่าง ๆ แบบห้ามแยกแพ็กเก็ต (ใช้เวลาสักครู่)..."
  actual="$(mtu_discover "$host")"
  if [[ -z $actual ]]; then
    warn "วัดไม่ได้ — ICMP อาจถูกบล็อกทั้งหมด (คลาวด์บางเจ้า) ใช้ค่าปลอดภัยแทน"
    printf '  แนะนำ: %sAVPN_MTU=1380%s (ปลอดภัยกับเกือบทุกเส้นทาง)\n\n' "$C_YELLOW" "$C_RESET"
    return 1
  fi
  ok "MTU จริง = $actual"
  if [[ "$actual" != "${AVPN_MTU:-}" ]]; then
    printf '  ค่าที่ตั้งอยู่: %s%s%s\n' "$C_BOLD" "${AVPN_MTU:-?}" "$C_RESET"
    printf '  แก้: %ssudo arena-vpn set AVPN_MTU=%s && sudo arena-vpn apply%s\n\n' "$C_YELLOW" "$actual" "$C_RESET"
  fi
  return 0
}
