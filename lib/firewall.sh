#!/usr/bin/env bash
# ==============================================================================
#  Arena VPN — ไฟร์วอลล์ / NAT / เส้นทางขาออก
#  ใช้ iptables (backend nft บน Debian 12) + systemd unit ที่รันซ้ำได้ (idempotent)
# ==============================================================================
# shellcheck shell=bash

# shellcheck source=/dev/null
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

FW_SVC_UNIT="/etc/systemd/system/arena-vpn-firewall.service"

fw_egress_if() {
  if [[ -n ${AVPN_EGRESS_IF:-} ]]; then
    printf '%s' "$AVPN_EGRESS_IF"
  else
    detect_default_iface
  fi
}

# เพิ่มกฎแบบ idempotent
#   fw_rule <chain> <rule...>          → ใช้ -A (ต่อท้าย)
#   fw_rule_i <chain> <rule...>        → ใช้ -I (แทรกบนสุด)  ← จำเป็นบน Oracle/อิมเมจที่ปิดท้ายด้วย REJECT
fw_rule() {
  fw_rule_at A "$@"
}

fw_rule_i() {
  fw_rule_at I "$@"
}

fw_rule_at() {
  [[ ${EUID:-$(id -u)} -ne 0 ]] && ! is_true "${AVPN_ALLOW_NONROOT:-0}" && return 0
  local op=$1 chain=$2
  shift 2
  if iptables -C "$chain" "$@" 2>/dev/null; then
    return 0
  fi
  if [[ $op == I ]]; then
    # แทรกที่ตำแหน่ง 1 เสมอ เพื่อให้อยู่เหนือ REJECT/DROP ของอิมเมจคลาวด์
    iptables -I "$chain" 1 "$@" 2>/dev/null || true
  else
    iptables -A "$chain" "$@" 2>/dev/null || true
  fi
}

fw_open_port() { # fw_open_port <tcp|udp> <port>
  local proto=$1 port=$2
  # ต้องแทรกบนสุด: อิมเมจ Oracle/Ubuntu ใส่ "-A INPUT -j REJECT" ไว้ท้ายเชน
  fw_rule_i INPUT -p "$proto" --dport "$port" -j ACCEPT
}

# พอร์ต SSH ปัจจุบันจาก sshd ที่กำลังฟัง (fallback: 22)
fw_current_ssh_ports() {
  local ports
  ports="$(ss -ltnp 2>/dev/null | awk '/sshd/ {print $4}' | sed 's/.*://' | sort -un | tr '\n' ' ')"
  [[ -n $ports ]] || ports="22"
  printf '%s' "$ports"
}

