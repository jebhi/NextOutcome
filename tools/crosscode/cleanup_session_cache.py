"""Remove only exact temporary directories created by this session; keep shared caches."""
from pathlib import Path
import hashlib
import json
import os
import shlex
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
if os.name == "nt":
    script = str(Path(__file__).resolve()).replace("\\", "/").replace("C:/", "/mnt/c/", 1)
    sys.exit(subprocess.call(["wsl.exe", "-d", "Ubuntu-24.04", "--", "bash", "-lc", "python3 -I " + shlex.quote(script)]))
metadata = json.loads((ROOT / "build/crosscode/build25.json").read_text())
ipa = Path(metadata["ipa"])
assert ipa.is_file() and hashlib.sha256(ipa.read_bytes()).hexdigest() == metadata["sha256"]
cache = Path.home() / ".cache/nextoutcome-crosscode"
assert not cache.is_symlink()
# These identifiers were returned by this session's fresh-directory builds/tests.
names = ["project-build22-s6a0gq9l", "project-build23-oj7ippnm", "project-build24-0ox9c_jr", "project-build25-jsntlbgp",
         "reference-alignment-tests-5z79mij_", "reference-alignment-tests-iqa_r22k", "reference-alignment-tests-ih53edrc",
         "reference-alignment-tests-tbbk9u5g", "reference-alignment-tests-i60c83rv", "reference-alignment-tests-ncps8nwk"]
removed, released = [], 0
for name in names:
    folder = cache / name
    if not folder.exists(): continue
    assert folder.is_dir() and not folder.is_symlink() and folder.resolve().parent == cache.resolve()
    members = list(folder.rglob("*"))
    size = sum(item.stat().st_size for item in members if item.is_file() and not item.is_symlink())
    print("Removing session-created temporary directory:", folder, flush=True)
    shutil.rmtree(folder)
    removed.append(str(folder)); released += size
result = {"build": "25", "released_bytes": released, "removed": removed,
          "shared_compiler_cache_removed": False, "preserved": ["source", "reference archives", "all IPAs", "verification logs", "SDK/toolchain", "pre-existing shared caches"]}
report = ROOT / "build/crosscode/cleanup-session-build25.json"
assert not report.exists()
report.write_text(json.dumps(result, indent=2), encoding="utf-8")
print(json.dumps(result, indent=2))
