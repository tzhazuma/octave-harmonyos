#!/usr/bin/env python3
"""Audit dynamic undefined symbols of OpenHarmony (musl) shared libraries.

Every non-weak undefined dynamic symbol of the audited --lib files must be
defined by one of the other --lib files or by one of the --system-lib files
(libc.so stub, libc++_shared.so, ...).
"""
import argparse
import json
import os
import subprocess
import sys


def run(nm, args):
    p = subprocess.run([nm, "-D"] + args, capture_output=True, text=True)
    return p.stdout.splitlines()


def undefined_syms(nm, path):
    weak, strong = set(), set()
    for line in run(nm, ["-u", path]):
        parts = line.split()
        if len(parts) < 2:
            continue
        typ, name = parts[-2], parts[-1]
        if typ == "w":
            weak.add(name)
        elif typ == "U":
            strong.add(name)
    return strong, weak


def defined_syms(nm, path):
    out = set()
    for line in run(nm, ["--defined-only", path]):
        parts = line.split()
        if len(parts) < 3:
            continue
        typ, name = parts[-2], parts[-1]
        if typ in ("T", "D", "B", "R", "W", "V", "G", "C", "i", "u"):
            out.add(name)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--nm", required=True)
    ap.add_argument("--lib", action="append", default=[])
    ap.add_argument("--system-lib", action="append", default=[])
    ap.add_argument("--json", default="")
    a = ap.parse_args()

    nm = a.nm
    libs = [p for p in a.lib if os.path.exists(p)]
    missing_inputs = [p for p in a.lib if not os.path.exists(p)]
    if missing_inputs:
        print("MISSING INPUT LIB:", missing_inputs)
        return 2

    provided = set()
    for p in a.system_lib:
        if os.path.exists(p):
            provided |= defined_syms(nm, p)
        else:
            print(f"WARN: system lib not found: {p}")

    own_defined = {}
    for p in libs:
        own_defined[p] = defined_syms(nm, p)
        provided |= own_defined[p]

    report = {"libs": {}, "system_libs": a.system_lib, "ok": True}
    total_missing = 0
    for p in libs:
        strong, weak = undefined_syms(nm, p)
        missing = sorted(s for s in strong if s not in provided)
        own = own_defined[p]
        print(f"[{os.path.basename(p)}] undefined_strong={len(strong)} weak={len(weak)} "
              f"defined={len(own)} missing={len(missing)}")
        if missing:
            total_missing += len(missing)
            report["ok"] = False
            for s in missing[:60]:
                print("   MISSING:", s)
        report["libs"][os.path.basename(p)] = {
            "undefined_strong": len(strong),
            "weak": len(weak),
            "defined": len(own),
            "missing": missing,
        }
    report["total_missing"] = total_missing
    if a.json:
        with open(a.json, "w") as f:
            json.dump(report, f, indent=2)
    print("AUDIT_" + ("OK" if report["ok"] else "FAILED") + f" missing={total_missing}")
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
