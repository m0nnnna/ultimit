#!/bin/bash
# Install Bitwarden's official command-line tool `bw` (driven by vaultd, behind VAULT) into PREFIX/bitwarden.
#
#   scripts/build-bitwarden.sh WORK_DIR [PREFIX]      (PREFIX default: /opt/ultimit)
#
# The release and its sha256 are pinned below; a download that doesn't match is refused. To update, bump both
# (the hash of bw-oss-linux-<ver>.zip from github.com/bitwarden/clients/releases, tag cli-v<ver>).
set -euo pipefail
BW_VERSION=2026.11.2
BW_SHA256=c03ed7f6612a39e9850b53db9154358e301679a162b06f31acd428be3fa6bd88
BW_URL=https://github.com/bitwarden/clients/releases/download/cli-v$BW_VERSION/bw-oss-linux-$BW_VERSION.zip
WORK=${1:?usage: build-bitwarden.sh WORK_DIR [PREFIX]}
PREFIX=${2:-/opt/ultimit}
B=$PREFIX/bitwarden

if [ "$(cat "$B/VERSION" 2>/dev/null)" = "$BW_VERSION" ] && [ -x "$B/bw" ]; then
	echo "   already installed"; exit 0
fi
d=$WORK/src/bitwarden
rm -rf "$d"; mkdir -p "$d"
curl -fsSL --retry 3 -o "$d/bw.zip" "$BW_URL"
echo "$BW_SHA256  $d/bw.zip" | sha256sum -c --quiet - || { echo "bw download doesn't match its pinned checksum" >&2; exit 1; }
python3 -I -c 'import sys, zipfile; z = zipfile.ZipFile(sys.argv[1]); open(sys.argv[2], "wb").write(z.read("bw"))' "$d/bw.zip" "$d/bw"
chmod 755 "$d/bw"
BITWARDENCLI_APPDATA_DIR="$d/appdata" "$d/bw" --version >/dev/null

# Staged next to the old one and swapped in at the end, so a failed copy leaves it working
sudo rm -rf "$B.new"; sudo mkdir -p "$B.new"
sudo install -m 755 "$d/bw" "$B.new/bw"
echo "$BW_VERSION" | sudo tee "$B.new/VERSION" >/dev/null
sudo rm -rf "$B.old"; [ -e "$B" ] && sudo mv "$B" "$B.old"
sudo mv "$B.new" "$B"; sudo rm -rf "$B.old"
rm -rf "$d"
echo "   Bitwarden CLI $BW_VERSION in $B"
