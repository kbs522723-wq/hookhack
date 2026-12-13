#!/usr/bin/env python3
"""利用できる iPhone シミュレータを1台選び、UDID を標準出力へ書く。

端末がある最新の iOS ランタイムから、望みの機種を順に探す。
望みの機種が無ければ、同じランタイムで iPhone 17 Pro を作る。
"""
import json
import os
import re
import subprocess
import sys

PREFERRED = ["iPhone 17 Pro", "iPhone 18 Pro", "iPhone 17", "iPhone Air"]


def runtime_version(key):
    match = re.search(r"iOS-(\d+)-(\d+)(?:-(\d+))?$", key)
    if not match:
        return None
    return tuple(int(part or 0) for part in match.groups())


def log(message):
    print(message, file=sys.stderr)


def main():
    raw = subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"])
    devices_by_runtime = json.loads(raw).get("devices", {})

    # PICK_IOS_MAJOR=26 のように渡すと、その系列のランタイムだけから選ぶ
    wanted_major = os.environ.get("PICK_IOS_MAJOR")
    runtimes = []
    for key, devices in devices_by_runtime.items():
        version = runtime_version(key)
        if version is None:
            continue
        if wanted_major and str(version[0]) != wanted_major:
            continue
        iphones = [d for d in devices if d.get("name", "").startswith("iPhone")]
        runtimes.append((version, key, iphones))
    if not runtimes:
        sys.exit("iOS のシミュレータが見つからない")
    runtimes.sort(reverse=True)

    for version, key, iphones in runtimes:
        by_name = {d["name"]: d for d in iphones}
        for name in PREFERRED:
            if name in by_name:
                log(f"選んだ端末: {name} / iOS {'.'.join(map(str, version))}")
                print(by_name[name]["udid"])
                return
        try:
            udid = subprocess.check_output(
                ["xcrun", "simctl", "create", "HookHack iPhone 17 Pro", "iPhone 17 Pro", key],
                text=True,
                stderr=subprocess.STDOUT,
            ).strip()
            log(f"作った端末: iPhone 17 Pro / iOS {'.'.join(map(str, version))}")
            print(udid)
            return
        except subprocess.CalledProcessError as error:
            log(f"iPhone 17 Pro を作れなかった（{key}）: {error.output.strip()}")
        if iphones:
            log(f"選んだ端末: {iphones[0]['name']} / iOS {'.'.join(map(str, version))}")
            print(iphones[0]["udid"])
            return

    sys.exit("iPhone のシミュレータが見つからない")


if __name__ == "__main__":
    main()
