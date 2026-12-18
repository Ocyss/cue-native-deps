"""Adapt the pinned winbuild recipes for an existing LLVM-MinGW sysroot."""
import json
import re
import subprocess
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

lock = json.loads(Path("versions.json").read_text())
recipe = Path("work/recipe")
sources = Path("work/src")


def checkout(name, url, revision):
    if not re.fullmatch("[0-9a-f]{40}", revision):
        raise ValueError(f"Invalid commit for {name}")
    dest = recipe if name == "recipe" else sources / name
    print(f"Fetching {name} at {revision}", flush=True)
    subprocess.run(["git", "init", "-q", dest], check=True)
    git = ["git", "-C", dest]
    for delay in (1, 5, 10):
        if not subprocess.call(git + ["fetch", "-q", "--depth=1", url, revision]):
            break
        time.sleep(delay)
    else:
        raise RuntimeError(f"Cannot fetch {name}")
    subprocess.run(git + ["checkout", "-q", "--detach", revision], check=True)


def replace(path, old, new):
    text = path.read_text()
    if text.count(old) != 1:
        raise ValueError(f"Unexpected recipe in {path}: {old}")
    path.write_text(text.replace(old, new))


def prepare_static(name):
    path = recipe / "packages" / f"{name}.cmake"
    text = path.read_text()
    url = re.search(r"GIT_REPOSITORY (https://\S+)", text)[1]
    if name == "dav1d":
        url = "https://github.com/videolan/dav1d.git"
    checkout(name, url, lock["static"][name])
    # Use stock ExternalProject. Skip upstream clone extensions and developer targets.
    text = re.sub(r"(?m)^ +GIT_.*\n|^(?:force_\w+|cleanup)\(.*\)\n?", "", text)
    path.write_text(text)


checkout("recipe", "https://github.com/zhongfly/mpv-winbuild-cmake.git", lock["recipe"])
with ThreadPoolExecutor(4) as pool:
    list(pool.map(prepare_static, lock["static"]))

root = recipe / "CMakeLists.txt"
replace(root, "include(${CMAKE_CURRENT_SOURCE_DIR}/cmake/download_externalproject.cmake)",
        "include(ExternalProject)")
replace(root, "add_subdirectory(toolchain)", "")
packages = recipe / "packages"
(packages / "CMakeLists.txt").write_text(Path("patches/static.cmake").read_text())
replace(packages / "libiconv.cmake", "cleanup(libiconv install-pc)", "")
replace(packages / "libass.cmake", "        fontconfig\n", "")
replace(packages / "libass.cmake", "-Dfontconfig=enabled", "-Dfontconfig=disabled")
# A shallow, detached checkout needs neither commit history nor an author.
replace(packages / "spirv-cross.cmake", "git am --3way", "git apply")
