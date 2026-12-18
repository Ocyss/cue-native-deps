"""Load the archived DLLs with a restricted search path and play a generated WAV."""
import ctypes as c
import hashlib
import json
import os
import tarfile
import time
import wave
from pathlib import Path

out = Path("runtime").resolve()
with tarfile.open(f"dist/cue-native-windows-{os.environ['ARCH']}.tar.zst", "r:zst") as archive:
    archive.extractall(out, filter="data")
if (out / "manifest.json").read_bytes() != Path("dist/manifest.json").read_bytes():
    raise SystemExit("Release and runtime manifests differ")
libraries = json.loads((out / "manifest.json").read_text())["libraries"]
names = {x["file"] for x in libraries.values()}
system = Path(os.environ["SystemRoot"]) / "System32"
if names != {"libmpv-2.dll", "ffmpeg.dll"} or names != {x.name for x in out.glob("*.dll")}:
    raise SystemExit("Expected exactly two DLLs")
for item in libraries.values():
    dll = out / item["file"]
    if hashlib.sha256(dll.read_bytes()).hexdigest() != item["sha256"]:
        raise SystemExit(f"Invalid checksum: {dll}")
    for dep in item["imports"]:
        if dep in names or dep.startswith(("api-ms-", "ext-ms-")):
            continue
        if not (system / dep).is_file():
            raise SystemExit(f"{dll.name}: unexpected dependency {dep}")

# LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32
loaded = {name: c.CDLL(str(out / name), winmode=0x900) for name in names}
ffmpeg = loaded["ffmpeg.dll"]
for part, version in json.loads((out / "manifest.json").read_text())["components"].items():
    license_fn = getattr(ffmpeg, part + "_license")
    license_fn.restype = c.c_char_p
    if license_fn() != b"LGPL version 2.1 or later":
        raise SystemExit(f"Unexpected license for {part}")
    if getattr(ffmpeg, part + "_version")() >> 16 != int(version.split(".")[0]):
        raise SystemExit(f"ABI mismatch for {part}")
mpv = loaded["libmpv-2.dll"]
ptr, string = c.c_void_p, c.c_char_p


class Event(c.Structure):
    _fields_ = [("id", c.c_int), ("error", c.c_int), ("userdata", c.c_uint64), ("data", ptr)]


def bind(name, result, *args):
    fn = getattr(mpv, "mpv_" + name)
    fn.argtypes = args
    fn.restype = result
    return fn


def check(code):
    if code < 0:
        raise RuntimeError(bind("error_string", string, c.c_int)(code))


with wave.open("sample.wav", "wb") as wav:
    wav.setparams((1, 2, 48000, 0, "NONE", ""))
    wav.writeframes(bytes(24000))

handle = bind("create", ptr)()
if not handle:
    raise SystemExit("mpv_create failed")
try:
    option = bind("set_option_string", c.c_int, ptr, string, string)
    for key, value in [(b"config", b"no"), (b"ao", b"null"), (b"video", b"no")]:
        check(option(handle, key, value))
    check(bind("initialize", c.c_int, ptr)(handle))
    command = bind("command", c.c_int, ptr, c.POINTER(string))
    check(command(handle, (string * 3)(b"loadfile", b"sample.wav", None)))
    wait = bind("wait_event", c.POINTER(Event), ptr, c.c_double)
    deadline = time.monotonic() + 20
    playing = False
    while time.monotonic() < deadline:
        event = wait(handle, 1).contents
        if event.id == 21:  # MPV_EVENT_PLAYBACK_RESTART
            playing = True
        if event.id == 7:  # MPV_EVENT_END_FILE
            reason = c.c_int.from_address(event.data).value
            if not playing or reason != 0:
                raise SystemExit(f"Playback failed, end reason {reason}")
            print("WAV playback reached EOF")
            break
    else:
        raise SystemExit("Playback timeout")
finally:
    bind("terminate_destroy", None, ptr)(handle)
