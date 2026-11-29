#!/usr/bin/env python3
"""ตรวจ Kotlin แบบเบา ๆ โดยไม่ต้องมี JDK — ใช้ใน CI และ local

ตรวจ: วงเล็บ/ปีกกา/วงเล็บเหลี่ยมสมดุล (ข้ามคอมเมนต์/สตริง), package ถูก,
      ไม่มี TODO ที่หลงมา, ไฟล์ต้องลงท้ายด้วยปีกกาปิดของคลาส/ออบเจกต์
"""
from __future__ import annotations
import pathlib
import re
import sys


def strip_noise(src: str) -> str:
    """ลบคอมเมนต์และเนื้อในสตริง เพื่อนับวงเล็บได้ถูก"""
    out = []
    i, n = 0, len(src)
    in_line = in_block = False
    in_str = in_raw = False
    while i < n:
        c = src[i]
        nxt = src[i + 1] if i + 1 < n else ""
        if in_line:
            if c == "\n":
                in_line = False
                out.append(c)
            i += 1
            continue
        if in_block:
            if c == "*" and nxt == "/":
                in_block = False
                i += 2
                continue
            i += 1
            continue
        if in_str:
            if c == "\\":
                i += 2
                continue
            if c == '"':
                in_str = False
            i += 1
            continue
        if in_raw:
            if c == '"' and src[i : i + 3] == '"""':
                in_raw = False
                i += 3
                continue
            i += 1
            continue
        # ปกติ
        if c == "/" and nxt == "/":
            in_line = True
            i += 2
            continue
        if c == "/" and nxt == "*":
            in_block = True
            i += 2
            continue
        if c == '"' and src[i : i + 3] == '"""':
            in_raw = True
            i += 3
            continue
        if c == '"':
            in_str = True
            i += 1
            continue
        out.append(c)
        i += 1
    return "".join(out)


def check_file(p: pathlib.Path) -> list[str]:
    errs: list[str] = []
    raw = p.read_text(encoding="utf-8")
    code = strip_noise(raw)
    for open_c, close_c in (("{", "}"), ("(", ")"), ("[", "]")):
        a, b = code.count(open_c), code.count(close_c)
        if a != b:
            errs.append(f"{open_c}{close_c} ไม่สมดุล ({a} vs {b})")
    if "package " not in raw:
        errs.append("ไม่มี package")
    elif not re.search(r"^package\s+com\.motorboy\.studio\.arenaproxywifi", raw, re.M):
        errs.append("package ไม่ได้อยู่ใน com.motorboy.studio.arenaproxywifi")
    # ห้ามตัวอักษรซ้ำแบบ "Colors = card" ในชื่อพารามิเตอร์ (style)
    if re.search(r"Card\(Colors =", raw):
        errs.append("ใช้ชื่อพารามิเตอร์ Colors ควรเป็น color/surface")
    if re.search(r"\bTODO\(|FIXME", raw):
        errs.append("มี TODO/FIXME ค้าง")
    if not code.strip().endswith("}"):
        errs.append("ไฟล์ไม่ลงท้ายด้วย } (อาจถูกตัดกลางคัน)")
    return errs


def main(argv: list[str]) -> int:
    root = pathlib.Path(argv[1] if len(argv) > 1 else "android/arena-proxy-wifi")
    files = sorted(root.rglob("*.kt"))
    if not files:
        print(f"ไม่พบไฟล์ .kt ใน {root}", file=sys.stderr)
        return 1
    bad = 0
    for p in files:
        errs = check_file(p)
        if errs:
            bad += 1
            print(f"✖ {p.relative_to(root)}")
            for e in errs:
                print(f"    · {e}")
        else:
            print(f"✔ {p.relative_to(root)}")
    print(f"\n{len(files) - bad}/{len(files)} ไฟล์ผ่าน")
    return 0 if bad == 0 else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
