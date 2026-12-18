#!/usr/bin/env bash
set -euo pipefail
[[ ${GITHUB_ACTIONS:-} == true && ${RUNNER_OS:-} == Linux ]] || exit 1
mise use --path mise.local.toml python@3.12 cmake@3.31.6 ninja@1.13.1 uv@0.9.18 meson@1.10.0
sudo apt-get update -qq
sudo apt-get install -y --no-install-recommends automake autoconf libtool-bin nasm pkgconf gettext zstd
