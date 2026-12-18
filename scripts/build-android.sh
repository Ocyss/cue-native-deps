#!/usr/bin/env bash
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} == true ]] || exit 1
case "$ABI" in
    arm64-v8a) arch=arm64; triple=aarch64 ;;
    armeabi-v7a) arch=armv7l; triple=armv7a ;;
    x86_64) arch=x86_64; triple=x86_64 ;;
    *) exit 2 ;;
esac
root=$PWD
bs=$root/work/android/buildscripts
export PYTHONPATH=$root/work/python
uv pip install --target "$PYTHONPATH" mako jinja2 packaging jsonschema pyelftools
fetch() {
    git init -q "$1"
    git -C "$1" fetch --depth=1 "https://github.com/$2.git" "$(jq -er "$3" "$root/versions.json")"
    git -C "$1" checkout -q --detach FETCH_HEAD
}
fetch work/android mpv-android/mpv-android .android_recipe
mkdir -p dist "$bs/sdk"
cd "$bs"
source include/depinfo.sh
ndk="$ANDROID_HOME/ndk/$v_ndk_n"
if [[ ! -d $ndk ]]; then sdkmanager --install "ndk;$v_ndk_n"; fi
ln -s "$ndk" "sdk/android-ndk-$v_ndk"
export PATH="$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin:$PATH"
fetch deps/ffmpeg FFmpeg/FFmpeg .ffmpeg
fetch deps/mpv mpv-player/mpv .mpv
fetch deps/libplacebo haasn/libplacebo .static.libplacebo
fetch deps/libass libass/libass .static.libass
fetch deps/dav1d videolan/dav1d .static.dav1d
fetch deps/freetype2 freetype/freetype .static.freetype2
fetch deps/libplacebo/3rdparty/glad Dav1dde/glad .static.glad
fetch deps/libplacebo/3rdparty/fast_float fastfloat/fast_float .static.fast_float
# Upstream pins the remaining tarball versions in include/depinfo.sh.
sed -i 's/local apilvl=23/local apilvl=26/' buildall.sh
sed -i 's/--nm=llvm-nm/--nm=llvm-nm --ar=llvm-ar --ranlib=llvm-ranlib --strip=llvm-strip/' scripts/ffmpeg.sh
sed -i 's/--disable-static --enable-shared --enable-{gpl,version3}/--enable-static --enable-shared --enable-pic --disable-gpl --enable-version3 --disable-nonfree --disable-avdevice/; /--enable-encoder=/d; /--enable-muxer=/d' scripts/ffmpeg.sh
sed -i 's/-Dlibmpv=true/-Dgpl=false -Dbuild-date=false -Dlibmpv=true -Dcpp_link_args=-static-libstdc++/' scripts/mpv.sh
sed -i 's/ -lc++|/ -lc++_static -lc++abi|/' scripts/libplacebo.sh
if [[ -f $root/work/android-deps.tar.zst ]]; then
    tar --zstd -xf "$root/work/android-deps.tar.zst"
else
    ./include/download-deps.sh
    tar --exclude=.git -cf - deps scripts include buildall.sh | zstd -T0 -3 -o "$root/dist/android-sources.tar.zst"
    ./buildall.sh --arch "$arch" --only-deps mpv
    tar -cf - prefix deps/ffmpeg/_build_$arch/{config.h,ffbuild/config.mak,lib*/*.a} |
        zstd -T0 -3 -o "$root/work/android-deps.tar.zst"
    echo ready > "$root/work/android.ready"
fi
prefix=$bs/prefix/$arch
ffbuild=$bs/deps/ffmpeg/_build_$arch
cd "$root"
for opt in JNI MEDIACODEC H264_MEDIACODEC_DECODER HTTPS_PROTOCOL; do
    grep -Fx "CONFIG_$opt=yes" "$ffbuild/ffbuild/config.mak"
done
os=android
if [[ $arch == armv7l ]]; then os=androideabi; fi
bash scripts/merge.sh android "$prefix" "$ffbuild" "${triple}-linux-${os}26-clang"
"$bs/buildall.sh" --arch "$arch" -n mpv
python scripts/check-mpv.py "$bs/deps/mpv/_build_$arch"
mkdir work/runtime
cp -L "$prefix/lib/libffmpeg.so" "$prefix/lib/libmpv.so" work/runtime/
llvm-strip --strip-unneeded work/runtime/*.so
python scripts/android.py
cd dist
sha256sum *.aar *.json *.tar.zst > SHA256SUMS.android
