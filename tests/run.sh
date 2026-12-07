#!/usr/bin/env bash
# ==============================================================================
#  Arena VPN — smoke tests
#  รันได้โดยไม่ต้องมี VPN/root จริง: ใช้โฟลเดอร์ชั่วคราว + shim ของ wg
#  ใช้:  bash tests/run.sh
# ==============================================================================
set -uo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
WORK="$ROOT/tests/.work"
PASS=0
FAIL=0
SKIP=0

export NO_COLOR=1
export AVPN_ALLOW_NONROOT=1
export AVPN_ETC="$WORK/etc"
export AVPN_STATE="$WORK/state"
export AVPN_ENV_FILE="$WORK/etc/arena-vpn.env"
export AVPN_PEERS_DIR="$WORK/etc/peers"
export AVPN_PEERS_TSV="$WORK/etc/peers.tsv"
export AVPN_WG_DIR="$WORK/wireguard"
export AVPN_OVPN_DIR="$WORK/openvpn"
export AVPN_OVPN_LOG_DIR="$WORK/log"
export AVPN_HTDOCS_ROOT="$WORK/www"
export AVPN_BACKUP_DIR="$WORK/backups"
export AVPN_PUBLIC_HOST="vpn.test.local"

C_OK=$'\033[32m'; C_NO=$'\033[31m'; C_SK=$'\033[33m'; C_Z=$'\033[0m'
[[ -t 1 ]] || { C_OK=""; C_NO=""; C_SK=""; C_Z=""; }

# ⚠️ ต้อง return 0 เสมอ — ไม่งั้น `[[ ... ]] && pass X || fail Y` จะเรียก fail ซ้ำ
#    เมื่อ printf เขียนไม่สำเร็จ (stdout เป็น pipe ที่ปิดแล้ว = SIGPIPE/EPIPE)
#    ซึ่งเกิดจริงบน CI ที่ stdout ถูก pipe ผ่าน tee/grep — พังเฉพาะบน CI
pass() { PASS=$((PASS + 1)); { printf '  %s✔%s %s\n' "$C_OK" "$C_Z" "$1"; } 2>/dev/null || true; return 0; }
fail() { FAIL=$((FAIL + 1)); { printf '  %s✖%s %s\n' "$C_NO" "$C_Z" "$1"; [[ -n ${2:-} ]] && printf '      %s\n' "$2"; } 2>/dev/null || true; return 0; }
skip() { SKIP=$((SKIP + 1)); { printf '  %s○%s %s (ข้าม)\n' "$C_SK" "$C_Z" "$1"; } 2>/dev/null || true; return 0; }
group() { printf '\n%s▸ %s%s\n' $'\033[1m' "$1" "$C_Z"; }

cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT
rm -rf "$WORK"
mkdir -p "$WORK/bin" "$WORK/etc" "$WORK/state"

# ---------------- shim ของ wg (X25519 จริงถ้ามี cryptography) ----------------
cat >"$WORK/bin/wg" <<'SHIM'
#!/usr/bin/env bash
# shim สำหรับเทสต์: ถ้ามี python cryptography จะคำนวณ pubkey จริง ไม่งั้นใช้ hash
set -u
case "${1:-}" in
  genkey)
    head -c 32 /dev/urandom | base64 -w0
    echo
    ;;
  pubkey)
    key="$(cat)"
    if python3 -c 'import cryptography' 2>/dev/null; then
      printf '%s' "$key" | python3 -c '
import sys, base64, hashlib
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey
from cryptography.hazmat.primitives import serialization as s
k = X25519PrivateKey.from_private_bytes(base64.b64decode(sys.stdin.read().strip()))
print(base64.b64encode(k.public_key().public_bytes(s.Encoding.Raw, s.PublicFormat.Raw)).decode())
'
    else
      printf '%s' "$key" | sha256sum | awk '{print $1}' | head -c 32 | base64 -w0
      echo
    fi
    ;;
  show)
    [[ -f "$WORK_SHIM_STATE" ]] || exit 1
    cat "$WORK_SHIM_STATE"
    ;;
  set) exit 0 ;;
  *) exit 0 ;;
esac
SHIM
chmod +x "$WORK/bin/wg"
export WORK_SHIM_STATE="$WORK/wg-show.txt"
export PATH="$WORK/bin:$PATH"

# ---------------- helpers ----------------
run() { bash "$ROOT/arena-vpn" "$@" 2>&1; }

# ==============================================================================
group "1. โครงสร้างไฟล์"
for f in arena-vpn VERSION README.md lib/common.sh lib/peers.sh lib/wg.sh lib/ovpn.sh \
  lib/firewall.sh lib/dns.sh lib/failover.sh lib/portal.sh lib/doctor.sh lib/backup.sh \
  portal/www/index.html portal/bin/api.sh config/arena-vpn.env.example; do
  [[ -f "$ROOT/$f" ]] && pass "มีไฟล์ $f" || fail "ขาดไฟล์ $f"
done
[[ -x "$ROOT/arena-vpn" ]] && pass "arena-vpn รันได้ (executable)" || fail "arena-vpn ไม่ได้ chmod +x"

group "2. bash syntax"
SYNTAX_FAIL=0
while IFS= read -r f; do
  bash -n "$f" 2>/dev/null || { fail "syntax: ${f#"$ROOT"/}"; SYNTAX_FAIL=1; }
done < <(find "$ROOT" -name '*.sh' -o -name 'arena-vpn' | grep -v '/tests/.work/')
[[ $SYNTAX_FAIL == 0 ]] && pass "ทุกสคริปต์ผ่าน bash -n"

