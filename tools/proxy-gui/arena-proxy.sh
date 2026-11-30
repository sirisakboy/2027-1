#!/usr/bin/env bash
# ==============================================================================
#  Arena Proxy — ตัวติดตั้ง/ตัวเรียกใช้ GUI สำหรับ Kali Linux
#
#  ทำไมต้องมีตัวนี้: GUI ตัวเดียวไม่พอ —
#    • Kali ปกติไม่มี python3-tk          → ต้องติดตั้งให้ (หรือบอกให้ชัด)
#    • ต้องมีปุ่มในเมนู                    → ต้องวาง .desktop
#    • ตั้ง gsettings ต้องมี D-Bus ของเดสก์ท็อป
#    • ตั้ง apt/sudo ต้องเป็น root          → ต้องใช้ pkexec
#    • รันจาก sudo ตรง ๆ จะพัง (ไม่มี DISPLAY/XAUTHORITY)
#
#  ใช้:
#    bash arena-proxy.sh                # เปิด GUI (ติดตั้งให้อัตโนมัติถ้าขาด)
#    bash arena-proxy.sh --install      # ติดตั้งลงเมนู + ไอคอน (ไม่ต้อง root)
#    bash arena-proxy.sh --install --system  # ติดตั้งทั้งเครื่อง (ต้อง root)
#    bash arena-proxy.sh --check        # ตรวจความพร้อมของระบบ (ไม่แก้อะไร)
#    bash arena-proxy.sh --doctor       # ตรวจเชิงลึก: proxy ยังอยู่ไหม / no_proxy / ฟอนต์ / locale
#    bash arena-proxy.sh --safe-off     # ปลด proxy ทุกชั้น (ใช้เมื่อเน็ตพังจนเปิด GUI ไม่ได้)
#    bash arena-proxy.sh --snapshot     # ดูค่าสำรองของระบบ (show|restore|prune)
#    bash arena-proxy.sh --fix          # ซ่อมแคชฟอนต์ / ปลด proxy ที่ค้าง (ใช้ --fix --yes)
#    bash arena-proxy.sh --cli on 127.0.0.1 8080   # ใช้ผ่าน command line
#    bash arena-proxy.sh --uninstall
# ==============================================================================
set -uo pipefail

SELF_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
APP="arena-proxy"
VERSION="1.1.0"
C_OK=$'\033[32m'; C_NO=$'\033[31m'; C_WA=$'\033[33m'; C_DI=$'\033[2m'; C_Z=$'\033[0m'
[[ -t 1 ]] || { C_OK=""; C_NO=""; C_WA=""; C_DI=""; C_Z=""; }

ok()   { printf '  %s✔%s %s\n' "$C_OK" "$C_Z" "$*"; }
warn() { printf '  %s!%s %s\n' "$C_WA" "$C_Z" "$*"; }
err()  { printf '  %s✖%s %s\n' "$C_NO" "$C_Z" "$*" >&2; }
info() { printf '  %s·%s %s\n' "$C_DI" "$C_Z" "$*"; }
die()  { err "$*"; exit 1; }

have() { command -v "$1" >/dev/null 2>&1; }

# ─────────────────────────────────── ตรวจระบบ ──
detect_desktop() {
  local de="${XDG_CURRENT_DESKTOP:-${DESKTOP_SESSION:-}}"
  printf '%s' "${de:-unknown}"
}

check_report() {
  printf '\n%sArena Proxy %s — ตรวจความพร้อม%s\n' "$C_WA" "$VERSION" "$C_Z"
  printf '%s────────────────────────────────────────%s\n' "$C_DI" "$C_Z"

  # Python
  if have python3; then
    ok "python3: $(python3 -V 2>&1)"
  else
    err "ไม่พบ python3 — ติดตั้ง: sudo apt install python3"
  fi

  # tkinter
  if python3 -c 'import tkinter' 2>/dev/null; then
    ok "tkinter: พร้อม"
  else
    warn "tkinter: ยังไม่มี — จะติดตั้งให้ตอนเปิด (sudo apt install python3-tk)"
  fi

  # เครื่องมือที่ GUI จะเรียก
  for t in gsettings xfconf-query curl; do
    if have "$t"; then ok "$t: พบ"; else info "$t: ไม่มี (จะข้ามส่วนนั้น)"; fi
  done

  # เดสก์ท็อป + D-Bus (gsettings ต้องมี)
  printf '  %sเดสก์ท็อป:%s %s\n' "$C_DI" "$C_Z" "$(detect_desktop)"
  if [[ -n ${DBUS_SESSION_BUS_ADDRESS:-} ]]; then
    ok "D-Bus session: พร้อม (gsettings ใช้ได้)"
  else
    warn "ไม่มี DBUS_SESSION_BUS_ADDRESS — gsettings จะไม่ทำงาน (ปกติถ้ารันผ่าน ssh/sudo)"
    info "ถ้าตั้งใจใช้ GNOME ให้เปิดจาก terminal ในเดสก์ท็อป"
  fi

  # Firefox/ESR
  if have firefox || have firefox-esr; then
    ok "Firefox: $(command -v firefox firefox-esr 2>/dev/null | head -1)"
  else
    warn "ไม่พบ Firefox — ปุ่ม Sync จะไม่มีข้อมูลให้ดึง"
  fi

  # สิทธิ์ root
  if [[ ${EUID:-$(id -u)} -eq 0 ]]; then
    ok "รันเป็น root — ตั้ง apt/sudo proxy ได้"
  else
    info "รันเป็นผู้ใช้ปกติ — ตั้ง GNOME/XFCE/env ได้ แต่ apt ต้องกดผ่าน pkexec"
  fi

  # โปรไฟล์ Firefox
  local n=0
  for d in "$HOME"/.mozilla/firefox "$HOME"/snap/firefox/common/.mozilla/firefox; do
    [[ -d $d ]] && n=$((n + $(find "$d" -maxdepth 2 -name prefs.js 2>/dev/null | wc -l)))
  done
  [[ $n -gt 0 ]] && ok "พบโปรไฟล์ Firefox: $n" || info "ยังไม่พบโปรไฟล์ Firefox"
  printf '\n'
}

