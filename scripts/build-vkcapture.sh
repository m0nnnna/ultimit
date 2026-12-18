#!/bin/bash
# Build obs-vkcapture's game-side hook (Vulkan layer + OpenGL preload + obs-gamecapture) into
# PREFIX/vkcapture, 64-bit and 32-bit. OBS's "Game Capture" source (the OBSVkCapture Flatpak plugin,
# distro/flatpaks.txt) only shows games that were hooked; Ubuntu doesn't package the hook, and a
# Flatpak extension only reaches Flatpak games, not Steam from apt or Proton games.
# system-install.sh puts the always-on Vulkan layer manifests under /usr/share/vulkan.
#
#   scripts/build-vkcapture.sh WORK_DIR [PREFIX]      (PREFIX default: /opt/ultimit)
#
# The source is pinned by version and sha256 below. 32-bit needs gcc-multilib and the i386 dev
# packages (distro/packages-build.txt); without them only the 64-bit hook is built and 32-bit games
# aren't captured (warned about, not fatal).
set -euo pipefail
VER=1.5.6
SHA256=4f0eecd574cf4765bf8a4c5e09b7c764d1c4a9128e6c6fea99e2c6474c494fe0
URL="https://github.com/nowrep/obs-vkcapture/archive/refs/tags/v$VER.tar.gz"
WORK=${1:?usage: build-vkcapture.sh WORK_DIR [PREFIX]}
PREFIX=${2:-/opt/ultimit}
V=$PREFIX/vkcapture
JOBS=$(nproc)

if [ "$(cat "$V/VERSION" 2>/dev/null)" = "$VER" ] && [ -f "$V/lib/x86_64-linux-gnu/libVkLayer_obs_vkcapture.so" ]; then
	echo "   already installed"; exit 0
fi

mkdir -p "$WORK/src"
tarball=$WORK/src/obs-vkcapture-$VER.tar.gz
if ! echo "$SHA256  $tarball" | sha256sum -c --quiet - >/dev/null 2>&1; then
	curl -fsSL --proto '=https' -o "$tarball" "$URL"
	echo "$SHA256  $tarball" | sha256sum -c --quiet - || { echo "obs-vkcapture: checksum mismatch" >&2; exit 1; }
fi
src=$WORK/src/obs-vkcapture-$VER
rm -rf "$src"; mkdir -p "$src"
tar -xzf "$tarball" -C "$src" --strip-components=1 --no-same-owner

stage=$WORK/vkcapture-stage
rm -rf "$stage"; mkdir -p "$stage"

# 64-bit: the layer, the OpenGL preload, the launchers and the manifest
cmake -S "$src" -B "$WORK/vkcapture-64" -DCMAKE_BUILD_TYPE=Release -DBUILD_PLUGIN=OFF \
	-DCMAKE_INSTALL_PREFIX="$V" -DCMAKE_INSTALL_LIBDIR=lib/x86_64-linux-gnu >/dev/null
cmake --build "$WORK/vkcapture-64" -j "$JOBS" >/dev/null
DESTDIR="$stage" cmake --install "$WORK/vkcapture-64" >/dev/null

# 32-bit: only the two libraries and the manifest (the launchers are the same files)
if echo 'int main(void){return 0;}' | cc -m32 -x c - -o /dev/null 2>/dev/null \
	&& pkg-config --exists vulkan 2>/dev/null && [ -e /usr/lib/i386-linux-gnu/libvulkan.so ] \
	&& cmake -S "$src" -B "$WORK/vkcapture-32" -DCMAKE_BUILD_TYPE=Release -DBUILD_PLUGIN=OFF \
		-DCMAKE_C_FLAGS=-m32 -DCMAKE_INSTALL_PREFIX="$V" -DCMAKE_INSTALL_LIBDIR=lib/i386-linux-gnu >/dev/null 2>&1 \
	&& cmake --build "$WORK/vkcapture-32" -j "$JOBS" >/dev/null 2>&1; then
	DESTDIR="$WORK/vkcapture-stage32" cmake --install "$WORK/vkcapture-32" >/dev/null
	cp -a "$WORK/vkcapture-stage32$V/lib/i386-linux-gnu" "$stage$V/lib/"
	cp -a "$WORK/vkcapture-stage32$V"/share/vulkan/implicit_layer.d/obs_vkcapture_32.json "$stage$V"/share/vulkan/implicit_layer.d/
	rm -rf "$WORK/vkcapture-stage32"
else
	echo "   !! no 32-bit toolchain (gcc-multilib, libvulkan-dev:i386...): 32-bit games won't be captured" >&2
fi

# Swapped in at the end, so a failed build leaves the old one working
sudo rm -rf "$V.new"; sudo mkdir -p "$V.new"
sudo cp -a "$stage$V/." "$V.new/"
echo "$VER" | sudo tee "$V.new/VERSION" >/dev/null
sudo rm -rf "$V.old"; [ -e "$V" ] && sudo mv "$V" "$V.old"
sudo mv "$V.new" "$V"; sudo rm -rf "$V.old"
echo "   obs-vkcapture $VER in $V"
