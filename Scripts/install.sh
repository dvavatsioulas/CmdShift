#!/bin/sh
# Installs the latest CmdShift release into /Applications (or the folder given as the first argument).
# A download made with curl is not quarantined, so macOS opens the app without the
# "Apple could not verify" warning that browser downloads get.
set -eu

dir="${1:-/Applications}"
url=$(curl -fsSL https://api.github.com/repos/dvavatsioulas/CmdShift/releases/latest |
  sed -n 's/.*"browser_download_url": *"\(https:\/\/github\.com\/dvavatsioulas\/CmdShift\/[^"]*\.zip\)".*/\1/p' | head -n 1)
[ -n "$url" ] || { echo "Could not find the latest CmdShift release." >&2; exit 1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL "$url" -o "$tmp/CmdShift.zip"
ditto -x -k "$tmp/CmdShift.zip" "$tmp"
# Only install a build signed with the CmdShift developer's certificate.
codesign --verify --strict \
  -R='identifier "app.cmdshift.CmdShift" and certificate root = H"d25c03eeb88e7e033106874740075299cf6c7030"' \
  "$tmp/CmdShift.app" || { echo "The download is not a genuine CmdShift build." >&2; exit 1; }

if [ -d "$dir/CmdShift.app" ]; then # upgrading: quit the old copy first
  pkill -x CmdShift 2>/dev/null || true
  rm -rf "$dir/CmdShift.app"
fi
ditto "$tmp/CmdShift.app" "$dir/CmdShift.app"
open "$dir/CmdShift.app"
echo "CmdShift is installed in $dir. Allow Input Monitoring when macOS asks."