fw_apply() {
  if [[ ${EUID:-$(id -u)} -ne 0 ]] && ! is_true "${AVPN_ALLOW_NONROOT:-0}"; then
    warn "ไม่มีสิทธิ์ root — ข้ามการตั้งกฎไฟร์วอลล์ (โหมดทดสอบ)"
    return 0
  fi
  if ! have iptables || ! have iptables-save; then
    warn "ไม่พบ iptables ในเครื่อง — ข้ามการตั้งไฟร์วอลล์/NAT (ติดตั้ง: apt-get install -y iptables)"
    return 0
  fi
  local egress
  egress="$(fw_egress_if)"
  # จำเป็น: AVPN_EGRESS_IF มักว่าง (common.sh ตั้งเป็น "") ทำให้กฎ -o "" ล้มเหลวเงียบ ๆ
  export AVPN_EGRESS_IF="$egress"
  [[ -n $egress ]] || die "ตรวจการ์ดเครือข่ายขาออกไม่ได้ — ตั้ง AVPN_EGRESS_IF"
  info "การ์ดขาออก (NAT): $egress"

  # ---------- policy ----------
  if is_true "$AVPN_HARDENED_FIREWALL"; then
    iptables -P INPUT DROP 2>/dev/null || true
    info "โหมดไฟร์วอลล์เข้มงวด: INPUT = DROP (เปิดเฉพาะที่จำเป็น)"
  else
    iptables -P INPUT ACCEPT 2>/dev/null || true
  fi
  iptables -P FORWARD DROP 2>/dev/null || true
  iptables -P OUTPUT ACCEPT 2>/dev/null || true

  # ---------- INPUT: อนุญาตที่จำเป็น ----------
  fw_rule_i INPUT -i lo -j ACCEPT
  fw_rule_i INPUT -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
  fw_rule_i INPUT -p icmp --icmp-type echo-request -j ACCEPT

  local p
  for p in $(fw_current_ssh_ports) ${AVPN_SSH_FALLBACK_PORTS:-}; do
    [[ $p =~ ^[0-9]+$ ]] && fw_open_port tcp "$p"
  done

  fw_open_port udp "$AVPN_WG_PORT"
  fw_open_port "$AVPN_OVPN_PROTO" "$AVPN_OVPN_PORT"
  if is_true "$AVPN_OVPN_UDP_ALT"; then
    fw_open_port udp "$AVPN_OVPN_PORT"
  fi

  if is_true "$AVPN_PORTAL_ENABLED"; then
    fw_open_port tcp "$AVPN_PORTAL_PORT"
  fi

  if ! is_true "$AVPN_HARDENED_FIREWALL"; then
    # โหมดปกติ: ให้พอร์ตอื่นที่ผู้ใช้เปิดไว้ทำงานได้
    iptables -P INPUT ACCEPT 2>/dev/null || true
  else
    # รับ traffic ที่ initiator มาจาก tunnel ด้วย (เช่น SSH เข้า 10.8.0.1)
    fw_rule_i INPUT -i "$AVPN_WG_IF" -j ACCEPT
    fw_rule_i INPUT -i "tun+" -j ACCEPT
  fi

  # ---------- FORWARD: ระหว่าง tunnel กับอินเทอร์เน็ต ----------
  fw_rule_i FORWARD -i "$AVPN_WG_IF" -o "$egress" -j ACCEPT
  fw_rule_i FORWARD -i "tun+" -o "$egress" -j ACCEPT
  fw_rule_i FORWARD -i "$egress" -o "$AVPN_WG_IF" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
  fw_rule_i FORWARD -i "$egress" -o "tun+" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
  # ให้ client VPN คุยกันเอง (ใช้เครื่องในทีมเป็น jump host ได้)
  fw_rule_i FORWARD -i "$AVPN_WG_IF" -o "$AVPN_WG_IF" -j ACCEPT
  fw_rule_i FORWARD -i "tun+" -o "$AVPN_WG_IF" -j ACCEPT
  fw_rule_i FORWARD -i "$AVPN_WG_IF" -o "tun+" -j ACCEPT

  # ---------- NAT ----------
  fw_rule POSTROUTING -t nat -s "$AVPN_WG_NET" -o "$egress" -j MASQUERADE
  fw_rule POSTROUTING -t nat -s "$AVPN_OVPN_NET" -o "$egress" -j MASQUERADE
  fw_rule POSTROUTING -t nat -s "$AVPN_OVPN_NET2" -o "$egress" -j MASQUERADE

  # สร้าง subnet อุโมงค์รับขาเข้า (กรณี service สตาร์ทก่อน wg)
  fw_rule_i INPUT -i "tun+" -p "$AVPN_OVPN_PROTO" --dport "$AVPN_OVPN_PORT" -j ACCEPT

  fw_mss_clamp
  fw_tcp_mtu_probing
  ok "ไฟร์วอลล์ + NAT + MTU/MSS พร้อมใช้งาน"
}

# ---------- MTU / MSS: แก้ "โหลดเร็วแล้วขาด ต้องกดโหลดต่อทุก 2-5 วิ" ----------
# อาการนี้คือ PMTU blackhole: แพ็กเก็ตใหญ่ (เวลาโหลดเต็มสปีด) ถูกทิ้งกลางทาง
# แล้วไม่มีใครส่ง ICMP "fragmentation needed" กลับมา (คลาวด์/4G/PPPoE ทิ้ง ICMP บ่อย)
# ฝั่งที่รับผลคือ TCP: ส่งข้อมูลแล้วไม่ถึง ไม่มี ACK → ค้างแล้ว timeout → เบราว์เซอร์ขึ้น "ขาดการเชื่อมต่อ"
#
# แก้ 3 ชั้น:
#   1) clamp MSS ของ SYN ขาเข้า tunnel (client→server) ให้พอดี MTU อุโมงค์
#      — สำคัญสุด: ถ้า client ประกาศ MSS 1460 แล้วเราส่ง 1460 เข้าอุโมงค์ที่ MTU 1420 มันจะหาย
#   2) clamp MSS ขาออกขึ้น uplink ให้พอดี MTU การ์ดจริง (PPPoE 1492 / GCP 1460 / 4G 1400)
#   3) เปิด TCP MTU probing ฝั่งเซิร์ฟเวอร์ เพื่อให้ TCP ปรับ MTU เองได้แม้ไม่มี ICMP

