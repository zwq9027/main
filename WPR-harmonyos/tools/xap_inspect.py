#!/usr/bin/env python3
"""XAP preflight inspector for the WPR -> HarmonyOS port.

A WP7/8 XAP is a ZIP containing WMAppManifest.xml and managed .NET assemblies.
HarmonyOS 5+ forbids JIT for third-party runtimes, so before attempting either
a pure-interpreter or a static-compilation pipeline we must know whether a XAP
contains pure-IL assemblies or mixed-mode native ARM code.

This tool parses PE/CLI headers with the standard library only (no Mono.Cecil
required) and emits a JSON compatibility report.

Usage:
    python3 xap_inspect.py path/to/game.xap [--json out.json]
"""

import argparse
import io
import json
import struct
import sys
import xml.etree.ElementTree as ET
import zipfile

COMIMAGE_FLAGS_ILONLY = 0x00000001
COMIMAGE_FLAGS_32BITREQUIRED = 0x00000002
COMIMAGE_FLAGS_STRONGNAMESIGNED = 0x00000008
COMIMAGE_FLAGS_32BITPREFERRED = 0x00020000

PE32_MAGIC = 0x10B
PE32PLUS_MAGIC = 0x20B
CLI_DIRECTORY_INDEX = 14
IMAGE_FILE_MACHINE_ARM = 0x01C0
IMAGE_FILE_MACHINE_ARMNT = 0x01C4
IMAGE_FILE_MACHINE_I386 = 0x014C


def rva_to_offset(rva, sections):
    for virtual_address, virtual_size, raw_size, raw_pointer in sections:
        span = max(virtual_size, raw_size)
        if virtual_address <= rva < virtual_address + span:
            delta = rva - virtual_address
            if delta < raw_size:
                return raw_pointer + delta
    return None


def parse_cli_header(data):
    """Return a dict describing the CLI header, or None if not a .NET PE."""
    if len(data) < 0x40 or data[:2] != b"MZ":
        return None
    pe_offset = struct.unpack_from("<I", data, 0x3C)[0]
    if pe_offset + 24 > len(data) or data[pe_offset:pe_offset + 4] != b"PE\0\0":
        return None

    coff = pe_offset + 4
    machine, num_sections, _, _, _, opt_size, characteristics = struct.unpack_from(
        "<HHIIIHH", data, coff
    )
    opt = coff + 20
    if opt + 2 > len(data):
        return None
    magic = struct.unpack_from("<H", data, opt)[0]
    if magic == PE32_MAGIC:
        dd_offset = opt + 96
    elif magic == PE32PLUS_MAGIC:
        dd_offset = opt + 112
    else:
        return None

    cli_dir = dd_offset + CLI_DIRECTORY_INDEX * 8
    if cli_dir + 8 > len(data):
        return None
    cli_rva, cli_size = struct.unpack_from("<II", data, cli_dir)
    if cli_rva == 0 or cli_size < 72:
        return None

    sections = []
    sec = opt + opt_size
    for i in range(num_sections):
        base = sec + i * 40
        if base + 40 > len(data):
            break
        virtual_size, virtual_address, raw_size, raw_pointer = struct.unpack_from(
            "<IIII", data, base + 8
        )
        sections.append((virtual_address, virtual_size, raw_size, raw_pointer))

    cli_off = rva_to_offset(cli_rva, sections)
    if cli_off is None or cli_off + 72 > len(data):
        return None
    cb, major, minor, md_rva, md_size, flags, entry_token = struct.unpack_from(
        "<IHHIIII", data, cli_off
    )
    return {
        "machine": hex(machine),
        "il_only": bool(flags & COMIMAGE_FLAGS_ILONLY),
        "32bit_required": bool(flags & COMIMAGE_FLAGS_32BITREQUIRED),
        "32bit_preferred": bool(flags & COMIMAGE_FLAGS_32BITPREFERRED),
        "strong_name_signed": bool(flags & COMIMAGE_FLAGS_STRONGNAMESIGNED),
        "runtime_version": f"{major}.{minor}",
        "entry_point_token": hex(entry_token),
        "metadata_size": md_size,
        "characteristics": hex(characteristics),
    }


