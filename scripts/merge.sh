#!/usr/bin/env bash
set -euo pipefail
platform=$1 prefix=$2 build=$3 cc=$4
lib=$prefix/lib
version=2.1
v3=0
if [[ $platform == android ]]; then version=3; v3=1; fi
grep -Fx "#define FFMPEG_LICENSE \"LGPL version $version or later\"" "$build/config.h"
grep -Fx "#define CONFIG_VERSION3 $v3" "$build/config.h"
for opt in GPL NONFREE; do
    grep -Fx "#define CONFIG_$opt 0" "$build/config.h"
done

# Keep each component's headers and version, redirect all consumers to one ABI.
name=ffmpeg

archives=()
for part in avcodec avformat avfilter swresample swscale avutil; do
    base=lib$part
    archives+=("$build/$base/$base.a")
    pc=$lib/pkgconfig/$base.pc
    echo "$part $(awk '/^Version:/ {print $2}' "$pc")" >> work/components.txt
    if [[ $platform == windows ]]; then
        "$target-nm" -g --defined-only -j "$build/$base/$base.a" |
        { if [[ $ARCH == i686 ]]; then sed 's/^_//'; else cat; fi; } |
            python -c 'import fnmatch,re,sys
text = open(sys.argv[1]).read().split("global:")[1].split("local:")[0]
patterns = re.findall(r"([a-zA-Z_][a-zA-Z_0-9*]*)\s*;", text)
for symbol in map(str.strip, sys.stdin):
    if symbol.isidentifier() and any(fnmatch.fnmatchcase(symbol, p) for p in patterns):
        print(symbol)' "work/ffmpeg/$base/$base.v" >> work/exports
    else
        llvm-nm -D --defined-only -j "$lib/$base.so" | sed 's/@.*//' | grep -E '^(av|swr|sws)' >> work/exports
    fi
    mkdir -p "$build/original"
    mv "$lib/$base".* "$build/original/"
    sed -i -E '/^(Requires(\.private)?|Libs\.private):/d; s/^Libs:.*/Libs: -L${libdir} -l'"$name"'/' "$pc"
done
# FFmpeg reuses private objects (e.g. Vulkan helpers) across archives.
# Make only the exported API linker roots so lld pulls each helper once.
sort -u work/exports | sed 's/^/-Wl,-u,/' > work/roots.rsp
args=(-shared -L"$lib" @work/roots.rsp "${archives[@]}" -ldav1d -lz)
if [[ $platform == windows ]]; then
    { echo EXPORTS; sort -u work/exports; } > work/ffmpeg.def
    "$cc" "${args[@]}" work/ffmpeg.def -Wl,--out-implib,"$lib/libffmpeg.dll.a" \
        -o "$prefix/bin/ffmpeg.dll" -lws2_32 -lbcrypt -lsecur32 -lncrypt -lcrypt32 \
        -lole32 -luuid -luser32 -lmfuuid -lstrmiids -lshlwapi -lpsapi -ladvapi32 -lshell32 -lgdi32
else
    { echo '{ global:'; sort -u work/exports | sed 's/$/;/'; echo 'local: *; };'; } > work/ffmpeg.map
    "$cc" "${args[@]}" -Wl,--version-script=work/ffmpeg.map -Wl,-soname,libffmpeg.so \
        -Wl,-z,defs,-z,max-page-size=16384 -o "$lib/libffmpeg.so" -lxml2 \
        -lmbedtls -lmbedx509 -lmbedcrypto -lz -landroid -lmediandk -llog -ldl -lm -latomic
fi
