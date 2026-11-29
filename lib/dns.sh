#!/usr/bin/env bash
# ==============================================================================
#  Arena VPN — DNS ภายในอุโมงค์ (dnsmasq) + การตรวจสอบที่ "ไม่โกหก"
#
#  บทเรียนจากของจริง: อาการ "แชร์ให้เครื่องอื่นแล้วใช้ไม่ได้ / บอกว่าเป็น DNS"
#  มีสาเหตุที่พบบ่อย 4 อย่าง — ไฟล์นี้จัดการทั้ง 4:
#
#   1) config ที่ dnsmasq อ่านไม่ผ่าน  → dnsmasq ไม่ start → DNS ตายทั้งอุโมงค์
#      (เคยเกิดจริง: heredoc ทำให้ "server=1.1.1.1" กับ "cache-size" ติดกัน)
#   2) systemctl ล้มเหลวแต่โค้ดกลืน error → ขึ้น "✔ พร้อม" ทั้งที่ตาย
#   3) dnsmasq start ก่อน interface อุโมงค์มีอยู่ → bind ไม่ได้
#   4) client ชี้ DNS ไปที่ 10.8.0.1 แต่อุโมงค์ยังไม่ขึ้น (boot ordering)
#
#  หลักการ: ถ้าตรวจไม่ได้ = ต้องบอกว่า "ตรวจไม่ได้" ไม่ใช่บอกว่า OK
# ==============================================================================
# shellcheck shell=bash

# shellcheck source=/dev/null
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

# override ได้เพื่อการทดสอบ (AVPN_DNS_CONF ฯลฯ) — ค่าเริ่มต้นคือที่จริงบนเครื่อง
DNS_CONF="${AVPN_DNS_CONF:-/etc/dnsmasq.d/arena-vpn.conf}"
DNS_BLOCKLIST="${AVPN_DNS_BLOCKLIST:-/etc/arena-vpn/dns-blocklist.txt}"
DNS_BLOCKLIST_URL="${AVPN_DNS_BLOCKLIST_URL:-https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts}"
DNS_UNIT_DROPIN="${AVPN_DNS_UNIT_DROPIN:-/etc/systemd/system/dnsmasq.service.d/arena-vpn.conf}"

# คำสั่งที่ nslookup/dig/host ต้องได้ — ถ้าแก้ได้แต่ตอบไม่ได้ก็ไม่นับว่าผ่าน
DNS_TEST_NAMES="example.com cloudflare.com"

# ------------------------------------------------------------------ conf ---
dns_write_conf() {
  local listen
  listen="127.0.0.1,${AVPN_WG_SERVER_IP},${AVPN_OVPN_SERVER_IP},${AVPN_OVPN_SERVER_IP2}"
  if [[ ${EUID:-$(id -u)} -ne 0 ]] && ! is_true "${AVPN_ALLOW_NONROOT:-0}"; then
    return 0
  fi
  mkdir -p "$(dirname "$DNS_CONF")"

  # ── สร้างด้วยลูป ไม่ใช้ $(for ...) ใน heredoc ──
  #    เพราะ command substitution จะ "กิน newline สุดท้าย" ทำให้บรรทัดถัดไปมาต่อกัน
  #    (บั๊กจริงที่ทำให้ dnsmasq ไม่ start)
  local tmp
  tmp="$(mktemp)"
  {
    cat <<EOF
# จัดการโดย Arena VPN — ห้ามแก้มือ (รัน arena-vpn dns apply ใหม่)
# ฟังเฉพาะในอุโมงค์ + loopback (ไม่เปิด resolver ให้คนนอกใช้ฟรี)
listen-address=${listen}
bind-dynamic
# ไม่ใช้ resolv.conf ของเครื่อง — ใช้ upstream ที่เรากำหนดเท่านั้น
no-resolv
no-poll
no-hosts
EOF
    local u
    for u in $AVPN_DNS_UPSTREAMS; do
      printf 'server=%s\n' "$u"
    done
    cat <<EOF
# แคชมากพอสำหรับการใช้งานปกติ
cache-size=1000
# ป้องกันการถามซ้ำซ้อนและลดการรั่ว
domain-needed
bogus-priv
max-cache-ttl=600
# ไม่รับคำถามจากนอกอุโมงค์ (กัน open resolver)
except-interface=nonexistent-at0
EOF
    if [[ -s $DNS_BLOCKLIST ]]; then
      printf 'addn-hosts=%s\n' "$DNS_BLOCKLIST"
    fi
  } >"$tmp"

  # เขียนเฉพาะเมื่อเปลี่ยน — ลดการ restart ที่ไม่จำเป็น
  if [[ -f $DNS_CONF ]] && cmp -s "$tmp" "$DNS_CONF"; then
    rm -f "$tmp"
    return 0
  fi
  install -m 644 "$tmp" "$DNS_CONF"
  rm -f "$tmp"
  return 10 # 10 = มีการเปลี่ยนแปลง
}

