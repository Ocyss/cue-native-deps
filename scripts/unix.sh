#!/usr/bin/env bash
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} == true ]] || exit 1
mkdir -p work/src dist
root=$PWD
prefix=$root/work/prefix
export PYTHONPATH="$root/work/python"
if [[ -z ${MUSL:-} ]]; then uv pip install --target "$PYTHONPATH" mako jinja2 packaging jsonschema; fi
export PKG_CONFIG_PATH="$prefix/lib/pkgconfig"
fetch() {
    local dir=work/src/$1
    git init -q "$dir"
    git -C "$dir" fetch -q --depth=1 "https://github.com/$2.git" "$(jq -er "$3" versions.json)"
    git -C "$dir" checkout -q --detach FETCH_HEAD
}
fetch ffmpeg FFmpeg/FFmpeg .ffmpeg
fetch mpv mpv-player/mpv .mpv
fetch vulkan KhronosGroup/Vulkan-Headers .static.vulkan-header
export CPATH="$root/work/src/vulkan/include"
fetch placebo haasn/libplacebo .static.libplacebo
fetch placebo/3rdparty/glad Dav1dde/glad .static.glad
fetch placebo/3rdparty/fast_float fastfloat/fast_float .static.fast_float
mpv=(-Dgpl=false -Dcplayer=false -Dlibmpv=true -Dlibavdevice=disabled -Dbuild-date=false -Dplain-gl=enabled)
common=(--prefix="$prefix" --libdir=lib --buildtype=release --wrap-mode=nofallback)
ff=(--prefix="$prefix" --enable-pic --disable-shared --enable-static --disable-gpl --disable-nonfree
    --disable-version3 --disable-doc --disable-programs --disable-avdevice --disable-encoders
    --disable-muxers --disable-autodetect --enable-pthreads --enable-network --enable-zlib)
jobs=$(getconf _NPROCESSORS_ONLN)
dep() {
    local name=$1
    if [[ -f work/cache.tar.zst ]]; then return; fi
    shift
    meson setup "work/b-$name" "work/src/$name" "${common[@]}" --default-library=static "$@"
    meson install -C "work/b-$name"
}
if [[ $SDK == linux ]]; then
    cc=(cc)
    ff+=(--enable-gnutls --enable-libdav1d --enable-vaapi)
    library=libffmpeg.so
    player=libmpv.so.2
    mpv+=(-Dc_link_args=-lstdc++ -Dalsa=enabled)
else
    case $SDK in
        macosx) triple=$CPU-apple-macos13.0; min=13.0 ;;
        iphoneos) triple=$CPU-apple-ios16.0; min=16.0 ;;
        iphonesimulator) triple=$CPU-apple-ios16.0-simulator; min=16.0 ;;
        appletvos) triple=$CPU-apple-tvos16.0; min=16.0 ;;
        appletvsimulator) triple=$CPU-apple-tvos16.0-simulator; min=16.0 ;;
        xros) triple=$CPU-apple-xros1.0; min=1.0 ;;
        *) exit 2 ;;
    esac
    sysroot=$(xcrun --sdk "$SDK" --show-sdk-path)
    cc=(clang -target "$triple" -isysroot "$sysroot")
    export PKG_CONFIG_LIBDIR="$PKG_CONFIG_PATH"
    family=$CPU
    if [[ $CPU == arm64 ]]; then family=aarch64; fi
    cat > work/cross.ini <<EOF
