#!/usr/bin/env python3
"""xcresulttool が書き出した添付を、テストで付けた名前のファイルへ写す。

使い方: collect_attachments.py <書き出し先フォルダ> <写す先フォルダ>
"""
import json
import re
import shutil
import sys
from pathlib import Path


def main():
    source = Path(sys.argv[1])
    destination = Path(sys.argv[2])
    destination.mkdir(parents=True, exist_ok=True)

    manifest = json.loads((source / "manifest.json").read_text(encoding="utf-8"))
    copied = 0

    def walk(node):
        nonlocal copied
        if isinstance(node, dict):
            exported = node.get("exportedFileName")
            readable = node.get("suggestedHumanReadableName")
            if exported and readable and (source / exported).exists():
                # 「01-home_0_<UUID>.png」から連番と UUID を落とす
                name = re.sub(r"_\d+_[0-9A-Fa-f-]{36}(?=\.[^.]+$)", "", readable)
                # 成果物に使えない文字（引用符、コロンなど）を落とす。失敗時の添付の名前に入る
                name = re.sub(r'["`:<>|*?\\/\r\n]+', "_", name).strip() or exported
                shutil.copyfile(source / exported, destination / name)
                copied += 1
            for value in node.values():
                walk(value)
        elif isinstance(node, list):
            for value in node:
                walk(value)

    walk(manifest)
    print(f"{copied} 件の添付を {destination} へ写した")


if __name__ == "__main__":
    main()
