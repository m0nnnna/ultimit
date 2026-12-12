#!/bin/bash
# Install Ente's official command-line tool `ente` (driven by vaultd for VAULT's Ente Auth codes) into PREFIX/ente.
#
#   scripts/build-ente.sh WORK_DIR [PREFIX]      (PREFIX default: /opt/ultimit)
#
# The release and its sha256 are pinned below; a download that doesn't match is refused. To update, bump the
# version and both hashes (ente-cli-v<ver>-linux-<arch>.tar.gz from github.com/ente-io/ente/releases).
set -euo pipefail
ENTE_VERSION=0.4.8
case "$(uname -m)" in
	x86_64)  ARCH=amd64; ENTE_SHA256=0adef064e0e42af38e13a3ae3bcbc1baa6ecac8f3868295142a3c91bb0da8e57 ;;
	aarch64) ARCH=arm64; ENTE_SHA256=ae078dc13b84b3d4a967c3b3ec1479db39c5c403b968c2bc6ae0f73f6f8b56dd ;;
	*) echo "no Ente CLI build for $(uname -m)" >&2; exit 1 ;;
esac
ENTE_URL=https://github.com/ente-io/ente/releases/download/ente-cli-v$ENTE_VERSION/ente-cli-v$ENTE_VERSION-linux-$ARCH.tar.gz
WORK=${1:?usage: build-ente.sh WORK_DIR [PREFIX]}
PREFIX=${2:-/opt/ultimit}
B=$PREFIX/ente

if [ "$(cat "$B/VERSION" 2>/dev/null)" = "$ENTE_VERSION" ] && [ -x "$B/ente" ]; then
	echo "   already installed"; exit 0
fi
d=$WORK/src/ente
rm -rf "$d"; mkdir -p "$d/x"
curl -fsSL --retry 3 -o "$d/ente.tar.gz" "$ENTE_URL"
echo "$ENTE_SHA256  $d/ente.tar.gz" | sha256sum -c --quiet - || { echo "ente download doesn't match its pinned checksum" >&2; exit 1; }
tar -xzf "$d/ente.tar.gz" -C "$d/x" --no-same-owner ente
chmod 755 "$d/x/ente"
ENTE_CLI_HOME="$d/home" "$d/x/ente" --version >/dev/null

# Staged next to the old one and swapped in at the end, so a failed copy leaves it working
sudo rm -rf "$B.new"; sudo mkdir -p "$B.new"
sudo install -m 755 "$d/x/ente" "$B.new/ente"
echo "$ENTE_VERSION" | sudo tee "$B.new/VERSION" >/dev/null
sudo rm -rf "$B.old"; [ -e "$B" ] && sudo mv "$B" "$B.old"
sudo mv "$B.new" "$B"; sudo rm -rf "$B.old"
rm -rf "$d"
echo "   Ente CLI $ENTE_VERSION in $B"