# ตรวจไวยากรณ์ก่อนเริ่ม service — dnsmasq มี --test ให้ใช้
dns_conf_test() {
  local bin
  bin="$(command -v dnsmasq 2>/dev/null || true)"
  if [[ -z $bin ]]; then
    printf 'missing-bin'
    return 3
  fi
  local out
  out="$("$bin" --test --conf-file="$DNS_CONF" 2>&1)"
  local rc=$?
  if ((rc != 0)); then
    printf '%s' "$out"
    return 1
  fi
  return 0
}

# ------------------------------------------------------------ service ---
dns_write_unit_dropin() {
  [[ ${EUID:-$(id -u)} -ne 0 ]] && ! is_true "${AVPN_ALLOW_NONROOT:-0}" && return 0
  mkdir -p "$(dirname "$DNS_UNIT_DROPIN")"
  # dnsmasq ต้องรอให้ interface อุโมงค์มีจริงก่อน ไม่งั้น bind-dynamic จะไม่เห็น
  # และ dnsmasq จะตายตอน boot (สาเหตุ "รีบูตแล้วใช้ไม่ได้ ต้องสั่ง apply ใหม่")
  cat >"$DNS_UNIT_DROPIN" <<'EOF'
# จัดการโดย Arena VPN
[Unit]
# รอ network จริงก่อน (wg-quick@wg0 / openvpn@... ไม่มี ordering ที่เชื่อถือได้)
After=network-online.target wg-quick@wg0.service
Wants=network-online.target
# ถ้า dnsmasq เคยตาย เพราะ interface ยังไม่มี ให้ลองใหม่ได้
StartLimitIntervalSec=0

[Service]
# bind-dynamic จะ bind ใหม่เองเมื่อ interface โผล่ — ไม่ต้องรีสตาร์ต
Restart=always
RestartSec=2

[Install]
WantedBy=multi-user.target
EOF
}

dns_svc_ok() {
  systemd_available || return 2      # 2 = ตรวจไม่ได้
  [[ ${EUID:-$(id -u)} -eq 0 ]] || is_true "${AVPN_ALLOW_NONROOT:-0}" || return 2
  svc_active dnsmasq || return 1
  return 0
}

# ตรวจว่า DNS ในอุโมงค์ตอบจริง (ไม่ใช่แค่ service ขึ้น)
dns_probe() {
  local server="${1:-$AVPN_CLIENT_DNS}" out rc=1 tool
  for tool in dig nslookup host; do
    command -v "$tool" >/dev/null 2>&1 || continue
    case $tool in
      dig)
        out="$(dig +time=2 +tries=1 +short @"$server" "${DNS_TEST_NAMES%% *}" 2>&1)" || true
        [[ -n $out ]] && rc=0
        ;;
      nslookup)
        out="$(nslookup -timeout=2 "${DNS_TEST_NAMES%% *}" "$server" 2>&1)" || true
        grep -qiE 'Address:.*[0-9]+\.[0-9]+' <<<"$out" && rc=0
        ;;
      host)
        out="$(host -W 2 "${DNS_TEST_NAMES%% *}" "$server" 2>&1)" || true
        grep -qE 'has address' <<<"$out" && rc=0
        ;;
    esac
    ((rc == 0)) && {
      printf 'ok:%s' "$tool"
      return 0
    }
  done
  printf '%s' "${tool:-no-tool}"
  return 1
}

