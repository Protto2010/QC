#!/usr/bin/env bash
# Installs qc for the current user. Works on macOS, Linux and WSL.
#   ./install.sh               install (or update) qc
#   ./install.sh --no-path     install, but don't touch your shell's startup files
#   ./install.sh --uninstall   remove the qc command (your projects stay)
# Install somewhere else: QC_BIN=/usr/local/bin ./install.sh
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
BIN="${QC_BIN:-$HOME/.local/bin}"
QC_HOME="${QC_HOME:-$HOME/.config/qc}"
FISH_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/fish"
EDIT_RC=1
MARK="# added by qc installer"

for a in "$@"; do
  case "$a" in
    --no-path) EDIT_RC=0 ;;
    --uninstall)
      rm -f "$BIN/qc" "$FISH_DIR/completions/qc.fish" "$FISH_DIR/functions/qc.fish"
      rm -rf "$QC_HOME/mcp" "$QC_HOME/completion.bash" "$QC_HOME/completion.zsh"
      echo "Removed $BIN/qc. Your projects are still in $QC_HOME (delete that folder to remove them too)."
      echo "Lines marked '$MARK' in your shell startup files can be deleted by hand."
      exit 0 ;;
    -h|--help) sed -n '2,7p' "$0"; exit 0 ;;
    *) echo "Unknown option: $a" >&2; exit 1 ;;
  esac
done

mkdir -p "$BIN" "$QC_HOME/projects" "$QC_HOME/mcp"
cp "$HERE/qc" "$BIN/qc.new.$$" && chmod +x "$BIN/qc.new.$$" && mv "$BIN/qc.new.$$" "$BIN/qc"
cp "$HERE/AI_GUIDE.md" "$QC_HOME/AI_GUIDE.md"
cp "$HERE/mcp/qc_mcp.py" "$QC_HOME/mcp/qc_mcp.py"
echo "Installed qc $("$BIN/qc" --version | cut -d' ' -f2) to $BIN/qc"

# First install: add a harmless example project so the menu isn't empty.
if ! ls "$QC_HOME/projects/"*.qc >/dev/null 2>&1; then
  cp "$HERE/examples/example.qc" "$QC_HOME/projects/example.qc"
  echo "Added an example project at $QC_HOME/projects/example.qc"
fi

# Tab completion files (they are only used if the shell loads them, below)
"$BIN/qc" completion bash > "$QC_HOME/completion.bash"
"$BIN/qc" completion zsh > "$QC_HOME/completion.zsh"
if [ "${SHELL##*/}" = fish ] || command -v fish >/dev/null 2>&1 || [ -d "$FISH_DIR" ]; then
  mkdir -p "$FISH_DIR/completions" "$FISH_DIR/functions"
  "$BIN/qc" completion fish > "$FISH_DIR/completions/qc.fish"
  "$BIN/qc" completion fish-function > "$FISH_DIR/functions/qc.fish"
fi

add_line() {  # add_line FILE LINE (once)
  grep -qsF "$2" "$1" && return 0
  printf '\n%s\n' "$2" >> "$1"
  echo "  added to $1: $2"
}

on_path=0
case ":$PATH:" in *":$BIN:"*) on_path=1 ;; esac
sh_name="${SHELL##*/}"
case "$sh_name" in
  zsh) RC="$HOME/.zshrc"; COMP="$QC_HOME/completion.zsh" ;;
  bash) if [ "$(uname)" = "Darwin" ]; then RC="$HOME/.bash_profile"; else RC="$HOME/.bashrc"; fi; COMP="$QC_HOME/completion.bash" ;;
  fish) RC="$FISH_DIR/config.fish"; COMP="" ;;
  *) RC="$HOME/.profile"; COMP="" ;;
esac

if [ "$EDIT_RC" = 1 ]; then
  if [ "$sh_name" = fish ]; then
    mkdir -p "$FISH_DIR"
    [ "$on_path" = 1 ] || add_line "$RC" "fish_add_path -g $BIN  $MARK"
  else
    [ "$on_path" = 1 ] || add_line "$RC" "export PATH=\"$BIN:\$PATH\"  $MARK"
    [ -n "$COMP" ] && add_line "$RC" "[ -f \"$COMP\" ] && . \"$COMP\"  $MARK (tab completion)"
  fi
  if [ "$on_path" = 1 ]; then echo "Done. Open a new terminal for tab completion, then type: qc"
  else echo "Done. Open a new terminal (or run: source $RC), then type: qc"; fi
else
  echo "Done."
  [ "$on_path" = 1 ] || echo "$BIN is not on your PATH yet. Add it in $RC."
  [ -n "$COMP" ] && echo "For tab completion, add to $RC:  . \"$COMP\""
fi