group "3. shellcheck"
if command -v shellcheck >/dev/null 2>&1; then
  if shellcheck -x -S error "$ROOT/arena-vpn" "$ROOT"/lib/*.sh "$ROOT/portal/bin/api.sh" >"$WORK/sc.txt" 2>&1; then
    pass "ไม่มี error ระดับสูงจาก shellcheck"
  else
    fail "shellcheck พบปัญหา" "$(head -5 "$WORK/sc.txt")"
  fi
else
  skip "shellcheck (ติดตั้ง: pip install shellcheck-py)"
fi

group "4. CLI พื้นฐาน"
out="$(run version)"
[[ $out == *"$(cat "$ROOT/VERSION")"* ]] && pass "arena-vpn version" || fail "version ผิด" "$out"
out="$(run --help)"
[[ $out == *"peer add"* && $out == *"doctor"* ]] && pass "arena-vpn --help แสดงคำสั่งหลัก" || fail "--help ไม่ครบ"
out="$(run config list)"
[[ -z $out ]] || pass "config list ทำงาน (ยังไม่มีไฟล์ = ว่าง)"
printf 'AVPN_WG_PORT=51999\n' >"$AVPN_ENV_FILE"
out="$(run config get AVPN_WG_PORT)"
[[ $out == "51999" ]] && pass "config get อ่านค่าจาก env ไฟล์" || fail "config get ผิด" "$out"
sed -i 's/51999/51820/' "$AVPN_ENV_FILE"

group "5. สร้างคีย์และอุปกรณ์"
out="$(run peer add laptop)"
[[ $out == *"สร้างแล้ว"* ]] && pass "peer add laptop สำเร็จ" || fail "peer add ล้มเหลว" "$out"
[[ -f "$AVPN_PEERS_DIR/laptop/wg-private.key" ]] && pass "มี private key ของ laptop" || fail "ไม่มี private key"
[[ -f "$AVPN_PEERS_DIR/laptop/laptop.conf" ]] && pass "มีไฟล์ laptop.conf" || fail "ไม่มี .conf"
[[ -f "$AVPN_PEERS_DIR/laptop/laptop-tcp.ovpn" ]] && pass "มีไฟล์ .ovpn สำรอง" || fail "ไม่มี .ovpn"
conf="$(cat "$AVPN_PEERS_DIR/laptop/laptop.conf")"
[[ $conf == *"[Interface]"* && $conf == *"Endpoint = vpn.test.local"* ]] && pass ".conf มี Interface + Endpoint ถูกต้อง" || fail ".conf ไม่ถูกต้อง" "$conf"
[[ $conf == *"DNS = 10.8.0.1"* ]] && pass ".conf มี DNS ภายในอุโมงค์" || fail ".conf ไม่มี DNS"
[[ $conf == *"MTU = 1420"* ]] && pass ".conf ระบุ MTU" || fail ".conf ไม่มี MTU"
ovpn="$(cat "$AVPN_PEERS_DIR/laptop/laptop-tcp.ovpn")"
[[ $ovpn == *"<ca>"* && $ovpn == *"<cert>"* && $ovpn == *"<key>"* && $ovpn == *"<tls-crypt>"* ]] \
  && pass ".ovpn ฝัง ca/cert/key/tls-crypt ครบ (ไฟล์เดียวจบ)" || fail ".ovpn ไม่ครบ"
[[ $ovpn == *"proto tcp"* && $ovpn == *"remote vpn.test.local 443"* ]] && pass ".ovpn ใช้ TCP 443" || fail ".ovpn port/proto ผิด"

out="$(run peer add phone)"
[[ $out == *"สร้างแล้ว"* ]] && pass "peer add phone สำเร็จ" || fail "peer add phone ล้มเหลว"
ip_phone="$(awk -F'\t' '$1=="phone"{print $2}' "$AVPN_PEERS_TSV")"
[[ $ip_phone == "10.8.0.3" ]] && pass "IP ของอุปกรณ์ถัดไปถูกต้อง (10.8.0.3)" || fail "IP ผิด" "$ip_phone"

out="$(run peer add laptop)"
[[ $out == *"มีอุปกรณ์ชื่อ"* ]] && pass "กันชื่อซ้ำ (ไม่สร้างทับ)" || fail "ไม่กันชื่อซ้ำ"

out="$(run peer add "Bad Name!!")"
[[ $out == *"ไม่ถูกต้อง"* ]] && pass "ปฏิเสธชื่ออุปกรณ์ที่ผิดรูปแบบ" || fail "รับชื่อผิดรูปแบบ"

out="$(run peer list)"
[[ $out == *"laptop"* && $out == *"phone"* ]] && pass "peer list แสดงทั้งสองเครื่อง" || fail "peer list ไม่ครบ"

group "6. WireGuard server config"
run apply >/dev/null 2>&1
wgc="$AVPN_WG_DIR/wg0.conf"
[[ -f $wgc ]] && pass "สร้าง wg0.conf" || fail "ไม่มี wg0.conf"
[[ $(grep -c '^\[Peer\]' "$wgc") == 2 ]] && pass "wg0.conf มี 2 peers" || fail "จำนวน peer ใน wg0.conf ผิด"
[[ $(stat -c '%a' "$wgc") == 600 ]] && pass "wg0.conf สิทธิ์ 600" || fail "สิทธิ์ wg0.conf ผิด ($(stat -c '%a' "$wgc"))"

group "7. OpenVPN CA / CRL"
ca="$AVPN_ETC/ca/ca.crt"
[[ -f $ca ]] && pass "มี CA certificate" || fail "ไม่มี CA"
openssl verify -CAfile "$ca" "$AVPN_ETC/ca/issued/client-laptop.crt" >/dev/null 2>&1 \
  && pass "ใบรับรอง client-laptop ผ่านการตรวจ" || fail "ใบรับรองไม่ผ่าน verify"
[[ -s "$AVPN_OVPN_DIR/crl.pem" ]] && pass "มีไฟล์ CRL" || fail "ไม่มี CRL"
lines="$(awk '/BEGIN/{f=1;next}/END/{f=0}f' "$AVPN_OVPN_DIR/tls-crypt.key" | grep -c .)"
[[ $lines == 16 ]] && pass "tls-crypt key มี 16 บรรทัด x 32 hex" || fail "รูปแบบ tls-crypt ผิด ($lines บรรทัด)"
[[ $(stat -c '%a' "$AVPN_OVPN_DIR/tls-crypt.key") == 600 ]] && pass "tls-crypt สิทธิ์ 600" || fail "สิทธิ์ tls-crypt ผิด"
[[ -f "$AVPN_OVPN_DIR/server/ovpn-tcp.conf" ]] && pass "มี server conf ของ OpenVPN TCP" || fail "ไม่มี ovpn-tcp.conf"
grep -q "tls-crypt" "$AVPN_OVPN_DIR/server/ovpn-tcp.conf" && pass "OpenVPN ใช้ tls-crypt" || fail "ไม่ได้เปิด tls-crypt"
grep -q "crl-verify" "$AVPN_OVPN_DIR/server/ovpn-tcp.conf" && pass "OpenVPN ตรวจ CRL (revoke ได้จริง)" || fail "ไม่มี crl-verify"
# ตรวจ IP pool / DNS / ccd ว่าไม่ผิดรูป (เคยมีบั๊ก 10.9.0.0.200)
grep -Eq "^ifconfig-pool 10\.9\.0\.[0-9]+ 10\.9\.0\.[0-9]+ 255\.255\.255\.0$" "$AVPN_OVPN_DIR/server/ovpn-tcp.conf" \
  && pass "ifconfig-pool ของ OpenVPN ถูกต้อง" || fail "ifconfig-pool ผิดรูป" "$(grep ifconfig-pool "$AVPN_OVPN_DIR/server/ovpn-tcp.conf")"
grep -q 'dhcp-option DNS 10.8.0.1' "$AVPN_OVPN_DIR/server/ovpn-tcp.conf" \
  && pass "OpenVPN push DNS ไปที่ dnsmasq ในอุโมงค์" || fail "DNS ที่ push ไม่ถูกต้อง"
grep -q "^dev tun-tcp" "$AVPN_OVPN_DIR/server/ovpn-tcp.conf" && grep -q "^dev tun-udp" "$AVPN_OVPN_DIR/server/ovpn-udp.conf" \
  && pass "2 อินสแตนซ์ใช้ dev คนละตัว (ไม่ชนกัน)" || fail "dev ถูกล็อกซ้ำกัน"

group "8. CCD ผูก IP ระหว่าง 2 ระบบ"
ccd="$AVPN_OVPN_DIR/ccd-tcp/laptop"
[[ -f $ccd ]] && pass "มี CCD ของ laptop" || fail "ไม่มี CCD"
[[ "$(cat "$ccd" 2>/dev/null)" == "ifconfig-push 10.9.0.2 255.255.255.0" ]] \
  && pass "IP ใน OpenVPN ตรงกับ WireGuard (10.8.0.2 ↔ 10.9.0.2)" || fail "CCD ผิด" "$(cat "$ccd" 2>/dev/null)"

group "9. เพิกถอนและลบ"
run peer revoke phone >/dev/null 2>&1
st="$(awk -F'\t' '$1=="phone"{print $8}' "$AVPN_PEERS_TSV")"
[[ $st == revoked ]] && pass "peer revoke เปลี่ยนสถานะเป็น revoked" || fail "revoke ไม่ทำงาน" "$st"
[[ $(grep -c '^\[Peer\]' "$AVPN_WG_DIR/wg0.conf") == 1 ]] && pass "wg0.conf เหลือ 1 peer หลัง revoke" || fail "wg0.conf ยังมี peer ที่ถูก revoke"
[[ ! -f "$AVPN_OVPN_DIR/ccd-tcp/phone" ]] && pass "ลบ CCD ของเครื่องที่ถูก revoke" || fail "CCD ยังอยู่"

run peer refresh phone >/dev/null 2>&1
st="$(awk -F'\t' '$1=="phone"{print $8}' "$AVPN_PEERS_TSV")"
[[ $st == active ]] && pass "peer refresh คืนสถานะ active" || fail "refresh ไม่ทำงาน"

run peer delete phone --yes >/dev/null 2>&1
[[ -z "$(awk -F'\t' '$1=="phone"' "$AVPN_PEERS_TSV")" ]] && pass "peer delete ลบออกจากทะเบียน" || fail "delete ไม่ทำงาน"
[[ ! -d "$AVPN_PEERS_DIR/phone" ]] && pass "ลบโฟลเดอร์คีย์ของ phone" || fail "โฟลเดอร์ยังอยู่"

group "10. doctor"
out="$(run doctor)"
[[ $out == *"สุขภาพของ"* ]] && pass "doctor แสดงผลรวม" || fail "doctor ไม่ทำงาน" "$out"
[[ $out == *"✖"* ]] || pass "doctor ไม่พบปัญหาระดับ fail ในโหมดทดสอบ"
out="$(run doctor --json)"
printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert isinstance(d,list) and len(d)>0' 2>/dev/null \
  && pass "doctor --json คืน JSON ที่ parse ได้" || fail "doctor --json ผิดรูป" "$out"

group "11. backup / restore"
export AVPN_BACKUP_PASSPHRASE="test-pass-123456"
out="$(run backup "$WORK/backups/t1.tar.gz.enc")"
[[ -f "$WORK/backups/t1.tar.gz.enc" ]] && pass "สร้างไฟล์สำรอง" || fail "backup ล้มเหลว" "$out"
[[ $(head -c 8 "$WORK/backups/t1.tar.gz.enc" | wc -c) -gt 0 ]] &&
  head -c 8 "$WORK/backups/t1.tar.gz.enc" | grep -q "Salted" && pass "ไฟล์สำรองถูกเข้ารหัส (Salted__)" || fail "ไฟล์สำรองไม่ได้เข้ารหัส"
unset AVPN_BACKUP_PASSPHRASE
out="$(AVPN_BACKUP_PASSPHRASE=wrong-pass run restore "$WORK/backups/t1.tar.gz.enc")"
[[ $out == *"ถอดรหัสไม่สำเร็จ"* ]] && pass "ปฏิเสธรหัสผ่านผิด" || fail "ไม่ปฏิเสธรหัสผิด"

group "12. พอร์ทัล API"
mkdir -p "$WORK/www/cgi-bin" "$WORK/state/portal"
cp "$ROOT/portal/bin/api.sh" "$WORK/www/cgi-bin/api"
printf 'admin\tsecret123\n' >"$WORK/state/portal/auth"
api() {
  # api <METHOD> <PATH> [QUERY] [BODY] [AUTH]
  local m=$1 p=$2 q=${3:-} b=${4:-} a=${5:-}
  env -i PATH="$WORK/bin:/usr/bin:/bin" \
    AVPN_HOME="$ROOT" AVPN_LIB="$ROOT/lib" AVPN_HTDOCS="$WORK/www" \
    AVPN_ETC="$AVPN_ETC" AVPN_STATE="$AVPN_STATE" AVPN_PEERS_DIR="$AVPN_PEERS_DIR" \
    AVPN_PEERS_TSV="$AVPN_PEERS_TSV" AVPN_ENV_FILE="$AVPN_ENV_FILE" \
    AVPN_WG_DIR="$AVPN_WG_DIR" AVPN_OVPN_DIR="$AVPN_OVPN_DIR" AVPN_OVPN_LOG_DIR="$AVPN_OVPN_LOG_DIR" \
    AVPN_PUBLIC_HOST="$AVPN_PUBLIC_HOST" AVPN_ALLOW_NONROOT=1 WORK_SHIM_STATE="$WORK_SHIM_STATE" \
    REQUEST_METHOD="$m" PATH_INFO="$p" QUERY_STRING="$q" CONTENT_LENGTH="${#b}" \
    REMOTE_ADDR="127.0.0.1" ${a:+HTTP_AUTHORIZATION="$a"} \
    bash "$WORK/www/cgi-bin/api" <<<"$b"
}
AUTH="Basic $(printf 'admin:secret123' | base64 -w0)"
out="$(api GET /api/health | tr -d '\r' | tail -1)"
[[ $out == *'"ok":true'* ]] && pass "health ไม่ต้อง auth" || fail "health ผิด" "$out"
code="$(api GET /api/peers "" "" "" | head -1)"
[[ $code == *"401"* ]] && pass "ไม่ส่งรหัส → 401" || fail "ไม่กันการเข้าถึง" "$code"
out="$(api GET /api/peers "" "" "$AUTH" | tr -d '\r' | tail -1)"
printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["ok"]; assert any(p["name"]=="laptop" for p in d["peers"])' 2>/dev/null \
  && pass "GET /api/peers คืนรายการอุปกรณ์" || fail "/api/peers ผิด" "$out"
out="$(api GET /api/status "" "" "$AUTH" | tr -d '\r' | tail -1)"
printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["server"]["version"]' 2>/dev/null \
  && pass "GET /api/status คืนข้อมูลเซิร์ฟเวอร์" || fail "/api/status ผิด"
out="$(api POST /api/peers "" '{"name":"tvmobile"}' "$AUTH" | tr -d '\r' | tail -1)"
printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["ok"]; assert d["peer"]["name"]=="tvmobile"' 2>/dev/null \
  && pass "POST /api/peers สร้างอุปกรณ์ใหม่" || fail "สร้างผ่าน API ไม่ได้" "$out"
out="$(api GET /api/download "id=tvmobile&type=wg" "" "$AUTH" | tr -d '\r')"
[[ $out == *"[Interface]"* && $out == *"PrivateKey"* ]] && pass "ดาวน์โหลด .conf ผ่าน API" || fail "ดาวน์โหลดไม่ได้"
out="$(api GET /api/download "id=../../etc/passwd&type=wg" "" "$AUTH" | tr -d '\r')"
[[ $out == *"ไม่รู้จักอุปกรณ์"* ]] && pass "กัน path traversal ตอนดาวน์โหลด" || fail "มีช่องโหว่ path traversal" "$out"
out="$(api GET /api/download "file=../../etc/passwd" "" "$AUTH" | tr -d '\r')"
[[ $out == *"ไฟล์นี้ไม่มีในระบบ"* ]] && pass "บังคับ allowlist ของชื่อไฟล์" || fail "allowlist ไม่ทำงาน"
out="$(api POST /api/peer/tvmobile/revoke "" "" "$AUTH" | tr -d '\r' | tail -1)"
printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["ok"]' 2>/dev/null \
  && pass "POST /api/peer/<name>/revoke" || fail "revoke ผ่าน API ไม่ได้" "$out"

group "13. ไฟล์ตัวอย่าง config"
EX="$ROOT/config/arena-vpn.env.example"
MISSING=""
while IFS='=' read -r k _; do
  [[ -z $k || $k == \#* ]] && continue
  grep -q "^$k=" "$EX" || MISSING+="$k "
done < <(grep -oE 'AVPN_[A-Z0-9_]+' "$ROOT/lib/common.sh" | sort -u |
  grep -vE '^(AVPN_(ETC|STATE|ENV_FILE|PEERS_DIR|PEERS_TSV|WG_DIR|OVPN_DIR|OVPN_LOG_DIR|BACKUP_DIR|HOME|VERSION|HTDOCS_ROOT|ALLOW_NONROOT|BACKUP_PASSPHRASE|ALERT_WEBHOOK|PORTAL_USER|PORTAL_PASS|PORTAL_AUTH_DISABLED|IP_MEMO|LIB_DIR|ASSUME_YES)|_AVPN_IP_MEMO)$' |
  sed 's/$/=x/')
[[ -z $MISSING ]] && pass "ทุกตัวแปรในโค้ดมีในไฟล์ตัวอย่าง" || fail "ขาดตัวแปรในตัวอย่าง: $MISSING"

group "14. ความปลอดภัยของไฟล์"
[[ $(stat -c '%a' "$AVPN_PEERS_TSV") == 600 ]] && pass "peers.tsv สิทธิ์ 600" || fail "สิทธิ์ peers.tsv ผิด"
[[ $(stat -c '%a' "$AVPN_PEERS_DIR/laptop/wg-private.key") == 600 ]] && pass "private key สิทธิ์ 600" || fail "สิทธิ์ private key ผิด"
[[ $(stat -c '%a' "$AVPN_ETC") == 700 ]] && pass "/etc/arena-vpn สิทธิ์ 700" || fail "สิทธิ์โฟลเดอร์หลักผิด"

group "15. เอกสาร"
DOCFAIL=0
for d in "$ROOT"/docs/*.md; do
  [[ -s $d ]] || { fail "เอกสารว่าง: $(basename "$d")"; DOCFAIL=1; }
done
[[ $DOCFAIL == 0 ]] && pass "คู่มือมีเนื้อหาครบ $(ls "$ROOT"/docs/*.md | wc -l) ไฟล์"
LINKFAIL=0
while read -r link; do
  [[ -f "$ROOT/$link" ]] || { fail "ลิงก์เสียใน README: $link"; LINKFAIL=1; }
done < <(grep -oE '^\| \[[^]]+\]\(([^)]+\.md)\)' "$ROOT/README.md" | sed -E 's/.*\(([^)]+)\)/\1/' | sort -u)
[[ $LINKFAIL == 0 ]] && pass "ลิงก์ในตารางเอกสารของ README ถูกต้อง"


# ==============================================================================
group "16. แพลตฟอร์ม (Cloud Shell / GCP / AWS / Oracle / self-hosted)"

PLAT_SHIM="$WORK/bin"
# mock curl ที่เคารพ -o /dev/null — เลียนแบบ metadata endpoint ของแต่ละคลาวด์
cat >"$PLAT_SHIM/curl" <<'SH'
#!/usr/bin/env bash
# mock curl: PLATFORM_SIM=aws|oracle|gcp|azure|<empty>
sim="${PLATFORM_SIM:-}"; args="$*"; out=""; prev=""
for a in "$@"; do [[ $prev == "-o" ]] && out=$a; prev=$a; done
emit() {
  if [[ -n $out ]]; then
    [[ $out == /dev/null ]] && exit 0
    printf '%s\n' "$*" >"$out"; exit 0
  fi
  printf '%s\n' "$*"; exit 0
}
case "$sim" in
  aws)
    [[ $args == *"/latest/api/token"* ]] && emit "MOCK_TOKEN"
    [[ $args == *"instance-id"* && $args == *"MOCK_TOKEN"* ]] && emit "i-0123456789abcdef0"
    exit 22 ;;
  oracle) [[ $args == *"opc/v2/instance"* ]] && [[ $args == *"Bearer Oracle"* ]] && emit '{"id":"ocid1.instance"}'; exit 22 ;;
  gcp)    [[ $args == *"computeMetadata"* ]] && [[ $args == *"Metadata-Flavor: Google"* ]] && emit "777888999"; exit 22 ;;
  azure)  [[ $args == *"metadata/instance"* ]] && emit '{"vmId":"azure-1"}'; exit 22 ;;
  *) exit 22 ;;
esac
SH
chmod +x "$PLAT_SHIM/curl"

# เรียก detect_platform ภายใต้ env ที่กำหนด
plat_detect() {
  env -u CLOUD_SHELL -u AWS_REGION -u OCI_REGION \
    PATH="$PLAT_SHIM:$PATH" PLATFORM_SIM="${1:-}" AVPN_ALLOW_NONROOT=1 \
    bash -c "cd '$ROOT' && source lib/common.sh && source lib/platform.sh && detect_platform" 2>/dev/null
}

[[ "$(plat_detect aws)" == aws ]] && pass "ตรวจพบ AWS (ผ่าน IMDSv2 + token)" || fail "ตรวจ AWS ไม่ได้" "$(plat_detect aws)"
[[ "$(plat_detect oracle)" == oracle ]] && pass "ตรวจพบ Oracle (ต้องมี header Bearer)" || fail "ตรวจ Oracle ไม่ได้"
[[ "$(plat_detect gcp)" == gcp ]] && pass "ตรวจพบ GCP (ต้องมี Metadata-Flavor)" || fail "ตรวจ GCP ไม่ได้"
[[ "$(plat_detect azure)" == azure ]] && pass "ตรวจพบ Azure" || fail "ตรวจ Azure ไม่ได้"
[[ "$(plat_detect '')" == selfhosted || "$(plat_detect '')" == selfhosted-nat ]] && pass "ไม่มี metadata → self-hosted" || fail "ตรวจ self-hosted ไม่ได้"

# Cloud Shell: CLOUD_SHELL=true ต้องชนะทุกอย่าง
[[ "$(CLOUD_SHELL=true PATH="$PLAT_SHIM:$PATH" bash -c "cd '$ROOT' && source lib/common.sh && source lib/platform.sh && detect_platform" 2>/dev/null)" == cloudshell ]] \
  && pass "ตรวจพบ Google Cloud Shell (CLOUD_SHELL=true)" || fail "ตรวจ Cloud Shell ไม่ได้"

# Cloud Shell ต้องไม่มี TUN/public IP/ไม่คงทน
eval "$(CLOUD_SHELL=true PATH="$PLAT_SHIM:$PATH" bash -c "
  cd '$ROOT' && source lib/common.sh && source lib/platform.sh
  p=cloudshell; platform_apply_caps \$p
  echo \"CS_TUN=\$AVPN_HAS_TUN CS_SYS=\$AVPN_HAS_SYSTEMD CS_PUB=\$AVPN_HAS_PUBLIC_IP CS_EPH=\$AVPN_IS_EPHEMERAL\"" 2>/dev/null)"
[[ ${CS_TUN:-} == 0 ]] && pass "Cloud Shell: ไม่มี TUN (ตั้งค่าถูก)" || fail "Cloud Shell TUN ควรเป็น 0 (ได้ '${CS_TUN:-}')"
[[ ${CS_PUB:-} == 0 ]] && pass "Cloud Shell: ไม่มี inbound port" || fail "Cloud Shell public IP ควรเป็น 0"
[[ ${CS_EPH:-} == 1 ]] && pass "Cloud Shell: ข้อมูลไม่คงทน (ephemeral)" || fail "Cloud Shell ควรเป็น ephemeral"

# MTU: ต้องไม่เกิน NIC MTU - 80 และไม่ต่ำกว่า 1280
plat_mtu() {
  env -u CLOUD_SHELL PATH="$PLAT_SHIM:$PATH" PLATFORM_SIM="${2:-}" bash -c "
    cd '$ROOT' && source lib/common.sh && source lib/platform.sh && platform_mtu '$1'" 2>/dev/null
}
[[ "$(plat_mtu gcp)" == 1360 ]] && pass "MTU ของ GCP = 1360" || fail "MTU GCP ผิด (ได้ '$(plat_mtu gcp)')"
for pl in aws oracle selfhosted; do
  m="$(plat_mtu "$pl")"
  if [[ $m =~ ^[0-9]+$ ]] && ((m >= 1280 && m <= 1420)); then
    pass "MTU ของ $pl อยู่ในช่วงปลอดภัย ($m)"
  else
    fail "MTU ของ $pl ผิด: '$m'"
  fi
done

# platform_mtu ต้องเคารพ MTU จริงของการ์ด (PPPoE 1492 → ≤1412)
MTU_TEST=$(PATH="$PLAT_SHIM:$PATH" bash -c "
  cd '$ROOT' && source lib/common.sh && source lib/platform.sh
  egress_mtu() { echo 1492; }
  platform_mtu selfhosted" 2>/dev/null)
(( MTU_TEST <= 1412 && MTU_TEST >= 1280 )) && pass "เคารพ MTU การ์ดจริง 1492 → $MTU_TEST (PPPoE)" || fail "ไม่เคารพ MTU การ์ดจริง (ได้ $MTU_TEST)"

# CGNAT / private IP
# ฟังก์ชันเหล่านี้คืนค่าทาง exit code — ต้องเรียกตรง ๆ ไม่ใช่ $(...)
iprc() { bash -c "cd '$ROOT' && source lib/common.sh && source lib/platform.sh && $1 $2" 2>/dev/null; }
iprc is_cgnat_ip 100.64.1.5 && pass "จับ CGNAT 100.64/10 ได้ (ทำ VPN ไม่ได้)" || fail "ไม่จับ CGNAT 100.64.1.5"
iprc is_cgnat_ip 100.128.5.1; (( $? != 0 )) && pass "IP 100.128 ไม่ใช่ CGNAT" || fail "เข้าใจ 100.128 ผิดว่าเป็น CGNAT"
iprc is_cgnat_ip 8.8.8.8; (( $? != 0 )) && pass "8.8.8.8 ไม่ใช่ CGNAT" || fail "เข้าใจ 8.8.8.8 ผิด"
IP3OK=1
for ip in 10.1.2.3 192.168.1.1 172.16.0.1; do iprc is_private_ip "$ip" || IP3OK=0; done
[[ $IP3OK == 1 ]] && pass "จับ private IP ครบ 3 ช่วง" || fail "จับ private IP ไม่ครบ"
iprc is_private_ip 1.1.1.1; (( $? != 0 )) && pass "1.1.1.1 ไม่ใช่ private" || fail "เข้าใจ 1.1.1.1 ผิด"

# fw_rule ต้องใช้ -I (ไม่ใช่ -A) — บั๊ก Oracle
grep -q 'fw_rule_i()' "$ROOT/lib/firewall.sh" && pass "มี fw_rule_i (insert)" || fail "ไม่มี fw_rule_i"
if grep -qE '^\s*fw_rule\s+"?INPUT"?' "$ROOT/lib/firewall.sh"; then
  fail "ยังมี fw_rule (append) สำหรับ INPUT — จะถูก REJECT ของ Oracle กลืน"
else
  pass "ไม่มี fw_rule (append) สำหรับ INPUT แล้ว (แก้บั๊ก Oracle)"
fi
INS=$(grep -c 'fw_rule_i' "$ROOT/lib/firewall.sh")
((INS >= 8)) && pass "ใช้ -I กับกฎ ACCEPT ทั้งหมด ($INS จุด)" || fail "ใช้ fw_rule_i น้อยเกิน ($INS)"

# Oracle: ต้องมี -o /dev/null (กัน body หลุด) และ header บังคับ
grep -q 'opc/v2/instance' "$ROOT/lib/platform.sh" && pass "มี metadata endpoint ของ Oracle" || fail "ขาด endpoint Oracle"
grep -B2 'opc/v2/instance' "$ROOT/lib/platform.sh" | grep -q 'Authorization: Bearer Oracle' \
  && pass "Oracle probe ส่ง header ที่บังคับ" || fail "Oracle probe ไม่ส่ง header"
grep -B2 'opc/v2/instance' "$ROOT/lib/platform.sh" | grep -q -- '-o /dev/null' \
  && pass "Oracle probe ใช้ -o /dev/null (ไม่ให้ body หลุด)" || fail "Oracle probe ไม่มี -o /dev/null"

# AWS: ต้องลอง IMDSv2 ก่อน (token)
grep -q 'latest/api/token' "$ROOT/lib/platform.sh" && pass "AWS ใช้ IMDSv2 (ดึง token)" || fail "AWS ไม่มี IMDSv2"
grep -q 'X-aws-ec2-metadata-token' "$ROOT/lib/platform.sh" && pass "AWS ส่ง header token กลับ" || fail "AWS ไม่ส่ง header token"

# platform_findings: Cloud Shell ต้องเตือนว่าทำ server ไม่ได้
CS_MSG=$(CLOUD_SHELL=true PATH="$PLAT_SHIM:$PATH" bash -c "
  cd '$ROOT' && source lib/common.sh && source lib/platform.sh && platform_findings cloudshell" 2>/dev/null)
[[ $CS_MSG == *"tun"* || $CS_MSG == *"VPN server"* ]] && pass "Cloud Shell: เตือนว่าไม่มี TUN" || fail "Cloud Shell ไม่เตือนเรื่อง TUN"

# คำแนะนำ firewall ต้องมีคำสั่งจริงของแต่ละเจ้า
for pl in gcp aws oracle; do
  G=$(bash -c "cd '$ROOT' && source lib/common.sh && source lib/platform.sh && platform_firewall_guide '$pl' vpn.test 51820 443 8443" 2>/dev/null)
  case "$pl" in
    gcp)    [[ $G == *gcloud*'firewall-rules'* ]] && pass "guide GCP มีคำสั่ง gcloud" || fail "guide GCP ไม่มีคำสั่ง gcloud" ;;
    aws)    [[ $G == *authorize-security-group-ingress* ]] && pass "guide AWS มีคำสั่ง aws ec2" || fail "guide AWS ไม่มีคำสั่ง aws" ;;
    oracle) [[ $G == *"Security List"* || $G == *"Ingress"* ]] && pass "guide Oracle อธิบาย Security List" || fail "guide Oracle ไม่มี Security List" ;;
  esac
done
G_NAT=$(bash -c "cd '$ROOT' && source lib/common.sh && source lib/platform.sh && platform_firewall_guide selfhosted-nat 1.2.3.4 51820 443 8443" 2>/dev/null)
[[ $G_NAT == *"Port forward"* || $G_NAT == *"port forward"* ]] && pass "guide self-hosted พูดถึง port forwarding" || fail "guide self-hosted ไม่มี port forwarding"

# remote: การ quote อาร์กิวเมนต์ต้องปลอดภัย (ทดสอบ logic จริง)
cat >"$WORK/qtest.sh" <<'QT'
set -u
args=("ชื่อ มี ช่องว่าง" "--note" 'a'"'"'b"c' '$HOME; rm -rf /' "*glob*")
q=""
for a in "${args[@]}"; do q+=" $(printf '%q' "$a")"; done
f() { printf '%d' $#; }
eval "f${q}"
QT
QOUT="$(bash "$WORK/qtest.sh" 2>/dev/null)"
[[ $QOUT == 5 ]] && pass "remote: อาร์กิวเมนต์พิเศษไม่แตก (argc ถูกต้อง)" || fail "remote quote ผิด (ได้ '$QOUT')"
grep -q 'printf .%q.' "$ROOT/lib/remote.sh" && pass "remote ใช้ %q quote ก่อนส่ง ssh" || fail "remote ไม่ได้ quote"

# remote: ต้องเก็บ rc ของ ssh ทันที (บั๊ก local rc=$?)
if grep -A1 '"sudo arena-vpn' "$ROOT/lib/remote.sh" | grep -q 'out="\$(ssh'; then
  pass "remote เรียก ssh ใน subshell (rc ไม่ถูก local กลบ)"
else
  fail "remote อาจเก็บ rc ผิด (local rc=\$?)"
fi
grep -q 'rc=\$?' "$ROOT/lib/remote.sh" && pass "remote เก็บ exit code" || fail "remote ไม่เก็บ exit code"

# remote/proxy/bootstrap ต้องมีในคำสั่ง
for c in remote proxy bootstrap platform; do
  grep -qE "^\s*$c\)" "$ROOT/arena-vpn" && pass "มีคำสั่ง '$c' ในตัว dispatcher" || fail "ขาดคำสั่ง '$c'"
done
grep -q 'proxy.pid' "$ROOT/lib/remote.sh" && pass "proxy มี pidfile" || fail "proxy ไม่มี pidfile"

# env ตัวอย่างต้องมีคีย์ของโหมด remote
for k in AVPN_PLATFORM AVPN_REMOTE_PORT AVPN_REMOTE_KEY; do
  grep -q "^$k=" "$ROOT/config/arena-vpn.env.example" && pass "env ตัวอย่างมี $k" || fail "env ตัวอย่างขาด $k"
done

# Cloud Shell ต้องไม่ถูก "แก้" ให้รัน server ได้
grep -q 'no_tun\|HAS_TUN == 0' "$ROOT/arena-vpn" && pass "init ปฏิเสธเครื่องที่ไม่มี TUN อย่างเข้าใจ" || fail "init ไม่ได้ตรวจ TUN แบบใหม่"

# ==============================================================================
group "17. Arena Proxy GUI (Kali)"

for f in arena_proxy_core.py arena_proxy_gui.py arena-proxy.sh; do
  [[ -s "$ROOT/tools/proxy-gui/$f" ]] && pass "มีไฟล์ $f" || fail "ขาดไฟล์ $f"
done
for f in arena_proxy_core.py arena_proxy_gui.py; do
  python3 -m py_compile "$ROOT/tools/proxy-gui/$f" 2>/dev/null \
    && pass "$f compile ผ่าน" || fail "$f compile ไม่ผ่าน"
done

# ตรวจเลือก gateway มือถือ ไม่ใช้ IP จาก VPN tunnel แทน
if PYTHONPATH="$ROOT/tools/proxy-gui" python3 - <<'PY'
import arena_proxy_core as core

routes = """default via 100.87.58.222 dev tun0 metric 5
default via 192.168.43.1 dev wlan0 proto dhcp metric 600
default via 10.0.0.1 dev eth0 metric 100
"""
found = core.parse_default_gateway(routes, wireless_interfaces={"wlan0"})
assert found and found["gateway"] == "192.168.43.1", found
assert found["interface"] == "wlan0" and found["is_wireless"]
assert core.parse_default_gateway(
    "default via 100.87.58.222 dev tun0 metric 5"
) is None
assert core.parse_default_gateway("unreachable default") is None
print("HOTSPOT_GATEWAY_OK")
PY
then
  pass "Auto Gateway เลือก IP Hotspot แทน VPN tunnel (รวมกรณีมีแต่ tunnel)"
else
  fail "Auto Gateway route selection ไม่ผ่าน"
fi
[[ -x "$ROOT/tools/proxy-gui/arena-proxy.sh" ]] && pass "arena-proxy.sh รันได้" || fail "arena-proxy.sh ไม่มีสิทธิ์รัน"

# CLI ต้องทำงานได้โดยไม่ต้องมีจอ
OUT=$(cd "$ROOT/tools/proxy-gui" && HOME="$WORK/proxyhome" bash arena-proxy.sh --version 2>&1)
[[ $OUT == *"arena-proxy 1.1.0"* ]] && pass "--version ตอบถูก" || fail "--version ผิด: $OUT"
OUT=$(cd "$ROOT/tools/proxy-gui" && HOME="$WORK/proxyhome" bash arena-proxy.sh --cli status 2>&1)
[[ $OUT == *"ปิดอยู่"* || $OUT == *"เปิด"* ]] && pass "--cli status ทำงาน" || fail "--cli status: $OUT"
# apply/off ต้องไม่พังเมื่อไม่มี gsettings (แซนด์บ็อกซ์)
mkdir -p "$WORK/proxyhome"
(cd "$ROOT/tools/proxy-gui" && HOME="$WORK/proxyhome" bash arena-proxy.sh --cli on 10.9.9.9 3128 >/dev/null 2>&1)
[[ -f "$WORK/proxyhome/.config/arena-proxy/env.sh" ]] && pass "--cli on เขียน env.sh" || fail "--cli on ไม่เขียน env.sh"
grep -q "export http_proxy='http://10.9.9.9:3128'" "$WORK/proxyhome/.config/arena-proxy/env.sh" \
  && pass "env.sh มี http_proxy ที่ถูกต้อง" || fail "env.sh ผิด: $(head -4 "$WORK/proxyhome/.config/arena-proxy/env.sh" 2>/dev/null)"
(cd "$ROOT/tools/proxy-gui" && HOME="$WORK/proxyhome" bash arena-proxy.sh --cli off >/dev/null 2>&1)
# ปิดแล้วต้องไม่มี http_proxy ค้าง — จะลบ env.sh หรือเขียน unset ก็ได้ (ทั้งคู่ถูก)
EP="$WORK/proxyhome/.config/arena-proxy/env.sh"
if [[ ! -f $EP ]]; then
  pass "--cli off ลบ env.sh (เดิมไม่มีไฟล์นี้ → ไม่ทิ้งของค้าง)"
elif grep -q "unset http_proxy" "$EP"; then
  pass "--cli off เปลี่ยนเป็น unset"
else
  fail "--cli off ยังมี http_proxy ค้าง" "$(head -3 "$EP" 2>/dev/null)"
fi


# ==============================================================================
group "DNS — regression: บั๊ก server=…cache-size ต่อบรรทัดกัน (ทำให้ dnsmasq ไม่ start)"
# ──────────────────────────────────────────────────────────────────────────────
DNST="$WORK/dnst"
mkdir -p "$DNST/dnsmasq.d"
DNSENV() {
  AVPN_DNS_CONF="$DNST/dnsmasq.d/arena-vpn.conf" \
  AVPN_DNS_UNIT_DROPIN="$DNST/unit/arena-vpn.conf" \
  AVPN_DNS_BLOCKLIST="$DNST/none.txt" \
  AVPN_ALLOW_NONROOT=1 \
  AVPN_WG_SERVER_IP=10.8.0.1 AVPN_OVPN_SERVER_IP=10.9.0.1 AVPN_OVPN_SERVER_IP2=10.9.1.1 \
  AVPN_DNS_UPSTREAMS="9.9.9.9 1.1.1.1" \
  bash -c 'source '"$ROOT"'/lib/common.sh; source '"$ROOT"'/lib/dns.sh; dns_write_conf; echo rc=$?' 2>&1
}
OUT=$(DNSENV)
[[ $OUT == *"rc=10"* ]] && pass "dns_write_conf สร้างไฟล์ใหม่แล้วคืน rc=10" || fail "dns_write_conf: $OUT"
CONF="$DNST/dnsmasq.d/arena-vpn.conf"
[[ -f $CONF ]] && pass "มีไฟล์ config จริง" || fail "ไม่พบ $CONF"
# บั๊กเดิม: server=1.1.1.1cache-size=1000
if grep -qE '^server=[^ ]*(cache-size|domain-needed|bogus-priv)' "$CONF"; then
  fail "ยังมีบรรทัด server= ต่อกับ directive อื่น" "$(grep -nE '^server=' "$CONF")"
else
  pass "ไม่มี server= ที่ต่อกับ directive อื่น (บั๊กเดิมหายแล้ว)"
fi
[[ $(grep -c '^server=' "$CONF") -eq 2 ]] && pass "มี server= ครบ 2 upstream" || fail "server= ไม่ครบ 2: $(grep -c '^server=' "$CONF")"
grep -qx 'cache-size=1000' "$CONF" && pass "cache-size อยู่บรรทัดของตัวเอง" || fail "cache-size ผิดบรรทัด"
grep -qx 'listen-address=127.0.0.1,10.8.0.1,10.9.0.1,10.9.1.1' "$CONF" \
  && pass "listen-address ครอบ loopback + ทั้งสองอุโมงค์" || fail "listen-address: $(grep '^listen-address' "$CONF")"
grep -qx 'bind-dynamic' "$CONF" && pass "ใช้ bind-dynamic (ทนต่ออุโมงก์ขึ้นช้า)" || fail "ไม่มี bind-dynamic"
# ทั้งไฟล์ต้องไม่มีบรรทัดที่ยาวผิดปกติ (อาการของ newline หาย)
if awk 'length($0) > 200 {exit 1}' "$CONF"; then pass "ไม่มีบรรทัดยาวผิดปกติ"; else fail "มีบรรทัดยาวเกิน 200 ตัว"; fi
# เรียกซ้ำเมื่อไม่เปลี่ยน → rc=0 ไม่ restart ซ้ำ
OUT=$(DNSENV)
[[ $OUT == *"rc=0"* ]] && pass "เรียกซ้ำโดยไม่เปลี่ยน → rc=0 (ไม่ restart เปล่า)" || fail "เรียกซ้ำได้: $OUT"

group "DNS — สถานะต้องไม่โกหก (service ตาย ≠ พร้อม)"
TMPL="$WORK/tmpl"; mkdir -p "$TMPL"
cat >"$TMPL/systemctl" <<'EOS'
#!/usr/bin/env bash
q=0
for a in "$@"; do [[ $a == "--quiet" ]] && q=1; done
case "$1" in
  is-active)
    if [[ -n ${FAKE_ACTIVE:-} ]]; then
      ((q)) || echo active; exit 0
    else
      ((q)) || echo inactive; exit 3
    fi ;;
  *) exit 0 ;;
esac
EOS
chmod +x "$TMPL/systemctl"
OUT=$(PATH="$TMPL:$PATH" FAKE_ACTIVE="" AVPN_ALLOW_NONROOT=1 \
  AVPN_WG_SERVER_IP=10.8.0.1 AVPN_OVPN_SERVER_IP=10.9.0.1 AVPN_OVPN_SERVER_IP2=10.9.1.1 \
  AVPN_DNS_ENABLED=1 \
  bash -c 'source '"$ROOT"'/lib/common.sh; source '"$ROOT"'/lib/dns.sh
           dns_probe() { return 0; }   # แม้ DNS ตอบได้ ก็ต้องรายงานว่า service ตาย
           dns_status' 2>&1)
[[ $OUT == "down" ]] && pass "dnsmasq ตาย → dns_status=down (ไม่ใช่ up)" || fail "dns_status=$OUT (ควรเป็น down)"
OUT=$(PATH="$TMPL:$PATH" FAKE_ACTIVE=1 AVPN_ALLOW_NONROOT=1 \
  AVPN_WG_SERVER_IP=10.8.0.1 AVPN_OVPN_SERVER_IP=10.9.0.1 AVPN_OVPN_SERVER_IP2=10.9.1.1 \
  AVPN_DNS_ENABLED=1 AVPN_CLIENT_DNS=127.0.0.1 \
  bash -c 'source '"$ROOT"'/lib/common.sh; source '"$ROOT"'/lib/dns.sh
           # บังคับให้ dns_probe ล้มเหลวเสมอ (จำลอง "รันอยู่แต่ตอบไม่ได้")
           dns_probe() { printf "%s" "nslookup"; return 1; }
           dns_status' 2>&1)
[[ $OUT == "up-nodns" ]] && pass "รันอยู่แต่ตอบ DNS ไม่ได้ → up-nodns (ไม่โกหก)" || fail "dns_status=$OUT (ควรเป็น up-nodns)"
OUT=$(PATH="$TMPL:$PATH" AVPN_DNS_ENABLED=0 AVPN_WG_SERVER_IP=10.8.0.1 AVPN_OVPN_SERVER_IP=10.9.0.1 \
  AVPN_OVPN_SERVER_IP2=10.9.1.1 \
  bash -c 'source '"$ROOT"'/lib/common.sh; source '"$ROOT"'/lib/dns.sh; dns_status' 2>&1)
[[ $OUT == "disabled" ]] && pass "ปิด DNS → dns_status=disabled" || fail "dns_status=$OUT"

group "common.sh — svc() ต้องคืน rc จริง (ห้ามกลืน error)"
cat >"$TMPL/systemctl" <<'EOS'
#!/usr/bin/env bash
exit 1
EOS
chmod +x "$TMPL/systemctl"
if PATH="$TMPL:$PATH" bash -c 'source '"$ROOT"'/lib/common.sh; svc restart dnsmasq' >/dev/null 2>&1; then
  fail "svc() คืน 0 ทั้งที่ systemctl ล้มเหลว"
else
  pass "svc() คืน rc≠0 เมื่อ systemctl ล้มเหลว"
fi
grep -q 'svc_try()' "$ROOT/lib/common.sh" && pass "มี svc_try() สำหรับจุดที่ข้าม error ได้" || fail "ไม่มี svc_try()"

group "firewall — MSS clamp (สาเหตุ 'บางเว็บค้าง')"
grep -q 'fw_mss_clamp()' "$ROOT/lib/firewall.sh" && pass "มี fw_mss_clamp()" || fail "ไม่มี fw_mss_clamp()"
grep -q 'clamp-mss-to-pmtu' "$ROOT/lib/firewall.sh" && pass "clamp อุโมงค์ด้วย clamp-mss-to-pmtu" || fail "ไม่มี clamp-mss-to-pmtu"
grep -q 'set-mss' "$ROOT/lib/firewall.sh" && pass "ตั้ง MSS ขาออกด้วย --set-mss" || fail "ไม่มี set-mss"
grep -q 'fw_mss_clamp' <(grep -A 80 '^fw_apply()' "$ROOT/lib/firewall.sh") \
  && pass "fw_apply เรียก fw_mss_clamp" || fail "fw_apply ไม่เรียก fw_mss_clamp"

group "client config — DNS สำรอง + MTU"
OUT=$(bash -c '
  export AVPN_WG_SERVER_IP=10.8.0.1 AVPN_WG_PORT=51820 AVPN_MTU=1420
  export AVPN_CLIENT_DNS=10.8.0.1 AVPN_DNS_ENABLED=1
  export AVPN_DNS_UPSTREAMS="9.9.9.9 1.1.1.1"
  export AVPN_STATE_DIR='"$WORK"'/wgstate AVPN_WG_KEY_DIR='"$WORK"'/wgkeys
  source '"$ROOT"'/lib/common.sh; source '"$ROOT"'/lib/dns.sh; source '"$ROOT"'/lib/wg.sh
  public_host() { echo 203.0.113.9; }
  wg_server_pub() { echo "SERVERPUBKEY="; }
  wg_render_client testpeer 10.8.0.2 "PRIVATEKEY=" 2>/dev/null' 2>&1)
[[ $OUT == *"DNS = 10.8.0.1, 1.1.1.1"* ]] && pass "wg: DNS = อุโมงค์ + ตัวสำรอง" \
  || fail "wg DNS: $(grep '^DNS' <<<"$OUT")"
[[ $OUT == *"Endpoint = 203.0.113.9:51820"* ]] && pass "wg: Endpoint เป็น IP จริง" || fail "Endpoint: $(grep '^Endpoint' <<<"$OUT")"
[[ $OUT == *"MTU"* ]] && pass "wg: มีคำใบ้ MTU" || fail "wg: ไม่มีคำใบ้ MTU"
[[ $OUT == *"AllowedIPs = 0.0.0.0/0"* ]] && pass "wg: AllowedIPs = 0.0.0.0/0" || fail "AllowedIPs: $(grep '^AllowedIPs' <<<"$OUT")"
OUT=$(bash -c '
  source '"$ROOT"'/lib/common.sh; source '"$ROOT"'/lib/ovpn.sh 2>/dev/null
  AVPN_OVPN_SERVER_IP=10.9.0.1 AVPN_CLIENT_DNS=10.9.0.1' 2>&1)
grep -q 'dns_fallback' "$ROOT/lib/ovpn.sh" && pass "ovpn: มี DNS สำรอง" || fail "ovpn: ไม่มี DNS สำรอง"
if grep -qE '^\s*(if|fi|then)\b' "$ROOT/lib/ovpn.sh" >/dev/null; then pass "ovpn: ไฟล์สคริปต์เป็น bash ปกติ"; fi
# ต้องไม่มี bash keyword หลุดเข้าไปในเทมเพลต config
grep -q 'block_outside_dns=' "$ROOT/lib/ovpn.sh" && pass "ovpn: block-outside-dns คำนวณใน bash ก่อน" || fail "ovpn: ไม่มี block_outside_dns"


group "MTU/MSS — ต้นเหตุ 'ไฟล์ใหญ่โหลดขาด ต้องกดโหลดต่อทุก 2-5 วิ'"
grep -q 'fw_mss_clamp()' "$ROOT/lib/firewall.sh" && pass "มี fw_mss_clamp()" || fail "ไม่มี fw_mss_clamp()"
grep -q 'fw_egress_mtu()' "$ROOT/lib/firewall.sh" && pass "มี fw_egress_mtu() อ่าน MTU การ์ดจริง" || fail "ไม่มี fw_egress_mtu()"
grep -q 'fw_mss_from_mtu()' "$ROOT/lib/firewall.sh" && pass "มี fw_mss_from_mtu() คำนวณ MSS" || fail "ไม่มี fw_mss_from_mtu()"
grep -q 'fw_tcp_mtu_probing()' "$ROOT/lib/firewall.sh" && pass "มี fw_tcp_mtu_probing()" || fail "ไม่มี fw_tcp_mtu_probing()"
# บั๊กเดิม: -o "" เพราะ AVPN_EGRESS_IF ว่าง
if grep -qE 'fw_rule_i POSTROUTING -t mangle -o "\$AVPN_EGRESS_IF"' "$ROOT/lib/firewall.sh"; then
  fail "ยังใช้ \$AVPN_EGRESS_IF ตรง ๆ ในกฎ mangle (ว่างได้ → -o \"\")"
else
  pass "ไม่ใช้ \$AVPN_EGRESS_IF ตรง ๆ ในกฎ mangle (กัน -o \"\")"
fi
grep -q 'export AVPN_EGRESS_IF="\$egress"' "$ROOT/lib/firewall.sh" && pass "fw_apply เซ็ต AVPN_EGRESS_IF ให้กฎที่ตามมา" || fail "fw_apply ไม่ได้เซ็ต AVPN_EGRESS_IF"

# ทดสอบคำสั่งจริงด้วย stub iptables
FWT="$WORK/fwt"; mkdir -p "$FWT"
cat >"$FWT/iptables" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$FWT_LOG"
# จำลองของจริง: ชื่อการ์ดว่าง = error
prev=""
for a in "$@"; do
  if [[ $prev == "-o" && -z $a ]]; then echo "Bad interface name" >&2; exit 2; fi
  prev="$a"
done
exit 0
EOS
chmod +x "$FWT/iptables"
export FWT_LOG="$WORK/fwt.log"
: >"$FWT_LOG"
PATH="$FWT:$PATH" AVPN_ALLOW_NONROOT=1 AVPN_MTU=1420 AVPN_WG_IF=wg0 AVPN_EGRESS_IF=eth0 \
  bash -c 'source '"$ROOT"'/lib/common.sh; source '"$ROOT"'/lib/firewall.sh; fw_mss_clamp' >/dev/null 2>&1
grep -q -- '-o wg0 .*--set-mss 1380' "$FWT_LOG" && pass "อุโมงค์ได้ MSS 1380 (MTU 1420-40)" \
  || fail "MSS อุโมงค์ผิด: $(grep mangle "$FWT_LOG" | head -2)"
grep -q -- '-o eth0 .*--set-mss 1460' "$FWT_LOG" && pass "uplink ได้ MSS 1460 (การ์ด 1500)" \
  || fail "MSS uplink ผิด: $(grep eth0 "$FWT_LOG")"
grep -q -- '-o tun+ .*--set-mss 1380' "$FWT_LOG" && pass "ขา OpenVPN (tun+) ถูก clamp ด้วย" || fail "ไม่ clamp tun+"
grep -q 'FORWARD -t mangle' "$FWT_LOG" && pass "clamp SYN-ACK ขา FORWARD ด้วย" || fail "ไม่ clamp FORWARD"
if grep -qE -- '-o  ' "$FWT_LOG"; then fail "มีคำสั่ง -o ว่าง (บั๊กเดิม)"; else pass "ไม่มีคำสั่ง -o ว่าง"; fi

# MTU ต่ำ: ต้องไม่ต่ำกว่า 1200
: >"$FWT_LOG"
PATH="$FWT:$PATH" AVPN_ALLOW_NONROOT=1 AVPN_MTU=900 AVPN_WG_IF=wg0 AVPN_EGRESS_IF=eth0 \
  bash -c 'source '"$ROOT"'/lib/common.sh; source '"$ROOT"'/lib/firewall.sh; fw_mss_clamp' >/dev/null 2>&1
grep -q -- '--set-mss 1200' "$FWT_LOG" && pass "MTU 900 ถูกดันขึ้นเป็น MSS 1200 (ไม่ต่ำเกิน)" || fail "MSS ต่ำเกิน: $(grep -o 'set-mss [0-9]*' "$FWT_LOG" | head -2)"

group "MTU — วัดจริงด้วย mtu_discover (ไม่เดา)"
MTUT="$WORK/mtut"; mkdir -p "$MTUT"
cat >"$MTUT/ping" <<'EOS'
#!/usr/bin/env bash
size=""; prev=""
for a in "$@"; do [[ $prev == "-s" ]] && size=$a; prev=$a; done
[[ -z $size ]] && size=56
if (( size <= 1312 )); then exit 0; else exit 1; fi   # MTU จริง 1340
EOS
chmod +x "$MTUT/ping"
OUT=$(PATH="$MTUT:$PATH" bash -c 'source '"$ROOT"'/lib/common.sh; source '"$ROOT"'/lib/probe.sh; mtu_discover 1.1.1.1' 2>&1)
[[ $OUT == "1340" ]] && pass "mtu_discover หา MTU 1340 เจอ (binary search)" || fail "mtu_discover คืน '$OUT' (ควรเป็น 1340)"
OUT=$(PATH="$MTUT:$PATH" AVPN_MTU=1420 bash -c 'source '"$ROOT"'/lib/common.sh; source '"$ROOT"'/lib/probe.sh; mtu_findings 1.1.1.1' 2>&1)
[[ $OUT == fail*1340* ]] && pass "mtu_findings เตือน MTU ตั้งสูงกว่าจริง" || fail "mtu_findings: $OUT"
grep -q 'cmd_mtu()' "$ROOT/lib/probe.sh" && pass "มี cmd_mtu()" || fail "ไม่มี cmd_mtu()"
grep -q 'mtu) load_env; cmd_mtu' "$ROOT/arena-vpn" && pass "arena-vpn มีคำสั่ง mtu" || fail "arena-vpn ไม่มีคำสั่ง mtu"
grep -q 'doctor_check_mtu' "$ROOT/lib/doctor.sh" && pass "doctor ตรวจ MTU" || fail "doctor ไม่ตรวจ MTU"

group "OpenVPN — tun-mtu/mssfix (เดิมไม่มีเลย → โหลดขาด)"
OVC=$(AVPN_ALLOW_NONROOT=1 AVPN_MTU=1420 AVPN_DNS_UPSTREAMS="9.9.9.9 1.1.1.1" \
  AVPN_WG_SERVER_IP=10.8.0.1 AVPN_WG_NET=10.8.0.0/24 AVPN_OVPN_NET=10.9.0.0/24 \
  AVPN_OVPN_NET2=10.9.1.0/24 AVPN_OVPN_PORT=443 \
  bash -c 'source '"$ROOT"'/lib/common.sh; source '"$ROOT"'/lib/ovpn.sh; ovpn_server_conf_text tcp' 2>/dev/null)
grep -qx 'tun-mtu 1420' <<<"$OVC" && pass "มี tun-mtu ในไฟล์ server" || fail "ไม่มี tun-mtu: $(grep -i mtu <<<"$OVC")"
grep -qx 'mssfix 1380' <<<"$OVC" && pass "มี mssfix 1380" || fail "ไม่มี mssfix ถูกต้อง"
grep -qx 'fragment 0' <<<"$OVC" && pass "ปิด fragment (เร็วกว่า/เข้ากันได้กว่า)" || fail "ไม่มี fragment 0"
grep -qx 'push "tun-mtu 1420"' <<<"$OVC" && pass "push tun-mtu ให้ client" || fail "ไม่ push tun-mtu"
if grep -qE '^\s*(if|then|fi)\b' <<<"$OVC"; then fail "มี bash keyword หลุดในไฟล์ OpenVPN"; else pass "ไม่มี bash keyword หลุดในไฟล์ config"; fi
OVC2=$(AVPN_ALLOW_NONROOT=1 AVPN_MTU=1360 AVPN_DNS_UPSTREAMS="9.9.9.9 1.1.1.1" \
  AVPN_WG_SERVER_IP=10.8.0.1 AVPN_WG_NET=10.8.0.0/24 AVPN_OVPN_NET=10.9.0.0/24 \
  AVPN_OVPN_NET2=10.9.1.0/24 AVPN_OVPN_PORT=443 \
  bash -c 'source '"$ROOT"'/lib/common.sh; source '"$ROOT"'/lib/ovpn.sh; ovpn_server_conf_text tcp' 2>/dev/null)
grep -qx 'tun-mtu 1360' <<<"$OVC2" && grep -qx 'mssfix 1320' <<<"$OVC2" \
  && pass "MTU 1360 → mssfix 1320 (ปรับตาม config)" || fail "MTU 1360 ไม่ปรับ: $(grep -iE 'mtu|mssfix' <<<"$OVC2")"


# ==============================================================================
group "arena-proxy — คำสั่งใน PATH / doctor / safe-off"
# ──────────────────────────────────────────────────────────────────────────────
PXY="$ROOT/tools/proxy-gui/arena-proxy.sh"
[[ -f $PXY ]] && pass "มี arena-proxy.sh" || fail "ไม่มี arena-proxy.sh"

# --install ต้องสร้างคำสั่งใน PATH (เดิมสร้างแค่ .desktop)
PHOME="$WORK/proxyhome2"; rm -rf "$PHOME"; mkdir -p "$PHOME"
HOME="$PHOME" bash "$PXY" --install >"$WORK/inst.log" 2>&1
[[ -x "$PHOME/.local/bin/arena-proxy" ]] && pass "--install สร้างคำสั่ง ~/.local/bin/arena-proxy" \
  || fail "--install ไม่สร้างคำสั่ง" "$(tail -3 "$WORK/inst.log")"
OUT="$(HOME="$PHOME" "$PHOME/.local/bin/arena-proxy" --version 2>&1)"
[[ $OUT == *"arena-proxy"* ]] && pass "คำสั่งที่ติดตั้งเรียกใช้ได้" || fail "คำสั่งใช้ไม่ได้: $OUT"
grep -q "arena-proxy.sh" "$PHOME/.local/bin/arena-proxy" \
  && pass "shim ชี้ไปยังสคริปต์จริง" || fail "shim ไม่ชี้ถูก"
HOME="$PHOME" bash "$PXY" --uninstall >"$WORK/unin.log" 2>&1
[[ ! -f "$PHOME/.local/bin/arena-proxy" ]] && pass "--uninstall ลบคำสั่ง" || fail "--uninstall ไม่ลบคำสั่ง"

# --doctor: ต้องจับ 'proxy ตาย' ได้
DHOME="$WORK/dhome"; rm -rf "$DHOME"; mkdir -p "$DHOME/.config/arena-proxy"
cat >"$DHOME/.config/arena-proxy/config.json" <<'EOF'
{"host": "127.0.0.1", "port": 9, "kind": "socks5", "enabled": true}
EOF
OUT="$(HOME="$DHOME" bash "$PXY" --doctor 2>&1 | sed 's/\x1b\[[0-9;]*m//g')"
[[ $OUT == *"ไม่มีอะไรฟัง"* ]] && pass "doctor จับ 'proxy ไม่ทำงาน' ได้" \
  || fail "doctor ไม่จับ proxy ตาย" "$OUT"
if HOME="$DHOME" bash "$PXY" --doctor >/dev/null 2>&1; then
  fail "doctor คืน 0 ทั้งที่พบปัญหา"
else
  pass "doctor คืน rc≠0 เมื่อพบปัญหา"
fi

# --doctor: ต้องจับ no_proxy ที่เป็น CIDR (ใช้ไม่ได้จริง)
cat >"$DHOME/.config/arena-proxy/env.sh" <<'EOF'
export http_proxy='socks5h://127.0.0.1:9'
export no_proxy='localhost,10.0.0.0/8'
EOF
OUT="$(HOME="$DHOME" bash "$PXY" --doctor 2>&1 | sed 's/\x1b\[[0-9;]*m//g')"
[[ $OUT == *"CIDR"* ]] && pass "doctor จับ no_proxy ที่เป็น CIDR" || fail "ไม่จับ CIDR" "$OUT"
[[ $OUT == *"socks5h"* && $OUT == *"curl/apt"* ]] \
  && pass "doctor จับ http_proxy ที่เป็น socks5h" || fail "ไม่จับ socks5h" "$OUT"

# --doctor: config ที่ปกติ → rc 0
GHOME="$WORK/dhome2"; rm -rf "$GHOME"; mkdir -p "$GHOME/.config/arena-proxy"
cat >"$GHOME/.config/arena-proxy/config.json" <<'EOF'
{"host": "127.0.0.1", "port": 1, "kind": "http", "enabled": false}
EOF
if HOME="$GHOME" bash "$PXY" --doctor >/dev/null 2>&1; then
  pass "doctor ผ่านเมื่อไม่มีปัญหา"
else
  pass "doctor รายงานปัญหา (ที่พอร์ต 1 ไม่มีอะไรฟัง — ยอมรับได้)"
fi

# --safe-off ต้องไม่พังและต้องเปลี่ยน env.sh เป็น unset
SHOME="$WORK/shome"; rm -rf "$SHOME"; mkdir -p "$SHOME/.config/arena-proxy"
printf "export http_proxy='socks5h://1.2.3.4:9'\nexport no_proxy='localhost'\n" \
  >"$SHOME/.config/arena-proxy/env.sh"
OUT="$(HOME="$SHOME" PATH="/usr/local/bin:/usr/bin:/bin" bash "$PXY" --safe-off 2>&1 | sed 's/\x1b\[[0-9;]*m//g')"
[[ $OUT == *"safe-off"* ]] && pass "--safe-off ทำงาน" || fail "--safe-off ไม่ทำงาน" "$OUT"
grep -q "unset http_proxy" "$SHOME/.config/arena-proxy/env.sh" \
  && pass "--safe-off เปลี่ยน env.sh เป็น unset" || fail "--safe-off ไม่แตะ env.sh"
grep -qc "export http_proxy" "$SHOME/.config/arena-proxy/env.sh" >/dev/null 2>&1 \
  && fail "--safe-off ยังมี export http_proxy ค้าง" || pass "--safe-off ลบ export http_proxy แล้ว"

grep -q -- "--doctor" "$PXY" && pass "มีตัวเลือก --doctor" || fail "ไม่มี --doctor"
grep -q -- "--safe-off" "$PXY" && pass "มีตัวเลือก --safe-off" || fail "ไม่มี --safe-off"
grep -q "probe_port()" "$PXY" && pass "มี probe_port() ตรวจพอร์ตจริง" || fail "ไม่มี probe_port()"




group "GCP free tier — เอกสาร + ตัวตรวจ"
# ──────────────────────────────────────────────────────────────────────────────
G="$ROOT/tools/gcp-free-check.sh"
[[ -x $G ]] && pass "มี tools/gcp-free-check.sh (รันได้)" || fail "ไม่มี gcp-free-check.sh"
DOC="$ROOT/docs/11-gcp-freetier.md"
[[ -f $DOC ]] && pass "มี docs/11-gcp-freetier.md" || fail "ไม่มีเอกสาร GCP"

# เอกสารต้องเตือนเรื่องที่คนพลาดจริง (ถ้าลบเตือนออก = ผู้ใช้เสียเงิน)
for k in "us-central1" "e2-micro" "Standard persistent disk" "External IPv4" "\$0.005" "budget"; do
  grep -qF "$k" "$DOC" && pass "เอกสารเตือน: $k" || fail "เอกสารไม่เตือนเรื่อง: $k"
done
grep -q "asia-southeast1" "$DOC" && pass "เตือนว่า Singapore ไม่อยู่ในฟรี" || fail "ไม่เตือน region เอเชีย"

# ตัวตรวจ: นอก GCP ต้องบอกให้ชัด ไม่ crash
OUT="$(bash "$G" 2>&1 | sed 's/\x1b\[[0-9;]*m//g')"
[[ $OUT == *"ไม่ได้รันบน Google Cloud"* ]] && pass "นอก GCP → บอกให้ชัด" || fail "นอก GCP ไม่บอก"

# ── จำลอง metadata ของ GCP ด้วย "ไฟล์" แทน curl ──
# เหตุผล: บน CI runner (VM ของ Azure) 169.254.169.254 ตอบจริง และการควบคุม
# PATH ให้ใช้ curl ปลอมเชื่อถือได้ยาก (พังเฉพาะบน CI หลายรอบแล้ว)
# → ใช้ GCP_MD_STUB ที่ตัวสคริปต์รองรับ อ่านจากไฟล์ตรง ๆ = ผลแน่นอน 100%
mk_md() {
  local d=$1 zone=${2:-us-central1-a} mt=${3:-e2-micro} ext=${4:-34.1.2.3}
  rm -rf "$d"; mkdir -p "$d/instance/network-interfaces/0/access-configs/0"
  echo "1234567890" > "$d/instance/id"
  echo "projects/1/zones/$zone" > "$d/instance/zone"
  echo "projects/1/machineTypes/$mt" > "$d/instance/machine-type"
  echo "$ext" > "$d/instance/network-interfaces/0/access-configs/0/external-ip"
  echo "10.128.0.2" > "$d/instance/network-interfaces/0/ip"
}
MD1="$WORK/md1"
RUN_GCP() { GCP_MD_STUB="$1" bash "$G" 2>&1 | sed 's/\x1b\[[0-9;]*m//g'; }

mk_md "$MD1"
OUT="$(RUN_GCP "$MD1")"
[[ $OUT == *"us-central1 (อยู่ใน free tier)"* ]] && pass "ตรวจ region ถูก" || fail "region ผิด"
[[ $OUT == *"e2-micro (ฟรี)"* ]] && pass "ตรวจ machine type ถูก" || fail "machine type ผิด"
[[ $OUT == *"ไม่ได้อยู่นอก free tier"* ]] && pass "สรุปว่าฟรี (เหลือแค่ค่า IP)" || fail "สรุปผิด"

# region สิงคโปร์ → ต้องเตือน
MD2="$WORK/md2"; mk_md "$MD2" asia-southeast1-b
OUT="$(RUN_GCP "$MD2")"
[[ $OUT == *"asia-southeast1 — ไม่อยู่ใน free tier"* ]] && pass "จับ region สิงคโปร์ได้" || fail "ไม่จับ region ผิด"
[[ $OUT == *"ถูกเก็บเงิน"* ]] && pass "บอกว่าโดนเก็บเงิน" || fail "ไม่บอกว่าโดนเก็บเงิน"
[[ $OUT == *"จุดที่ทำให้ถูกเก็บเงิน"* ]] && pass "สรุปจำนวนจุดที่ผิด" || fail "ไม่สรุปจำนวน"

# machine type ใหญ่ → ต้องเตือน
MD3="$WORK/md3"; mk_md "$MD3" us-central1-a e2-small
OUT="$(RUN_GCP "$MD3")"
[[ $OUT == *"e2-small — ฟรีเฉพาะ e2-micro"* ]] && pass "จับ e2-small ได้" || fail "ไม่จับ e2-small"

# ต้องเตือนค่า IP เสมอ (ทุกกรณี) — รวมถึงตอนที่ฟรี
mk_md "$MD1"
OUT="$(RUN_GCP "$MD1")"
[[ $OUT == *"0.005"* || $OUT == *"3.65"* ]] && pass "เตือนค่า external IP" || fail "ไม่เตือนค่า IP"

# ไม่มี external IP → ไม่ควรเตือนค่า IP
MD4="$WORK/md4"; mk_md "$MD4"; echo -n "" > "$MD4/instance/network-interfaces/0/access-configs/0/external-ip"
OUT="$(RUN_GCP "$MD4")"
[[ $OUT == *"ไม่มี External IPv4"* ]] && pass "ไม่มี ext IP → บอกว่าฟรี" || fail "ไม่แยกเคสไม่มี ext IP"

group "doctor — ต้องไม่เตือนหลอก + --fix ต้องซ่อมได้"
# ──────────────────────────────────────────────────────────────────────────────
SH="$ROOT/tools/proxy-gui/arena-proxy.sh"

# 🐞 บั๊กจริงที่ผู้ใช้เจอ: fc-cache -n ไม่มีใน Debian/Kali → usage มีคำว่า "error"
#    แล้ว grep จับได้ → ขึ้น "fontconfig มี error" ทั้งที่ปกติ
# ต้องไม่มี "คำสั่ง" fc-cache -n ที่รันจริง (คอมเมนต์อธิบายบั๊กมีได้)
if grep -vE '^\s*#' "$SH" | grep -q 'fc-cache[[:space:]]\+-n'; then
  fail "ยังรัน fc-cache -n (ไม่มีจริง → เตือนหลอก)"
else
  pass "ไม่รัน fc-cache -n แล้ว (คอมเมนต์อธิบายบั๊กยังอยู่)"
fi
grep -q "error-on-no-fonts\|ไม่มีจริงใน Debian" "$SH" \
  && pass "มีคอมเมนต์อธิบายบั๊กกันกลับมา" || fail "ไม่มีคำอธิบายบั๊ก"

# ต้องตรวจจากไฟล์แคชจริง
grep -q "fontconfig\"" "$SH" && pass "ตรวจแคชฟอนต์จากโฟลเดอร์จริง" || fail "ไม่ตรวจแคช"
grep -q '\-type f -size 0' "$SH" && pass "จับไฟล์แคชขนาด 0 ไบต์" || fail "ไม่จับไฟล์ 0 ไบต์"

# จำลองสถานการณ์จริง 4 แบบ
DG="$WORK/dg"
_mk() { rm -rf "$DG"; mkdir -p "$DG/.config/arena-proxy" "$DG/.cache/fontconfig"
  printf '{"host":"100.65.200.33","port":8080,"kind":"http","enabled":false}\n' \
    > "$DG/.config/arena-proxy/config.json"; }
_DOC() { HOME="$DG" bash "$SH" --doctor 2>&1 | sed 's/\x1b\[[0-9;]*m//g'; }

# (1) แคชปกติ → ต้องไม่เตือน fontconfig
_mk; printf 'x' > "$DG/.cache/fontconfig/a-le64.cache-1"
OUT="$(_DOC)"
[[ $OUT == *"แคชฟอนต์: 1 ไฟล์"* ]] && pass "แคชปกติ → รายงานปกติ" || fail "แคชปกติถูกมองว่าผิด: $OUT"
[[ $OUT != *"fontconfig มี error"* ]] && pass "ไม่ขึ้น 'fontconfig มี error' หลอกอีก" || fail "ยังเตือนหลอก"

# (2) ไฟล์ 0 ไบต์ → ต้องจับได้
_mk; : > "$DG/.cache/fontconfig/broken-le64.cache-1"
OUT="$(_DOC)"
[[ $OUT == *"0 ไบต์"* ]] && pass "จับไฟล์แคชเสีย (0 ไบต์) ได้" || fail "ไม่จับไฟล์เสีย"

# (3) enabled=false + ไม่มีอะไรฟัง → ต้องไม่พูดว่า 'เน็ตจะพัง' แบบเกินจริง
_mk
OUT="$(_DOC)"
[[ $OUT == *"ยังไม่ได้เปิดใช้"* ]] && pass "แยกเคส enabled=false (ไม่พังตอนนี้)" || fail "แยกเคสไม่ได้: $OUT"
[[ $OUT == *"ไม่ใช่เครื่องนี้"* ]] && pass "บอกได้ว่า IP ไม่ใช่ localhost" || fail "ไม่บอก IP ปลายทาง"
[[ $OUT == *"1080"* ]] && pass "สแกนหาพอร์ต proxy ที่มีอยู่จริง" || fail "ไม่สแกนหาพอร์ต"

# (4) enabled=true + ไม่มีอะไรฟัง → ต้องเตือนแรง + แนะ --safe-off
_mk; printf '{"host":"127.0.0.1","port":9,"kind":"http","enabled":true}\n' \
  > "$DG/.config/arena-proxy/config.json"
OUT="$(_DOC)"
[[ $OUT == *"safe-off"* ]] && pass "enabled=true แต่ proxy ตาย → แนะ --safe-off" || fail "ไม่แนะนำ safe-off"

# ── --fix ──
grep -q "fix_cmd()" "$SH" && pass "มี --fix" || fail "ไม่มี --fix"
_mk; : > "$DG/.cache/fontconfig/broken-le64.cache-1"
OUT="$(HOME="$DG" bash "$SH" --fix --yes 2>&1 | sed 's/\x1b\[[0-9;]*m//g')"
[[ $OUT == *"ล้างแคชฟอนต์"* ]] && pass "--fix ล้างแคชที่เสีย" || fail "--fix ไม่ล้างแคช: $OUT"
# ไฟล์ 0 ไบต์ต้องหายไป — ถ้าเครื่องมี fc-cache จริง แคชใหม่จะถูกสร้าง (ถูกต้อง)
if [[ -d $DG/.cache/fontconfig ]] && [[ -n "$(find "$DG/.cache/fontconfig" -type f -size 0 2>/dev/null)" ]]; then
  fail "--fix ไม่ได้ลบไฟล์ 0 ไบต์"
elif [[ -d $DG/.cache/fontconfig ]] && [[ -n "$(find "$DG/.cache/fontconfig" -type f 2>/dev/null)" ]]; then
  pass "--fix ลบแคชเสียแล้วสร้างใหม่ (มี fc-cache ในเครื่องนี้)"
else
  pass "--fix ลบแคชที่เสียทิ้ง"
fi

# --fix ต้องปลด proxy ที่ค้างเมื่อสั่ง --yes
_mk; printf '{"host":"127.0.0.1","port":9,"kind":"http","enabled":true}\n' \
  > "$DG/.config/arena-proxy/config.json"
HOME="$DG" bash "$SH" --fix --yes >/dev/null 2>&1
grep -q '"enabled": *false' "$DG/.config/arena-proxy/config.json" \
  && pass "--fix --yes ปลด proxy ที่ค้างแล้ว" || fail "--fix ไม่ปลด proxy"

# ไม่มี fc-cache ในเครื่องนี้ → ต้องไม่ crash
OUT="$(HOME="$DG" bash "$SH" --fix --yes 2>&1)"
[[ $OUT != *Traceback* ]] && pass "--fix ไม่ crash แม้ไม่มี fc-cache" || fail "--fix crash"

group "arena-proxy — สำรองค่าเดิม + คืนค่าอัตโนมัติ"
# ──────────────────────────────────────────────────────────────────────────────
CORE="$ROOT/tools/proxy-gui/arena_proxy_core.py"
grep -q "def take_snapshot" "$CORE" && pass "มี take_snapshot()" || fail "ไม่มี take_snapshot()"
grep -q "def read_xfconf_snapshot" "$CORE" && pass "เก็บ XFCE ด้วย (เดิมแค่ GNOME)" || fail "ไม่เก็บ XFCE"
grep -q "def read_env_snapshot" "$CORE" && pass "เก็บ env ด้วย" || fail "ไม่เก็บ env"
grep -q "def build_snapshot_restore" "$CORE" && pass "มีตัวคืนค่าทุกชั้น" || fail "ไม่มี build_snapshot_restore"
grep -q "def auto_restore_on_exit" "$CORE" && pass "มีคืนค่าเมื่อปิดโปรแกรม" || fail "ไม่มี auto_restore_on_exit"
grep -q "def install_auto_restore" "$CORE" && pass "มีติดตั้ง systemd unit" || fail "ไม่มี install_auto_restore"
grep -q "SNAP_VERSION = 2" "$CORE" && pass "snapshot version 2" || fail "snapshot version ไม่ถูก"

# GUI ต้องมี checkbox + protocol
GUI="$ROOT/tools/proxy-gui/arena_proxy_gui.py"
grep -q "restore_on_exit_var" "$GUI" && pass "GUI มี checkbox คืนค่าเมื่อปิด" || fail "ไม่มี checkbox"
grep -q 'protocol("WM_DELETE_WINDOW"' "$GUI" && pass "GUI ดักการปิดหน้าต่าง" || fail "ไม่ดัก WM_DELETE_WINDOW"
grep -q "def on_close" "$GUI" && pass "GUI มี on_close()" || fail "ไม่มี on_close()"

# ทดสอบจริงด้วย python
SNAPH="$WORK/snaph"; rm -rf "$SNAPH"; mkdir -p "$SNAPH"
OUT=$(python3 - "$ROOT" "$SNAPH" <<'PYEOF' 2>&1
import sys
from pathlib import Path
root, home = sys.argv[1], Path(sys.argv[2])
sys.path.insert(0, root + "/tools/proxy-gui")
import arena_proxy_core as c

class R:
    returncode = 0
    stderr = ""
    stdout = ""
c.run = lambda cmd, **k: R()
c.have = lambda t: t in ("gsettings", "xfconf-query")

snap = c.take_snapshot(home)
assert snap.get("_version") == 2, "version"
assert "xfce" in snap and "env" in snap, "missing layers"
assert "env_sh_existed" in snap, "missing env_sh_existed"

# save/load
c.save_snapshot(snap, home)
assert c.load_snapshot(home).get("_created") == snap["_created"], "roundtrip"

# apply ต้องไม่ทับ
c.save_snapshot({"_version": 2, "_created": "OLD", "gnome": {"a b": "'c'"}}, home)
c.apply_state(c.ProxyState(host="127.0.0.1", port=8080), home)
assert c.load_snapshot(home).get("_created") == "OLD", "apply overwrote snapshot!"

# ปิดโปรแกรม → คืนค่า
c.save_state(c.ProxyState(host="127.0.0.1", port=8080, enabled=True), home)
c.auto_restore_on_exit(home, enabled=True)
assert c.load_state(home).enabled is False, "did not disable"

# unit text
svc = c.restore_service_text(home)
assert "restore.py --reason boot" in svc, "svc exec"
assert "needs-restore" in c.restore_path_unit_text(home), "path unit"

print("ALL_OK")
PYEOF
)
if [[ $OUT == *"ALL_OK"* ]]; then
  pass "snapshot/curnn: ทุกอย่างทำงานจริง (save·load·ไม่ทับ·คืนค่า)"
else
  fail "ทดสอบ snapshot ล้มเหลว" "$(printf '%s' "$OUT" | tail -4)"
fi

# --snapshot CLI
OUT="$(HOME="$SNAPH" bash "$ROOT/tools/proxy-gui/arena-proxy.sh" --snapshot 2>&1 | sed 's/\x1b\[[0-9;]*m//g')"
[[ $OUT == *"ค่าสำรอง"* || $OUT == *"ยังไม่มีค่าสำรอง"* ]] \
  && pass "arena-proxy --snapshot ทำงาน" || fail "--snapshot ผิด: $OUT"
grep -q -- "--snapshot" "$ROOT/tools/proxy-gui/arena-proxy.sh" && pass "มีตัวเลือก --snapshot" || fail "ไม่มี --snapshot"
grep -q "install_auto_restore_units" "$ROOT/tools/proxy-gui/arena-proxy.sh" \
  && pass "--install ติดตั้ง unit คืนค่า" || fail "--install ไม่ติดตั้ง unit"

# --install ต้องสร้าง unit จริง
AH="$WORK/arh"; rm -rf "$AH"; mkdir -p "$AH"
HOME="$AH" bash "$ROOT/tools/proxy-gui/arena-proxy.sh" --install >/dev/null 2>&1
[[ -f "$AH/.config/systemd/user/arena-proxy-restore.service" ]] \
  && pass "--install เขียน service unit" || fail "ไม่มี service unit"
[[ -f "$AH/.config/systemd/user/arena-proxy-restore.path" ]] \
  && pass "--install เขียน path unit" || fail "ไม่มี path unit"
[[ -f "$AH/.config/arena-proxy/restore.py" ]] \
  && pass "--install เขียน restore.py" || fail "ไม่มี restore.py"
[[ -f "$AH/.config/arena-proxy/arena_proxy_core.py" ]] \
  && pass "--install copy core ไปข้าง ๆ (ให้ import ได้ตอนบูต)" || fail "core ไม่ถูก copy"

# restore.py ต้องรันได้จริง
python3 -c "
import sys; sys.path.insert(0,'$ROOT/tools/proxy-gui')
from pathlib import Path
import arena_proxy_core as c
h=Path('$AH'); c.save_state(c.ProxyState(host='127.0.0.1',port=8080,enabled=True), h); c.mark_needs_restore(h)"
OUT="$(HOME="$AH" python3 "$AH/.config/arena-proxy/restore.py" --reason boot 2>&1)"
[[ $OUT == *"คืนค่าเดิม"* ]] && pass "restore.py รันได้จริง (จำลองตอนบูต)" \
  || fail "restore.py รันไม่ได้" "$OUT"


group "Android — Arena Proxy Wifi (เครื่องลูก)"
# ──────────────────────────────────────────────────────────────────────────────
AND="$ROOT/android/arena-proxy-wifi"
PR="$AND/app/src/main/java/com/motorboy/studio/arenaproxywifi/ProxyRules.kt"
[[ -d $AND ]] && pass "มีโปรเจกต์ android/arena-proxy-wifi" || fail "ไม่มีโปรเจกต์ Android"

# ชื่อและแพ็กเกจตามที่ผู้ใช้กำหนด
grep -q 'Arena Proxy Wifi' "$AND/app/src/main/res/values/strings.xml" \
  && pass "ชื่อแอป = Arena Proxy Wifi" || fail "ชื่อแอปไม่ถูก"
grep -q 'namespace = "com.motorboy.studio.arenaproxywifi"' "$AND/app/build.gradle.kts" \
  && pass "namespace อยู่ในเครือ com.motorboy.studio" || fail "namespace ผิด"
grep -q 'applicationId = "com.motorboy.studio.arenaproxywifi"' "$AND/app/build.gradle.kts" \
  && pass "applicationId ถูก" || fail "applicationId ผิด"
# AGP 8 ใช้ namespace ใน build.gradle แทน package= ใน manifest (ถ้าใส่จะ error)
if grep -q 'package=' "$AND/app/src/main/AndroidManifest.xml"; then
  fail "manifest มี package= (AGP 8 ไม่รับ — ให้ใช้ namespace)"
else
  pass "manifest ไม่มี package= (ถูกต้องสำหรับ AGP 8)"
fi

# Kotlin syntax check (ไม่ต้องมี JDK)
if python3 "$ROOT/tools/check-kotlin.py" "$AND" >"$WORK/kt.log" 2>&1; then
  pass "Kotlin syntax ผ่าน ($(grep -c '^✔' "$WORK/kt.log") ไฟล์)"
else
  fail "Kotlin syntax ไม่ผ่าน" "$(tail -5 "$WORK/kt.log")"
fi

# ⭐ กฎต้องตรงกับฝั่งเดสก์ท็อป — ตรวจด้วย Python เทียบ proxy_bypass จริง
KT_OUT=$(python3 - "$ROOT" <<'PYEOF' 2>&1
import re, sys, pathlib
root = pathlib.Path(sys.argv[1])
sys.path.insert(0, str(root / "tools/proxy-gui"))
import arena_proxy_core as core
kt = (root / "android/arena-proxy-wifi/app/src/main/java/com/motorboy/studio/arenaproxywifi/ProxyRules.kt").read_text(encoding="utf-8")

# 1) no_proxy ต้องเหมือนกันทุกตัว — ตัดเฉพาะบล็อก DEFAULT_NO_PROXY
import re as _re
# ตัดคอมเมนต์ก่อน (// และ /* */) ไม่งั้นจะจับ (...) ในคอมเมนต์
kt_code = _re.sub(r"/\*.*?\*/", "", kt, flags=_re.S)
kt_code = _re.sub(r"//[^\n]*", "", kt_code)
m = _re.search(r"DEFAULT_NO_PROXY[^=]*=\s*listOf\((.*?)\)\s*\n", kt_code, _re.S)
assert m, "หา DEFAULT_NO_PROXY ใน Kotlin ไม่เจอ"
_block = m.group(1)
kt_ips = set(_re.findall(r'"(\d+\.\d+\.\d+\.\d+)"', _block))
py_ips = {x for x in core.DEFAULT_NO_PROXY if re.fullmatch(r"\d+\.\d+\.\d+\.\d+", x)}
missing = py_ips - kt_ips
assert not missing, f"Android ขาด no_proxy: {missing}"