# ─────────────────────────────────── ติดตั้ง tkinter ──
ensure_tk() {
  python3 -c 'import tkinter' 2>/dev/null && return 0

  warn "ยังไม่มี tkinter — กำลังติดตั้ง python3-tk"
  if [[ ${EUID:-$(id -u)} -ne 0 ]] && have sudo; then
    sudo apt-get update -qq && sudo apt-get install -y python3-tk
  elif [[ ${EUID:-$(id -u)} -eq 0 ]]; then
    apt-get update -qq && apt-get install -y python3-tk
  else
    die "ติดตั้งเองไม่ได้ — รัน: sudo apt install python3-tk"
  fi

  python3 -c 'import tkinter' 2>/dev/null || {
    err "ติดตั้งแล้วแต่ยัง import ไม่ได้"
    info "Kali: sudo apt update && sudo apt install python3-tk python3-pil.imagetk"
    info "หรือใช้แบบ CLI: bash $APP.sh --cli on 127.0.0.1 8080"
    return 1
  }
  ok "ติดตั้ง tkinter เรียบร้อย"
}

# ─────────────────────────────────── .desktop ──
install_desktop() {
  local target_dir
  if [[ ${1:-} == --system ]]; then
    [[ ${EUID:-$(id -u)} -eq 0 ]] || die "การติดตั้งทั้งเครื่องต้องรันด้วย sudo"
    target_dir="/usr/share/applications"
  else
    target_dir="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
  fi
  mkdir -p "$target_dir" || die "สร้าง $target_dir ไม่ได้"

  # ใช้ pkexec ถ้ามี เพื่อให้ตั้ง apt ได้ด้วย (จะถามรหัสเมื่อเปิด)
  local exec_line
  if have pkexec; then
    exec_line="pkexec env DISPLAY=\$DISPLAY XAUTHORITY=\$XAUTHORITY XDG_CURRENT_DESKTOP=\$XDG_CURRENT_DESKTOP python3 $SELF_DIR/arena_proxy_gui.py"
  else
    exec_line="python3 $SELF_DIR/arena_proxy_gui.py"
  fi

  cat >"$target_dir/arena-proxy.desktop" <<EOF
[Desktop Entry]
Type=Application
Version=1.0
Name=Arena Proxy
Name[th]=Arena Proxy — ตั้ง proxy ทั้งเครื่อง
Comment=Set system proxy (gsettings/xfconf/env) for Kali Linux
Comment[th]=ตั้ง gsettings org.gnome.system.proxy + export http_proxy/https_proxy พร้อมปุ่ม ON/OFF
Exec=sh -c '$exec_line'
Icon=network-proxy
Terminal=false
Categories=Network;Settings;System;
Keywords=proxy;http_proxy;gsettings;vpn;kali;
StartupNotify=true
EOF
  chmod 644 "$target_dir/arena-proxy.desktop"
  ok "วางเมนูแล้ว: $target_dir/arena-proxy.desktop"
  have update-desktop-database >/dev/null 2>&1 && update-desktop-database "$target_dir" 2>/dev/null || true

  # ไอคอนสำรอง (SVG เล็ก ๆ) ถ้าไม่มี network-proxy
  local icon_dir="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/scalable/apps"
  if [[ ${1:-} == --system ]]; then icon_dir="/usr/share/icons/hicolor/scalable/apps"; fi
  mkdir -p "$icon_dir" 2>/dev/null && cat >"$icon_dir/network-proxy.svg" <<'SVG' 2>/dev/null || true
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64">
  <circle cx="32" cy="32" r="30" fill="#12141a" stroke="#3ddc97" stroke-width="3"/>
  <path d="M16 32h32M32 16v32" stroke="#3ddc97" stroke-width="3"/>
  <circle cx="32" cy="32" r="9" fill="none" stroke="#3ddc97" stroke-width="3"/>
</svg>
SVG
  # ── คำสั่งใน PATH: ทำให้เรียก `arena-proxy` ได้จากทุกที่ ──
  install_cli_link "$@"

  # ── ระบบคืนค่าเดิมอัตโนมัติ (systemd user unit) ──
  install_auto_restore_units
  info "เปิดจากเมนู: Arena Proxy"
}

