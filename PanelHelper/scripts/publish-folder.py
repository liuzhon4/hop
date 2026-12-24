#!/usr/bin/env python3
"""Publish a folder path for PanelHelper's shared FolderSource (file-manager bridge)."""
import json
import os
import sys
import time
from pathlib import Path

if len(sys.argv) < 2:
    print("usage: publish-folder.py <directory>", file=sys.stderr)
    sys.exit(2)
folder = Path(sys.argv[1]).expanduser().resolve()
if not folder.is_dir():
    print(f"not a directory: {folder}", file=sys.stderr)
    sys.exit(1)
target = Path(
    os.environ.get("PANEL_HELPER_SHARED_FOLDER_FILE")
    or Path.home() / "Library/Application Support/com.liuzhon4.hop/shared-folder.json"
)
target.parent.mkdir(parents=True, exist_ok=True)
tmp = target.with_suffix(target.suffix + ".tmp")
tmp.write_text(
    json.dumps({"path": str(folder), "updatedAt": time.time()}, ensure_ascii=False, indent=2) + "\n",
    encoding="utf-8",
)
os.replace(tmp, target)
print(f"published {folder} -> {target}")