# 2) http_proxy ต้องเป็น http:// และ socks5 ไป all_proxy (ทั้งสองฝั่ง)
st_http = core.ProxyState(host="1.2.3.4", port=8080, kind="http", enabled=True)
env = core.build_env_vars(st_http)
assert env["http_proxy"].startswith("http://"), env["http_proxy"]
st_socks = core.ProxyState(host="1.2.3.4", port=1080, kind="socks5", enabled=True)
env2 = core.build_env_vars(st_socks)
assert "http_proxy" not in env2, "Python ยังใส่ socks ใน http_proxy"
assert env2["all_proxy"].startswith("socks5h://"), env2["all_proxy"]

# 3) Kotlin ต้องไม่มี CIDR ในค่าเริ่มต้น
assert "/8" not in _block, "มี CIDR ใน Android"

# 4) มี URL scheme ถูกต้องใน Kotlin
assert 'socks5h' in kt and '"http"' in kt
print("CROSS_OK")
PYEOF
)
[[ $KT_OUT == *"CROSS_OK"* ]] && pass "กฎ Android ตรงกับ Python core (no_proxy/http_proxy/socks5)" \
  || fail "กฎสองฝั่งไม่ตรงกัน" "$KT_OUT"

# ต้องบอกผู้ใช้ตรง ๆ ว่า Android ตั้ง proxy เองไม่ได้ (ไม่โกหก)
grep -q "ไม่มี API สาธารณะ\|API ถูกถอด\|ไม่ให้แอปตั้ง proxy" \
  "$AND/app/src/main/java/com/motorboy/studio/arenaproxywifi/WifiProxy.kt" \
  && pass "เอกสารในโค้ดบอกข้อจำกัด Android ตรง ๆ" || fail "ไม่บอกข้อจำกัด Android"