# ติดตั้ง systemd user unit สำหรับคืนค่าproxy เดิมตอนบูต/โปรแกรมตาย
install_auto_restore_units() {
  local out rc
  out="$( cd "$SELF_DIR" && python3 -c '
import sys
sys.path.insert(0, ".")
try:
    import arena_proxy_core as c
except Exception as e:
    print("IMPORT_FAIL " + str(e))
    sys.exit(1)
for r in c.install_auto_restore():
    print(("OK " if r.ok else "WARN ") + r.label + ": " + r.detail)
' 2>&1 )"
  rc=$?
  if ((rc != 0)); then
    warn "ติดตั้งระบบคืนค่าอัตโนมัติไม่ได้ — จะยังคืนค่าเมื่อกด OFF/ปิดโปรแกรมได้"
    printf '%s\n' "$out" | head -3 | while IFS= read -r l; do info "$l"; done
    return 0
  fi
  printf '%s\n' "$out" | while IFS= read -r l; do
    [[ -z $l ]] && continue
    case "$l" in
      OK\ *) ok "${l#OK }" ;;
      WARN\ *) warn "${l#WARN }" ;;
      *) info "$l" ;;
    esac
  done
  info "ระบบจะคืนค่า proxy เดิมให้อัตโนมัติเมื่อ: กด OFF · ปิดโปรแกรม · รีบูท"
}

# ติดตั้งคำสั่ง `arena-proxy` ลง PATH (~/.local/bin หรือ /usr/local/bin)
install_cli_link() {
  local bin_dir shim
  if [[ ${1:-} == --system ]]; then
    bin_dir="/usr/local/bin"
  else
    bin_dir="${HOME}/.local/bin"
  fi
  if ! mkdir -p "$bin_dir" 2>/dev/null; then
    warn "สร้าง $bin_dir ไม่ได้ — ข้ามการติดตั้งคำสั่ง (เปิด GUI จากเมนูได้)"
    return 0
  fi
  shim="$bin_dir/arena-proxy"
  cat >"$shim" <<EOF
#!/usr/bin/env bash
# ตัวเรียก Arena Proxy — สร้างโดย arena-proxy.sh --install
# ลบด้วย: arena-proxy --uninstall
exec bash "$SELF_DIR/arena-proxy.sh" "\$@"
EOF
  chmod 755 "$shim"
  ok "ติดตั้งคำสั่งแล้ว: $shim"

  # ~/.local/bin ต้องอยู่ใน PATH — ถ้าไม่มีให้บอกวิธีเพิ่ม
  case ":${PATH}:" in
    *":${bin_dir}:"*) ;;
    *)
      warn "$bin_dir ยังไม่อยู่ใน PATH ของเชลล์นี้"
      info "เปิด terminal ใหม่ (หรือ source ~/.profile) แล้วลองอีกครั้ง"
      info "ถ้ายังไม่ได้: echo 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> ~/.bashrc"
      ;;
  esac
}

uninstall_desktop() {
  # ลบคำสั่งใน PATH ด้วย
  local shim
  for shim in "${HOME}/.local/bin/arena-proxy" "/usr/local/bin/arena-proxy"; do
    if [[ -f $shim ]] && grep -q "arena-proxy.sh --install\|arena-proxy.sh \"\$@\"" "$shim" 2>/dev/null; then
      rm -f "$shim" && ok "ลบคำสั่ง: $shim"
    fi
  done
  local f1="${XDG_DATA_HOME:-$HOME/.local/share}/applications/arena-proxy.desktop"
  local f2="/usr/share/applications/arena-proxy.desktop"
  local removed=0
  for f in "$f1" "$f2"; do
    if [[ -f $f ]]; then
      rm -f "$f" 2>/dev/null && { ok "ลบ $f"; removed=1; } || warn "ลบ $f ไม่ได้ (ต้อง sudo?)"
    fi
  done
  [[ $removed == 1 ]] || info "ไม่พบไฟล์ที่ติดตั้งไว้"
}

# ─────────────────────────────────── CLI mode ──
cli_mode() {
  local action=${1:-status}; shift || true
  local py="$SELF_DIR/arena_proxy_core.py"
  case "$action" in
    on | apply)
      local ip=${1:-127.0.0.1} port=${2:-8080}
      python3 - "$ip" "$port" "$HOME" <<'PY'
import sys
from pathlib import Path
import arena_proxy_core as core
ip, port, home = sys.argv[1], int(sys.argv[2]), Path(sys.argv[3])
st = core.ProxyState(host=ip, port=port, enabled=True)
for r in core.apply_state(st, home):
    print(("OK  " if r.ok else "FAIL ") + f"{r.label}: {r.detail}")
PY
      ;;
    off | clear)
      python3 - "$HOME" <<'PY'
import sys
from pathlib import Path
import arena_proxy_core as core
home = Path(sys.argv[1])
st = core.load_state(home)
for r in core.clear_state(st, home):
    print(("OK  " if r.ok else "FAIL ") + f"{r.label}: {r.detail}")
PY
      ;;
    status)
      python3 - "$HOME" <<'PY'
import sys
from pathlib import Path
import arena_proxy_core as core
home = Path(sys.argv[1])
print(core.describe(core.load_state(home)))
env = core.current_env_proxy()
if env:
    print("env:", ", ".join(f"{k}={v}" for k, v in env.items()))
else:
    print("no http_proxy in this shell (open a new terminal after Apply)")
PY
      ;;
    *)
      die "ใช้: --cli [on <ip> <port> | off | status]"
      ;;
  esac
}


