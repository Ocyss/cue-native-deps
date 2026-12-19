"""Assemble validated artifacts. Run without write permissions on Ubuntu."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess as sp
import tarfile
from zipfile import ZIP_DEFLATED, ZipFile

src = Path("incoming")
dist = Path("release")
dist.mkdir()
targets = {}
commit = os.environ["GITHUB_SHA"]

def sha(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()

def pack(folder, dest):
    sp.run(["tar", "--zstd", "-cf", dest, "-C", folder, "."], check=True)

def register(name, asset, **data):
    targets[name] = dict(asset=asset.name, bytes=asset.stat().st_size, sha256=sha(asset), **data)

def read(path):
    return json.loads(path.read_text())

def metadata(path):
    item = read(path)
    if item["commit"] != commit or item["mpv_gpl"] is not False:
        raise SystemExit(f"Unexpected metadata in {path}")
    return item

for arch in ("x86_64", "aarch64"):
    target = "windows-" + arch
    folder = src / target
    item = metadata(folder / "manifest.json")
    archive = dist / f"cue-native-{target}.tar.zst"
    shutil.copy2(folder / archive.name, archive)
    register(target, archive, **{"info": item})
components = item["components"]

abis = ["arm64-v8a", "armeabi-v7a", "x86_64"]
asset = dist / "cue-native-android-universal.aar"
with ZipFile(asset, "w", ZIP_DEFLATED) as bundle:
    for abi in abis:
        target = "android-" + abi
        folder = src / target
        info = metadata(folder / "android-manifest.json")
        archive = dist / f"cue-native-{target}.aar"
        shutil.copy2(folder / archive.name, archive)
        with ZipFile(archive) as single:
            for entry in single.namelist():
                data = single.read(entry)
                if entry.startswith("jni/"):
                    if hashlib.sha256(data).hexdigest() != info["libraries"][Path(entry).name]["sha256"]:
                        raise SystemExit(entry)
                elif abi != abis[0]:
                    continue
                bundle.writestr(entry, data)
        register(target, archive, info=info)
register("android-universal", asset, abis=abis)

for sdk, cpus in [("linux", ["x86_64", "aarch64"]), ("macosx", ["arm64", "x86_64"])]:
    for cpu in cpus:
        folder = src / f"{sdk}-{cpu}"
        name = f"linux-{cpu}-gnu" if sdk == "linux" else "macos-" + cpu.replace("arm64", "aarch64")
        asset = dist / f"cue-native-{name}.tar.zst"
        pack(folder / "runtime", asset)
        register(name, asset, components=read(folder / "components.json"),
                 libraries={p.name: sha(p) for p in (folder / "runtime").iterdir()})
asset = dist / "cue-native-macos-universal.tar.zst"
pack(src / "apple/universal", asset)
register("macos-universal", asset, arch=["arm64", "x86_64"])
for name in ("FFmpeg", "Libmpv"):
    asset = dist / f"{name}.xcframework.zip"
    shutil.copy2(src / "apple" / asset.name, asset)
    register(name, asset, platforms=["ios", "ios-simulator", "tvos", "tvos-simulator"])

sources = Path("sources")
notices = Path("licenses")
sources.mkdir()
notices.mkdir()
for path in [*sorted(src.glob("windows-x86_64/*sources.tar.zst")),
             src / "android-arm64-v8a/android-sources.tar.zst",
             src / "linux-x86_64/sources.tar.zst", src / "macosx-arm64/sources.tar.zst",
             src / "iphoneos-arm64/sources.tar.zst"]:
    label = path.parent.name + "-" + path.name
    shutil.copy2(path, sources / label)
    with sp.Popen(["zstd", "-dc", path], stdout=sp.PIPE) as proc:
        with tarfile.open(fileobj=proc.stdout, mode="r|") as tar:
            for member in tar:
                p = Path(member.name)
                if member.isfile() and not p.is_absolute() and ".." not in p.parts and p.name.lower().startswith(("copying", "license", "copyright", "notice")):
                    dest = notices / label / p
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    dest.write_bytes(tar.extractfile(member).read())
        if proc.wait():
            raise SystemExit(label)
sp.run(["git", "archive", "--output=sources/build.tar", "HEAD"], check=True)
pack(sources, dist / "sources.tar.zst")
pack(notices, dist / "LICENSES.tar.zst")
if len(targets) != 13:
    raise SystemExit("Incomplete release")
manifest = dict(commit=commit, mpv_gpl=False, ffmpeg_license={"android": "LGPL-3.0-or-later", "other": "LGPL-2.1-or-later"},
                versions=read(Path("versions.json")), components=components, targets=targets)
(dist / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
checks = "".join(f"{sha(p)}  {p.name}\n" for p in sorted(dist.iterdir()))
(dist / "SHA256SUMS").write_text(checks)
print(checks)