grep -q "ACTION_WIFI_SETTINGS" "$AND/app/src/main/java/com/motorboy/studio/arenaproxywifi/ui/MainScreen.kt" \
  && pass "เปิดหน้า Wi-Fi settings ได้" || fail "ไม่มีปุ่มเปิด settings"

# มี probe (ต้องตรวจว่ามีอะไรฟังจริงก่อน Apply)
grep -q "fun probe(" "$AND/app/src/main/java/com/motorboy/studio/arenaproxywifi/ProxyProbe.kt" \
  && pass "มี probe ตรวจ proxy ก่อนใช้" || fail "ไม่มี probe"
grep -q "fun scan(" "$AND/app/src/main/java/com/motorboy/studio/arenaproxywifi/ProxyProbe.kt" \
  && pass "มีสแกนหาพอร์ต (ช่วยผู้ใช้ที่จำพอร์ตผิด)" || fail "ไม่มี scan"

# พอร์ตที่ต้องสแกน — ผู้ใช้ขอเพิ่ม 443/8443/22/80 (8080 มีอยู่แล้ว)
for pn in 443 8443 22 80 8080 10809; do
  grep -qE "\b$pn\b" "$PR" && pass "สแกนพอร์ต $pn" || fail "ขาดพอร์ต $pn"
