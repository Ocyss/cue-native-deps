import fnmatch
import json
import os
from pathlib import Path
import re
import shlex
import subprocess as sp
import sys

prefix, library, *cc = sys.argv[1:]
lib = Path(prefix) / "lib"
apple = os.environ["SDK"] != "linux"
parts = "libavcodec libavformat libavfilter libswresample libswscale libavutil".split()
symbols = set()
versions = {}
archives = []
for part in parts:
    archive = lib / (part + ".a")
    rule = (Path("work/src/ffmpeg") / part / (part + ".v")).read_text()
    patterns = re.findall(r"([a-zA-Z_][a-zA-Z_0-9*]*)\s*;", rule.split("global:")[1].split("local:")[0])
    nm = ["nm", "-gjU"] if apple else ["nm", "-gj", "--defined-only"]
    for sym in sp.check_output([*nm, archive], text=True).splitlines():
        name = sym.removeprefix("_") if apple else sym
        if name.isidentifier() and any(fnmatch.fnmatchcase(name, p) for p in patterns):
            symbols.add(sym)
    archives.append(archive)
    pc = lib / "pkgconfig" / (part + ".pc")
    text = pc.read_text()
    versions[part[3:]] = re.search(r"(?m)^Version:\s*(\S+)", text)[1]
    text = re.sub(r"(?m)^(Requires(?:\.private)?|Libs\.private):.*$", "", text)
    pc.write_text(re.sub(r"(?m)^Libs:.*$", "Libs: " + str(lib / library), text))
Path("work/components.json").write_text(json.dumps(versions))
flags = [s for s in shlex.split(Path("work/libs").read_text()) if s not in {"-l"+p[3:] for p in parts}]
roots = ["-Wl,-u," + s for s in sorted(symbols)]
if apple:
    install = "@rpath/FFmpeg.framework/FFmpeg" if library == "FFmpeg" else "@rpath/" + library
    Path("work/exports").write_text("\n".join(sorted(symbols)) + "\n")
    opts = ["-dynamiclib", "-Wl,-install_name," + install, "-Wl,-exported_symbols_list,work/exports"]
else:
    Path("work/exports").write_text("{ global: " + "; ".join(sorted(symbols)) + "; local: *; };")
    opts = ["-shared", "-Wl,-soname,libffmpeg.so,-z,defs,--version-script=work/exports"]
    archives = ["-Wl,--start-group", *archives, "-Wl,--end-group"]
sp.run([*cc, *opts, "-o", lib / library, *roots, *archives, *flags], check=True)
for part in parts:
    (lib / (part + ".a")).unlink()
