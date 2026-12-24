#!/usr/bin/env python3
"""Check the DT_NEEDED closure of the native libraries packaged inside a .hap.

Every NEEDED entry of every libs/arm64-v8a/*.so must be either another library
packaged in the same directory or a system library provided by OpenHarmony.
Also verifies ELF64 AArch64 and optionally required symbols.
"""
import argparse
import json
import os
import subprocess
import sys

# System libraries that exist on an OpenHarmony 5.0 (API 12) device.
SYSTEM_LIBS = {
    "libc.so", "libm.so", "libdl.so", "libpthread.so", "librt.so",
    "ld-musl-aarch64.so.1", "libunwind.so",
    "libace_napi.z.so", "libhilog_ndk.z.so", "libace_ndk.z.so",
    "libhitrace_ndk.z.so", "libnative_window.so", "libnative_buffer.so",
    "libEGL.so", "libGLESv2.so", "libGLESv3.so", "libOpenSLES.so",
    "libz.so", "libmmi.so", "libipc_capi.so", "libability_access_control.so",
    "libbundle_ndk.z.so", "libasset_ndk.z.so", "libffrt.z.so",
    "libcJSON.so", "libhilog.so",
}


def readelf_dynamic(readelf, path):
    p = subprocess.run([readelf, "-d", path], capture_output=True, text=True)
    needed, soname, runpath = [], "", ""
    for line in p.stdout.splitlines():
        if "(NEEDED)" in line:
            needed.append(line.split("[", 1)[1].split("]", 1)[0])
        elif "(SONAME)" in line:
            soname = line.split("[", 1)[1].split("]", 1)[0]
        elif "(RUNPATH)" in line or "(RPATH)" in line:
            runpath = line.split("[", 1)[1].split("]", 1)[0]
    return needed, soname, runpath


def elf_header(readelf, path):
    p = subprocess.run([readelf, "-h", path], capture_output=True, text=True)
    cls = mach = typ = ""
    for line in p.stdout.splitlines():
        s = line.strip()
        if s.startswith("Class:"):
            cls = s.split(":", 1)[1].strip()
        elif s.startswith("Machine:"):
            mach = s.split(":", 1)[1].strip()
        elif s.startswith("Type:"):
            typ = s.split(":", 1)[1].strip()
    return cls, mach, typ


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--readelf", required=True)
    ap.add_argument("--nm", default="")
    ap.add_argument("--libs-dir", required=True)
    ap.add_argument("--require-symbol", action="append", default=[],
                    help="symbol that must be present in ANY audited lib (e.g. octave)")
    ap.add_argument("--require-in", action="append", default=[],
                    help="name=path pairs are not used; kept for CLI compat")
    ap.add_argument("--json", default="")
    a = ap.parse_args()

    d = a.libs_dir
    if not os.path.isdir(d):
        print("libs dir missing:", d)
        return 2
    files = sorted(f for f in os.listdir(d) if f.endswith(".so") or ".so." in f)
    packaged = set(files)
    # also allow SONAME aliases that point at packaged files
    info = {}
    ok = True
    for f in files:
        path = os.path.join(d, f)
        needed, soname, runpath = readelf_dynamic(a.readelf, path)
        cls, mach, typ = elf_header(a.readelf, path)
        elf_ok = (cls == "ELF64") and ("AArch64" in mach) and ("DYN" in typ)
        if not elf_ok:
            ok = False
            print(f"BAD ELF: {f}: class={cls} machine={mach} type={typ}")
        missing = []
        for n in needed:
            if n in packaged or n in SYSTEM_LIBS:
                continue
            missing.append(n)
        if missing:
            ok = False
        info[f] = {
            "needed": needed, "soname": soname, "runpath": runpath,
            "class": cls, "machine": mach, "type": typ, "missing_needed": missing,
        }
        print(f"[{f}] {cls} {mach} {typ[:12]} NEEDED={needed} "
              f"SONAME={soname or '-'} RUNPATH={runpath or '-'} missing={missing}")

    all_defined = set()
    if a.nm and a.require_symbol:
        for f in files:
            path = os.path.join(d, f)
            p = subprocess.run([a.nm, "-D", "--defined-only", path],
                               capture_output=True, text=True)
            for line in p.stdout.splitlines():
                parts = line.split()
                if parts:
                    all_defined.add(parts[-1])
        for s in a.require_symbol:
            present = any(s in sym for sym in all_defined)
            print(f"require symbol '{s}' ({'FOUND' if present else 'MISSING'})")
            if not present:
                ok = False

    report = {"ok": ok, "libs": info, "symbols_checked": a.require_symbol,
              "symbol_count": len(all_defined)}
    if a.json:
        with open(a.json, "w") as fh:
            json.dump(report, fh, indent=2)
    print("NEEDED_CLOSURE_" + ("OK" if ok else "FAILED"))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
