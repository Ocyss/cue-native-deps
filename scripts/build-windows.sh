#!/usr/bin/env bash
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_OS:-} == Linux ]] || exit 1
export target=$ARCH-w64-mingw32 sdk="$PWD/work/sdk"
export prefix="$sdk/$target"
export PATH="$sdk/bin:$PATH"
export PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig"
export PYTHONPATH="$PWD/work/python"
mkdir -p work dist
uv pip install --target "$PYTHONPATH" mako jinja2 markupsafe jsonschema packaging pefile
if [[ ${STATIC_HIT:-} != true ]]; then
    bash scripts/static.sh
    tar -C work -cf - sdk | zstd -T0 -3 -o work/sdk.tar.zst
    echo "$GITHUB_SHA" > work/sdk.ready
else
    tar --zstd -xf work/sdk.tar.zst -C work
fi

fetch_source() {
    local name=$1 url=$2 rev
    rev=$(jq -er --arg name "$name" '.[$name] | select(test("^[0-9a-f]{40}$"))' versions.json)
    git init -q "work/$name"
    git -C "work/$name" fetch --depth=1 "$url" "$rev"
    git -C "work/$name" checkout -q --detach "$rev"
}
fetch_source ffmpeg https://github.com/FFmpeg/FFmpeg.git
fetch_source mpv https://github.com/mpv-player/mpv.git

ffarch=$ARCH
if [[ $ARCH == i686 ]]; then ffarch=x86; fi
mkdir work/ffbuild
(
    cd work/ffbuild
    ../ffmpeg/configure --prefix="$prefix" --shlibdir="$prefix/bin" --arch="$ffarch" --target-os=mingw32 \
        --enable-cross-compile --cross-prefix="$target-" --pkg-config=pkgconf \
        --pkg-config-flags=--static --disable-shared --enable-static --enable-pic \
        --disable-programs --disable-doc --disable-avdevice --disable-devices \
        --disable-encoders --disable-muxers --disable-gpl --disable-nonfree \
        --disable-autodetect --enable-w32threads  \
        --enable-avcodec --enable-avformat --enable-avutil --enable-avfilter \
        --enable-swresample --enable-swscale --enable-libdav1d --enable-zlib \
        --enable-network --enable-schannel --enable-protocol=file,http,https,tls,tcp,udp,hls,crypto \
        --enable-d3d11va --enable-dxva2 --enable-vulkan
    for option in HTTPS_PROTOCOL HLS_DEMUXER H264_DECODER HEVC_DECODER LIBDAV1D_DECODER \
                  AAC_DECODER FLAC_DECODER H264_D3D11VA_HWACCEL H264_DXVA2_HWACCEL; do
        grep -qx "CONFIG_$option=yes" ffbuild/config.mak || { echo "Missing $option"; exit 1; }
    done
    make -j"$(nproc)"
    make install
)
bash scripts/merge.sh windows "$prefix" "$PWD/work/ffbuild" "$target-g++"

meson setup work/mpbuild work/mpv --prefix="$prefix" --cross-file="$sdk/cross.ini" \
    --wrap-mode=nofallback --default-library=shared --prefer-static --buildtype=release \
    -Dlibmpv=true -Dcplayer=false -Dbuild-date=false -Dgpl=false -Dlibavdevice=disabled \
    "-Dc_link_args=['-lc++','-lunwind']" "-Dcpp_link_args=['-lc++','-lunwind']" \
    -Dwasapi=enabled -Dshaderc=enabled -Dspirv-cross=enabled -Dd3d11=enabled \
    -Dd3d-hwaccel=enabled -Dd3d9-hwaccel=enabled -Dvulkan=enabled -Dgl-win32=enabled
python scripts/check-mpv.py work/mpbuild
ninja -C work/mpbuild libmpv-2.dll

mkdir work/runtime
cp "$prefix/bin/ffmpeg.dll" \
    work/mpbuild/libmpv-2.dll work/runtime/
"$target-strip" --strip-unneeded work/runtime/*.dll
python scripts/package.py
cp work/static-sources.tar.zst dist/
tar --exclude=.git -cf - work/ffmpeg work/mpv scripts patches versions.json mise.toml .github README.md \
    | zstd -T0 -3 -o dist/media-sources.tar.zst
(cd dist && sha256sum *.tar.zst manifest.json > SHA256SUMS)
