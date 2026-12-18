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
if [[ $platform == android ]]; then name=avcodec; fi
archives=()
for part in avcodec avformat avfilter swresample swscale avutil; do
    base=lib$part
    archives+=("$build/$base/$base.a")
    pc=$lib/pkgconfig/$base.pc
    echo "$part $(awk '/^Version:/ {print $2}' "$pc")" >> work/components.txt
    if [[ $platform == windows ]]; then
        python -c 'import pefile,sys
for e in pefile.PE(sys.argv[1]).DIRECTORY_ENTRY_EXPORT.symbols:
    if e.name: print(e.name.decode())' "$prefix/bin/$part"-*.dll >> work/exports
    else
        llvm-nm -D --defined-only -j "$lib/$base.so" | sed 's/@.*//' | grep -E '^(av|swr|sws)' >> work/exports
    fi
    mkdir -p "$build/original"
    mv "$lib/$base".* "$build/original/"
    sed -i -E '/^(Requires(\.private)?|Libs\.private):/d; s/^Libs:.*/Libs: -L${libdir} -l'"$name"'/' "$pc"
done
args=(-shared -L"$lib" -Wl,--whole-archive "${archives[@]}" -Wl,--no-whole-archive -ldav1d -lz)
if [[ $platform == windows ]]; then
    { echo EXPORTS; sort -u work/exports; } > work/ffmpeg.def
    "$cc" "${args[@]}" work/ffmpeg.def -Wl,--out-implib,"$lib/libffmpeg.dll.a" \
        -o "$prefix/bin/ffmpeg.dll" -lws2_32 -lbcrypt -lsecur32 -lncrypt -lcrypt32 \
        -lole32 -luuid -luser32 -lmfuuid -lstrmiids -lshlwapi -lpsapi -ladvapi32 -lshell32 -lgdi32
else
    { echo '{ global:'; sort -u work/exports | sed 's/$/;/'; echo 'local: *; };'; } > work/ffmpeg.map
    "$cc" "${args[@]}" -Wl,--version-script=work/ffmpeg.map -Wl,-soname,libavcodec.so \
        -Wl,-z,defs,-z,max-page-size=16384 -o "$lib/libavcodec.so" -lxml2 \
        -lmbedtls -lmbedx509 -lmbedcrypto -lz -landroid -lmediandk -llog -ldl -lm -latomic
fi
