#!/usr/bin/env bash
# One-command install of qc:
#   curl -fsSL https://raw.githubusercontent.com/Protto2010/QC/main/get.sh | bash
# It downloads the newest qc from GitHub into a temporary folder and runs its
# install.sh with the options you pass (e.g. "| bash -s -- --no-path").
set -e
REPO="${QC_REPO:-Protto2010/QC}"
REF="${QC_REF:-main}"
command -v curl >/dev/null 2>&1 || { echo "qc: this installer needs curl" >&2; exit 1; }
command -v tar >/dev/null 2>&1 || { echo "qc: this installer needs tar" >&2; exit 1; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/qc-get.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
echo "Downloading qc from github.com/$REPO ($REF)..."
curl -fsSL "https://codeload.github.com/$REPO/tar.gz/$REF" | tar -xz -C "$TMP"
DIR="$(find "$TMP" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
[ -f "$DIR/install.sh" ] || { echo "qc: the download didn't look right" >&2; exit 1; }
bash "$DIR/install.sh" "$@"