# --------------------------------------------------------------- apply ---
dns_apply() {
  if ! is_true "$AVPN_DNS_ENABLED"; then
    if systemd_available; then
      svc disable --now dnsmasq || true
    fi
    return 0
  fi

  local rc=0
  dns_install || rc=$?
  if ((rc != 0)); then
    err "ติดตั้ง dnsmasq ไม่สำเร็จ — DNS ในอุโมงค์จะใช้ไม่ได้"
    return 1
  fi

  dns_write_conf
  local changed=$?
  if ((changed == 10)); then changed=1; else changed=0; fi

  # ตรวจไวยากรณ์ก่อน — ถ้าผิดให้หยุดและบอกบรรทัดที่ผิด (ไม่ปล่อยให้ service ตายเงียบ ๆ)
  local test_out
  if ! test_out="$(dns_conf_test)"; then
    case $test_out in
      missing-bin)
        warn "ไม่พบคำสั่ง dnsmasq — ข้ามการตรวจไวยากรณ์ (ติดตั้งไม่สำเร็จ?)"
        ;;
      *)
        err "dnsmasq.conf ผิดไวยากรณ์ — dnsmasq จะไม่ start:"
        printf '%s\n' "$test_out" | sed 's/^/    /' >&2
        err "ไฟล์: $DNS_CONF (client จะแก้ DNS ไม่ได้เลย)"
        return 1
        ;;
    esac
  fi

  dns_write_unit_dropin

  if systemd_available && { [[ ${EUID:-$(id -u)} -eq 0 ]] || is_true "${AVPN_ALLOW_NONROOT:-0}"; }; then
    svc daemon-reload || true
    svc enable dnsmasq || true
    # restart เฉพาะเมื่อ config เปลี่ยน หรือ service ไม่ทำงาน
    if ((changed == 1)) || ! svc_active dnsmasq; then
      if ! svc restart dnsmasq; then
        err "dnsmasq restart ล้มเหลว — ดู: journalctl -u dnsmasq -n 40"
        err "client ที่ชี้ DNS=${AVPN_CLIENT_DNS} จะใช้เน็ตไม่ได้ (แม้ VPN ต่อติด)"
        return 1
      fi
    fi

    # ยืนยันด้วยการถามจริง ไม่ใช่เชื่อ systemctl อย่างเดียว
    local probe
    if probe="$(dns_probe)"; then
      ok "DNS ในอุโมงค์พร้อม — ตอบจริงผ่าน ${probe#ok:} ที่ ${AVPN_CLIENT_DNS}"
    else
      warn "dnsmasq รันอยู่ แต่ตอบคำถามไม่ได้ (ทดสอบด้วย ${probe#*:})"
      warn "ตรวจ: ss -lunp | grep 53 · journalctl -u dnsmasq -n 30"
      warn "ถ้า $AVPN_CLIENT_DNS ไม่มีอยู่จริง (อุโมงค์ไม่ได้ขึ้น) client จะ timeout"
      return 1
    fi
  else
    # ไม่มี systemd (container/Cloud Shell) — บอกตามจริง ห้ามบอกว่า OK
    [[ ${EUID:-$(id -u)} -eq 0 || $(is_true "${AVPN_ALLOW_NONROOT:-0}" && echo yes) ]] || return 0
    warn "ไม่มี systemd — ไม่ได้เริ่ม dnsmasq (DNS ในอุโมงค์จะไม่ทำงานบนเครื่องนี้)"
  fi
  return 0
}

# -------------------------------------------------------------- status ---
dns_status() {
  if ! is_true "$AVPN_DNS_ENABLED"; then
    printf 'disabled'
    return 0
  fi
  local rc
  dns_svc_ok
  rc=$?
  case $rc in
    0)
      if dns_probe >/dev/null 2>&1; then
        printf 'up'
      else
        printf 'up-nodns' # service ขึ้นแต่ตอบไม่ได้ = ปัญหาจริงที่ต้องรายงาน
      fi
      ;;
    1) printf 'down' ;;
    *) printf 'unknown' ;; # ตรวจไม่ได้ ≠ ปกติ
  esac
}

