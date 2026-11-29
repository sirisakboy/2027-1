#!/usr/bin/env bash
# ==============================================================================
#  Arena VPN — WireGuard engine (ช่องทางหลัก)
#  - คีย์/คอนฟิกอยู่ใต้ /etc/arena-vpn + /etc/wireguard
#  - เปลี่ยน peer แล้วใช้ syncconf (ไม่ตัดการเชื่อมต่อของคนอื่น)
# ==============================================================================
# shellcheck shell=bash

# shellcheck source=/dev/null
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

WG_DIR="${AVPN_WG_DIR:-/etc/wireguard}"
WG_IF="${AVPN_WG_IF:-wg0}"
WG_KEY_DIR="$AVPN_ETC/keys"

wg_pkg_install() {
  apt_install wireguard-tools
  if ! modprobe wireguard 2>/dev/null; then
    warn "โหลดโมดูล wireguard ในเคอร์เนลไม่ได้ — จะใช้ userspace (wireguard-go) แทน"
    apt_install wireguard-go || true
  fi
}

wg_ensure_keys() {
  mkdir -p "$WG_KEY_DIR"
  chmod 700 "$WG_KEY_DIR"
  if [[ ! -s "$WG_KEY_DIR/wg-server.key" ]]; then
    (umask 077 && wg genkey >"$WG_KEY_DIR/wg-server.key")
    wg pubkey <"$WG_KEY_DIR/wg-server.key" >"$WG_KEY_DIR/wg-server.pub"
    ok "สร้างคีย์ WireGuard ของเซิร์ฟเวอร์แล้ว"
  fi
}

wg_server_pub() { cat "$WG_KEY_DIR/wg-server.pub" 2>/dev/null; }

# สร้างคู่คีย์ของอุปกรณ์: คืน "<private>" และเขียน public ลงตัวแปร global
wg_gen_peer_keys() {
  local name=$1 dir priv pub
  dir="$AVPN_PEERS_DIR/$name"
  mkdir -p "$dir"
  chmod 700 "$dir"
  (umask 077 && wg genkey >"$dir/wg-private.key")
  priv="$(cat "$dir/wg-private.key")"
  pub="$(printf '%s\n' "$priv" | wg pubkey)"
  printf '%s\n' "$pub" >"$dir/wg-public.key"
  printf '%s' "$pub"
}

wg_server_conf_text() {
  local egress
  egress="${AVPN_EGRESS_IF:-$(detect_default_iface)}"
  cat <<EOF
# จัดการโดย Arena VPN — ห้ามแก้มือ (ใช้ sudo arena-vpn apply เพื่อสร้างใหม่)
[Interface]
Address = ${AVPN_WG_SERVER_IP}/${AVPN_WG_NET#*/}
ListenPort = ${AVPN_WG_PORT}
PrivateKey = $(cat "$WG_KEY_DIR/wg-server.key")
MTU = ${AVPN_MTU}
SaveConfig = false
EOF

  local name ip pub status
  while IFS=$'\t' read -r name ip pub _ _ _ _ status _; do
    [[ $status == active ]] || continue
    cat <<EOF

[Peer]
# ${name}
PublicKey = ${pub}
AllowedIPs = ${ip}/32
EOF
  done < <(peer_active_rows)
  printf '\n# egress-interface=%s\n' "${egress:-none}"
}

# เขียน server conf + เปิด/รีโหลดอินเทอร์เฟซ
wg_apply() {
  mkdir -p "$WG_DIR"
  chmod 700 "$WG_DIR"
  local tmp="" changed=0
  tmp="$(mktemp)"
  wg_server_conf_text >"$tmp"
  if [[ ! -f "$WG_DIR/$WG_IF.conf" ]] || ! cmp -s "$tmp" "$WG_DIR/$WG_IF.conf"; then
    changed=1
  fi
  install -m 600 "$tmp" "$WG_DIR/$WG_IF.conf"
  rm -f "$tmp"

  if ! systemd_available; then
    warn "ไม่มี systemd — ข้ามการเปิด wg-quick (โหมดทดสอบ)"
    return 0
  fi

  if ! have wg-quick; then
    warn "ไม่พบ wg-quick (wireguard-tools) — ข้ามการเปิดอินเทอร์เฟซ"
    return 0
  fi

  local st
  svc_active "wg-quick@$WG_IF"
  st=$?
  if ((st == 2)); then
    # ตรวจไม่ได้ (ไม่มี systemd/สิทธิ์ไม่พอ) → เดินหน้าต่อแบบไม่ฟันธง
    if ((changed == 1)); then
      wg syncconf "$WG_IF" <(wg-quick strip "$WG_IF") 2>/dev/null ||
        warn "อัปเดต WireGuard สดไม่ได้ (ตรวจสถานะ service ไม่ได้ในสภาพแวดล้อมนี้)"
    fi
  elif ((st == 1)); then
    systemctl enable "wg-quick@$WG_IF" >/dev/null 2>&1 || true
    svc start "wg-quick@$WG_IF"
  elif ((changed == 1)); then
    # syncconf: ใช้ค่าจากไฟล์ โดยไม่ตัด peer ที่กำลังใช้งาน
    if wg syncconf "$WG_IF" <(wg-quick strip "$WG_IF") 2>/dev/null; then
      ok "อัปเดต WireGuard แบบสด (syncconf) แล้ว"
    else
      svc restart "wg-quick@$WG_IF"
    fi
  else
    info "WireGuard ไม่มีการเปลี่ยนแปลง"
  fi
  wg_iface_up || warn "wg-quick ยังไม่ทำงาน — ตรวจ: sudo systemctl status wg-quick@$WG_IF"
}

wg_iface_up() {
  [[ -d /sys/class/net/$WG_IF ]]
}

# ข้อมูล peer สด: name<TAB>endpoint<TAB>handshake<TAB>rx<TAB>tx
wg_live_peers() {
  local raw pub end hs rx tx name
  raw="$(wg show "$WG_IF" dump 2>/dev/null)" || return 0
  while IFS=$'\t' read -r pub _ end _ hs rx tx _; do
    [[ -z $pub || $pub == "PrivateKey"* ]] && continue
    name="$(awk -F'\t' -v p="$pub" '$3==p{print $1; exit}' "$AVPN_PEERS_TSV" 2>/dev/null)"
    [[ -n $name ]] || name="(ไม่รู้จัก)"
    printf '%s\t%s\t%s\t%s\t%s\n' "$name" "${end:-}" "${hs:-0}" "${rx:-0}" "${tx:-0}"
  done <<<"$raw"
}

wg_status_summary() {
  if wg_iface_up; then
    local total online
    total="$(wg show "$WG_IF" peers 2>/dev/null | wc -l | tr -d ' ')"
    online="$(wg show "$WG_IF" latest-handshakes 2>/dev/null |
      awk -v now="$(date +%s)" '$2>0 && (now-$2)<180{c++} END{print c+0}')"
    printf 'up:%s peers:%s online:%s' "$WG_IF" "$total" "$online"
  else
    printf 'down'
  fi
}