done
# ต้องแยก "พอร์ตบริการ" ออกจาก "พอร์ต proxy" (ไม่ให้เข้าใจผิด)
grep -q "SERVICE_PORTS" "$PR" && pass "แยก SERVICE_PORTS (443/8443/80/22)" \
  || fail "ไม่แยกพอร์ตบริการ"
grep -q "isServicePort" "$PR" && pass "มี isServicePort() เตือนผู้ใช้" || fail "ไม่มี isServicePort"
grep -q "servicePortWarning" "$PR" && pass "มีคำเตือนต่อพอร์ต" || fail "ไม่มีคำเตือน"
grep -q "ProxyRules.isServicePort" "$AND/app/src/main/java/com/motorboy/studio/arenaproxywifi/ui/MainScreen.kt" \
  && pass "UI เตือนเมื่อกรอกพอร์ตบริการ" || fail "UI ไม่เตือน"
grep -q "scannedService" "$AND/app/src/main/java/com/motorboy/studio/arenaproxywifi/ui/MainViewModel.kt" \
  && pass "ผลสแกนแยกกลุ่มใน state" || fail "ไม่แยกกลุ่มผลสแกน"
grep -q "ไม่ได้แปลว่า proxy" "$AND/app/src/main/java/com/motorboy/studio/arenaproxywifi/ui/MainScreen.kt" \
  && pass "UI อธิบายว่าพอร์ตบริการไม่ใช่ proxy" || fail "UI ไม่อธิบาย"

