#!/bin/sh
# Builds only libchiaki (protocol core) from vendor/chiaki-ng into build/chiaki.
set -eu
cd "$(dirname "$0")/.."

[ -d .venv ] || { /opt/homebrew/bin/python3 -m venv .venv && .venv/bin/pip -q install protobuf grpcio-tools; }

CURL=$(brew --prefix curl)
SSL=$(brew --prefix openssl@4) # same OpenSSL Homebrew's curl links against
export PKG_CONFIG_PATH="$CURL/lib/pkgconfig:$SSL/lib/pkgconfig"

cmake -S vendor/chiaki-ng -B build/chiaki -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCHIAKI_ENABLE_TESTS=OFF -DCHIAKI_ENABLE_CLI=OFF -DCHIAKI_ENABLE_GUI=OFF \
  -DCHIAKI_ENABLE_SETSU=OFF -DCHIAKI_ENABLE_STEAMDECK_NATIVE=OFF -DCHIAKI_ENABLE_SPEEX=OFF \
  -DCHIAKI_ENABLE_RUDP=OFF -DCHIAKI_ENABLE_FFMPEG_DECODER=OFF -DCHIAKI_ENABLE_PI_DECODER=OFF \
  -DCHIAKI_ENABLE_STEAM_SHORTCUT=OFF -DCHIAKI_USE_SYSTEM_CURL=ON \
  -DCMAKE_PREFIX_PATH="$CURL;$SSL" -DOPENSSL_ROOT_DIR="$SSL" \
  -DPython_EXECUTABLE="$PWD/.venv/bin/python" -DPython3_EXECUTABLE="$PWD/.venv/bin/python" \
  -DPYTHON_EXECUTABLE="$PWD/.venv/bin/python"

cmake --build build/chiaki
