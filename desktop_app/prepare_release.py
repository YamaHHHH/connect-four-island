"""Prepare release metadata and retain dependency license notices."""
import importlib.metadata
import plistlib
import shutil
import sys
from pathlib import Path

app = Path(sys.argv[1])
plist = app / "Contents/Info.plist"
metadata = plistlib.loads(plist.read_bytes())
metadata.update(CFBundleShortVersionString="2.6", CFBundleVersion="8",
                LSMinimumSystemVersion="14.0", LSArchitecturePriority=["arm64"])
plist.write_bytes(plistlib.dumps(metadata))
notices = app / "Contents/Resources/ThirdPartyNotices"
notices.mkdir(parents=True, exist_ok=True)
versions = []
for dist in importlib.metadata.distributions():
    # Include the PyInstaller bootloader and any bundled setuptools modules.
    name = dist.metadata["Name"]
    if name.lower() in {"pip", "wheel", "pyinstaller-hooks-contrib", "macholib", "altgraph"}:
        continue
    versions.append(f"{name} {dist.version}")
    for file in dist.files or []:
        if any(part.lower().startswith(("license", "copying", "notice")) for part in file.parts):
            source = Path(dist.locate_file(file))
            if source.is_file():
                target = notices / name / Path(*[p for p in file.parts if p not in {"..", "."}])
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(source, target)
(notices / "Dependencies.txt").write_text("Build environment dependency versions:\n" + "\n".join(sorted(versions)) + "\n")
python_license = Path(sys.base_prefix) / "lib/python3.11/LICENSE.txt"
if python_license.exists():
    shutil.copyfile(python_license, notices / "Python-LICENSE.txt")
