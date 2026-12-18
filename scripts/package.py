"""Check PE imports and exports before packaging the runtime."""
import hashlib
import json
import os
import re
import subprocess
from pathlib import Path

import pefile

runtime = Path("work/runtime")
symbols = {
    "avformat": ["avformat_open_input", "av_read_frame"],
    "avcodec": ["avcodec_send_packet", "avcodec_receive_frame"],
    "avutil": ["av_frame_alloc", "av_frame_free"],
    "avfilter": ["avfilter_graph_alloc"],
    "swresample": ["swr_convert", "swr_alloc_set_opts2"],
    "swscale": ["sws_scale"],
    "libmpv": ["mpv_create", "mpv_initialize", "mpv_render_context_create"],
}
symbols = {"libmpv": symbols.pop("libmpv"), "ffmpeg": sum(symbols.values(), [])}
files = sorted(runtime.iterdir())
if len(files) != len(symbols):
    raise SystemExit(f"Unexpected runtime contents: {files}")
libraries = {}
for name, required in symbols.items():
    dll = runtime / ("libmpv-2.dll" if name == "libmpv" else "ffmpeg.dll")
    major = 2 if name == "libmpv" else None
    pe = pefile.PE(str(dll))
    if pe.FILE_HEADER.Machine != {"x86_64":0x8664,"aarch64":0xaa64,"i686":0x14c}[os.environ["ARCH"]] or not pe.is_dll():
        raise SystemExit(f"Expected x64 DLL: {dll}")
    exports = {entry.name for entry in pe.DIRECTORY_ENTRY_EXPORT.symbols}
    for symbol in required:
        if symbol.encode() not in exports:
            raise SystemExit(f"{dll}: missing {symbol}")
    dump = subprocess.check_output(
        [os.environ["target"] + "-objdump", "-p", dll], text=True)
    # objdump also lists the DLL's own name in the export table.
    reported = set(re.findall(r"dll name:\s+(\S+)", dump.lower()))
    imports = {item.dll.decode().lower() for item in pe.DIRECTORY_ENTRY_IMPORT}
    if not imports <= reported:
        raise SystemExit(f"{dll}: objdump missed {imports - reported}")
    imports.update(item.dll.decode().lower() for item in getattr(pe, "DIRECTORY_ENTRY_DELAY_IMPORT", []))
    print(dll.name, sorted(imports))
    if any(dep.startswith(("libgcc", "libstdc++", "libwinpthread", "libc++", "libunwind",
                           "msys-", "cygwin", "libssp", "libomp")) for dep in imports):
        raise SystemExit(f"Compiler runtime leaked into {dll}")
    libraries[name] = dict(file=dll.name, major=major, imports=sorted(imports),
                           sha256=hashlib.sha256(dll.read_bytes()).hexdigest())

missing = {v["file"] for k, v in libraries.items() if k != "libmpv"} - set(libraries["libmpv"]["imports"])
if missing:
    raise SystemExit(f"libmpv does not directly import {missing}")
manifest = dict(components=dict(line.split() for line in Path("work/components.txt").read_text().splitlines()),
                ffmpeg_license="LGPL-2.1-or-later", mpv_gpl=False,
                platform="windows", arch=os.environ["ARCH"], commit=os.environ["GITHUB_SHA"],
                versions=json.loads(Path("versions.json").read_text()), libraries=libraries)
data = json.dumps(manifest, indent=2) + "\n"
(runtime / "manifest.json").write_text(data)
Path("dist/manifest.json").write_text(data)
subprocess.run(["tar", "--zstd", "-cf", f"dist/cue-native-windows-{os.environ['ARCH']}.tar.zst",
                "-C", runtime, "manifest.json", *(p.name for p in files)], check=True)