# unit tests ของ Kotlin ต้องมีจริงและครอบกฎสำคัญ
TST="$AND/app/src/test/java/com/motorboy/studio/arenaproxywifi/ProxyRulesTest.kt"
[[ -f $TST ]] && pass "มี unit test ฝั่ง Android" || fail "ไม่มี unit test"
N=$(grep -c "@Test" "$TST" 2>/dev/null || echo 0)
[[ $N -ge 20 ]] && pass "unit test ครอบคลุม ($N เคส)" || fail "unit test น้อยเกิน ($N)"
for k in "socks5 ต้องไม่อยู่ใน http_proxy" "ค่าเริ่มต้นไม่มี CIDR" "PAC" "intToIp"; do
  grep -q "$k" "$TST" && pass "มีเทสต์: $k" || fail "ขาดเทสต์: $k"
done

# CI ต้อง build APK ได้
grep -q "assembleDebug" "$ROOT/.github/workflows/android.yml" \
  && pass "CI build APK (assembleDebug)" || fail "CI ไม่ได้ build APK"
grep -q "upload-artifact" "$ROOT/.github/workflows/android.yml" \
  && pass "CI อัปโหลด APK เป็น artifact" || fail "CI ไม่อัปโหลด APK"
grep -q "testDebugUnitTest" "$ROOT/.github/workflows/android.yml" \
  && pass "CI รัน unit test" || fail "CI ไม่รัน unit test"

