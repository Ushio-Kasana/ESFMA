#!/usr/bin/env python3
"""Helper for scripts/e2e_test.sh: pick test apps, snapshot data, verify data."""
import hashlib
import json
import os
import stat
import sys


def parse_scan(path):
    volumes, apps = [], []
    current = None
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            parts = line.rstrip("\n").split("\t")
            if not parts:
                continue
            if parts[0] == "VOL" and len(parts) >= 5:
                volumes.append({"name": parts[1], "path": parts[2], "uuid": parts[3], "free": int(parts[4])})
            elif parts[0] == "APP" and len(parts) >= 6:
                current = {"path": parts[1], "bid": parts[2], "name": parts[3],
                           "mas": parts[4] == "MAS", "running": parts[5] == "1", "items": []}
                apps.append(current)
            elif parts[0] == "ITEM" and len(parts) >= 6 and current is not None:
                current["items"].append({"path": parts[1], "managed": parts[2] == "1",
                                         "local": parts[3] == "1", "reachable": parts[4] == "1",
                                         "status": parts[5]})
    return volumes, apps


def folder_size(path):
    total = 0
    for root, _dirs, files in os.walk(path, followlinks=False):
        for name in files:
            fp = os.path.join(root, name)
            try:
                st = os.lstat(fp)
                if stat.S_ISREG(st.st_mode):
                    total += st.st_size
            except OSError:
                pass
    return total


def pick():
    _, apps = parse_scan(sys.argv[2])
    mas, nonmas = [], []
    for a in apps:
        local_items = [i for i in a["items"] if i["local"]]
        if not local_items or a["running"]:
            continue
        size = sum(folder_size(i["path"]) for i in local_items)
        a["size"] = size
        if a["mas"]:
            mas.append(a)
        else:
            nonmas.append(a)
    mas_ok = sorted([a for a in mas if a["size"] >= 200_000], key=lambda a: a["size"])
    # A realistic but small non-App-Store app: 5 MB to 2 GB, smallest first.
    nonmas_ok = sorted([a for a in nonmas if 5_000_000 <= a["size"] <= 2_000_000_000], key=lambda a: a["size"])
    print("MAS_APPS_ALL\t" + ", ".join("%s (%s, %.1f MB)" % (a["name"], a["bid"], a["size"] / 1e6) for a in mas))
    print("NONMAS_CANDIDATES\t" + ", ".join("%s (%.1f MB)" % (a["name"], a["size"] / 1e6) for a in nonmas_ok))
    if mas_ok:
        print("PICK_MAS\t" + mas_ok[0]["path"])
    if nonmas_ok:
        print("PICK_NONMAS\t" + nonmas_ok[0]["path"])
    return 0


def snapshot(scanfile, app_path, out_json):
    _, apps = parse_scan(scanfile)
    app = next((a for a in apps if a["path"] == app_path), None)
    if app is None:
        print("app not in scan output: " + app_path, file=sys.stderr)
        return 1
    manifest = {}
    for item in app["items"]:
        if not item["local"]:
            continue
        base = item["path"]
        entries = {}
        for root, dirs, files in os.walk(base, followlinks=False):
            for name in sorted(files) + sorted(dirs):
                fp = os.path.join(root, name)
                rel = os.path.relpath(fp, base)
                try:
                    st = os.lstat(fp)
                except OSError:
                    continue
                if stat.S_ISLNK(st.st_mode):
                    entries[rel] = "link:" + os.readlink(fp)
                elif stat.S_ISREG(st.st_mode):
                    h = hashlib.sha256()
                    with open(fp, "rb") as f:
                        for chunk in iter(lambda: f.read(1024 * 1024), b""):
                            h.update(chunk)
                    entries[rel] = "file:%d:%s" % (st.st_size, h.hexdigest())
        if not entries:
            continue
        manifest[base] = entries
    if not manifest:
        print("no local data files to snapshot for " + app_path, file=sys.stderr)
        return 1
    with open(out_json, "w") as f:
        json.dump({"app": app_path, "name": app["name"], "items": manifest}, f, indent=1)
    print("snapshot: %d folder(s), %d entries -> %s" % (len(manifest), sum(len(v) for v in manifest.values()), out_json))
    return 0


def current_entries(base):
    entries = {}
    for root, dirs, files in os.walk(base, followlinks=False):
        for name in sorted(files) + sorted(dirs):
            fp = os.path.join(root, name)
            rel = os.path.relpath(fp, base)
            try:
                st = os.lstat(fp)
            except OSError:
                continue
            if stat.S_ISLNK(st.st_mode):
                entries[rel] = "link:" + os.readlink(fp)
            elif stat.S_ISREG(st.st_mode):
                h = hashlib.sha256()
                with open(fp, "rb") as f:
                    for chunk in iter(lambda: f.read(1024 * 1024), b""):
                        h.update(chunk)
                entries[rel] = "file:%d:%s" % (st.st_size, h.hexdigest())
    return entries


def check(scanfile, app_path, manifest_json, mode):
    with open(manifest_json) as f:
        manifest = json.load(f)
    _, apps = parse_scan(scanfile)
    app = next((a for a in apps if a["path"] == app_path), None)
    if app is None:
        print("FAIL app not in scan output: " + app_path)
        return 1
    fails = 0
    items = {i["path"]: i for i in app["items"]}
    for base, expected in manifest["items"].items():
        item = items.get(base)
        if item is None:
            print("FAIL missing from ESFMA list: " + base)
            fails += 1
            continue
        if mode == "usb":
            if not (item["managed"] and item["reachable"]):
                print("FAIL not linked to USB: %s (%s)" % (base, item["status"]))
                fails += 1
                continue
        elif mode == "local":
            if not item["local"] or item["managed"]:
                print("FAIL not a local folder again: %s (%s)" % (base, item["status"]))
                fails += 1
                continue
        actual = current_entries(base)
        if actual != expected:
            missing = sorted(set(expected) - set(actual))
            extra = sorted(set(actual) - set(expected))
            changed = sorted(k for k in expected if k in actual and actual[k] != expected[k])
            print("FAIL content differs for %s: %d missing, %d extra, %d changed" % (base, len(missing), len(extra), len(changed)))
            for k in (missing[:3] + changed[:3] + extra[:3]):
                print("     " + k)
            fails += 1
        else:
            print("PASS %s (%s): %d entries match the snapshot" % (base, item["status"], len(expected)))
    return 1 if fails else 0


def main():
    if len(sys.argv) < 2:
        print("usage: e2e_verify.py pick <scan> | snapshot <scan> <app> <out> | check <scan> <app> <manifest> usb|local")
        return 2
    cmd = sys.argv[1]
    if cmd == "pick":
        return pick()
    if cmd == "snapshot" and len(sys.argv) == 5:
        return snapshot(sys.argv[2], sys.argv[3], sys.argv[4])
    if cmd == "check" and len(sys.argv) == 6:
        return check(sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5])
    print("bad arguments", file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