# ─────────────────────────────── doctor ──
# ตรวจสาเหตุจริงของ "Firefox ใช้ได้ แต่แอปอื่นไม่ / บางทีก็ใช้ไม่ได้"
# และตรวจสุขภาพฟอนต์/locale ที่ทำให้เดสก์ท็อปอ่านไม่ออก
doctor_cmd() {
  local issues=0
  printf '\n%sArena Proxy %s — ตรวจเชิงลึก%s\n' "$C_WA" "$VERSION" "$C_Z"
  printf '%s────────────────────────────────────────%s\n' "$C_DI" "$C_Z"

  # ── 1) ค่าที่ GUI บันทึกไว้ ──
  local st host port kind enabled
  st="$(cfg get 2>/dev/null || true)"
  # อ่านจาก config.json ถ้ามี (ไม่พึ่ง import)
  local cfgfile="$HOME/.config/arena-proxy/config.json"
  if [[ -f $cfgfile ]]; then
    host="$(sed -n 's/.*"host"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$cfgfile" | head -1)"
    port="$(sed -n 's/.*"port"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' "$cfgfile" | head -1)"
    kind="$(sed -n 's/.*"kind"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$cfgfile" | head -1)"
    enabled="$(sed -n 's/.*"enabled"[[:space:]]*:[[:space:]]*\(true\|false\).*/\1/p' "$cfgfile" | head -1)"
    printf '  %sค่าที่บันทึกไว้:%s %s://%s:%s  (enabled=%s)\n' \
      "$C_DI" "$C_Z" "${kind:-http}" "${host:-?}" "${port:-?}" "${enabled:-?}"
  else
    info "ยังไม่มี config ที่บันทึกไว้ (ยังไม่เคยกด Apply)"
  fi

  # ── 2) ★ สำคัญสุด: proxy ที่ตั้งไว้ มีอะไรฟังอยู่จริงไหม ──
  if [[ -n ${host:-} && -n ${port:-} ]]; then
    printf '  %sตรวจว่า proxy ทำงานอยู่จริง:%s\n' "$C_DI" "$C_Z"
    if probe_port "$host" "$port"; then
      ok "$host:$port มีโปรแกรมฟังอยู่จริง"
      # ฟังอยู่ก็จริง แต่เป็นของเราเองหรือเปล่า (กันตั้ง proxy ชี้ตัวเอง)
      if [[ $host == 127.* || $host == localhost ]]; then
        info "เสิร์ฟบนเครื่องนี้ — ถ้า proxy ตัวนี้ปิด ต้องกด OFF ด้วย"
      fi
    else
      if [[ $enabled == true ]]; then
        err "$host:$port ไม่มีอะไรฟัง — แต่อาร์เรย์เปิดอยู่ เน็ตทั้งเครื่องจะพัง"
        info "แก้ทันที: arena-proxy --safe-off"
      else
        warn "$host:$port ไม่มีอะไรฟัง — ยังไม่ได้เปิดใช้ (enabled=false) จึงไม่พังตอนนี้"
        info "แต่ถ้าไปกด Apply โดยไม่เปิด v2ray/xray/tor ก่อน เน็ตจะพังทั้งเครื่อง"
      fi
      issues=$((issues + 1))

      # ── ช่วยหาว่า proxy ที่มีอยู่จริงฟังพอร์ตไหน (ผู้ใช้มักจำผิด) ──
      local found="" p
      for p in 1080 1081 7890 7891 8080 8081 8888 9050 3128; do
        if probe_port 127.0.0.1 "$p"; then found+=" $p"; fi
      done
      if [[ -n $found ]]; then
        info "เจออะไรบางอย่างฟังอยู่บนเครื่องนี้ที่พอร์ต:$found"
        info "ถ้าเป็น v2ray/xray ของคุณ → ตั้ง IP=127.0.0.1 และพอร์ตให้ตรง"
      else
        info "ไม่พบ proxy ตัวไหนฟังบนพอร์ตมาตรฐาน (1080/7890/8080/9050)"
        info "เปิด v2ray/xray/tor ก่อน แล้วค่อยกด Apply"
      fi

      # ── IP นอกเครื่องนี้ = ต้องมีคนอื่นให้บริการ ไม่ใช่ของเราเอง ──
      if [[ ! $host =~ ^(127\.|localhost|::1|0\.0\.0\.0) ]]; then
        info "$host ไม่ใช่เครื่องนี้ — ต้องมีเครื่อง/มือถือที่รัน proxy อยู่จริง"
        info "เช็ก: ping $host   หรือ   nc -vz $host $port"
      fi
    fi
  fi

  # ── 3) NO_PROXY: CIDR ใช้ไม่ได้ → เช็กว่ามี CIDR ค้างอยู่ไหม ──
  printf '  %sตรวจ no_proxy:%s\n' "$C_DI" "$C_Z"
  # อ่านทั้ง env ของเชลล์ และค่าใน env.sh (ผู้ใช้อาจยังไม่ได้ source)
  local np="${no_proxy:-${NO_PROXY:-}}"
  local envsh="$HOME/.config/arena-proxy/env.sh"
  if [[ -z $np && -f $envsh ]]; then
    np="$(sed -n "s/^export no_proxy='\\(.*\\)'$/\1/p" "$envsh" 2>/dev/null | head -1)"
    [[ -n $np ]] && info "อ่านค่าจาก env.sh (ยังไม่ได้ source ในเชลล์นี้)"
  fi
  if [[ -z $np ]]; then
    info "ยังไม่ได้ตั้ง no_proxy ในเชลล์นี้"
  elif grep -qE '(^|,)[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/[0-9]+' <<<"$np"; then
    warn "no_proxy มี CIDR (เช่น 10.0.0.0/8) ซึ่งโปรแกรมส่วนใหญ่ไม่รองรับ"
    info "CIDR ไม่มีผลจริง — ต้องใส่ IP/hostname ตรง ๆ"
    info "ตัวอย่างที่ใช้ได้: localhost,127.0.0.1,192.168.43.1,172.20.10.1"
    issues=$((issues + 1))
  else
    ok "no_proxy ไม่มี CIDR"
  fi

  # ── 4) proxy ในเชลล์ปัจจุบัน vs ที่บันทึกไว้ (ตัวการ 'บางทีก็ใช้ไม่ได้') ──
  local cur_http="${http_proxy:-${HTTP_PROXY:-}}"
  local from_file=0
  if [[ -z $cur_http && -f $envsh ]]; then
    cur_http="$(sed -n "s/^export http_proxy='\\(.*\\)'$/\1/p" "$envsh" 2>/dev/null | head -1)"
    [[ -n $cur_http ]] && from_file=1
  fi
  if ((from_file)); then
    printf '  %sproxy ใน env.sh:%s %s %s\n' "$C_DI" "$C_Z" "${cur_http:-<ไม่มี>}" "(ยังไม่ได้ source)"
  else
    printf '  %sproxy ในเชลล์นี้:%s %s\n' "$C_DI" "$C_Z" "${cur_http:-<ไม่มี>}"
  fi
  if [[ -n $cur_http && -n ${host:-} ]]; then
    if [[ $cur_http != *"$host:$port"* ]]; then
      warn "ไม่ตรงกับที่บันทึกไว้ — shell นี้ยังใช้ค่าเก่า"
      info "เปิด terminal ใหม่ หรือ: source ~/.config/arena-proxy/env.sh"
      issues=$((issues + 1))
    fi
  fi

  # ── 5) scheme ของ http_proxy (curl/apt รับเฉพาะ http://) ──
  if [[ $cur_http == socks* ]]; then
    err "http_proxy เป็น '$cur_http' — curl/apt/wget จะใช้ไม่ได้"
    info "โปรแกรมเหล่านี้ต้องการ http:// เท่านั้น"
    info "ถ้าใช้ SOCKS5: ตั้ง all_proxy=socks5h://... และ http_proxy=http://..."
    issues=$((issues + 1))
  fi

  # ── 6) desktop ภาษาเพี้ยน — fontconfig cache / locale / ดิสก์ ──
  printf '  %sสุขภาพฟอนต์และภาษา:%s\n' "$C_DI" "$C_Z"
  if have fc-list; then
    local nth
    nth="$(fc-list :lang=th 2>/dev/null | wc -l)"
    if [[ ${nth:-0} -gt 0 ]]; then
      ok "ฟอนต์ไทย: $nth ตัว"
    else
      err "ไม่พบฟอนต์ไทย — เมนู/ชื่อแอปจะเป็นกล่อง"
      info "แก้: sudo apt install -y fonts-thai-tlwg fonts-noto-core"
      issues=$((issues + 1))
    fi
  else
    info "ไม่พบ fc-list (fontconfig) — ข้ามการตรวจฟอนต์"
  fi

  # ── แคชฟอนต์ — ตรวจแยก ไม่ต้องพึ่ง fc-list ──
  # ระวัง: `fc-cache -n` ไม่มีจริงใน Debian/Kali (usage มีแค่ -EfrsvVh)
  # รันแล้วได้ usage + exit 1 และ grep ไปโดนคำว่า "error" ใน
  # "--error-on-no-fonts" → เตือนหลอกให้ผู้ใช้ล้างแคชฟอนต์ทั้งที่ปกติ
  # (บั๊กนี้มีจริงใน v1.0.0 ที่ผู้ใช้เจอ) — ตรวจจากไฟล์แคชแทน
  local fc_dir="${XDG_CACHE_HOME:-$HOME/.cache}/fontconfig"
  FONT_PROBLEM=0
  if [[ -d $fc_dir ]]; then
    local ncache bad0
    ncache="$(find "$fc_dir" -type f -name '*.cache-*' 2>/dev/null | wc -l)"
    bad0="$(find "$fc_dir" -type f -size 0 2>/dev/null | wc -l)"
    if ((bad0 > 0)); then
      err "แคชฟอนต์มีไฟล์ขนาด 0 ไบต์ $bad0 ไฟล์ — ตัวการข้อความเพี้ยน"
      info "แก้: rm -rf ~/.cache/fontconfig && fc-cache -f"
      info "หรือ: arena-proxy --fix"
      issues=$((issues + 1)); FONT_PROBLEM=1
    elif ((ncache > 0)); then
      ok "แคชฟอนต์: $ncache ไฟล์ (ปกติ)"
    else
      warn "ยังไม่มีแคชฟอนต์ — สร้างใหม่: fc-cache -f"
      issues=$((issues + 1)); FONT_PROBLEM=1
    fi
  else
    info "ยังไม่มี ~/.cache/fontconfig (จะถูกสร้างตอน fc-cache -f)"
  fi
  # เขียนแคชได้จริงไหม (ไม่ได้ถ้าดิสก์เต็ม/สิทธิ์ผิด → แคชสร้างไม่ได้)
  if [[ ! -w $(dirname "$fc_dir") ]]; then
    warn "$(dirname "$fc_dir") เขียนไม่ได้ — fontconfig จะสร้างแคชไม่ได้"
    issues=$((issues + 1))
  fi

  # locale — ต้องเป็น UTF-8 ไม่งั้นภาษาไทยเพี้ยน
  local cur_locale
  cur_locale="${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}"
  case "$cur_locale" in
    *UTF-8* | *utf8* | "") ok "locale: ${cur_locale:-<ไม่ได้ตั้ง>}" ;;
    *) warn "locale '$cur_locale' ไม่ใช่ UTF-8 — ภาษาไทยจะแสดงเพี้ยน"
       info "แก้ชั่วคราว: export LANG=th_TH.UTF-8 (ถ้าติดตั้งไว้)"
       issues=$((issues + 1)) ;;
  esac

  # ดิสก์/RAM เต็ม → fontconfig สร้างแคชไม่ได้ → ฟอนต์เพี้ยนทั้งระบบ
  local used
  used="$(df -P "$HOME" 2>/dev/null | awk 'NR==2{gsub("%","",$5); print $5}')"
  if [[ -n $used ]] && ((used >= 90)); then
    err "ดิสก์ใช้ ${used}% — เต็มจน fontconfig สร้างแคชไม่ได้ (สาเหตุฟอนต์เพี้ยน)"
    issues=$((issues + 1))
  elif [[ -n $used ]]; then
    ok "ดิสก์ใช้ ${used}%"
  fi

  # ── สรุป ──
  printf '%s────────────────────────────────────────%s\n' "$C_DI" "$C_Z"
  if ((issues == 0)); then
    ok "ไม่พบปัญหา"
  else
    warn "พบ $issues จุดที่ควรแก้ (ดูข้อความด้านบน)"
    printf '  %sถ้าเน็ตพังและต้องปลด proxy ทันที: arena-proxy --safe-off%s\n' "$C_DI" "$C_Z"
  fi
  printf '\n'
  return $((issues > 0))
}

