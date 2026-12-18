# Sourced by unix.sh after the cached dependency build.
if [[ $SDK != linux && $SDK != macosx ]]; then
    frameworks="['AVFoundation']"
    if [[ $SDK != xros ]]; then frameworks="['AVFoundation', 'OpenGLES']"; fi
    sed -i.orig "/^libmpv = library/i\\
dependencies += dependency('appleframeworks', modules: $frameworks)
" work/src/mpv/meson.build
    # mpv normally enables Objective-C only when a macOS SDK was detected.
    sed -i.bak "/^if macos_sdk_version != '0.0'/s/.*/if darwin/" work/src/mpv/meson.build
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
        lipo "$f" -verify_arch "$CPU"
        otool -L "$f"
        if otool -L "$f" | grep -E '(/opt/homebrew|/usr/local|/Users/)' | grep -v ':$'; then exit 1; fi
        codesign --force -s - "$f"
    done
    otool -L "dist/runtime/$player" | grep -i ffmpeg
    if [[ $SDK == macosx && $CPU == "$(uname -m)" ]]; then python scripts/load-unix.py "dist/runtime/$player"; fi
fi
cp work/components.json dist/
tar --exclude=.git -cf - -C work src | zstd -T0 -3 -o dist/sources.tar.zst