[constants]
flags = ['-target', '$triple', '-isysroot', '$sysroot']
[binaries]
c = ['clang'] + flags
cpp = ['clang++'] + flags
objc = ['clang'] + flags
objcpp = ['clang++'] + flags
ar = 'ar'
strip = 'strip'
pkg-config = 'pkg-config'
[properties]
needs_exe_wrapper = true
[host_machine]
system = 'darwin'
cpu_family = '$family'
cpu = '$family'
endian = 'little'
EOF
    common+=(--cross-file="$root/work/cross.ini")
    ff+=(--enable-cross-compile --target-os=darwin --arch="$family" --cc="clang -target $triple"
         --sysroot="$sysroot" --enable-securetransport --enable-videotoolbox --disable-vulkan)
    mpv+=(-Davfoundation=disabled -Db_lundef=true
        "-Dc_link_args=['-lc++','-framework','CoreGraphics','-framework','CoreVideo','-framework','VideoToolbox']"
        "-Dobjc_link_args=['-lc++','-framework','CoreGraphics','-framework','CoreVideo','-framework','VideoToolbox']")
    if [[ $SDK == macosx ]]; then
        library=libffmpeg.dylib
        player=libmpv.2.dylib
        mpv+=(-Dcoreaudio=enabled -Dswift-build=enabled "-Dswift-flags=-target $triple")
    else
        library=FFmpeg
        player=Libmpv
        mpv+=(-Dswift-build=disabled -Dcoreaudio=disabled -Dcocoa=disabled -Daudiounit=enabled -Dvideotoolbox-gl=disabled)
        if [[ $SDK != xros ]]; then mpv+=(-Dios-gl=enabled); fi
        printf '#!/usr/bin/env python3\nprint("%s,0.0", end="")\n' "$sysroot" > work/src/mpv/TOOLS/macos-sdk-version.py
    fi
    fetch freetype freetype/freetype .static.freetype2
    fetch fribidi fribidi/fribidi .static.fribidi
    fetch harfbuzz harfbuzz/harfbuzz .static.harfbuzz
    fetch ass libass/libass .static.libass
    dep freetype -Dhvf=disabled -Dharfbuzz=disabled -Dtests=disabled -Dbrotli=disabled -Dpng=disabled -Dbzip2=disabled
    dep fribidi -Ddocs=false -Dbin=false -Dtests=false
    dep harfbuzz -Dicu=disabled -Dglib=disabled -Dutilities=disabled -Dtests=disabled -Ddocs=disabled -Dbenchmark=disabled
    dep ass -Dfontconfig=disabled -Dcoretext=enabled -Dtest=disabled -Dcompare=disabled -Dprofile=disabled -Dfuzz=disabled -Dcheckasm=disabled
fi
dep placebo -Dvulkan=disabled -Ddemos=false
if [[ -f work/cache.tar.zst ]]; then
    zstd -dc work/cache.tar.zst | tar -xf -
else
    mkdir work/ff
    (cd work/ff; ../src/ffmpeg/configure "${ff[@]}"; make -j"$jobs"; make install)
    tar -cf - work/prefix work/ff/config.h work/ff/ffbuild/config.mak | zstd -T0 -3 -o work/cache.tar.zst
    echo ok > work/cache.ready
fi
grep -Fx '#define FFMPEG_LICENSE "LGPL version 2.1 or later"' work/ff/config.h
grep -Fx 'CONFIG_HTTPS_PROTOCOL=yes' work/ff/ffbuild/config.mak
parts=(libavcodec libavformat libavfilter libswresample libswscale libavutil)
pkg-config --static --libs "${parts[@]}" > work/libs
python scripts/unix-link.py "$prefix" "$library" "${cc[@]}"
meson setup work/player work/src/mpv "${common[@]}" --default-library=shared "${mpv[@]}"
python scripts/check-mpv.py work/player
meson install -C work/player
mkdir dist/runtime
cp -L "$prefix/lib/$library" dist/runtime/
if [[ $SDK == linux ]]; then
    cp -L "$prefix/lib/$player" dist/runtime/
    strip --strip-unneeded dist/runtime/*
    patchelf --set-rpath '$ORIGIN' "dist/runtime/$player"
    readelf -d "dist/runtime/$player" | grep -F '[libffmpeg.so]'
    ldd "dist/runtime/$player"
    python scripts/load-unix.py "dist/runtime/$player"
else
    cp -L "$prefix/lib/libmpv.dylib" "dist/runtime/$player"
    strip -x dist/runtime/*
    if [[ $SDK == macosx ]]; then
        install_name_tool -id "@rpath/$player" -add_rpath @loader_path "dist/runtime/$player"
    else
        install_name_tool -id @rpath/Libmpv.framework/Libmpv dist/runtime/Libmpv
        cp -R "$prefix/include/mpv" dist/headers
        mkdir dist/ffheaders
        for p in "${parts[@]}"; do cp -R "$prefix/include/$p" dist/ffheaders/; done
    fi
    for f in dist/runtime/*; do
        lipo -verify_arch "$CPU" "$f"
        otool -L "$f"
        if otool -L "$f" | grep -E '(/opt/homebrew|/usr/local|/Users/)' | grep -v ':$'; then exit 1; fi
        codesign --force -s - "$f"
    done
    otool -L "dist/runtime/$player" | grep -i ffmpeg
    if [[ $SDK == macosx && $CPU == "$(uname -m)" ]]; then python scripts/load-unix.py "dist/runtime/$player"; fi
fi
cp work/components.json dist/
tar --exclude=.git -cf - -C work src | zstd -T0 -3 -o dist/sources.tar.zst
