#!/usr/bin/env python3
"""Compatibility entrypoint for the modular HELIOS packaging build."""

import subprocess
import sys
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


def main() -> None:
    subprocess.run([sys.executable, str(ROOT / "scripts" / "build_packages.py")], check=True)
    installer = ROOT / "install.lua"
    # Embed the canonical compatibility module into the standalone bootstrap.
    contents = installer.read_text(encoding="utf-8")
    start, end = "-- BEGIN GENERATED COMPAT", "-- END GENERATED COMPAT"
    prefix, rest = contents.split(start, 1)
    _, suffix = rest.split(end, 1)
    compat = (ROOT / "src" / "runtime" / "platform.lua").read_text(encoding="utf-8")
    installer.write_text(prefix + start + "\nlocal compat = (function()\n" + compat +
                         "end)()\n" + end + suffix, encoding="utf-8", newline="\n")
    probe = ROOT / "runtime_probe.lua"
    probe.write_text("-- Standalone, read-only HELIOS runtime diagnostic. Generated; do not edit.\n"
                     "local runtime = (function()\n" + compat + "end)()\n"
                     "local phase = (...) == \"bootstrap\" and \"bootstrap\" or \"runtime\"\n"
                     "runtime.showReport(runtime.inspect(nil, phase))\n", encoding="utf-8", newline="\n")
    print(f"Runtime probe: {probe.stat().st_size} bytes ({probe.name})")
    print(f"Modular bootstrap: {installer.stat().st_size} bytes ({installer.name})")


if __name__ == "__main__":
    main()
