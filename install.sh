#!/usr/bin/env bash
# Installs qc for the current user. Works on macOS and Linux.
#   ./install.sh               install (or update) qc
#   ./install.sh --no-path     install, but don't touch your shell's startup file
#   ./install.sh --uninstall   remove the qc command (your projects stay)
# Install somewhere else: QC_BIN=/usr/local/bin ./install.sh
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
BIN="${QC_BIN:-$HOME/.local/bin}"
QC_HOME="${QC_HOME:-$HOME/.config/qc}"
EDIT_PATH=1

for a in "$@"; do
  case "$a" in
    --no-path) EDIT_PATH=0 ;;
    --uninstall)
      rm -f "$BIN/qc"
      echo "Removed $BIN/qc. Your projects are still in $QC_HOME (delete that folder to remove them too)."
      exit 0 ;;
    -h|--help) sed -n '2,7p' "$0"; exit 0 ;;
    *) echo "Unknown option: $a" >&2; exit 1 ;;
  esac
done

mkdir -p "$BIN" "$QC_HOME/projects"
cp "$HERE/qc" "$BIN/qc"
chmod +x "$BIN/qc"
cp "$HERE/AI_GUIDE.md" "$QC_HOME/AI_GUIDE.md"
echo "Installed qc to $BIN/qc"

# First install: add a harmless example project so the menu isn't empty.
if ! ls "$QC_HOME/projects/"*.qc >/dev/null 2>&1; then
  cp "$HERE/examples/example.qc" "$QC_HOME/projects/example.qc"
  echo "Added an example project at $QC_HOME/projects/example.qc"
fi

case ":$PATH:" in
  *":$BIN:"*) echo "Done. Type: qc" ;;
  *)
    LINE="export PATH=\"$BIN:\$PATH\"  # added by qc installer"
    case "${SHELL##*/}" in
      zsh) RC="$HOME/.zshrc" ;;
      bash) if [ "$(uname)" = "Darwin" ]; then RC="$HOME/.bash_profile"; else RC="$HOME/.bashrc"; fi ;;
      *) RC="$HOME/.profile" ;;
    esac
    if [ "$EDIT_PATH" = 1 ]; then
      if ! grep -qs "added by qc installer" "$RC"; then
        printf '\n%s\n' "$LINE" >> "$RC"
        echo "Added $BIN to your PATH in $RC"
      fi
      echo "Done. Open a new terminal (or run: source $RC), then type: qc"
    else
      echo "Done. $BIN is not on your PATH yet. Add this line to $RC:"
      echo "  $LINE"
    fi ;;
esac