# ตรวจว่ามีอะไรฟังพอร์ตนั้นไหม (ลองต่อ TCP สั้น ๆ)
probe_port() {
  local host=$1 port=$2
  python3 -c '
import socket, sys
host, port = sys.argv[1], int(sys.argv[2])
if host in ("0.0.0.0", ""):
    host = "127.0.0.1"
try:
    s = socket.create_connection((host, port), timeout=2)
    s.close()
except OSError:
    sys.exit(1)
sys.exit(0)
' "$host" "$port" 2>/dev/null
}


# ซ่อมสิ่งที่ doctor ตรวจเจอได้จริง — ไม่ต้องพิมพ์คำสั่งเอง
fix_cmd() {
  local did=0
  printf '\n%sซ่อมระบบ (arena-proxy --fix)%s\n' "$C_WA" "$C_Z"
  printf '%s────────────────────────────────────────%s\n' "$C_DI" "$C_Z"

  # 1) แคชฟอนต์เสีย/ว่าง → ล้างแล้วสร้างใหม่
  #    (ข้อความเพี้ยนบนเดสก์ท็อปมักมาจากแคชฟอนต์ ไม่ใช่ locale)
  local fc_dir="${XDG_CACHE_HOME:-$HOME/.cache}/fontconfig"
  if [[ -d $fc_dir ]]; then
    local bad0 ncache
    bad0="$(find "$fc_dir" -type f -size 0 2>/dev/null | wc -l)"
    ncache="$(find "$fc_dir" -type f -name '*.cache-*' 2>/dev/null | wc -l)"
    if ((bad0 > 0 || ncache == 0)); then
      rm -rf "$fc_dir"
      if ((bad0 > 0)); then
        ok "ล้างแคชฟอนต์เดิมแล้ว (${bad0} ไฟล์เสียจาก $((bad0 + ncache)) ไฟล์)"
      else
        ok "แคชฟอนต์ว่างเปล่า — ล้างเพื่อสร้างใหม่"
      fi
      did=1
    fi
  fi
  if have fc-cache; then
    if fc-cache -f >/dev/null 2>&1; then
      local now
      now="$(find "$fc_dir" -type f -name '*.cache-*' 2>/dev/null | wc -l)"
      ok "สร้างแคชฟอนต์ใหม่: $now ไฟล์"
    else
      err "fc-cache -f ล้มเหลว (อาจดิสก์เต็ม หรือสิทธิ์ผิด)"
      info "ลองเอง: fc-cache -f -v   (ดู error)"
    fi
  else
    warn "ไม่พบ fc-cache — ติดตั้ง: sudo apt install -y fontconfig"
  fi

  # 2) proxy ที่ค้างและไม่มีอะไรฟัง → ปลดทิ้ง (สาเหตุเน็ตพัง)
  local host port enabled
  local cfgfile="$HOME/.config/arena-proxy/config.json"
  if [[ -f $cfgfile ]]; then
    host="$(sed -n 's/.*"host"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$cfgfile" | head -1)"
    port="$(sed -n 's/.*"port"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' "$cfgfile" | head -1)"
    enabled="$(sed -n 's/.*"enabled"[[:space:]]*:[[:space:]]*\(true\|false\).*/\1/p' "$cfgfile" | head -1)"
    if [[ -n $host && -n $port ]] && ! probe_port "$host" "$port"; then
      warn "$host:$port ไม่มีอะไรฟัง"
      if [[ ${1:-} == --yes ]] || { [[ -t 0 ]] && ask_yes "ปลด proxy ที่ค้างอยู่ออกเลยไหม?"; }; then
        safe_off
        did=1
      else
        info "ข้าม (ใช้: arena-proxy --fix --yes เพื่อทำอัตโนมัติ)"
      fi
    elif [[ $enabled == true ]]; then
      ok "proxy $host:$port ทำงานอยู่ — ไม่แตะ"
    fi
  fi

  # 3) no_proxy ยังว่าง → ใส่ชุดที่รองรับจริงให้
  if [[ -z ${no_proxy:-${NO_PROXY:-}} ]] && [[ -f $HOME/.config/arena-proxy/env.sh ]]; then
    info "no_proxy ในเชลล์นี้ว่าง — เปิด terminal ใหม่หลัง Apply"
    info "(env.sh มีค่าให้แล้ว แต่ยังไม่ถูก source)"
  fi

  printf '%s────────────────────────────────────────%s\n' "$C_DI" "$C_Z"
  if ((did)); then
    printf '  %sซ่อมแล้ว — ควรปิด/เปิดโปรแกรมที่แสดงข้อความเพี้ยนใหม่%s\n' "$C_OK" "$C_Z"
    printf '  %sถ้าเดสก์ท็อปยังเพี้ยน: xfce4-panel -r && xfwm4 --replace &%s\n' "$C_DI" "$C_Z"
  else
    ok "ไม่มีอะไรต้องซ่อม"
  fi
  printf '\n'
}

