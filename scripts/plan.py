"""Only complete default builds are eligible for publication."""
import json
import os

scope = os.getenv("SCOPE") or "all"
windows = ["x86_64", "aarch64"] if scope in ("windows", "all") else []
android = ["arm64-v8a", "armeabi-v7a", "x86_64"] if scope in ("android", "all") else []
unix = []

def add(sdk, cpu, runner="macos-15"):
    unix.append(dict(sdk=sdk, cpu=cpu, runner=runner))

if scope in ("all", "linux", "musl"):
    for cpu, runner in [("x86_64", "ubuntu-24.04"), ("aarch64", "ubuntu-24.04-arm")]:
        add("musl" if scope == "musl" else "linux", cpu, runner)
if scope in ("all", "apple", "macos"):
    for cpu in ("arm64", "x86_64"):
        add("macosx", cpu)
if scope in ("all", "apple", "mobile"):
    for sdk in ("iphoneos", "iphonesimulator", "appletvos", "appletvsimulator"):
        add(sdk, "arm64")
if scope == "intel-simulators":
    for sdk in ("iphonesimulator", "appletvsimulator"):
        add(sdk, "x86_64")
if scope == "visionos":
    add("xros", "arm64")
if scope == "windows-x86":
    windows = ["i686"]
with open(os.environ["GITHUB_OUTPUT"], "a") as output:
    for key, value in dict(windows=windows, android=android, unix=unix).items():
        print(f"{key}={json.dumps(value)}", file=output)