def decode_manifest(raw):
    for encoding in ("utf-16", "utf-8", "utf-16-le"):
        try:
            text = raw.decode(encoding)
            root = ET.fromstring(text)
            app = root.find("App")
            if app is None:
                for elem in root.iter():
                    if elem.tag.endswith("App"):
                        app = elem
                        break
            if app is None:
                return None
            return {
                "title": app.attrib.get("Title"),
                "author": app.attrib.get("Author"),
                "publisher": app.attrib.get("Publisher"),
                "version": app.attrib.get("Version"),
                "product_id": app.attrib.get("ProductID"),
                "runtime_type": app.attrib.get("RuntimeType"),
                "app_platform_version": root.attrib.get("AppPlatformVersion"),
                "icon_path": app.attrib.get("IconPath"),
            }
        except (UnicodeError, ET.ParseError):
            continue
    return None


def inspect_xap(path):
    result = {
        "file": path,
        "manifest": None,
        "assemblies": [],
        "native_binaries": [],
        "warnings": [],
    }
    with zipfile.ZipFile(path) as zf:
        names = zf.namelist()
        for name in names:
            lower = name.lower()
            if lower.endswith("wmappmanifest.xml"):
                manifest = decode_manifest(zf.read(name))
                if manifest:
                    result["manifest"] = manifest
                else:
                    result["warnings"].append(f"unreadable manifest: {name}")
            elif lower.endswith(".dll") or lower.endswith(".exe"):
                blob = zf.read(name)
                cli = parse_cli_header(blob)
                if cli is None:
                    result["native_binaries"].append(
                        {"name": name, "size": len(blob), "kind": "unmanaged-or-obfuscated"}
                    )
                    result["warnings"].append(
                        f"non-managed PE (native or packed): {name}"
                    )
                else:
                    result["assemblies"].append({"name": name, "size": len(blob), **cli})
                    if not cli["il_only"]:
                        result["warnings"].append(
                            f"mixed-mode assembly (contains native code): {name}"
                        )
            elif lower.endswith((".arm", ".x86", ".so", ".bin")):
                result["native_binaries"].append(
                    {"name": name, "size": len(blob), "kind": "native-blob"}
                )

    if result["manifest"] is None:
        result["warnings"].append("WMAppManifest.xml missing: not a valid WP XAP")
    rt = (result["manifest"] or {}).get("runtime_type", "")
    if rt and rt.lower() != "xna":
        result["warnings"].append(
            f"RuntimeType={rt}: WPR only supports XNA, not Silverlight"
        )

    managed = result["assemblies"]
    result["summary"] = {
        "xna": bool(rt and rt.lower() == "xna"),
        "pure_il": bool(managed) and all(a["il_only"] for a in managed),
        "has_native_code": bool(result["native_binaries"]) or any(
            not a["il_only"] for a in managed
        ),
        "assembly_count": len(managed),
        "portable_to_interpreter": bool(managed)
        and all(a["il_only"] for a in managed)
        and not result["native_binaries"]
        and bool(rt and rt.lower() == "xna"),
    }
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("xap", help="path to a WP7/8 .xap file")
    parser.add_argument("--json", dest="json_out", help="write report to JSON file")
    args = parser.parse_args()
    report = inspect_xap(args.xap)
    text = json.dumps(report, indent=2, ensure_ascii=False)
    if args.json_out:
        with open(args.json_out, "w", encoding="utf-8") as fh:
            fh.write(text + "\n")
    print(text)
    return 0 if report["summary"]["portable_to_interpreter"] else 1


if __name__ == "__main__":
    sys.exit(main())
