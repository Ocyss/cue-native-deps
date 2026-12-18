"""Package macOS universal dylibs and two dynamic XCFrameworks on macOS."""
from pathlib import Path
import plistlib
import shutil
import subprocess as sp

def run(*args):
    sp.run(args, check=True)

def combine(paths, out):
    run("lipo", "-create", *paths, "-output", out)
    run("lipo", out, "-verify_arch", "arm64", "x86_64")
    run("codesign", "--force", "-s", "-", out)

incoming = Path("incoming").resolve()
dist = Path("dist").resolve()
universal = dist / "universal"
universal.mkdir(parents=True)
for name in ("libmpv.2.dylib", "libffmpeg.dylib"):
    combine([incoming / f"macosx-{cpu}/runtime" / name for cpu in ("arm64", "x86_64")], universal / name)
run("python", "scripts/load-unix.py", universal / "libmpv.2.dylib")
platforms = {"iphoneos":"iPhoneOS", "iphonesimulator":"iPhoneSimulator",
             "appletvos":"AppleTVOS", "appletvsimulator":"AppleTVSimulator"}
for name in ("FFmpeg", "Libmpv"):
    args = []
    for sdk, platform in platforms.items():
        source = incoming / (sdk + "-arm64")
        framework = Path("work").resolve() / sdk / (name + ".framework")
        framework.mkdir(parents=True)
        binary = framework / name
        shutil.copy2(source / "runtime" / name, binary)
        run("lipo", binary, "-verify_arch", "arm64")
        binary.chmod(0o755)
        run("codesign", "--remove-signature", binary)
        shutil.copytree(source / ("headers" if name == "Libmpv" else "ffheaders"), framework / "Headers")
        metadata = dict(CFBundleIdentifier="icu.ocyss.cue." + name, CFBundleName=name,
                        CFBundleExecutable=name, CFBundlePackageType="FMWK",
                        CFBundleShortVersionString="1.0", CFBundleVersion="1",
                        CFBundleSupportedPlatforms=[platform], MinimumOSVersion="16.0")
        (framework / "Info.plist").write_bytes(plistlib.dumps(metadata))
        args.extend(["-framework", framework])
    target = dist / (name + ".xcframework")
    run("xcodebuild", "-create-xcframework", *args, "-output", target)
    slices = plistlib.loads((target / "Info.plist").read_bytes())["AvailableLibraries"]
    if len(slices) != 4:
        raise SystemExit("Incomplete XCFramework")
    shutil.make_archive(str(target), "zip", dist, target.name)
