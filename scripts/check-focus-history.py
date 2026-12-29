#!/usr/bin/env python3
"""Run the production focus store against a disposable defaults suite and directory."""
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory() as folder:
    probe = Path(folder) / "FocusHistoryChecks"
    env = dict(os.environ)
    env.setdefault("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer")
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "boringNotch/models/FocusHistory.swift",
                    "scripts/FocusHistoryChecks.swift", "-o", probe], cwd=root, env=env, check=True)
    subprocess.run([probe], check=True)
