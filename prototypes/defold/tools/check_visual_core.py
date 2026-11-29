"""Compare the resources used by Microgen with a pinned Visual Core checkout."""
import sys
from filecmp import cmp
from pathlib import Path

project = Path(__file__).resolve().parents[1]
vendored = project / "visual_core"
upstream = Path(sys.argv[1]) / "visual_core"

paths = sorted(path.relative_to(vendored) for path in vendored.rglob("*") if path.is_file())
if not paths or not upstream.is_dir():
    raise SystemExit("Visual Core directories are missing")
for path in paths:
    source = upstream / path
    if not source.is_file() or not cmp(source, vendored / path, shallow=False):
        raise SystemExit(f"Visual Core file mismatch: {path}")
print(f"Verified {len(paths)} Visual Core files")
