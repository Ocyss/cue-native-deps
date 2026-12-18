import hashlib
import json
import os
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED

from elftools.elf.elffile import ELFFile

abi = os.environ["ABI"]
machine = {"arm64-v8a":"EM_AARCH64", "armeabi-v7a":"EM_ARM", "x86_64":"EM_X86_64"}[abi]
manifest = dict(abi=abi, minSdk=26, targetSdk=36, commit=os.environ["GITHUB_SHA"],
                ffmpeg_license="LGPL-3.0-or-later", mpv_gpl=False,
                components=dict(line.split() for line in Path("work/components.txt").read_text().splitlines()),
                libraries={})
system = set("libc.so libdl.so libm.so liblog.so libandroid.so libmediandk.so libz.so libEGL.so libGLESv2.so libGLESv3.so libOpenSLES.so libaaudio.so libjnigraphics.so libvulkan.so".split())
required = {
    "libffmpeg.so": "av_jni_set_java_vm avformat_open_input avcodec_send_packet swr_convert av_frame_alloc avfilter_graph_alloc sws_scale",
    "libmpv.so": "mpv_create mpv_initialize mpv_render_context_create mpv_command",
}
with ZipFile(f"dist/cue-native-android-{abi}.aar", "w", ZIP_DEFLATED) as aar:
    aar.writestr("AndroidManifest.xml", """<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="icu.ocyss.cue.libmpv">
  <uses-sdk android:minSdkVersion="26" android:targetSdkVersion="36"/>
</manifest>""")
    aar.writestr("R.txt", "")
    for name, symbols in required.items():
        path = Path("work/runtime") / name
        with path.open("rb") as stream:
            elf = ELFFile(stream)
            if elf["e_machine"] != machine or any(
                s["p_align"] < 16384 for s in elf.iter_segments(type="PT_LOAD")
            ):
                raise SystemExit(f"Bad ABI or alignment: {name}")
            dynamic = elf.get_section_by_name(".dynamic")
            needed = {t.needed for t in dynamic.iter_tags("DT_NEEDED")}
            soname, = [t.soname for t in dynamic.iter_tags("DT_SONAME")]
            print(name, soname, needed)
            if soname != name or needed - system - required.keys():
                raise SystemExit(f"Unexpected dependencies or SONAME: {name}")
            if name == "libmpv.so" and "libffmpeg.so" not in needed:
                raise SystemExit("Missing merged FFmpeg dependency")
            exports = {s.name for s in elf.get_section_by_name(".dynsym").iter_symbols()
                       if s["st_shndx"] != "SHN_UNDEF"}
            missing = set(symbols.split()) - exports
            if missing:
                raise SystemExit(f"Missing exports: {missing}")
        manifest["libraries"][name] = dict(imports=sorted(needed), sha256=hashlib.sha256(path.read_bytes()).hexdigest())
        aar.write(path, f"jni/{abi}/" + name)
Path("dist/android-manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