# MTU ที่ปลอดภัยจริงของ uplink (การ์ดขาออก) — ห้ามใช้ AVPN_MTU ของ tunnel ตรง ๆ
fw_egress_mtu() {
  local ifc mtu
  ifc="$(fw_egress_if 2>/dev/null || true)"
  if [[ -n $ifc ]]; then
    mtu="$(cat "/sys/class/net/$ifc/mtu" 2>/dev/null || true)"
    if [[ $mtu =~ ^[0-9]+$ ]]; then
      printf '%s' "$mtu"
      return 0
    fi
  fi
  printf '1500'
}

# MSS = MTU - 40 (IPv4 20 + TCP 20) · ต่ำสุด 536 ตาม RFC 879, ใช้งานจริงไม่ต่ำกว่า 1200
fw_mss_from_mtu() {
  local mtu=${1:-1420} mss
  [[ $mtu =~ ^[0-9]+$ ]] || mtu=1420
  mss=$((mtu - 40))
  ((mss < 1200)) && mss=1200
  ((mss > 1460)) && mss=1460
  printf '%s' "$mss"
}

fw_mss_clamp() {
  if ! is_true "${AVPN_MSS_CLAMP:-1}"; then
    info "ปิด MSS clamping ตามการตั้งค่า (AVPN_MSS_CLAMP=0)"
    return 0
  fi
  local egress tmtu tmss emtu emss
  egress="$(fw_egress_if 2>/dev/null || true)"
  tmtu="${AVPN_MTU:-1420}"
  tmss="$(fw_mss_from_mtu "$tmtu")"
  emtu="$(fw_egress_mtu)"
  emss="$(fw_mss_from_mtu "$emtu")"

  # 1) ขาเข้าอุโมงค์: client ส่งมา → ดัด MSS ให้พอดีอุโมงค์ (ทั้งขาไป client และขาไปเซิร์ฟเวอร์)
  #    ใช้ --set-mss ค่าคงที่ ไม่ใช้ clamp-mss-to-pmtu เพราะ PMTU บนเครื่องเซิร์ฟเวอร์
  #    มักเห็น MTU 1500 ของการ์ด จึง "ไม่ clamp" เลยทั้งที่อุโมงค์เล็กกว่า
  fw_rule_i POSTROUTING -t mangle -o "$AVPN_WG_IF" -p tcp -m tcp \
    --tcp-flags SYN,RST SYN -j TCPMSS --set-mss "$tmss" 2>/dev/null || true
  fw_rule_i POSTROUTING -t mangle -o "tun+" -p tcp -m tcp \
    --tcp-flags SYN,RST SYN -j TCPMSS --set-mss "$tmss" 2>/dev/null || true
  # ขาเข้า: แพ็กเก็ตที่ client ส่งมาแล้วออก uplink ก็ต้องไม่ใหญ่กว่านี้อีก
  if [[ -n $egress ]]; then
    fw_rule_i POSTROUTING -t mangle -o "$egress" -p tcp -m tcp \
      --tcp-flags SYN,RST SYN -j TCPMSS --set-mss "$emss" 2>/dev/null || true
    # SYN-ACK ที่วิ่งเข้อุโมงค์ (server→client ขา return) ต้องถูกดัดด้วย
    fw_rule_i FORWARD -t mangle -o "$AVPN_WG_IF" -p tcp -m tcp \
      --tcp-flags SYN,RST SYN -j TCPMSS --set-mss "$tmss" 2>/dev/null || true
    fw_rule_i FORWARD -t mangle -o "tun+" -p tcp -m tcp \
      --tcp-flags SYN,RST SYN -j TCPMSS --set-mss "$tmss" 2>/dev/null || true
  else
    warn "ตรวจการ์ดขาออกไม่ได้ — ข้าม MSS clamp ฝั่ง uplink (จะเจอโหลดขาดเป็นช่วง ๆ)"
  fi

  ok "MSS clamp: tunnel MTU $tmtu → MSS $tmss · uplink MTU $emtu → MSS $emss"
  return 0
}