# ถาม yes/no แบบปลอดภัย
ask_yes() {
  local q=$1
  printf '  %s?%s %s [y/N] ' "$C_WA" "$C_Z" "$q"
  local a=""
  read -r a || return 1
  [[ $a == [yY]* ]]
}

# ปลด proxy ทุกชั้นแบบไม่พึ่ง GUI — ใช้เมื่อเน็ตพังจนเปิด GUI ไม่ได้
safe_off() {
  printf '\n%sปลด proxy ทุกชั้น (safe-off)%s\n' "$C_WA" "$C_Z"
  [[ ${EUID:-$(id -u)} -ne 0 ]] && ! have sudo && warn "ไม่ได้เป็น root — จะปลดได้เฉพาะส่วนของผู้ใช้"

  # 1) GNOME
  if have gsettings && [[ -n ${DBUS_SESSION_BUS_ADDRESS:-} ]]; then
    gsettings set org.gnome.system.proxy mode none 2>/dev/null &&
      ok "GNOME: mode=none" || warn "GNOME: ตั้งไม่ได้ (ไม่มี D-Bus?)"
  else
    info "GNOME: ข้าม (ไม่มี gsettings/D-Bus)"
  fi

  # 2) XFCE
  if have xfconf-query; then
    xfconf-query -c xfce4-session -p /system/proxy/mode -n -t string -s none 2>/dev/null &&
      ok "XFCE: mode=none" || warn "XFCE: ตั้งไม่ได้"
  else
    info "XFCE: ข้าม (ไม่มี xfconf-query)"
  fi

  # 3) shell env (ไฟล์)
  local ep="$HOME/.config/arena-proxy/env.sh"
  if [[ -f $ep ]]; then
    if python3 -c '
import sys, pathlib
p = pathlib.Path(sys.argv[1])
keys = ["http_proxy", "https_proxy", "HTTP_PROXY", "HTTPS_PROXY",
        "all_proxy", "ALL_PROXY", "ftp_proxy", "FTP_PROXY",
        "no_proxy", "NO_PROXY"]
body = "# ปลด proxy แล้ว (arena-proxy --safe-off)\n"
body += "".join("unset {} 2>/dev/null || true\n".format(k) for k in keys)
p.write_text(body, encoding="utf-8")
' "$ep" 2>/dev/null; then
      ok "env.sh: เปลี่ยนเป็น unset แล้ว"
    else
      rm -f "$ep" && ok "env.sh: ลบไฟล์ (เขียนใหม่ไม่ได้)"
    fi
  else
    info "env.sh ไม่มีอยู่แล้ว — ไม่มีอะไรต้องปลด"
  fi

  # 4) apt
  if [[ -f /etc/apt/apt.conf.d/95arena-proxy ]] && [[ ${EUID:-$(id -u)} -eq 0 ]]; then
    rm -f /etc/apt/apt.conf.d/95arena-proxy && ok "apt: ลบ proxy แล้ว"
  elif [[ -f /etc/apt/apt.conf.d/95arena-proxy ]]; then
    info "apt: ต้องรันด้วย sudo เพื่อลบ /etc/apt/apt.conf.d/95arena-proxy"
  fi

  # 5) ค่าในสถานะ
  local cfgfile="$HOME/.config/arena-proxy/config.json"
  if [[ -f $cfgfile ]]; then
    python3 -c '
import json, sys, pathlib
p = pathlib.Path(sys.argv[1])
try:
    d = json.loads(p.read_text(encoding="utf-8"))
except Exception:
    sys.exit(0)
d["enabled"] = False
p.write_text(json.dumps(d, ensure_ascii=False, indent=2), encoding="utf-8")
' "$cfgfile" 2>/dev/null && ok "config: enabled=false"
  fi

  printf '\n'
  info "เชลล์นี้ยังมีค่าเดิมอยู่ — รัน:"
  info "  unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY all_proxy ALL_PROXY"
  info "แล้วเปิด terminal ใหม่"
  printf '\n'
}

