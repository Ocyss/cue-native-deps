import json
import sys
from pathlib import Path

options = json.loads((Path(sys.argv[1]) / "meson-info/intro-buildoptions.json").read_text())
opts = {item["name"]: item["value"] for item in options}
if opts["gpl"] is not False or opts["libmpv"] is not True:
    raise SystemExit("Expected LGPL mode for libmpv")
print("mpv gpl=false")