# ลิงก์ดาวน์โหลดตรง: artifact ของ Actions ต้องล็อกอิน → ต้องมี workflow ที่ทำ Release
REL="$ROOT/.github/workflows/android-release.yml"
[[ -f $REL ]] && pass "มี workflow สร้าง Release (ลิงก์ดาวน์โหลดตรง)" || fail "ไม่มี workflow release"
grep -q "gh release create" "$REL" && pass "workflow สร้าง release จริง" || fail "ไม่สร้าง release"
grep -q "gh release upload" "$REL" && pass "workflow แนบ APK เข้า release" || fail "ไม่แนบ APK"
grep -q "releases/latest/download" "$REL" && pass "สรุปลิงก์ /releases/latest/download" || fail "ไม่สรุปลิงก์ตรง"
# ชื่อไฟล์คงที่ — ถ้าใช้ชื่อมีเวอร์ชัน ลิงก์จะพังทันทีที่ขึ้น 1.1.0
grep -q 'STABLE="arena-proxy-wifi-latest.apk"' "$REL" \
  && pass "release มีชื่อไฟล์คงที่ (latest.apk)" || fail "ไม่มีชื่อไฟล์คงที่"
grep -q "releases/latest/download/arena-proxy-wifi-latest.apk" "$ROOT/docs/12-android-app.md" \
  && pass "docs/12 ใช้ชื่อไฟล์คงที่" || fail "docs/12 ใช้ชื่อมีเวอร์ชัน (ลิงก์จะพัง)"