# อ่านค่าจาก config ผ่าน python (ใช้ใน doctor)
cfg() {
  ( cd "$SELF_DIR" || return 1
    python3 -c '
import sys
sys.path.insert(0, ".")
try:
    import arena_proxy_core as c
except Exception:
    sys.exit(1)
st = c.load_state()
print("{}://{}:{} enabled={}".format(st.kind, st.host, st.port, st.enabled))
' 2>/dev/null )
}


# ─────────────────────────────── snapshot ──
# ดู / คืนค่า / ล้างค่าสำรองของระบบ
snapshot_cmd() {
  local sub=${1:-show}
  local out rc
  case "$sub" in
    show | "")
      out="$( cd "$SELF_DIR" && python3 -c '
import sys, json
sys.path.insert(0, ".")
import arena_proxy_core as c
snap = c.load_snapshot()
if not snap:
    print("NONE")
    raise SystemExit(0)
print("CREATED " + c.snapshot_age_str(snap))
print("GNOME " + str(len(snap.get("gnome") or {})))
print("XFCE " + str(len(snap.get("xfce") or {})))
print("ENV " + str(len(snap.get("env") or {})))
print("ENVSH " + ("yes" if snap.get("env_sh_existed") else "no"))
print("APT " + ("yes" if snap.get("apt_conf_existed") else "no"))
' . 2>&1 )"
      rc=$?
      if ((rc != 0)); then
        err "อ่านค่าสำรองไม่ได้: $out"
        return 1
      fi
      if [[ $out == "NONE" ]]; then
        info "ยังไม่มีค่าสำรอง — จะสร้างอัตโนมัติเมื่อกด Apply ครั้งแรก"
        return 0
      fi
      printf '\n%sค่าสำรองของระบบ%s\n' "$C_WA" "$C_Z"
      printf '%s────────────────────────────────────────%s\n' "$C_DI" "$C_Z"
      printf '%s\n' "$out" | while IFS=' ' read -r k v; do
        case "$k" in
          CREATED) printf '  %-14s %s\n' "สำรองเมื่อ" "$v" ;;
          GNOME)   printf '  %-14s %s ค่า\n' "GNOME" "$v" ;;
          XFCE)    printf '  %-14s %s ค่า\n' "XFCE" "$v" ;;
          ENV)     printf '  %-14s %s ตัวแปร\n' "env" "$v" ;;
          ENVSH)   printf '  %-14s %s\n' "env.sh เดิม" "$v" ;;
          APT)     printf '  %-14s %s\n' "apt proxy เดิม" "$v" ;;
        esac
      done
      printf '%s────────────────────────────────────────%s\n' "$C_DI" "$C_Z"
      info "คืนค่าด้วย: arena-proxy --snapshot restore"
      info "ลบทิ้งด้วย: arena-proxy --snapshot prune"
      printf '\n'
      ;;
    restore)
      out="$( cd "$SELF_DIR" && python3 -c '