# TCP MTU probing: ให้ TCP ลด MTU เองได้แม้ไม่มี ICMP (ตัวช่วยชั้นที่ 3)
fw_tcp_mtu_probing() {
  local val prev
  prev="$(cat /proc/sys/net/ipv4/tcp_mtu_probing 2>/dev/null || echo 0)"
  [[ $prev == 2 ]] && return 0
  if sys_write /etc/sysctl.d/99-arena-vpn-mtu.conf 644 <<'EOF' 2>/dev/null; then
# Arena VPN: เปิด TCP MTU probing เพื่อกัน "โหลดค้าง" เมื่อ ICMP ถูกทิ้ง
# 1 = เปิดเมื่อเจอ blackhole · 2 = เปิดตลอด (ปลอดภัยและได้ผลกว่า)
net.ipv4.tcp_mtu_probing = 2
net.ipv4.tcp_base_mss = 1024
EOF
    sysctl -q -p /etc/sysctl.d/99-arena-vpn-mtu.conf 2>/dev/null || true
    [[ -w /proc/sys/net/ipv4/tcp_mtu_probing ]] && ok "เปิด TCP MTU probing (กันโหลดค้างเมื่อ ICMP หาย)"
  fi
}

fw_save() {
  # เก็บ snapshot ไว้กู้คืน + สร้าง service ที่รันตอนบูต
  mkdir -p "$AVPN_STATE"
  if ! have iptables-save; then
    warn "ไม่พบ iptables-save — ข้ามการบันทึกกฎไฟร์วอลล์"
    return 0
  fi
  iptables-save >"$AVPN_STATE/iptables.v4" 2>/dev/null || true

  sys_write "$FW_SVC_UNIT" 644 <<EOF
[Unit]
Description=Arena VPN firewall & NAT
After=network-online.target
Wants=network-online.target
Before=wg-quick@${AVPN_WG_IF}.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/bin/arena-vpn internal firewall-up
TimeoutStartSec=60

[Install]
WantedBy=multi-user.target
EOF
  systemd_available && svc enable arena-vpn-firewall || true
  if [[ ${EUID:-$(id -u)} -eq 0 ]] || is_true "${AVPN_ALLOW_NONROOT:-0}"; then
    ok "บันทึกกฎไฟร์วอลล์ + เปิดใช้ตอนบูตแล้ว"
  fi
}

fw_restore() {
  [[ -f "$AVPN_STATE/iptables.v4" ]] || die "ไม่พบไฟล์สำรองกฎไฟร์วอลล์"
  iptables-restore <"$AVPN_STATE/iptables.v4"
  ok "กู้คืนกฎไฟร์วอลล์จาก snapshot แล้ว"
}

# ---------- IPv6 ----------
ipv6_apply() {
  if is_true "$AVPN_BLOCK_IPV6"; then
    sys_write /etc/sysctl.d/99-arena-vpn-ipv6.conf 644 <<'EOF'
# Arena VPN: ปิด IPv6 เพื่อกัน traffic รั่วออกนอกอุโมงค์
net.ipv6.conf.all.disable_ipv6 = 1
net.ipv6.conf.default.disable_ipv6 = 1
EOF
    sysctl -q -p /etc/sysctl.d/99-arena-vpn-ipv6.conf 2>/dev/null || true
    have sysctl && [[ -w /proc/sys/net/ipv6 ]] && ok "ปิด IPv6 แล้ว (กันการรั่วนอกอุโมงค์)"
  else
    rm -f /etc/sysctl.d/99-arena-vpn-ipv6.conf
    info "คง IPv6 ไว้ตามการตั้งค่า"
  fi
}

ip_forward_apply() {
  sys_write /etc/sysctl.d/99-arena-vpn-forward.conf 644 <<'EOF'
# Arena VPN: เปิด IP forwarding สำหรับ NAT ของ VPN
net.ipv4.ip_forward = 1
EOF
  sysctl -q -p /etc/sysctl.d/99-arena-vpn-forward.conf 2>/dev/null || true
}