# DNS ที่จะใส่ใน config ฝั่ง client
#  - ถ้า dnsmasq ทำงาน: ใช้ 10.8.0.1 (ได้ ad-block + ไม่รั่ว)
#  - ถ้าไม่ได้: **ห้าม**ชี้ไป 10.8.0.1 (จะ timeout ทุกคำถาม) → ใช้ upstream สาธารณะแทน
#    นี่คือสาเหตุที่พบบ่อยของ "ต่อ VPN ติดแต่เปิดเว็บไม่ได้ / บอกว่าเป็น DNS"
wg_client_dns() {
  # หลัก: ถ้าเปิด DNS ในอุโมงค์ ให้ client ชี้ DNS นั้นเป็นตัวหลักเสมอ
  # เหตุผล: config ที่แจกไปถูกใช้ไปอีกนาน — ถ้าตอนสร้าง dnsmasq บังเอิญล่มแล้วเรา
  #         "ลดชั้น" ไปใช้ DNS สาธารณะ permanently client จะไม่ได้ DNS ผ่านอุโมงค์เลย
  #         (DNS สาธารณะอาจถูกบล็อกในเน็ตที่เราต้องการหลบ)
  # ตัวสำรองอยู่ใน DNS = …, <fallback> แล้ว จึงปลอดภัยทั้งสองทาง
  if is_true "$AVPN_DNS_ENABLED"; then
    # เตือนเท่านั้น ไม่เปลี่ยนค่าใน config
    if declare -F dns_status >/dev/null 2>&1; then
      [[ "$(dns_status 2>/dev/null)" == up ]] ||
        warn "dnsmasq ในอุโมงค์ยังไม่พร้อม — config ยังชี้ $AVPN_CLIENT_DNS (มีตัวสำรองให้แล้ว)"
    fi
    printf '%s' "$AVPN_CLIENT_DNS"
    return 0
  fi
  printf '%s' "$(printf '%s' "$AVPN_DNS_UPSTREAMS" | awk '{print $1}')"
}

# คอนฟิกฝั่งอุปกรณ์ (ไฟล์เดียวจบ + inline คีย์)
wg_render_client() {
  local name=$1 ip=$2 priv=$3 endpoint dns fallback
  endpoint="$(public_host 2>/dev/null || echo "SERVER-IP")"
  dns="$(wg_client_dns)"
  fallback="$(printf '%s' "$AVPN_DNS_UPSTREAMS" | awk '{print $2}')"
  [[ -n $fallback && $fallback != "$dns" ]] || fallback="1.1.1.1"

  cat <<EOF
# Arena VPN — อุปกรณ์: ${name}
# ใช้กับแอป WireGuard (Windows/macOS/iOS/Android) หรือ wg-quick (Termux/Linux)
#
# ถ้า "ต่อติดแต่เปิดเว็บไม่ได้" ให้ตรวจ 2 อย่างนี้ก่อน:
#   1) DNS ด้านล่างต้องตอบได้:  nslookup example.com ${dns%%,*}
#   2) MTU ด้านล่างต้องไม่ใหญ่เกินเส้นทาง: ลดลงทีละ 20 (1420→1400→1380)
[Interface]
PrivateKey = ${priv}
Address = ${ip}/32
# DNS หลัก = dnsmasq ในอุโมงค์ (ถ้าไม่ทำงานสคริปต์จะใส่ DNS สาธารณะให้แทน)
DNS = ${dns}, ${fallback}
# MTU: 1420 เหมาะกับสายปกติ · PPPoE 1412 · GCP 1360 · 4G/5G บางค่าย 1280
# ถ้า "โหลดไฟล์ใหญ่แล้วขาดกลางทาง ต้องกดโหลดต่อ": ค่าต่ำลงคือคำตอบ (−20 ทีละขั้น)
MTU = ${AVPN_MTU}

[Peer]
PublicKey = $(wg_server_pub)
Endpoint = ${endpoint}:${AVPN_WG_PORT}
# 0.0.0.0/0 = ส่งทุกอย่างผ่าน VPN · เพิ่ม ::/0 เฉพาะเมื่อเปิด IPv6 ในอุโมงค์
AllowedIPs = 0.0.0.0/0
PersistentKeepalive = 25
EOF
}

wg_remove_peer_live() {
  local pub=$1
  wg set "$WG_IF" peer "$pub" remove 2>/dev/null || true
}