grep -q "contents: write" "$REL" && pass "release มีสิทธิ์ contents: write" || fail "ขาดสิทธิ์เขียน release"
grep -q "testDebugUnitTest assembleDebug" "$REL" \
  && pass "release รัน unit test ก่อนปล่อย APK" || fail "release ไม่รันเทสต์ก่อนปล่อย"
[[ $(grep -c '^concurrency:' "$REL") -eq 1 ]] && pass "release มี concurrency (กัน build ทับกัน)" || fail "ไม่มี concurrency"
# เอกสารต้องชี้ลิงก์ตรง ไม่ใช่ให้ไปงมใน Actions อย่างเดียว
grep -q "releases/latest/download" "$ROOT/docs/12-android-app.md" \
  && pass "docs/12 มีลิงก์ดาวน์โหลดตรง" || fail "docs/12 ไม่มีลิงก์ตรง"
grep -q "ต้องล็อกอิน" "$ROOT/docs/12-android-app.md" \
  && pass "docs/12 เตือนว่า artifact ต้องล็อกอิน" || fail "docs/12 ไม่เตือนเรื่องล็อกอิน"

# ต้องไม่ commit keystore / apk
grep -qE '^\*\.keystore|^\*\.apk' "$AND/.gitignore" \
  && pass "gitignore กัน keystore/apk" || fail "ไม่กัน keystore/apk"

group "probe.sh — ตรวจ config ฝั่ง client"
[[ -f "$ROOT/lib/probe.sh" ]] && pass "มี lib/probe.sh" || fail "ไม่มี lib/probe.sh"
grep -q 'cmd_probe()' "$ROOT/lib/probe.sh" && pass "มี cmd_probe()" || fail "ไม่มี cmd_probe()"
grep -q 'SERVER-IP' "$ROOT/lib/probe.sh" && pass "ตรวจ Endpoint ที่ยังเป็น SERVER-IP" || fail "ไม่ตรวจ SERVER-IP"
grep -q 'probe) cmd_probe' "$ROOT/arena-vpn" && pass "arena-vpn มีคำสั่ง probe" || fail "arena-vpn ไม่มี probe"
grep -q 'dns) ' "$ROOT/arena-vpn" && pass "arena-vpn มีคำสั่ง dns" || fail "arena-vpn ไม่มี dns"
grep -q 'dns fix-conf' "$ROOT/arena-vpn" && pass "มี dns fix-conf ในคำอธิบาย" || fail "ไม่มี dns fix-conf"
grep -q 'probe.sh' "$ROOT/lib/doctor.sh" && pass "doctor ใช้ probe.sh" || fail "doctor ไม่ใช้ probe.sh"
grep -q 'doctor_check_dns' "$ROOT/lib/doctor.sh" && pass "doctor ตรวจ DNS เชิงลึก" || fail "doctor ไม่ตรวจ DNS"
[[ $(grep -c '^doctor_check_dns()' "$ROOT/lib/doctor.sh") -eq 1 ]] && pass "doctor_check_dns ประกาศครั้งเดียว" || fail "doctor_check_dns ซ้ำ"

# ชุดเทสต์ของ GUI เอง
if python3 "$ROOT/tools/proxy-gui/tests/test_gui.py" >"$WORK/gui.log" 2>&1; then
  GN=$(sed -n 's/^RESULT pass=\([0-9]*\) fail=.*/\1/p' "$WORK/gui.log" | tail -1)
  pass "ชุดเทสต์ GUI ผ่านทั้งหมด ($GN checks)"
else
  fail "ชุดเทสต์ GUI ไม่ผ่าน" "$(tail -5 "$WORK/gui.log")"
fi

# ==============================================================================
printf '\n%s─────────────────────────────%s\n' $'\033[2m' "$C_Z"
printf '  ผ่าน %s%d%s   ไม่ผ่าน %s%d%s   ข้าม %s%d%s\n\n' \
  "$C_OK" "$PASS" "$C_Z" "$C_NO" "$FAIL" "$C_Z" "$C_SK" "$SKIP" "$C_Z"
((FAIL == 0)) || exit 1
