#!/usr/bin/env python3
"""Synthetic fixtures for xap_inspect.py (no real game XAP needed)."""

import os
import struct
import sys
import tempfile
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import xap_inspect


def make_minimal_cli_pe(il_only=True, machine=0x014C):
    """Build a minimal PE32 file with a valid COR20 (CLI) header."""
    buf = bytearray(0x400)
    buf[0:2] = b"MZ"
    struct.pack_into("<I", buf, 0x3C, 0x80)  # e_lfanew
    buf[0x80:0x84] = b"PE\0\0"
    # COFF: Machine, NumberOfSections=1, ..., SizeOfOptionalHeader=0xE0
    struct.pack_into("<HHIIIHH", buf, 0x84, machine, 1, 0, 0, 0, 0xE0, 0x0102)
    opt = 0x98
    struct.pack_into("<H", buf, opt, 0x10B)  # PE32
    # Section 1: .text at RVA 0x2000, raw 0x200, size 0x200
    sec = opt + 0xE0
    buf[sec:sec + 8] = b".text\0\0\0"
    struct.pack_into("<IIII", buf, sec + 8, 0x200, 0x2000, 0x200, 0x200)
    # Data directory entry 14 (CLI) -> RVA 0x2000, size 0x48
    cli_dir = opt + 96 + 14 * 8
    struct.pack_into("<II", buf, cli_dir, 0x2000, 0x48)
    # COR20 header at file offset 0x200
    flags = xap_inspect.COMIMAGE_FLAGS_ILONLY if il_only else 0
    struct.pack_into("<IHHIIII", buf, 0x200, 0x48, 2, 5, 0x3000, 0x100, flags, 0)
    return bytes(buf)


def make_xap(path, il_only=True):
    manifest = (
        '<?xml version="1.0" encoding="utf-16"?>'
        '<Deployment AppPlatformVersion="8.0" xmlns="http://schemas.microsoft.com/windowsphone/2009/deployment">'
        '<App Author="Test" Title="XNA Smoke Test" ProductID="{00000000-0000-0000-0000-000000000001}" '
        'Publisher="Test" RuntimeType="XNA" Version="1.0.0.0">'
        '<IconPath IsRelative="true" IsResource="false">PhoneGameThumb.png</IconPath>'
        '</App></Deployment>'
    ).encode("utf-16")
    with zipfile.ZipFile(path, "w") as zf:
        zf.writestr("WMAppManifest.xml", manifest)
        zf.writestr("PhoneGameThumb.png", b"\x89PNG\r\n\x1a\n")
        zf.writestr("Game.dll", make_minimal_cli_pe(il_only=il_only))


def main():
    with tempfile.TemporaryDirectory() as tmp:
        pure = os.path.join(tmp, "pure.xap")
        mixed = os.path.join(tmp, "mixed.xap")
        make_xap(pure, il_only=True)
        make_xap(mixed, il_only=False)

        r1 = xap_inspect.inspect_xap(pure)
        assert r1["manifest"]["title"] == "XNA Smoke Test", r1
        assert r1["manifest"]["runtime_type"] == "XNA", r1
        assert len(r1["assemblies"]) == 1, r1
        assert r1["assemblies"][0]["il_only"] is True, r1
        assert r1["summary"]["portable_to_interpreter"] is True, r1
        assert not r1["warnings"], r1

        r2 = xap_inspect.inspect_xap(mixed)
        assert r2["assemblies"][0]["il_only"] is False, r2
        assert r2["summary"]["portable_to_interpreter"] is False, r2
        assert any("mixed-mode" in w for w in r2["warnings"]), r2

        # PE header parsing sanity
        cli = xap_inspect.parse_cli_header(make_minimal_cli_pe())
        assert cli["runtime_version"] == "2.5", cli
        assert cli["il_only"] is True, cli
        assert cli["32bit_required"] is False, cli

    print("PASS: synthetic XAP / PE-CLI preflight tests")


if __name__ == "__main__":
    main()
