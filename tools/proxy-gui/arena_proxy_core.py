#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Arena Proxy — core logic (ไม่ผูกกับ GUI)

แยกส่วนที่ "ตัดสินใจ/สร้างคำสั่ง" ออกจากส่วน "วาดหน้าจอ" เพื่อให้เทสต์ได้จริง
บนเครื่องที่ไม่มีจอ (CI) — ทุกคำสั่งภายนอกวิ่งผ่าน run() จุดเดียว
ซึ่ง monkeypatch ได้ในเทสต์

รองรับ 2 เป้าหมายที่ Kali Linux ใช้จริง:
  • GNOME  → gsettings org.gnome.system.proxy (ตามที่ผู้ใช้ขอ)
  • XFCE   → xfconf-query (ค่าเริ่มต้นของ Kali)
  • shell  → http_proxy/https_proxy/all_proxy/no_proxy + apt/sudo
"""

from __future__ import annotations

import json
import ipaddress
import os
import re
import shutil
import subprocess
import tempfile
from dataclasses import dataclass, asdict, field
from pathlib import Path
from typing import Iterable, Sequence

APP = "arena-proxy"
VERSION = "1.1.0"

# ค่า no_proxy ที่ปลอดภัยและจำเป็น
#
# ⚠️ สำคัญ: no_proxy **ไม่รองรับ CIDR** ตามสเปก (RFC 7230 / getproxies ของ Python)
#    ค่าเดิม "10.0.0.0/8, 192.168.0.0/16" จึงไม่มีผลเลย —
#    พิสูจน์แล้ว: proxy_bypass("192.168.43.1") คืน False ทั้งที่ควรข้าม
#    ผลจริง: ตอนแชร์เน็ตจากมือถือ แอปจะยิงเกตเวย์ (192.168.43.1) ผ่าน proxy
#    ซึ่งไม่มีอะไรฟัง → timeout เงียบ ๆ → "บางทีก็ใช้ไม่ได้"
#
#    จึงต้องใส่ "IP จริง" ของเกตเวย์/ปลายทางที่ต้องข้าม
DEFAULT_NO_PROXY = [
    "localhost",
    "127.0.0.1",
    "::1",
    "*.local",
    # เกตเวย์ที่พบบ่อยเมื่อแชร์เน็ตจากมือถือ (ต้องข้าม ไม่งั้นเข้า admin ไม่ได้)
    "192.168.43.1",    # Android hotspot
    "192.168.42.129",  # Android USB tethering (บางรุ่น)
    "172.20.10.1",     # iPhone hotspot
    "10.0.0.1",        # เกตเวย์บ้าน/ออฟฟิศที่พบบ่อย
    "192.168.1.1",
    "192.168.0.1",
    # ปลายทางของ Arena VPN (IP ตรง ไม่ใช่ CIDR)
    "10.8.0.1",
    "10.9.0.1",
    "10.9.1.1",
]

# ค่า CIDR ที่ "ควร" ข้ามแต่ no_proxy ทำไม่ได้ — ใช้แค่แสดงคำเตือนใน GUI
CIDR_NOTES = [
    "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "100.64.0.0/10",
]

RC_MARK_BEGIN = "# >>> arena-proxy >>>"
RC_MARK_END = "# <<< arena-proxy <<<"


# ─────────────────────────────────────────────────────────── paths ──
def config_dir(home: Path | None = None) -> Path:
    """ไดเรกทอรี config

    กฎ: ถ้าผู้เรียกระบุ home เอง (เช่นเทสต์) ต้องใช้ค่านั้นเสมอ
    ห้ามให้ XDG_CONFIG_HOME ของ environment มาทับ — ไม่งั้นเทสต์ที่แยก home
    จะไปเขียนทับ config จริงของผู้ใช้/ของ run อื่น (เจอบน CI)
    """
    if home is not None:
        return Path(home) / ".config" / APP
    home = Path.home()
    return Path(os.environ.get("XDG_CONFIG_HOME") or home / ".config") / APP


def state_dir(home: Path | None = None) -> Path:
    if home is not None:
        return Path(home) / ".cache" / APP
    home = Path.home()
    return Path(os.environ.get("XDG_CACHE_HOME") or home / ".cache") / APP


def config_path(home: Path | None = None) -> Path:
    return config_dir(home) / "config.json"


def snapshot_path(home: Path | None = None) -> Path:
    return state_dir(home) / "original.json"


def env_sh_path(home: Path | None = None) -> Path:
    return config_dir(home) / "env.sh"


# ─────────────────────────────────────────────────────────── model ──
@dataclass
class ProxyState:
    host: str = "127.0.0.1"
    port: int = 8080
    kind: str = "http"                 # http | socks5
    no_proxy: list[str] = field(default_factory=lambda: list(DEFAULT_NO_PROXY))
    enabled: bool = False
    apply_gnome: bool = True
    apply_xfce: bool = True
    apply_apt: bool = False
    restore_on_exit: bool = True      # คืนค่าเดิมเมื่อปิดโปรแกรม

    def url(self) -> str:
        scheme = "socks5h" if self.kind == "socks5" else "http"
        return f"{scheme}://{self.host}:{self.port}"

    def validate(self) -> list[str]:
        errs: list[str] = []
        if not self.host or not self.host.strip():
            errs.append("ต้องใส่ IP หรือชื่อเครื่อง")
        elif not re.fullmatch(r"[A-Za-z0-9._\-\[\]:]+", self.host.strip()):
            errs.append("IP/ชื่อเครื่องมีอักขระที่ไม่ควรมี")
        try:
            p = int(self.port)
        except (TypeError, ValueError):
            errs.append("Port ต้องเป็นตัวเลข")
        else:
            if not 1 <= p <= 65535:
                errs.append("Port ต้องอยู่between 1–65535")
        if self.kind not in ("http", "socks5"):
            errs.append("ชนิด proxy ต้องเป็น http หรือ socks5")
        return errs


# ─────────────────────────────────────────────────────── runner ──
def run(cmd: Sequence[str], *, timeout: int = 10, check: bool = False) -> subprocess.CompletedProcess:
    """จุดเดียวที่เรียกคำสั่งภายนอก — เทสต์ monkeypatch ตัวนี้ได้"""
    try:
        return subprocess.run(
            [str(c) for c in cmd], capture_output=True, text=True,
            timeout=timeout, check=check,
        )
    except FileNotFoundError:
        return subprocess.CompletedProcess(list(cmd), 127, "", "ไม่พบคำสั่ง")
    except subprocess.TimeoutExpired:
        return subprocess.CompletedProcess(list(cmd), 124, "", "timeout")


def have(cmd: str) -> bool:
    return shutil.which(cmd) is not None


_TUNNEL_IFACE_RE = re.compile(
    r"^(?:lo|tun\\d*|tap\\d*|wg\\d*|ppp\\d*|tailscale\\d*|zt[a-z0-9]*|"
    r"docker\\d*|br-[a-f0-9]+|virbr\\d*|podman\\d*)$",
    re.IGNORECASE,
)


def parse_default_gateway(
    output: str, *, wireless_interfaces: Iterable[str] = (),
) -> dict | None:
    """เลือก gateway ของเครือข่ายจริง โดยให้ Wi-Fi มาก่อน tunnel/VPN route.

    รองรับหลาย default route: เมื่อ VPN เพิ่ม default route เข้ามา
    ต้องไม่เผลอเอา IP ของ tunnel มาใส่เป็น proxy host แทน gateway มือถือ.
    """
    wireless = set(wireless_interfaces)
    candidates: list[tuple[tuple[int, int, int], dict]] = []
    for line in output.splitlines():
        fields = line.split()
        if not fields or fields[0] != "default" or "via" not in fields or "dev" not in fields:
            continue
        try:
            gateway = fields[fields.index("via") + 1]
            interface = fields[fields.index("dev") + 1]
            ipaddress.IPv4Address(gateway)
        except (ValueError, IndexError):
            continue
        metric = 0
        if "metric" in fields:
            try:
                metric = int(fields[fields.index("metric") + 1])
            except (ValueError, IndexError):
                metric = 0
        is_tunnel = bool(_TUNNEL_IFACE_RE.match(interface))
        is_wireless = interface in wireless
        score = (1 if is_tunnel else 0, 0 if is_wireless else 1, metric)
        candidates.append((score, {
            "gateway": gateway, "interface": interface, "metric": metric,
            "is_wireless": is_wireless, "is_tunnel": is_tunnel,
        }))
    # Do not guess the phone address from a VPN-only route (for example 100.64.0.0/10).
    physical = [item for item in candidates if not item[1]["is_tunnel"]]
    return min(physical, key=lambda item: item[0])[1] if physical else None


def detect_default_gateway() -> dict | None:
    """อ่าน gateway จาก kernel route table; คืน None ถ้าตรวจไม่ได้."""
    if not have("ip"):
        return None
    wireless = {
        p.parent.name for p in Path("/sys/class/net").glob("*/wireless")
    }
    result = run(["ip", "-4", "route", "show", "default"], timeout=3)
    if result.returncode != 0:
        return None
    return parse_default_gateway(result.stdout or "", wireless_interfaces=wireless)


def probe_tcp(host: str, port: int, timeout: float = 4.0) -> tuple[bool, str]:
    """ตรวจ TCP ไปยัง proxy endpoint จริง (รวม host ที่เป็นเครื่องอื่นใน LAN)."""
    import socket
    try:
        with socket.create_connection((host, int(port)), timeout=timeout):
            return True, f"TCP {host}:{port} reachable"
    except ConnectionRefusedError:
        return False, f"Connection refused: {host}:{port}"
    except socket.timeout:
        return False, f"Timeout: {host}:{port}"
    except OSError as exc:
        return False, f"{type(exc).__name__}: {exc}"


# ─────────────────────────────────────────── gsettings (GNOME) ──
GS_ROOT = "org.gnome.system.proxy"
GS_HTTP = f"{GS_ROOT}.http"
GS_HTTPS = f"{GS_ROOT}.https"
GS_SOCKS = f"{GS_ROOT}.socks"


def _gv_list(items: Iterable[str]) -> str:
    """สร้าง GVariant ของ string array: ['a', 'b']"""
    inner = ", ".join("'" + str(i).replace("'", "") + "'" for i in items if str(i).strip())
    return f"[{inner}]"


def build_gsettings_set(state: ProxyState) -> list[list[str]]:
    """คำสั่ง gsettings ทั้งหมดสำหรับ 'เปิด' proxy (ทั้งเครื่อง)"""
    host, port = state.host.strip(), str(int(state.port))
    cmds: list[list[str]] = [
        ["gsettings", "set", GS_ROOT, "mode", "manual"],
        ["gsettings", "set", GS_HTTP, "host", host],
        ["gsettings", "set", GS_HTTP, "port", str(int(port))],
        ["gsettings", "set", GS_HTTPS, "host", host],
        ["gsettings", "set", GS_HTTPS, "port", str(int(port))],
        ["gsettings", "set", GS_ROOT, "ignore-hosts", _gv_list(state.no_proxy)],
    ]
    if state.kind == "socks5":
        cmds += [
            ["gsettings", "set", GS_ROOT, "use-same-proxy", "true"],
            ["gsettings", "set", GS_SOCKS, "host", host],
            ["gsettings", "set", GS_SOCKS, "port", str(int(port))],
        ]
    else:
        cmds += [
            ["gsettings", "set", GS_ROOT, "use-same-proxy", "true"],
            ["gsettings", "set", GS_SOCKS, "host", ""],
            ["gsettings", "set", GS_SOCKS, "port", "0"],
        ]
    return cmds


def build_gsettings_off() -> list[list[str]]:
    return [["gsettings", "set", GS_ROOT, "mode", "none"]]


GS_KEYS = [
    (GS_ROOT, "mode"),
    (GS_ROOT, "ignore-hosts"),
    (GS_ROOT, "use-same-proxy"),
    (GS_HTTP, "host"),
    (GS_HTTP, "port"),
    (GS_HTTPS, "host"),
    (GS_HTTPS, "port"),
    (GS_SOCKS, "host"),
    (GS_SOCKS, "port"),
]


def read_gsettings_snapshot() -> dict[str, str]:
    """อ่านค่าปัจจุบันไว้คืนค่าเมื่อกด OFF"""
    snap: dict[str, str] = {}
    if not have("gsettings"):
        return snap
    for schema, key in GS_KEYS:
        r = run(["gsettings", "get", schema, key])
        if r.returncode == 0:
            snap[f"{schema} {key}"] = r.stdout.strip()
    return snap


def build_gsettings_restore(snapshot: dict[str, str]) -> list[list[str]]:
    """คำสั่งคืนค่าเดิมจาก snapshot (value ดิบของ gsettings ใช้ได้ตรง ๆ)"""
    out: list[list[str]] = []
    for k, v in snapshot.items():
        if not v:
            continue
        schema, _, key = k.partition(" ")
        if schema and key:
            out.append(["gsettings", "set", schema, key, v])
    return out


# ───────────────────────────────────────────── xfconf (XFCE/Kali) ──
XFC_PROXY = "/system/proxy"


def build_xfconf_set(state: ProxyState) -> list[list[str]]:
    host, port = state.host.strip(), str(int(state.port))
    cmds = [
        ["xfconf-query", "-c", "xfce4-session", "-p", f"{XFC_PROXY}/mode", "-n", "-t", "string", "-s", "manual"],
        ["xfconf-query", "-c", "xfce4-session", "-p", f"{XFC_PROXY}/http/host", "-n", "-t", "string", "-s", host],
        ["xfconf-query", "-c", "xfce4-session", "-p", f"{XFC_PROXY}/http/port", "-n", "-t", "int", "-s", port],
        ["xfconf-query", "-c", "xfce4-session", "-p", f"{XFC_PROXY}/https/host", "-n", "-t", "string", "-s", host],
        ["xfconf-query", "-c", "xfce4-session", "-p", f"{XFC_PROXY}/https/port", "-n", "-t", "int", "-s", port],
        ["xfconf-query", "-c", "xfce4-session", "-p", f"{XFC_PROXY}/use_same_proxy", "-n", "-t", "bool", "-s", "true"],
    ]
    if state.kind == "socks5":
        cmds += [
            ["xfconf-query", "-c", "xfce4-session", "-p", f"{XFC_PROXY}/socks/host", "-n", "-t", "string", "-s", host],
            ["xfconf-query", "-c", "xfce4-session", "-p", f"{XFC_PROXY}/socks/port", "-n", "-t", "int", "-s", port],
        ]
    return cmds


def build_xfconf_off() -> list[list[str]]:
    return [
        ["xfconf-query", "-c", "xfce4-session", "-p", f"{XFC_PROXY}/mode", "-n", "-t", "string", "-s", "none"],
    ]


# ──────────────────────────────────────────── environment / shell ──
def build_env_vars(state: ProxyState) -> dict[str, str]:
    """ตัวแปรที่ต้อง export — ทั้งตัวพิมพ์เล็กและใหญ่ (บางโปรแกรมอ่านตัวเล็กเท่านั้น)

    ⚠️ http_proxy / https_proxy **ต้องเป็น http:// scheme เท่านั้น**
       curl, wget, apt, git ไม่รู้จัก "socks5h://" ใน http_proxy
       (เดิมเขียน socks5h:// ลงไป → apt/curl พังทันที)
       SOCKS5 ให้ใส่ใน all_proxy ซึ่งเครื่องมือสมัยใหม่รองรับ
    """
    url = state.url()
    no_proxy = ",".join(state.no_proxy)

    if state.kind == "socks5":
        # SOCKS5: http_proxy ชี้ HTTP proxy เดียวกันถ้ามี ไม่งั้นปล่อยว่าง
        # all_proxy คือช่องทางที่ถูกต้องสำหรับ SOCKS
        env = {
            "all_proxy": url, "ALL_PROXY": url,
            "no_proxy": no_proxy, "NO_PROXY": no_proxy,
        }
        # ไม่ตั้ง http_proxy/https_proxy เป็น socks5h:// — ปล่อยให้ผู้ใช้ตั้งเองถ้าต้องการ
        return env

    env = {
        "http_proxy": url,
        "https_proxy": url,
        "HTTP_PROXY": url,
        "HTTPS_PROXY": url,
        "no_proxy": no_proxy,
        "NO_PROXY": no_proxy,
    }
    return env


def build_env_snippet(state: ProxyState) -> str:
    """เนื้อหา env.sh — เปิด = export, ปิด = unset (ไฟล์เดิมใช้ได้ทั้งสองทาง)"""
    lines = [
        f"# {APP} {VERSION} — สร้างอัตโนมัติ ห้ามแก้มือ (กด Apply ใน GUI แทน)",
        "# ไฟล์นี้ถูก source จาก ~/.zshrc / ~/.bashrc / ~/.profile",
    ]
    keys = [
        "http_proxy", "https_proxy", "HTTP_PROXY", "HTTPS_PROXY",
        "no_proxy", "NO_PROXY",
        "all_proxy", "ALL_PROXY", "ftp_proxy", "FTP_PROXY",
    ]
    if state.enabled:
        vals = build_env_vars(state)
        for k in keys:
            if k in vals:
                lines.append(f"export {k}={shquote(vals[k])}")
            else:
                lines.append(f"unset {k} 2>/dev/null || true")
    else:
        for k in keys:
            lines.append(f"unset {k} 2>/dev/null || true")
    return "\n".join(lines) + "\n"


def shquote(s: str) -> str:
    return "'" + str(s).replace("'", "'\\''") + "'"


def build_rc_block() -> str:
    return (
        f"{RC_MARK_BEGIN}\n"
        f'[ -f "$HOME/.config/arena-proxy/env.sh" ] && . "$HOME/.config/arena-proxy/env.sh"\n'
        f"{RC_MARK_END}\n"
    )


def rc_targets(home: Path | None = None) -> list[Path]:
    home = Path(home or Path.home())
    out = []
    for name in (".zshrc", ".bashrc", ".profile"):
        p = home / name
        out.append(p)
    return out


def install_rc_block(home: Path | None = None) -> list[Path]:
    """ใส่บล็อก guarded ลง rc (idempotent) — คืนรายชื่อไฟล์ที่แก้"""
    changed: list[Path] = []
    block = build_rc_block()
    for p in rc_targets(home):
        # สร้าง .zshrc/.bashrc ถ้ายังไม่มี? ไม่ — แตะเฉพาะไฟล์ที่มีอยู่ หรือ .profile
        if not p.exists() and p.name != ".profile":
            continue
        try:
            text = p.read_text(encoding="utf-8", errors="replace") if p.exists() else ""
        except OSError:
            continue
        if RC_MARK_BEGIN in text:
            continue
        new = (text.rstrip("\n") + "\n\n" if text.strip() else "") + block
        p.write_text(new, encoding="utf-8")
        changed.append(p)
    return changed


def remove_rc_block(home: Path | None = None) -> list[Path]:
    changed: list[Path] = []
    for p in rc_targets(home):
        if not p.exists():
            continue
        try:
            text = p.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        if RC_MARK_BEGIN not in text:
            continue
        new = re.sub(
            re.escape(RC_MARK_BEGIN) + r".*?" + re.escape(RC_MARK_END) + r"\n?",
            "", text, flags=re.S,
        )
        p.write_text(new, encoding="utf-8")
        changed.append(p)
    return changed


# ─────────────────────────────────────────── apt / sudo (ต้อง root) ──
APT_FILE = "/etc/apt/apt.conf.d/95arena-proxy"


def build_apt_conf(state: ProxyState) -> str:
    url = state.url()
    return (
        f"// {APP} — สร้างอัตโนมัติ\n"
        f'Acquire::http::Proxy "{url}";\n'
        f'Acquire::https::Proxy "{url}";\n'
        f'Acquire::ftp::Proxy "{url}";\n'
    )


# ───────────────────────────────────── Firefox pref sync ──
FF_PROXY_KEYS = {
    "network.proxy.type": ("type", str),
    "network.proxy.http": ("http_host", str),
    "network.proxy.http_port": ("http_port", int),
    "network.proxy.ssl": ("https_host", str),
    "network.proxy.ssl_port": ("https_port", int),
    "network.proxy.socks": ("socks_host", str),
    "network.proxy.socks_port": ("socks_port", int),
    "network.proxy.socks_version": ("socks_version", int),
    "network.proxy.no_proxies_on": ("no_proxies", str),
}

_PREF_RE = re.compile(r'user_pref\(\s*"([^"]+)"\s*,\s*(.*?)\s*\)\s*;', re.S)


def _js_unquote(v: str):
    v = v.strip()
    if v.startswith('"') and v.endswith('"') and len(v) >= 2:
        body = v[1:-1]
        return (body.replace('\\"', '"').replace("\\\\", "\\"), True)
    try:
        return (int(v), False)
    except ValueError:
        return (v, False)


def parse_firefox_prefs(text: str) -> dict:
    """อ่าน prefs.js / user.js → dict ของค่าที่เกี่ยวกับ proxy"""
    found: dict = {}
    for name, raw in _PREF_RE.findall(text):
        if name not in FF_PROXY_KEYS:
            continue
        val, _is_str = _js_unquote(raw)
        found[FF_PROXY_KEYS[name][0]] = val
    return found


# Firefox เขียนค่าในรูปแบบ string ที่ escape มาแล้ว (เช่น "local\u002Chost")
_ESC_RE = re.compile(r"\\u([0-9a-fA-F]{4})|\\x([0-9a-fA-F]{2})")


def _ff_unescape(s: str) -> str:
    if not isinstance(s, str):
        return s

    def rep(m):
        if m.group(1):
            return chr(int(m.group(1), 16))
        return chr(int(m.group(2), 16))

    return _ESC_RE.sub(rep, s)


def find_firefox_profiles(home: Path | None = None) -> list[Path]:
    home = Path(home or Path.home())
    roots = [
        home / ".mozilla" / "firefox",
        home / "snap" / "firefox" / "common" / ".mozilla" / "firefox",
        home / ".var" / "app" / "org.mozilla.firefox" / ".mozilla" / "firefox",
    ]
    out: list[Path] = []
    for root in roots:
        if not root.is_dir():
            continue
        for d in sorted(root.iterdir()):
            if not d.is_dir() or not (d / "prefs.js").exists() and not (d / "user.js").exists():
                continue
            # ข้าม profile ที่ไม่ใช่ (ชื่อโฟลเดอร์ profile ลงท้ายด้วยชื่อ) — เอาที่มี prefs เป็นหลัก
            out.append(d)
    return out


def read_firefox_proxy(profile: Path) -> dict:
    """รวม prefs.js + user.js (user.js ชนะ เพราะ Firefox ใช้ค่านี้ตอนเปิด)"""
    merged: dict = {}
    for fname in ("prefs.js", "user.js"):
        f = profile / fname
        if f.exists():
            try:
                merged.update(parse_firefox_prefs(f.read_text(encoding="utf-8", errors="replace")))
            except OSError:
                pass
    return merged


def firefox_to_state(prefs: dict, base: ProxyState | None = None) -> tuple[ProxyState, list[str]]:
    """แปลงค่า Firefox → ProxyState + รายการคำเตือน"""
    st = ProxyState(**asdict(base)) if base else ProxyState()
    warn: list[str] = []
    ptype = prefs.get("type", 0)
    if ptype in (0, 5):
        # คืน host ว่าง = "ไม่มีอะไรให้ซิงก์" เพื่อให้ผู้เรียกไม่ทับค่าที่ผู้ใช้พิมพ์ไว้
        st.host, st.port, st.kind = "", 0, "http"
        if ptype == 0:
            warn.append("Firefox ตั้งเป็น 'ไม่มี proxy' — ไม่มีอะไรให้ sync")
        else:
            warn.append("Firefox ใช้ 'Use system proxy' — ค่าจริงอยู่ใน gsettings ไม่ได้อยู่ใน prefs")
        return st, warn
    if ptype != 1:
        warn.append(f"Firefox proxy type={ptype} (PAC/auto) — ซิงก์ได้เฉพาะแบบ manual")

    socks_host = _ff_unescape(prefs.get("socks_host") or "")
    socks_port = int(prefs.get("socks_port") or 0)
    http_host = _ff_unescape(prefs.get("http_host") or "")
    http_port = int(prefs.get("http_port") or 0)

    # SOCKS ชนะถ้า Firefox ตั้ง socks_version ไว้ และ socks host มีค่า (plugin container ใช้ socks)
    if socks_host and socks_port and int(prefs.get("socks_version") or 0) in (4, 5):
        st.kind = "socks5"
        st.host, st.port = socks_host, socks_port
    elif http_host and http_port:
        st.kind = "http"
        st.host, st.port = http_host, http_port
    else:
        st.host, st.port = "", 0

    np = _ff_unescape(prefs.get("no_proxies") or "")
    if np.strip():
        items = [x.strip() for x in np.split(",") if x.strip()]
        # รวมกับค่าที่จำเป็นของเรา เพื่อไม่ให้ localhost หลุด
        merged = items + [d for d in DEFAULT_NO_PROXY if d not in items]
        st.no_proxy = merged
    return st, warn


# ─────────────────────────────────────── state persistence ──
def save_state(state: ProxyState, home: Path | None = None) -> Path:
    p = config_path(home)
    p.parent.mkdir(parents=True, exist_ok=True)
    tmp = p.with_suffix(".tmp")
    tmp.write_text(json.dumps(asdict(state), ensure_ascii=False, indent=2), encoding="utf-8")
    os.replace(tmp, p)
    try:
        p.chmod(0o600)
    except OSError:
        pass
    return p


def load_state(home: Path | None = None) -> ProxyState:
    p = config_path(home)
    if not p.exists():
        return ProxyState()
    try:
        d = json.loads(p.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return ProxyState()
    known = {f for f in ProxyState().__dict__}
    return ProxyState(**{k: v for k, v in d.items() if k in known})


# ══════════════════════════════════════════════════════════════════════════════
# ระบบสำรองค่าเดิมของระบบ (snapshot) — เก็บ "ทุกชั้น" ไม่ใช่แค่ GNOME
#
# เหตุผล: เดิมเก็บแค่ gsettings → กด OFF แล้ว XFCE/env/apt ยังค้างอยู่
#         และไม่มีการคืนค่าเมื่อปิดโปรแกรม/รีบูท
#
# รูปแบบไฟล์ (version 2):
#   {
#     "_version": 2,
#     "_created": "2026-11-29T01:45:00Z",
#     "gnome": {"org.gnome.system.proxy mode": "'none'", ...},
#     "xfce":  {"/system/proxy/mode": "none", "/system/proxy/http/host": "...", ...},
#     "env":   {"http_proxy": "...", "no_proxy": "..."},     # ค่าที่มีอยู่ก่อน
#     "env_sh_existed": false,                                # env.sh เคยมีไหม
#     "apt_conf_existed": false,                              # 95arena-proxy เคยมีไหม
#   }
# ══════════════════════════════════════════════════════════════════════════════

SNAP_VERSION = 2

# คีย์ XFCE ที่เราอาจแก้ — ต้องเก็บทั้งหมดเพื่อคืนค่าได้ครบ
XFC_KEYS = [
    ("mode", "string"),
    ("http/host", "string"), ("http/port", "int"),
    ("https/host", "string"), ("https/port", "int"),
    ("socks/host", "string"), ("socks/port", "int"),
    ("use_same_proxy", "bool"),
    ("ignore-hosts", "string"),
]

# ตัวแปร env ที่เราอาจตั้ง — เก็บค่าเดิมไว้ทุกลูก
ENV_KEYS = [
    "http_proxy", "https_proxy", "HTTP_PROXY", "HTTPS_PROXY",
    "no_proxy", "NO_PROXY",
    "all_proxy", "ALL_PROXY", "ftp_proxy", "FTP_PROXY",
]


def read_xfconf_snapshot(home: Path | None = None) -> dict:
    """อ่านค่า XFCE proxy ปัจจุบัน (เฉพาะคีย์ที่มีอยู่จริง)"""
    snap: dict[str, str] = {}
    if not have("xfconf-query"):
        return snap
    for key, _typ in XFC_KEYS:
        prop = f"{XFC_PROXY}/{key}"
        r = run(["xfconf-query", "-c", "xfce4-session", "-p", prop])
        if r.returncode == 0:
            val = (r.stdout or "").strip()
            if val != "":
                snap[prop] = val
    return snap


def read_env_snapshot(environ: dict | None = None) -> dict:
    """อ่านค่า proxy ใน env ปัจจุบัน (จาก GUI จะได้ env ของเดสก์ท็อป)"""
    src = environ if environ is not None else os.environ
    out: dict[str, str] = {}
    for k in ENV_KEYS:
        v = src.get(k)
        if v:
            out[k] = v
    return out


def take_snapshot(home: Path | None = None, *, environ: dict | None = None) -> dict:
    """เก็บค่าเดิมของ "ทุกชั้น" ก่อนแก้ไข — เรียกครั้งเดียวก่อน Apply ครั้งแรก

    ไม่ทับ snapshot ที่มีอยู่แล้ว (ค่าเดิมจริงต้องเป็นค่า "ก่อน" proxy ของเรา)
    """
    h = Path(home or Path.home())
    return {
        "_version": SNAP_VERSION,
        "_created": _utc_now(),
        "gnome": read_gsettings_snapshot(),
        "xfce": read_xfconf_snapshot(h),
        "env": read_env_snapshot(environ),
        "env_sh_existed": env_sh_path(h).exists(),
        "env_sh_content": _read_text_safe(env_sh_path(h)),
        "apt_conf_existed": Path(APT_FILE).exists(),
    }


def _utc_now() -> str:
    import datetime
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _read_text_safe(p: Path) -> str:
    try:
        return p.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return ""


def _write_text_safe(p: Path, text: str, mode: int = 0o644) -> bool:
    try:
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text, encoding="utf-8")
        try:
            p.chmod(mode)
        except OSError:
            pass
        return True
    except OSError:
        return False


def save_snapshot(snap: dict, home: Path | None = None) -> None:
    p = snapshot_path(home)
    p.parent.mkdir(parents=True, exist_ok=True)
    # เขียนแบบ atomic — snapshot เสียหายคือกู้ค่าเดิมไม่ได้
    tmp = p.with_suffix(".tmp")
    tmp.write_text(json.dumps(snap, ensure_ascii=False, indent=2), encoding="utf-8")
    try:
        tmp.chmod(0o600)
    except OSError:
        pass
    os.replace(tmp, p)


def load_snapshot(home: Path | None = None) -> dict:
    p = snapshot_path(home)
    if not p.exists():
        return {}
    try:
        raw = json.loads(p.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return {}
    if not isinstance(raw, dict):
        return {}
    # รองรับ snapshot เวอร์ชัน 1 (แบน: {"schema key": value}) เพื่อไม่ให้ผู้ใช้เดิมเสียค่า
    if raw.get("_version") != SNAP_VERSION:
        looks_v1 = raw and all(isinstance(v, str) and " " in k for k, v in raw.items())
        if looks_v1:
            return {"_version": 1, "gnome": raw, "xfce": {}, "env": {},
                    "env_sh_existed": False, "apt_conf_existed": False}
        return raw
    return raw


def snapshot_age_str(snap: dict) -> str:
    """บอกว่าสำรองไว้เมื่อไร (ภาษาไทย)"""
    created = snap.get("_created") or ""
    if not created:
        return "ไม่ทราบเวลา"
    return created


def build_snapshot_restore(snap: dict) -> list[list[str]]:
    """สร้างคำสั่งคืนค่าเดิมทุกชั้นจาก snapshot (GNOME + XFCE)"""
    cmds: list[list[str]] = []
    # GNOME
    cmds += build_gsettings_restore(snap.get("gnome") or {})
    # XFCE — ต้องรู้ชนิดของค่าเพื่อสั่ง -t ให้ถูก
    type_map = dict(XFC_KEYS)
    for prop, val in (snap.get("xfce") or {}).items():
        key = prop.replace(f"{XFC_PROXY}/", "", 1)
        typ = type_map.get(key, "string")
        if typ == "string":
            # xfconf string เก็บโดยไม่มี quote
            cmds.append(["xfconf-query", "-c", "xfce4-session", "-p", prop,
                         "-n", "-t", "string", "-s", val])
        else:
            cmds.append(["xfconf-query", "-c", "xfce4-session", "-p", prop,
                         "-n", "-t", typ, "-s", val])
    return cmds


# ─────────────────────────────────────── apply / clear ──
@dataclass
class StepResult:
    ok: bool
    label: str
    detail: str = ""


def apply_state(state: ProxyState, home: Path | None = None, *, dry_run: bool = False) -> list[StepResult]:
    """เปิด proxy ตาม state — คืนผลทีละขั้นเพื่อแสดงใน GUI"""
    results: list[StepResult] = []
    errs = state.validate()
    if errs:
        return [StepResult(False, "ตรวจค่า", "; ".join(errs))]

    state.enabled = True

    # 1) สำรองค่าเดิมของ "ทุกชั้น" ก่อนแก้ — ครั้งแรกครั้งเดียว
    #    (ถ้าทับทุกครั้ง ค่าที่สำรองได้จะเป็นค่า proxy ของเราเอง ไม่ใช่ค่าของผู้ใช้)
    snapfile = snapshot_path(home)
    if not dry_run:
        existing = load_snapshot(home)
        if not existing:
            snap = take_snapshot(home)
            save_snapshot(snap, home)
            n_g = len(snap.get("gnome") or {})
            n_x = len(snap.get("xfce") or {})
            n_e = len(snap.get("env") or {})
            results.append(StepResult(
                True, "สำรองค่าเดิมของระบบ",
                f"GNOME {n_g} · XFCE {n_x} · env {n_e} → {snapfile.name}",
            ))
        else:
            results.append(StepResult(
                True, "สำรองค่าเดิมของระบบ",
                f"มีอยู่แล้ว ({snapshot_age_str(existing)}) — ไม่ทับ",
            ))

    # 2) GNOME
    if state.apply_gnome:
        if not have("gsettings"):
            results.append(StepResult(False, "GNOME (gsettings)", "ไม่พบ gsettings — ข้าม"))
        else:
            okn = 0
            for cmd in build_gsettings_set(state):
                if dry_run:
                    okn += 1
                    continue
                r = run(cmd)
                if r.returncode == 0:
                    okn += 1
                else:
                    results.append(StepResult(False, "gsettings", f"{' '.join(cmd[2:])} → {r.stderr.strip()[:120]}"))
                    break
            if okn == len(build_gsettings_set(state)):
                results.append(StepResult(True, "GNOME (gsettings)", f"mode=manual → {state.url()}"))

    # 3) XFCE (ค่าเริ่มต้นของ Kali)
    if state.apply_xfce:
        if not have("xfconf-query"):
            results.append(StepResult(False, "XFCE (xfconf)", "ไม่พบ xfconf-query — ข้าม"))
        else:
            okn = 0
            for cmd in build_xfconf_set(state):
                if dry_run:
                    okn += 1
                    continue
                if run(cmd).returncode == 0:
                    okn += 1
            results.append(StepResult(okn == len(build_xfconf_set(state)), "XFCE (xfconf)",
                                      f"ตั้งค่า {okn}/{len(build_xfconf_set(state))} ค่า"))

    # 4) shell env (ไฟล์ env.sh + บล็อกใน rc)
    if not dry_run:
        ep = env_sh_path(home)
        ep.parent.mkdir(parents=True, exist_ok=True)
        ep.write_text(build_env_snippet(state), encoding="utf-8")
        touched = install_rc_block(home)
        results.append(StepResult(True, "http_proxy / https_proxy",
                                  f"เขียน {ep.name} + rc: {', '.join(p.name for p in touched) or 'มีอยู่แล้ว'}"))
    else:
        results.append(StepResult(True, "http_proxy / https_proxy", "dry-run"))

    # 5) apt / sudo (ต้อง root)
    if state.apply_apt:
        if os.geteuid() != 0:
            results.append(StepResult(False, "apt/sudo", "ต้องรันด้วย root (หรือ pkexec) — ข้าม"))
        elif dry_run:
            results.append(StepResult(True, "apt/sudo", "dry-run"))
        else:
            try:
                Path(APT_FILE).write_text(build_apt_conf(state), encoding="utf-8")
                results.append(StepResult(True, "apt/sudo", APT_FILE))
            except OSError as e:
                results.append(StepResult(False, "apt/sudo", str(e)))

    if not dry_run:
        save_state(state, home)
    return results


def clear_state(state: ProxyState | None = None, home: Path | None = None, *,
                dry_run: bool = False, restore: bool = True) -> list[StepResult]:
    """ปิด proxy ทุกชั้น + คืนค่าเดิมจาก snapshot (ทุกชั้น ไม่ใช่แค่ GNOME)

    restore=False → ตั้ง mode=none เฉย ๆ (ไม่คืนค่าเดิม)
    """
    results: list[StepResult] = []
    st = state or load_state(home)
    st.enabled = False
    snap = load_snapshot(home) if restore else {}
    h = Path(home or Path.home())

    # ── 1) GNOME ──
    if have("gsettings"):
        if not dry_run:
            for cmd in build_gsettings_off():
                run(cmd)
        results.append(StepResult(True, "GNOME (gsettings)", "mode=none"))
        if snap.get("gnome"):
            if not dry_run:
                for cmd in build_gsettings_restore(snap.get("gnome") or {}):
                    run(cmd)
            results.append(StepResult(
                True, "คืนค่าเดิม (GNOME)",
                "%d ค่า" % len(snap.get("gnome") or {}),
            ))

    # ── 2) XFCE — เดิมตั้ง mode=none เฉย ๆ แล้วค่า host/port ค้างอยู่ ──
    if have("xfconf-query"):
        if not dry_run:
            if snap.get("xfce"):
                type_map = dict(XFC_KEYS)
                for prop, val in (snap.get("xfce") or {}).items():
                    key = prop.replace(XFC_PROXY + "/", "", 1)
                    typ = type_map.get(key, "string")
                    run(["xfconf-query", "-c", "xfce4-session", "-p", prop,
                         "-n", "-t", typ, "-s", val])
            else:
                for cmd in build_xfconf_off():
                    run(cmd)
        if snap.get("xfce"):
            results.append(StepResult(
                True, "คืนค่าเดิม (XFCE)",
                "%d ค่า" % len(snap.get("xfce") or {}),
            ))
        else:
            results.append(StepResult(True, "XFCE (xfconf)", "mode=none"))

    # ── 3) shell env → คืน env.sh เดิม / unset ──
    if not dry_run:
        ep = env_sh_path(h)
        ep.parent.mkdir(parents=True, exist_ok=True)
        had_envsh = snap.get("env_sh_existed") if snap else None
        if snap and had_envsh is False:
            # ผู้ใช้ไม่เคยมี env.sh มาก่อน → ลบทิ้ง ไม่ทิ้งไฟล์ขยะ
            try:
                if ep.exists():
                    ep.unlink()
            except OSError:
                pass
            results.append(StepResult(True, "http_proxy / https_proxy",
                                      "ลบ env.sh (เดิมไม่มีไฟล์นี้)"))
            removed = remove_rc_block(h)
            if removed:
                results.append(StepResult(
                    True, "rc file",
                    "เอาบล็อกออก: " + ", ".join(p.name for p in removed),
                ))
        elif snap and snap.get("env_sh_content"):
            _write_text_safe(ep, snap["env_sh_content"], 0o600)
            results.append(StepResult(True, "http_proxy / https_proxy",
                                      "คืน env.sh ต้นฉบับ"))
        else:
            ep.write_text(build_env_snippet(st), encoding="utf-8")
            results.append(StepResult(True, "http_proxy / https_proxy",
                                      "unset แล้ว (เปิด shell ใหม่)"))

    # ── 4) apt ──
    if Path(APT_FILE).exists():
        if os.geteuid() == 0:
            if not dry_run:
                try:
                    Path(APT_FILE).unlink()
                except OSError:
                    pass
            results.append(StepResult(True, "apt/sudo", "ลบ " + APT_FILE))
        else:
            results.append(StepResult(False, "apt/sudo",
                                      "ต้อง root — ลบ " + APT_FILE + " เอง"))

    if not dry_run:
        save_state(st, home)
    return results


# ══════════════════════════════════════════════════════════════════════════════
#  คืนค่าเดิมอัตโนมัติ
#
#   1) กดปุ่ม OFF                  → clear_state()  [มีอยู่แล้ว]
#   2) ปิดหน้าต่างโปรแกรม           → auto_restore_on_exit()
#   3) เครื่องรีบูท                  → systemd --user unit (ตอน boot)
#   4) โปรแกรมถูก kill / crash      → path unit เห็น flag 'needs-restore'
# ══════════════════════════════════════════════════════════════════════════════

AUTO_RESTORE_UNIT = "arena-proxy-restore.service"
AUTO_RESTORE_PATH_UNIT = "arena-proxy-restore.path"
NEEDS_RESTORE_FLAG = "needs-restore"


def systemd_user_dir(home: Path | None = None) -> Path:
    return Path(home or Path.home()) / ".config" / "systemd" / "user"


def restore_service_text(home: Path | None = None) -> str:
    h = str(Path(home or Path.home()))
    lines = [
        "# สร้างโดย Arena Proxy — คืนค่า proxy เดิมอัตโนมัติเมื่อรีบูท",
        "[Unit]",
        "Description=Arena Proxy - คืนค่า proxy เดิมหลังรีบูท",
        "After=graphical-session.target",
        "ConditionPathExists=" + h + "/.config/arena-proxy/config.json",
        "",
        "[Service]",
        "Type=oneshot",
        "RemainAfterExit=no",
        "ExecStart=python3 " + h + "/.config/arena-proxy/restore.py --reason boot",
        "TimeoutStartSec=60",
        "",
    ]
    return "\n".join(lines)


def restore_path_unit_text(home: Path | None = None) -> str:
    h = str(Path(home or Path.home()))
    lines = [
        "# สร้างโดย Arena Proxy — คืนค่าเมื่อโปรแกรมถูกปิดแบบไม่ทันคืนค่า",
        "[Unit]",
        "Description=Arena Proxy - ตรวจ flag ค้างหลังโปรแกรมตาย",
        "",
        "[Path]",
        "PathExists=" + h + "/.config/arena-proxy/" + NEEDS_RESTORE_FLAG,
        "Unit=" + AUTO_RESTORE_UNIT,
        "",
        "[Install]",
        "WantedBy=default.target",
        "",
    ]
    return "\n".join(lines)


RESTORE_SCRIPT_TEMPLATE = '''#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""คืนค่า proxy เดิมอัตโนมัติ — สร้างโดย Arena Proxy (ห้ามแก้มือ)

เรียกโดย:
  • arena-proxy-restore.service  (ตอนบูต — ถ้าเปิด proxy ค้างไว้)
  • arena-proxy-restore.path     (ตอนโปรแกรมถูก kill)

ใช้: python3 restore.py --reason boot|crash|exit
"""
import sys
from pathlib import Path

HOME = Path("__HOME__")
CFG = HOME / ".config" / "arena-proxy"


def main() -> int:
    reason = "unknown"
    if "--reason" in sys.argv:
        i = sys.argv.index("--reason")
        if i + 1 < len(sys.argv):
            reason = sys.argv[i + 1]

    sys.path.insert(0, str(CFG))
    try:
        import arena_proxy_core as core
    except ImportError:
        print("ไม่พบ arena_proxy_core — ติดตั้งใหม่: bash arena-proxy.sh --install",
              file=sys.stderr)
        return 2

    st = core.load_state(HOME)
    flag = CFG / "needs-restore"
    if not st.enabled and not flag.exists():
        return 0    # ไม่มีอะไรค้าง

    print("[arena-proxy] คืนค่าเดิม (เหตุผล: %s)" % reason)
    for r in core.clear_state(home=HOME, restore=True):
        mark = "OK  " if r.ok else "FAIL"
        print("  [%s] %s: %s" % (mark, r.label, r.detail))
    try:
        flag.unlink()
    except OSError:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
'''


def restore_script_text(home: Path | None = None) -> str:
    h = str(Path(home or Path.home()))
    return RESTORE_SCRIPT_TEMPLATE.replace("__HOME__", h)


def install_auto_restore(home: Path | None = None) -> list[StepResult]:
    """ติดตั้ง systemd user unit ให้คืนค่าเดิมตอนบูต + เมื่อโปรแกรมตาย"""
    h = Path(home or Path.home())
    results: list[StepResult] = []
    udir = systemd_user_dir(h)
    cfgdir = config_dir(h)

    ok_script = _write_text_safe(cfgdir / "restore.py", restore_script_text(h), 0o755)
    results.append(StepResult(ok_script, "สคริปต์คืนค่า",
                              str(cfgdir / "restore.py")))

    # core ต้องอยู่ข้าง ๆ restore.py ด้วย ไม่งั้น import ไม่ได้ตอนบูต
    core_src = Path(__file__).resolve().parent / "arena_proxy_core.py"
    if core_src.exists():
        try:
            import shutil as _sh
            _sh.copyfile(core_src, cfgdir / "arena_proxy_core.py")
            (cfgdir / "arena_proxy_core.py").chmod(0o644)
            results.append(StepResult(True, "โมดูล core",
                                      str(cfgdir / "arena_proxy_core.py")))
        except OSError as e:
            results.append(StepResult(False, "โมดูล core", str(e)[:80]))

    ok_svc = _write_text_safe(udir / AUTO_RESTORE_UNIT, restore_service_text(h))
    results.append(StepResult(ok_svc, "unit (บูต)", str(udir / AUTO_RESTORE_UNIT)))

    ok_path = _write_text_safe(udir / AUTO_RESTORE_PATH_UNIT, restore_path_unit_text(h))
    results.append(StepResult(ok_path, "unit (ตรวจ flag)",
                              str(udir / AUTO_RESTORE_PATH_UNIT)))

    if have("systemctl"):
        r1 = run(["systemctl", "--user", "daemon-reload"])
        results.append(StepResult(r1.returncode == 0, "daemon-reload",
                                  (r1.stderr or "").strip()[:100]))
        r2 = run(["systemctl", "--user", "enable", "--now", AUTO_RESTORE_PATH_UNIT])
        results.append(StepResult(r2.returncode == 0, "เปิด path unit",
                                  (r2.stderr or "").strip()[:100]))

        user = os.environ.get("USER") or os.environ.get("LOGNAME") or ""
        if user and os.geteuid() == 0:
            r3 = run(["loginctl", "enable-linger", user])
            results.append(StepResult(r3.returncode == 0, "enable-linger", user))
        elif user:
            results.append(StepResult(
                False, "enable-linger",
                "ต้อง sudo ถ้าจะให้รันตอนบูต: sudo loginctl enable-linger " + user,
            ))
    else:
        results.append(StepResult(False, "systemctl",
                                  "ไม่พบ systemctl — ไม่ได้เปิด unit"))

    return results


def uninstall_auto_restore(home: Path | None = None) -> list[StepResult]:
    h = Path(home or Path.home())
    udir = systemd_user_dir(h)
    results: list[StepResult] = []
    if have("systemctl"):
        run(["systemctl", "--user", "disable", "--now", AUTO_RESTORE_PATH_UNIT])
        run(["systemctl", "--user", "disable", AUTO_RESTORE_UNIT])
    for f, label in (
        (udir / AUTO_RESTORE_UNIT, "unit (บูต)"),
        (udir / AUTO_RESTORE_PATH_UNIT, "unit (ตรวจ flag)"),
        (config_dir(h) / "restore.py", "สคริปต์คืนค่า"),
        (config_dir(h) / "arena_proxy_core.py", "โมดูล core"),
        (config_dir(h) / NEEDS_RESTORE_FLAG, "flag"),
    ):
        if f.exists():
            try:
                f.unlink()
                results.append(StepResult(True, label, "ลบแล้ว"))
            except OSError as e:
                results.append(StepResult(False, label, str(e)[:80]))
    if have("systemctl"):
        run(["systemctl", "--user", "daemon-reload"])
    return results


def mark_needs_restore(home: Path | None = None) -> None:
    """เขียน flag 'เปิด proxy อยู่' — path unit จะเห็นถ้าโปรแกรมตาย abrupt"""
    _write_text_safe(config_dir(home) / NEEDS_RESTORE_FLAG,
                     "enabled-at=" + _utc_now() + "\n", 0o600)


def clear_needs_restore(home: Path | None = None) -> None:
    try:
        (config_dir(home) / NEEDS_RESTORE_FLAG).unlink()
    except OSError:
        pass


def auto_restore_on_exit(home: Path | None = None, *,
                         enabled: bool = True) -> list[StepResult]:
    """เรียกเมื่อปิดหน้าต่างโปรแกรม — คืนค่าเดิมถ้ายังเปิด proxy อยู่

    ค่าเริ่มต้น: คืนค่า (proxy ที่ค้างอยู่ทำให้เน็ตพังโดยไม่มีใครรู้)
    """
    h = Path(home or Path.home())
    st = load_state(h)
    clear_needs_restore(h)
    if not enabled or not st.enabled:
        return []
    results = clear_state(home=h, restore=True)
    return results


def prune_snapshot(home: Path | None = None) -> bool:
    """ลบ snapshot — เรียกเมื่อคืนค่าสำเร็จแล้ว (ค่าเดิมกลับมาแล้ว ไม่ต้องเก็บ)"""
    p = snapshot_path(home)
    if p.exists():
        try:
            p.unlink()
            return True
        except OSError:
            return False
    return False


# ─────────────────────────────────────── diagnostics ──
def current_env_proxy(environ: dict | None = None) -> dict[str, str]:
    env = environ if environ is not None else os.environ
    out = {}
    for k in ("http_proxy", "https_proxy", "HTTP_PROXY", "HTTPS_PROXY", "all_proxy", "ALL_PROXY"):
        v = env.get(k)
        if v:
            out[k] = v
    return out


def describe(state: ProxyState) -> str:
    if not state.enabled:
        return "ปิดอยู่"
    return f"เปิด: {state.url()}"


def main_selftest() -> int:
    """รันด้วย --selftest เพื่อตรวจว่า core ทำงานโดยไม่ต้องมีจอ"""
    st = ProxyState(host="127.0.0.1", port=8080, enabled=True)
    assert st.validate() == [], st.validate()
    assert "http://127.0.0.1:8080" == st.url()
    cmds = build_gsettings_set(st)
    assert any("mode" in c and "manual" in c for c in cmds)
    env = build_env_vars(st)
    assert env["http_proxy"] == "http://127.0.0.1:8080"
    pf = parse_firefox_prefs(
        'user_pref("network.proxy.type", 1);\n'
        'user_pref("network.proxy.http", "10.0.0.5");\n'
        'user_pref("network.proxy.http_port", 3128);'
    )
    assert pf["type"] == 1 and pf["http_host"] == "10.0.0.5" and pf["http_port"] == 3128, pf
    print(f"{APP} {VERSION}: core OK")
    return 0


if __name__ == "__main__":
    raise SystemExit(main_selftest())
