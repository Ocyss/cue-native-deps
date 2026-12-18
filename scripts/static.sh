#!/usr/bin/env bash
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} == true ]] || exit 1
release=$(jq -r .llvm_mingw.release versions.json)
archive="llvm-mingw-$release-ucrt-ubuntu-22.04-x86_64.tar.xz"
curl -fL --retry 4 "https://github.com/mstorsjo/llvm-mingw/releases/download/$release/$archive" -o work/sdk.tar.xz
echo "$(jq -r .llvm_mingw.sha256 versions.json)  work/sdk.tar.xz" | sha256sum -c -
mkdir -p "$sdk"
tar -xf work/sdk.tar.xz --strip-components=1 -C "$sdk"

# Leave only static variants for the compiler runtimes, never the FFmpeg imports.
mkdir work/runtime-imports
for lib in c++ unwind winpthread; do
    file="$prefix/lib/lib$lib.dll.a"
    if [[ -f $file ]]; then
        test -f "$prefix/lib/lib$lib.a"
        mv "$file" work/runtime-imports/
    fi
done
cat > "$sdk/bin/$target-pkgconf" <<'SH'
#!/bin/sh
exec pkgconf --static "$@"
SH
chmod +x "$sdk/bin/$target-pkgconf"
ln -sf "$target-pkgconf" "$sdk/bin/$target-pkg-config"
python scripts/prepare.py
packages=$(jq -r '.static | keys_unsorted | join(";")' versions.json)
cmake -G Ninja -S work/recipe -B work/build \
    -DCOMPILER_TOOLCHAIN=clang -DTARGET_ARCH="$target" \
    -DCMAKE_INSTALL_PREFIX="$sdk" -DMINGW_INSTALL_PREFIX="$prefix" \
    -DSINGLE_SOURCE_LOCATION="$PWD/work/src" -DCUE_PACKAGES="libiconv;$packages"
# Each ExternalProject uses all cores internally.
ninja -C work/build -j1 cue-static
cp work/build/meson_cross.txt "$sdk/cross.ini"
tar --exclude=.git -C work -cf - recipe src | zstd -T0 -3 -o work/static-sources.tar.zst