# รายงานสำหรับ doctor — คืนบรรทัด "level<TAB>ข้อความ"
dns_findings() {
  local st probefile
  st="$(dns_status)"
  case $st in
    up)
      printf 'ok\tDNS ในอุโมงค์ตอบได้ (%s)\n' "$AVPN_CLIENT_DNS"
      ;;
    up-nodns)
      printf 'fail\tdnsmasq รันอยู่แต่ตอบ DNS ไม่ได้ — client จะใช้เน็ตไม่ได้\n'
      printf 'warn\tตรวจ: journalctl -u dnsmasq -n 30 · ss -lunp | grep :53\n'
      ;;
    down)
      if is_true "$AVPN_DNS_ENABLED"; then
        printf 'fail\tdnsmasq ไม่ทำงาน แต่ client ถูกตั้งให้ใช้ DNS=%s → เน็ตจะขาด\n' "$AVPN_CLIENT_DNS"
        printf 'warn\tแก้: sudo arena-vpn dns apply (หรือ arena-vpn doctor --fix)\n'
      fi
      ;;
    unknown)
      printf 'warn\tตรวจสถานะ DNS ไม่ได้ (ไม่มี systemd/สิทธิ์ไม่พอ) — ไม่ได้แปลว่าปกติ\n'
      ;;
    disabled)
      printf 'ok\tDNS ในอุโมงค์ถูกปิดโดยตั้งใจ (client ใช้ DNS สาธารณะ)\n'
      ;;
  esac

  # ตรวจไวยากรณ์ไฟล์ config ด้วย — ต้นเหตุอันดับ 1
  if [[ -f $DNS_CONF ]]; then
    local out
    if out="$(dns_conf_test)"; then
      if [[ $out != missing-bin ]]; then
        printf 'ok\tไฟล์ dnsmasq.conf ผ่านการตรวจไวยากรณ์\n'
      fi
    else
      printf 'fail\tdnsmasq.conf ผิดไวยากรณ์ → dnsmasq ไม่ start\n'
      printf '%s\n' "$out" | head -3 | while IFS= read -r l; do
        printf 'warn\t  %s\n' "$l"
      done
      printf 'warn\tแก้: sudo arena-vpn dns fix-conf\n'
    fi
  fi
}

# ซ่อม config ที่พังจากเวอร์ชันเก่า (มี server=Xcache-size ติดกัน ฯลฯ)
dns_fix_conf() {
  [[ -f $DNS_CONF ]] || {
    info "ยังไม่มี $DNS_CONF — สร้างใหม่"
    dns_write_conf || true
    return 0
  }
  local bad
  bad="$(grep -nE '^server=[^ ]*(cache-size|domain-needed|bogus-priv|max-cache-ttl)' "$DNS_CONF" || true)"
  if [[ -n $bad ]]; then
    warn "พบบรรทัดที่ติดกันผิดรูป (บั๊กเวอร์ชันเก่า):"
    printf '%s\n' "$bad" | sed 's/^/    /'
    dns_write_conf || true
    ok "เขียน $DNS_CONF ใหม่แล้ว"
    return 0
  fi
  ok "ไม่พบบรรทัดผิดรูป"
}

dns_fetch_blocklist() {
  local tmp
  tmp="$(mktemp)"
  if ! curl -fsSL --max-time 20 "$DNS_BLOCKLIST_URL" 2>/dev/null |
      awk '/^0\.0\.0\.0/ {print "0.0.0.0 " $2}' >"$tmp"; then
    warn "ดาวน์โหลด blocklist ไม่ได้ (ข้ามไป — ไม่กระทบ VPN)"
    rm -f "$tmp"
    return 0
  fi
  if [[ $(wc -l <"$tmp") -lt 100 ]]; then
    warn "blocklist ผิดรูป (สั้นเกินไป) — ข้ามการอัปเดต"
    rm -f "$tmp"
    return 0
  fi
  install -m 644 "$tmp" "$DNS_BLOCKLIST"
  rm -f "$tmp"
}