import sys
sys.path.insert(0, ".")
import arena_proxy_core as c
snap = c.load_snapshot()
if not snap:
    print("NONE")
    raise SystemExit(0)
for r in c.clear_state(restore=True):
    print(("OK " if r.ok else "WARN ") + r.label + ": " + r.detail)
' . 2>&1 )"
      rc=$?
      if [[ $out == "NONE" ]]; then
        warn "ไม่มีค่าสำรองให้คืน — ใช้ --safe-off แทน"
        return 1
      fi
      printf '\n%sคืนค่าจากที่สำรองไว้%s\n' "$C_WA" "$C_Z"
      printf '%s\n' "$out" | while IFS= read -r l; do
        [[ -z $l ]] && continue
        case "$l" in
          OK\ *) ok "${l#OK }" ;;
          WARN\ *) warn "${l#WARN }" ;;
          *) info "$l" ;;
        esac
      done
      ((rc == 0)) || { err "คืนค่าไม่สำเร็จทั้งหมด"; return 1; }
      ;;
    prune)
      out="$( cd "$SELF_DIR" && python3 -c '
import sys
sys.path.insert(0, ".")
import arena_proxy_core as c
print("DELETED" if c.prune_snapshot() else "NONE")
' . 2>&1 )"
      if [[ $out == "DELETED" ]]; then
        ok "ลบค่าสำรองแล้ว (ระบบจะสำรองใหม่ตอน Apply ครั้งถัดไป)"
      else
        info "ไม่มีค่าสำรองให้ลบ"
      fi
      ;;
    *)
      die "snapshot: show | restore | prune"
      ;;
  esac
}

# ─────────────────────────────────── main ──
case "${1:-}" in
  --check | -c)
    check_report
    exit 0
    ;;
  --install | -i)
    shift || true
    install_desktop "$@"
    exit 0
    ;;
  --doctor | -d)
    doctor_cmd
    exit $?
    ;;
  --safe-off)
    safe_off
    exit 0
    ;;
  --snapshot)
    shift || true
    snapshot_cmd "$@"
    exit $?
    ;;
  --fix)
    shift || true
    fix_cmd "$@"
    exit 0
    ;;
  --uninstall)
    uninstall_desktop
    exit 0
    ;;
  --cli)
    shift || true
    cd "$SELF_DIR" || die "เข้า $SELF_DIR ไม่ได้"
    cli_mode "$@"
    exit $?
    ;;
  --version | -V)
    echo "$APP $VERSION"
    exit 0
    ;;
  --help | -h)
    sed -n '3,22p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
esac

# ค่าเริ่มต้น: เปิด GUI
check_report

if ! python3 -c 'import tkinter' 2>/dev/null; then
  ensure_tk || exit 1
fi

if [[ -z ${DISPLAY:-} && -z ${WAYLAND_DISPLAY:-} ]]; then
  err "ไม่พบ DISPLAY — ต้องรันในหน้าจอเดสก์ท็อป"
  info "ถ้าอยู่ใน SSH: ssh -X user@เครื่อง แล้วรันใหม่"
  info "หรือใช้แบบ CLI: bash $APP.sh --cli on 127.0.0.1 8080"
  exit 2
fi

cd "$SELF_DIR" || die "เข้า $SELF_DIR ไม่ได้"
exec python3 "$SELF_DIR/arena_proxy_gui.py" "$@"
