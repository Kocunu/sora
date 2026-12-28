#!/usr/bin/env python3
"""Offline launch preflight. Use an isolated home and never submit a valid game."""
import fcntl
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

exe = Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory(prefix="SORA-launch-", dir=Path.cwd()) as home:
    home = Path(home).resolve()
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home))

    def invoke(code, *args):
        process = subprocess.run([exe, *args], env=env, capture_output=True, timeout=8)
        if process.returncode != code:
            raise RuntimeError(f"Expected {code}, got {process.returncode} for {args}")
        return process.stdout

    info = json.loads(invoke(0, "--sora-info"))
    root = home / "Library/Application Support/SORA"
    assert Path(info["dataRoot"]) == root
    assert info["protocol"] == 1 and "singleGame" in info["capabilities"]
    assert info["directories"]["states"] == "states"
    assert not root.exists()
    rom = home / "invalid test.3ds"
    invoke(64, "--sora-info", "--sora-rom")
    invoke(64, "--sora-rom", "relative.3ds")
    invoke(64, "--fresh-shaders")
    invoke(66, "--sora-rom", rom)
    rom.write_bytes(b"fixture")
    invoke(75, "--sora-rom", rom)
    root.mkdir(parents=True)
    (root / ".sora-profile").touch()
    invoke(66, "--sora-rom", rom, "--sora-root", root)
    external = home / "Separate data"
    external.mkdir()
    invoke(66, "--sora-rom", rom, "--sora-root", external)
    (external / ".sora-profile").touch()
    alias = home / "alias"
    alias.symlink_to(external, target_is_directory=True)
    invoke(66, "--sora-rom", rom, "--sora-root", alias)
    with (external / ".sora-session.lock").open("xb") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        invoke(75, "--sora-rom", rom, "--sora-root", external, "--fresh-shaders")
    with (root / ".sora-session.lock").open("xb") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        invoke(75, "--sora-rom", rom)
        invoke(75)
    print("SORA launcher preflight passed")
