#!/usr/bin/env bash
# qc - quick commands
#
# Pick a project, then a numbered command, and it runs. Projects and commands
# live in plain text files that people and AIs can edit (see `qc guide`).
#
# Works with bash 3.2 (the macOS default) and newer, on macOS and Linux.
# No dependencies beyond bash and the usual stty/tr.

QC_VERSION="1.0.0"
QC_HOME="${QC_HOME:-$HOME/.config/qc}"
QC_PROJECTS="$QC_HOME/projects"
QC_LOCAL_FILE=".qc"           # per-folder project file, shown as project "."
QC_RUN_SHELL="${QC_SHELL:-bash}"

CR=$'\r'; NL=$'\n'
RESERVED=" list ls new add rm remove show edit path guide help version run here "

# ---------------------------------------------------------------- colours
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_B=$'\e[1m'; C_DIM=$'\e[2m'; C_R=$'\e[0m'; C_REV=$'\e[7m'
  C_GRN=$'\e[32m'; C_RED=$'\e[31m'; C_YEL=$'\e[33m'; C_CYN=$'\e[36m'
else
  C_B=""; C_DIM=""; C_R=""; C_REV=""; C_GRN=""; C_RED=""; C_YEL=""; C_CYN=""
fi

die()  { printf '%sqc:%s %s\n' "$C_RED" "$C_R" "$*" >&2; exit 1; }
note() { printf '%sqc:%s %s\n' "$C_CYN" "$C_R" "$*" >&2; }

lc() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

trim() {  # trim "text" -> TRIMMED
  local t="$1"
  t="${t#"${t%%[![:space:]]*}"}"
  t="${t%"${t##*[![:space:]]}"}"
  TRIMMED="$t"
}

is_number() { case "$1" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }

expand_dir() {  # expand_dir "dir" "base-for-relative" -> EXPANDED
  local d="$1" base="$2"
  case "$d" in
    '') d="$base" ;;
    '~') d="$HOME" ;;
    '~/'*) d="$HOME/${d#\~/}" ;;
    '$HOME'*) d="$HOME${d#\$HOME}" ;;
    /*) ;;
    *) [ -n "$base" ] && d="$base/$d" ;;
  esac
  EXPANDED="$d"
}

# ---------------------------------------------------------------- projects
# load_projects -> P_FILES P_SLUGS P_TITLES (parallel arrays)
load_projects() {
  P_FILES=(); P_SLUGS=(); P_TITLES=()
  local f slug
  if [ -d "$QC_PROJECTS" ]; then
    for f in "$QC_PROJECTS"/*.qc; do
      [ -f "$f" ] || continue
      slug="${f##*/}"; slug="${slug%.qc}"
      P_FILES+=("$f"); P_SLUGS+=("$slug")
      P_TITLES+=("$(project_title "$f" "$slug")")
    done
  fi
  # A .qc file in the current folder is listed last, as project "."
  if [ -f "./$QC_LOCAL_FILE" ]; then
    P_FILES+=("$PWD/$QC_LOCAL_FILE"); P_SLUGS+=(".")
    P_TITLES+=("$(project_title "$PWD/$QC_LOCAL_FILE" "${PWD##*/}") (this folder)")
  fi
}

project_title() {  # quick read of the title line only
  local line key val
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%"$CR"}"
    trim "$line"; line="$TRIMMED"
    case "$line" in '['*) break ;; esac
    case "$line" in *=*)
      key="${line%%=*}"; val="${line#*=}"
      trim "$key"; key="$(lc "$TRIMMED")"; trim "$val"
      if [ "$key" = "title" ] && [ -n "$TRIMMED" ]; then printf '%s' "$TRIMMED"; return; fi ;;
    esac
  done < "$1"
  printf '%s' "$2"
}

# load_project FILE -> PJ_TITLE PJ_DIR PJ_DESC C_LABELS C_CMDS
load_project() {
  local file="$1" line raw re_head='^\[([^][[:space:]].*)\]$'
  local label="" body="" in_cmd=0 key val fdir
  PJ_FILE="$file"; PJ_TITLE=""; PJ_DIR=""; PJ_DESC=""; PJ_STAY=""
  C_LABELS=(); C_CMDS=()
  while IFS= read -r raw || [ -n "$raw" ]; do
    raw="${raw%"$CR"}"
    trim "$raw"; line="$TRIMMED"
    case "$line" in '#'*) continue ;; esac
    if [[ $line =~ $re_head ]]; then
      _flush_cmd "$label" "$body"
      trim "${BASH_REMATCH[1]}"; label="$TRIMMED"; body=""; in_cmd=1
      continue
    fi
    if [ "$in_cmd" -eq 0 ]; then
      [ -z "$line" ] && continue
      case "$line" in *=*) ;; *) continue ;; esac
      key="${line%%=*}"; val="${line#*=}"
      trim "$key"; key="$(lc "$TRIMMED")"; trim "$val"; val="$TRIMMED"
      case "$key" in
        title) PJ_TITLE="$val" ;;
        dir|directory|folder) PJ_DIR="$val" ;;
        description|desc) PJ_DESC="$val" ;;
        stay) PJ_STAY="$val" ;;
      esac
    else
      if [ -z "$body" ]; then
        [ -z "$line" ] && continue
        body="$raw"
      else
        body="$body"$'\n'"$raw"
      fi
    fi
  done < "$file"
  _flush_cmd "$label" "$body"
  fdir="${file%/*}"
  # The default folder: the file's own folder for a local .qc, else none (= where you are)
  if [ "${file##*/}" = "$QC_LOCAL_FILE" ]; then expand_dir "$PJ_DIR" "$fdir"; else expand_dir "$PJ_DIR" ""; fi
  PJ_DIR_EXPANDED="$EXPANDED"
}

_flush_cmd() {
  local label="$1" body="$2"
  [ -z "$label" ] && return
  # strip trailing blank lines
  while :; do
    case "$body" in *$'\n') body="${body%"$NL"}" ;; *) break ;; esac
  done
  trim "$body"; [ -z "$TRIMMED" ] && return
  C_LABELS+=("$label"); C_CMDS+=("$body")
}

# resolve_project ARG -> RP_INDEX (0-based) or dies
resolve_project() {
  local arg="$1" i n=${#P_SLUGS[@]} want hits=0 hit=-1
  [ "$n" -eq 0 ] && die "no projects yet. Make one with: qc new <name> \"Title\" [folder]"
  if is_number "$arg"; then
    [ "$arg" -ge 1 ] && [ "$arg" -le "$n" ] || die "there is no project $arg (there are $n). Try: qc list"
    RP_INDEX=$((arg - 1)); return
  fi
  want="$(lc "$arg")"
  for ((i = 0; i < n; i++)); do
    if [ "$(lc "${P_SLUGS[$i]}")" = "$want" ]; then RP_INDEX=$i; return; fi
  done
  for ((i = 0; i < n; i++)); do
    case "$(lc "${P_SLUGS[$i]}")" in "$want"*) hits=$((hits + 1)); hit=$i ;; esac
  done
  [ "$hits" -eq 1 ] && { RP_INDEX=$hit; return; }
  [ "$hits" -gt 1 ] && die "'$arg' matches more than one project. Try: qc list"
  die "no project called '$arg'. Try: qc list"
}

# resolve_command ARG -> RC_INDEX (0-based) or dies (needs load_project first)
resolve_command() {
  local arg="$1" i n=${#C_LABELS[@]} want hits=0 hit=-1
  [ "$n" -eq 0 ] && die "project '$PJ_SLUG' has no commands yet. Add one with: qc add $PJ_SLUG \"Label\" \"command\""
  if is_number "$arg"; then
    [ "$arg" -ge 1 ] && [ "$arg" -le "$n" ] || die "project '$PJ_SLUG' has no command $arg (it has $n). Try: qc list $PJ_SLUG"
    RC_INDEX=$((arg - 1)); return
  fi
  want="$(lc "$arg")"
  for ((i = 0; i < n; i++)); do
    if [ "$(lc "$(strip_bang "${C_LABELS[$i]}")")" = "$want" ]; then RC_INDEX=$i; return; fi
  done
  for ((i = 0; i < n; i++)); do
    case "$(lc "$(strip_bang "${C_LABELS[$i]}")")" in "$want"*) hits=$((hits + 1)); hit=$i ;; esac
  done
  [ "$hits" -eq 1 ] && { RC_INDEX=$hit; return; }
  [ "$hits" -gt 1 ] && die "'$arg' matches more than one command. Try: qc list $PJ_SLUG"
  die "project '$PJ_SLUG' has no command called '$arg'. Try: qc list $PJ_SLUG"
}

asks_first() { case "$1" in '!'*) printf '  %s(asks first)%s' "$C_YEL" "$C_R" ;; esac; }

strip_bang() { local s="$1"; s="${s#!}"; trim "$s"; printf '%s' "$TRIMMED"; }

open_project() {  # open_project ARG -> loads it, sets PJ_SLUG
  resolve_project "$1"
  PJ_SLUG="${P_SLUGS[$RP_INDEX]}"
  load_project "${P_FILES[$RP_INDEX]}"
  [ -z "$PJ_TITLE" ] && PJ_TITLE="$PJ_SLUG"
}

# ---------------------------------------------------------------- running
# run_command INDEX -> exit code in RUN_RC
run_command() {
  local i="$1" label="${C_LABELS[$1]}" cmd="${C_CMDS[$1]}" ans
  local shown; shown="$(strip_bang "$label")"
  if [ "${label#!}" != "$label" ] && [ "$ASSUME_YES" != "1" ]; then
    if [ -t 0 ]; then
      printf '%s%s%s asks to be confirmed. Run it? [y/N] ' "$C_YEL" "$shown" "$C_R"
      IFS= read -r ans
      case "$ans" in y|Y|yes|YES) ;; *) echo "Cancelled."; RUN_RC=1; return ;; esac
    else
      printf 'qc: "%s" is marked to be confirmed. Run again with -y to confirm.\n' "$shown" >&2
      RUN_RC=1; return
    fi
  fi
  if [ -n "$PJ_DIR_EXPANDED" ] && [ ! -d "$PJ_DIR_EXPANDED" ]; then
    printf '%sqc:%s folder not found: %s\n' "$C_RED" "$C_R" "$PJ_DIR_EXPANDED" >&2
    RUN_RC=1; return
  fi
  printf '%s▶ %s%s %s(%s)%s\n' "$C_GRN$C_B" "$shown" "$C_R" "$C_DIM" "$PJ_TITLE" "$C_R" >&2
  printf '%s%s%s\n' "$C_DIM" "$(printf '%s' "$cmd" | sed 's/^/  $ /')" "$C_R" >&2
  (
    [ -n "$PJ_DIR_EXPANDED" ] && cd "$PJ_DIR_EXPANDED"
    QC_PROJECT="$PJ_SLUG" QC_PROJECT_DIR="${PJ_DIR_EXPANDED:-$PWD}" \
      exec "$QC_RUN_SHELL" -c "$cmd"
  )
  RUN_RC=$?
  if [ "$RUN_RC" -ne 0 ]; then
    printf '%s✖ exited with code %s%s\n' "$C_RED" "$RUN_RC" "$C_R" >&2
  fi
}

# ---------------------------------------------------------------- terminal UI
TUI_ON=0
tui_start() {
  [ "$TUI_ON" = 1 ] && return
  TUI_STTY="$(stty -g </dev/tty 2>/dev/null)"
  stty -echo -icanon min 1 time 0 </dev/tty 2>/dev/null
  printf '\033[?1049h\033[?25l' >/dev/tty           # alternate screen, hide cursor
  if [ -z "${QC_NO_MOUSE:-}" ]; then printf '\033[?1000h\033[?1006h' >/dev/tty; fi
  TUI_ON=1
}
tui_end() {
  [ "$TUI_ON" = 1 ] || return 0
  printf '\033[?1006l\033[?1000l\033[?25h\033[?1049l' >/dev/tty
  [ -n "$TUI_STTY" ] && stty "$TUI_STTY" </dev/tty 2>/dev/null
  TUI_ON=0
}
trap 'tui_end' EXIT
trap 'tui_end; exit 130' INT TERM HUP

term_size() {
  local s
  s="$(stty size </dev/tty 2>/dev/null)"
  TERM_ROWS="${s%% *}"; TERM_COLS="${s##* }"
  is_number "$TERM_ROWS" && [ "$TERM_ROWS" -gt 0 ] || TERM_ROWS=24
  is_number "$TERM_COLS" && [ "$TERM_COLS" -gt 0 ] || TERM_COLS=80
}

clip() {  # clip "text" width -> CLIPPED (single line)
  local t="$1" w="$2"
  t="${t%%"$NL"*}"
  [ "${#t}" -gt "$w" ] && t="${t:0:$((w - 1))}…"
  CLIPPED="$t"
}

# read_key -> KEY: a single char, or ENTER UP DOWN LEFT RIGHT BACKSPACE ESC
#                  CLICK (sets MOUSE_ROW) WHEELUP WHEELDOWN NONE
read_key() {
  local c c2 seq="" b x y n
  KEY=NONE
  IFS= read -rsn1 c </dev/tty || { KEY=EOF; return; }
  case "$c" in
    '') KEY=ENTER; return ;;
    $'\n'|$'\r') KEY=ENTER; return ;;
    $'\x7f'|$'\b') KEY=BACKSPACE; return ;;
    $'\e') ;;
    *) KEY="$c"; return ;;
  esac
  IFS= read -rsn1 -t 1 c2 </dev/tty || { KEY=ESC; return; }
  case "$c2" in
    '['|'O') ;;
    *) KEY=ESC; return ;;
  esac
  # read until a final byte (@ to ~)
  n=0
  while IFS= read -rsn1 -t 1 c </dev/tty; do
    seq="$seq$c"; n=$((n + 1))
    case "$c" in [@A-Za-z~]) break ;; esac
    [ "$n" -gt 32 ] && break
  done
  case "$seq" in
    A) KEY=UP ;; B) KEY=DOWN ;; C) KEY=RIGHT ;; D) KEY=LEFT ;;
    M)  # X10 mouse report, three raw bytes follow
      IFS= read -rsn1 -t 1 b </dev/tty; IFS= read -rsn1 -t 1 x </dev/tty; IFS= read -rsn1 -t 1 y </dev/tty
      b=$(( $(printf '%d' "'$b") - 32 )); y=$(( $(printf '%d' "'$y") - 32 ))
      _mouse "$b" "$y" M ;;
    '<'*[Mm])  # SGR mouse report: <b;x;yM (press) or m (release)
      local body="${seq#<}" kind
      kind="${body#"${body%?}"}"; body="${body%?}"
      b="${body%%;*}"; body="${body#*;}"; y="${body#*;}"
      is_number "$b" && is_number "$y" && _mouse "$b" "$y" "$kind" ;;
    *) KEY=NONE ;;
  esac
}
_mouse() {  # b row kind
  local b="$1" y="$2" kind="$3"
  [ "$kind" = "m" ] && return          # ignore button release
  case "$b" in
    0) KEY=CLICK; MOUSE_ROW="$y" ;;
    64) KEY=WHEELUP ;;
    65) KEY=WHEELDOWN ;;
  esac
}

# menu: MENU_TITLE MENU_SUB MENU_ITEMS[] MENU_PREVIEW[] MENU_KEYS ("letter=label ...")
#  -> MENU_RESULT: item number (1-based), or a letter from MENU_KEYS, or q / b
menu() {
  local n=${#MENU_ITEMS[@]} sel=0 buf="" msg=""
  [ -n "$MENU_START" ] && sel="$MENU_START"
  while :; do
    _draw_menu "$sel" "$buf" "$msg"; msg=""
    read_key
    case "$KEY" in
      EOF) MENU_RESULT=q; return ;;
      [0-9])
        if [ -z "$buf" ] && [ "$KEY" = "0" ]; then MENU_RESULT=b; return; fi
        buf="$buf$KEY"
        if [ "$buf" -gt "$n" ] 2>/dev/null || [ "$buf" -lt 1 ] 2>/dev/null; then
          msg="There is no $buf."; buf=""; continue
        fi
        sel=$((buf - 1))
        # run now unless a longer number could still follow (e.g. 1 when there are 12)
        if [ $((buf * 10)) -gt "$n" ]; then MENU_RESULT="$buf"; return; fi ;;
      ENTER)
        if [ -n "$buf" ]; then MENU_RESULT="$buf"; return; fi
        [ "$n" -gt 0 ] && { MENU_RESULT=$((sel + 1)); return; } ;;
      BACKSPACE)
        if [ -n "$buf" ]; then buf="${buf%?}"; else MENU_RESULT=b; return; fi ;;
      UP|k|WHEELUP)   buf=""; [ "$n" -gt 0 ] && sel=$(((sel - 1 + n) % n)) ;;
      DOWN|j|WHEELDOWN) buf=""; [ "$n" -gt 0 ] && sel=$(((sel + 1) % n)) ;;
      LEFT|b|ESC) MENU_RESULT=b; return ;;
      RIGHT) [ "$n" -gt 0 ] && { MENU_RESULT=$((sel + 1)); return; } ;;
      q|Q) MENU_RESULT=q; return ;;
      CLICK)
        if [ "$MENU_MOUSE_OK" = 1 ]; then
          local idx=$((MOUSE_ROW - MENU_FIRST_ROW))
          if [ "$idx" -ge 0 ] && [ "$idx" -lt "$n" ]; then MENU_RESULT=$((idx + 1)); return; fi
        fi ;;
      NONE) ;;
      *)
        case " $MENU_KEYS " in *" $KEY="*) MENU_RESULT="$KEY"; return ;; esac ;;
    esac
  done
}

_draw_menu() {
  local sel="$1" buf="$2" msg="$3" i n=${#MENU_ITEMS[@]} out row=1 w num line pv
  local nl=$'\n' k
  term_size
  w=$((TERM_COLS - 7)); [ "$w" -lt 10 ] && w=10
  out=$'\e[H\e[2J'
  clip "$MENU_TITLE" $((TERM_COLS - 6))
  out="$out ${C_B}${C_CYN}qc${C_R} ${C_B}$CLIPPED${C_R}$nl"; row=$((row + 1))
  if [ -n "$MENU_SUB" ]; then
    clip "$MENU_SUB" $((TERM_COLS - 2)); out="$out ${C_DIM}$CLIPPED${C_R}$nl"; row=$((row + 1))
  fi
  out="$out$nl"; row=$((row + 1))
  MENU_FIRST_ROW=$row
  if [ "$n" -eq 0 ]; then
    out="$out   ${C_DIM}(nothing here yet)${C_R}$nl"; row=$((row + 1))
  fi
  for ((i = 0; i < n; i++)); do
    num=$((i + 1))
    clip "${MENU_ITEMS[$i]}" "$w"
    printf -v line '%3s  %s' "$num" "$CLIPPED"
    if [ "$i" -eq "$sel" ]; then
      printf -v line '%-*s' $((w + 5)) "$line"
      out="$out ${C_REV}$line${C_R}$nl"
    else
      out="$out $line$nl"
    fi
    row=$((row + 1))
  done
  out="$out$nl"; row=$((row + 1))
  pv="${MENU_PREVIEW[$sel]}"
  if [ -n "$pv" ]; then
    clip "$pv" $((TERM_COLS - 6)); out="$out ${C_DIM}\$ $CLIPPED${C_R}$nl$nl"; row=$((row + 2))
  fi
  line="type a number"
  [ -z "${QC_NO_MOUSE:-}" ] && line="$line or click"
  line="$line · ↑↓ Enter"
  for k in $MENU_KEYS; do line="$line · ${k%%=*} ${k#*=}"; done
  out="$out ${C_DIM}$line${C_R}$nl"; row=$((row + 1))
  if [ -n "$buf" ]; then out="$out ${C_YEL}> ${buf}_  (Enter to run)${C_R}$nl"; row=$((row + 1)); fi
  [ -n "$msg" ] && { out="$out ${C_RED}$msg${C_R}$nl"; row=$((row + 1)); }
  # Clicks map to rows only while the whole menu fits on screen.
  if [ "$row" -le "$TERM_ROWS" ]; then MENU_MOUSE_OK=1; else MENU_MOUSE_OK=0; fi
  printf '%s' "$out" >/dev/tty
}

prompt_line() {  # prompt_line "question" -> ANSWER (normal line editing)
  printf '\033[?1006l\033[?1000l\033[?25h' >/dev/tty
  [ -n "$TUI_STTY" ] && stty "$TUI_STTY" </dev/tty 2>/dev/null
  printf '\n %s' "$1" >/dev/tty
  IFS= read -r ANSWER </dev/tty
  stty -echo -icanon min 1 time 0 </dev/tty 2>/dev/null
  printf '\033[?25l' >/dev/tty
  [ -z "${QC_NO_MOUSE:-}" ] && printf '\033[?1000h\033[?1006h' >/dev/tty
}

interactive() {
  local want_project="$1" pi=-1 i ans stay
  load_projects
  if [ "${#P_SLUGS[@]}" -eq 0 ] && [ -z "$want_project" ]; then
    echo "qc has no projects yet."
    echo "Make one with:   qc new myserver \"My server\" ~/servers/my"
    echo "Then add a command: qc add myserver \"Restart server\" \"systemctl restart my\""
    echo "Projects live in: $QC_PROJECTS"
    exit 0
  fi
  if [ -n "$want_project" ]; then resolve_project "$want_project"; pi=$RP_INDEX; fi
  [ "$pi" -lt 0 ] && [ "${#P_SLUGS[@]}" -eq 1 ] && pi=0
  tui_start
  while :; do
    if [ "$pi" -lt 0 ]; then
      load_projects
      MENU_TITLE="Projects"; MENU_SUB="Pick a project"; MENU_ITEMS=("${P_TITLES[@]}")
      MENU_PREVIEW=(); MENU_KEYS="n=new q=quit"; MENU_START="${LAST_PI:-0}"
      menu
      case "$MENU_RESULT" in
        q|b) tui_end; exit 0 ;;
        n) new_project_prompt; continue ;;
        *) pi=$((MENU_RESULT - 1)) ;;
      esac
    fi
    LAST_PI=$pi
    PJ_SLUG="${P_SLUGS[$pi]}"; load_project "${P_FILES[$pi]}"
    [ -z "$PJ_TITLE" ] && PJ_TITLE="$PJ_SLUG"
    MENU_TITLE="$PJ_TITLE"
    MENU_SUB="${PJ_DESC:-${PJ_DIR_EXPANDED:-runs in the current folder}}"
    MENU_ITEMS=(); MENU_PREVIEW=()
    for ((i = 0; i < ${#C_LABELS[@]}; i++)); do
      MENU_ITEMS+=("$(strip_bang "${C_LABELS[$i]}")")
      MENU_PREVIEW+=("${C_CMDS[$i]}")
    done
    MENU_KEYS="b=back a=add e=edit q=quit"; MENU_START=0
    menu
    case "$MENU_RESULT" in
      q) tui_end; exit 0 ;;
      b) pi=-1 ;;
      a) add_command_prompt ;;
      e) tui_end; edit_file "$PJ_FILE"; tui_start ;;
      *)
        tui_end
        run_command $((MENU_RESULT - 1))
        stay="$(lc "${PJ_STAY:-${QC_STAY:-}}")"
        case "$stay" in 1|yes|true|on)
          printf '%sPress Enter to go back to the menu, q to quit.%s ' "$C_DIM" "$C_R"
          IFS= read -r ans </dev/tty
          [ "$ans" = "q" ] && exit "$RUN_RC"
          tui_start; continue ;;
        esac
        exit "$RUN_RC" ;;
    esac
  done
}

new_project_prompt() {
  local slug title dir
  printf '\033[H\033[2J %sNew project%s (leave the name empty to cancel)\n' "$C_B" "$C_R" >/dev/tty
  prompt_line "Short name (letters, digits, - or _): "; slug="$ANSWER"
  [ -z "$slug" ] && return
  prompt_line "Title shown in the menu: "; title="$ANSWER"
  prompt_line "Folder the commands run in (empty = wherever you are): "; dir="$ANSWER"
  ( cmd_new "$slug" "$title" "$dir" ) >/dev/tty 2>&1 || { prompt_line "Press Enter to go on."; }
}

add_command_prompt() {
  local label cmd
  printf '\033[H\033[2J %sAdd a command to %s%s (leave empty to cancel)\n' "$C_B" "$PJ_TITLE" "$C_R" >/dev/tty
  prompt_line "Label shown in the menu: "; label="$ANSWER"
  [ -z "$label" ] && return
  prompt_line "Command to run: "; cmd="$ANSWER"
  [ -z "$cmd" ] && return
  ( cmd_add "$PJ_SLUG" "$label" "$cmd" ) >/dev/tty 2>&1 || { prompt_line "Press Enter to go on."; }
}

edit_file() {
  local ed="${VISUAL:-${EDITOR:-}}"
  if [ -z "$ed" ]; then
    if command -v nano >/dev/null 2>&1; then ed=nano; else ed=vi; fi
  fi
  $ed "$1"
}

# ---------------------------------------------------------------- subcommands
valid_slug() {
  case "$1" in
    ''|.*|-*|*[!A-Za-z0-9._-]*) return 1 ;;
  esac
  case "$RESERVED" in *" $1 "*) return 1 ;; esac
  is_number "$1" && return 1
  return 0
}

cmd_new() {
  local slug="$1" title="$2" dir="$3" f
  [ -n "$slug" ] || die "usage: qc new <name> [\"Title\"] [folder]"
  valid_slug "$slug" || die "'$slug' can't be a project name. Use letters, digits, - or _, not only digits, and not a qc word like list or add."
  mkdir -p "$QC_PROJECTS" || die "can't create $QC_PROJECTS"
  f="$QC_PROJECTS/$slug.qc"
  [ -e "$f" ] && die "project '$slug' already exists: $f"
  case "$title$dir" in *$'\n'*) die "title and folder must be one line" ;; esac
  {
    echo "# qc project file. Format: run 'qc guide'."
    echo "title = ${title:-$slug}"
    if [ -n "$dir" ]; then echo "dir = $dir"; fi
  } > "$f" || die "can't write $f"
  note "made project '$slug' at $f"
}

check_command_text() {  # refuse text the file format can't hold
  local line re_head='^\[([^][[:space:]].*)\]$' t
  while IFS= read -r line; do
    trim "$line"; t="$TRIMMED"
    case "$t" in '#'*) die "a command line can't start with # (it would be read as a comment)" ;; esac
    if [[ $t =~ $re_head ]]; then die "a command line can't look like [Label] (it would start a new command)"; fi
  done <<EOF
$1
EOF
}

cmd_add() {
  local proj="$1" label="$2" cmd="$3" f
  [ -n "$proj" ] && [ -n "$label" ] || die "usage: qc add <project> \"Label\" \"command\"   (use - as the command to read it from stdin)"
  if [ "$cmd" = "-" ] || { [ -z "$cmd" ] && [ ! -t 0 ]; }; then cmd="$(cat)"; fi
  trim "$cmd"; [ -n "$TRIMMED" ] || die "the command is empty"
  case "$label" in *$'\n'*) die "the label must be one line" ;; esac
  trim "$label"; label="$TRIMMED"
  [ "${ADD_ASK:-}" = 1 ] && [ "${label#!}" = "$label" ] && label="!$label"
  case "$label" in '['*|*']') die "the label can't start with [ or end with ]" ;; esac
  check_command_text "$cmd"
  load_projects
  resolve_project "$proj"
  f="${P_FILES[$RP_INDEX]}"
  # make sure the file ends with a newline before appending
  if [ -s "$f" ] && [ "$(tail -c 1 "$f" | od -An -c | tr -d ' ')" != '\n' ]; then echo >> "$f"; fi
  { echo ""; echo "[$label]"; printf '%s\n' "$cmd"; } >> "$f" || die "can't write $f"
  PJ_SLUG="${P_SLUGS[$RP_INDEX]}"; load_project "$f"
  note "added \"$label\" to '$PJ_SLUG' as number ${#C_LABELS[@]}"
}

cmd_rm() {
  local proj="$1" which="$2" f tmp skip=0 raw t re_head='^\[([^][[:space:]].*)\]$'
  [ -n "$proj" ] && [ -n "$which" ] || die "usage: qc rm <project> <number|label>"
  load_projects; open_project "$proj"; resolve_command "$which"
  f="$PJ_FILE"; tmp="$f.qc-tmp.$$"
  # Find the matching [Label] block (the right one if a label repeats) and drop it.
  local target_label="${C_LABELS[$RC_INDEX]}" occurrence=0 k
  for ((k = 0; k <= RC_INDEX; k++)); do [ "${C_LABELS[$k]}" = "$target_label" ] && occurrence=$((occurrence + 1)); done
  : > "$tmp" || die "can't write $tmp"
  local seen=0 k2
  while IFS= read -r raw || [ -n "$raw" ]; do
    trim "${raw%"$CR"}"; t="$TRIMMED"
    if [[ $t =~ $re_head ]]; then
      trim "${BASH_REMATCH[1]}"
      if [ "$TRIMMED" = "$target_label" ]; then
        seen=$((seen + 1))
        if [ "$seen" -eq "$occurrence" ]; then skip=1; continue; fi
      fi
      skip=0
    fi
    [ "$skip" -eq 1 ] && continue
    printf '%s\n' "$raw" >> "$tmp"
  done < "$f"
  mv "$tmp" "$f" || die "can't replace $f"
  note "removed \"$(strip_bang "$target_label")\" from '$PJ_SLUG'"
}

cmd_list() {
  local i j
  load_projects
  if [ -n "$1" ]; then
    open_project "$1"
    printf '%s%s%s  (%s)\n' "$C_B" "$PJ_TITLE" "$C_R" "$PJ_SLUG"
    [ -n "$PJ_DESC" ] && printf '  %s\n' "$PJ_DESC"
    printf '  %sfolder: %s%s\n' "$C_DIM" "${PJ_DIR_EXPANDED:-(wherever qc is run)}" "$C_R"
    printf '  %sfile:   %s%s\n' "$C_DIM" "$PJ_FILE" "$C_R"
    [ "${#C_LABELS[@]}" -eq 0 ] && echo "  (no commands yet)"
    for ((i = 0; i < ${#C_LABELS[@]}; i++)); do
      printf '%4s  %s%s\n' "$((i + 1))" "$(strip_bang "${C_LABELS[$i]}")" "$(asks_first "${C_LABELS[$i]}")"
      printf '%s' "${C_CMDS[$i]}" | sed "s/^/        ${C_DIM}\$ /;s/\$/${C_R}/"
      echo
    done
    return
  fi
  if [ "${#P_SLUGS[@]}" -eq 0 ]; then
    echo "No projects yet. Make one with: qc new <name> \"Title\" [folder]"
    echo "Projects live in: $QC_PROJECTS"
    return
  fi
  for ((i = 0; i < ${#P_SLUGS[@]}; i++)); do
    load_project "${P_FILES[$i]}"
    printf '%4s  %s%s%s  (%s)\n' "$((i + 1))" "$C_B" "${P_TITLES[$i]}" "$C_R" "${P_SLUGS[$i]}"
    [ "${#C_LABELS[@]}" -eq 0 ] && echo "        (no commands yet)"
    for ((j = 0; j < ${#C_LABELS[@]}; j++)); do
      printf '        %s. %s%s\n' "$((j + 1))" "$(strip_bang "${C_LABELS[$j]}")" "$(asks_first "${C_LABELS[$j]}")"
    done
  done
  printf '\n%sRun one with: qc <project> <number>, e.g. qc %s 1%s\n' "$C_DIM" "${P_SLUGS[0]}" "$C_R"
}

cmd_show() {
  [ -n "$1" ] && [ -n "$2" ] || die "usage: qc show <project> <number|label>"
  load_projects; open_project "$1"; resolve_command "$2"
  printf '%s\n' "${C_CMDS[$RC_INDEX]}"
}

cmd_help() {
  cat <<EOF
${C_B}qc${C_R} - quick commands (version $QC_VERSION)

  qc                         open the menu: pick a project, then a command
  qc <project>               open one project's commands
  qc <project> <n|label>     run a command right away (e.g. qc skybound 1)
  qc list [project]          print projects and their numbered commands
  qc show <project> <n>      print a command without running it
  qc new <name> ["Title"] [folder]      make a project
  qc add <project> "Label" "command"    add a command (use - to read it from stdin;
                             add --ask to make it ask "Run it?" first)
  qc rm <project> <n|label>  remove a command
  qc edit [project]          open a project file (or the projects folder) in your editor
  qc path [project]          print where the files are
  qc guide                   the file format, written for AIs that add commands

  In the menu: type the number (it runs at once), or click it, or use
  the arrow keys and Enter. b goes back, q quits.
  Add -y to confirm commands whose label starts with ! without asking.

  Projects live in: $QC_PROJECTS
  A .qc file in the current folder shows up as project "." too.
  Settings: QC_HOME (folder), QC_NO_MOUSE=1, QC_STAY=1 (back to the menu
  after a command), QC_SHELL (default bash), NO_COLOR=1.
EOF
}

cmd_guide() {
  cat <<'EOF'
# qc guide for AI assistants

qc ("quick commands") is a terminal menu. The user types `qc`, picks a
project by number, then a command by number, and it runs. You can add
projects and commands so the user (and you) can run them in one step,
which saves tokens: `qc <project> <number>` instead of retyping commands.

## Where things live

- One file per project: `~/.config/qc/projects/<name>.qc`
  (or `$QC_HOME/projects/<name>.qc` if QC_HOME is set; `qc path` prints it).
- Optional per-folder file: `.qc` in a project's own folder. It shows up
  as project "." when qc is run from that folder, and its commands run in
  that folder.
- Projects are listed in file-name order. Commands are numbered in the
  order they appear in the file, starting at 1. Add new commands at the
  END so existing numbers don't change.

## File format

```
# Lines starting with # are comments.
title = Skybound server          # shown in the menu
dir = ~/servers/skybound         # folder commands run in (optional)
description = NeoForge 1.21.1    # optional, shown under the title
stay = no                        # yes = go back to the menu after a command

[Restart server]
sudo systemctl restart skybound

[Follow the log]
journalctl -u skybound -f

[!Wipe the test world]
rm -rf world-test
echo "done"
```

Rules:
- Settings (`key = value`) come before the first `[Label]`.
- `[Label]` on its own line starts a command. Everything after it, up to
  the next `[Label]`, is the command. Several lines run as one bash script.
- A label that starts with `!` asks "Run it? [y/N]" first. Use it for
  anything destructive. Non-interactive runs need `-y`. With `qc add`,
  pass `--ask` instead of typing `!` (a `!` inside double quotes can
  trigger the shell's history expansion).
- A command line must not start with `#` and must not look like `[Label]`.
  (`[ -f x ]` and `[[ ... ]]` are fine.)
- `dir` may start with `~`. Leave it out to run where the user is.
- Commands run with `bash -c`. QC_PROJECT and QC_PROJECT_DIR are set.

## Commands for you to use (no menu, safe to script)

```
qc list                          # all projects and numbered commands
qc list <project>                # one project, with the full commands
qc show <project> <n>            # print command n without running it
qc <project> <n|label>           # run it now (add -y for ! commands)
qc new <name> "Title" [folder]   # make a project (name: letters, digits, - _)
qc add <project> "Label" "cmd"   # append a command
qc add --ask <project> "Label" "cmd"   # same, but it asks before running
printf '%s\n' 'line 1' 'line 2' | qc add <project> "Label" -   # multi-line
qc rm <project> <n|label>        # remove a command
```

You can also edit the .qc files directly; the format above is all there is.

## Good habits

- Run `qc list` first so you don't add a duplicate.
- Keep labels short and clear: "Restart server", "Tail logs", "Backup world".
- Tell the user the number you added, e.g. "Added as qc skybound 4".
- Don't put passwords, tokens or keys in .qc files.
- Mark anything that deletes, wipes or overwrites with `!`.
EOF
}

# ---------------------------------------------------------------- main
ASSUME_YES=0
ARGS=()
for a in "$@"; do
  case "$a" in
    -y|--yes) ASSUME_YES=1 ;;
    --ask) ADD_ASK=1 ;;
    *) ARGS+=("$a") ;;
  esac
done
set -- "${ARGS[@]}"

case "$1" in
  '')
    if [ -t 0 ] && [ -t 1 ]; then interactive ""; else cmd_list; fi ;;
  -h|--help|help) cmd_help ;;
  -v|--version|version) echo "qc $QC_VERSION" ;;
  list|ls) cmd_list "$2" ;;
  new) shift; cmd_new "$@" ;;
  add) shift; cmd_add "$@" ;;
  rm|remove) shift; cmd_rm "$@" ;;
  show) shift; cmd_show "$@" ;;
  guide) cmd_guide ;;
  path)
    if [ -n "$2" ]; then load_projects; open_project "$2"; echo "$PJ_FILE"; else echo "$QC_PROJECTS"; fi ;;
  edit)
    if [ -n "$2" ]; then load_projects; open_project "$2"; edit_file "$PJ_FILE"
    else mkdir -p "$QC_PROJECTS"; edit_file "$QC_PROJECTS"; fi ;;
  run) shift; load_projects; open_project "$1"; resolve_command "$2"; run_command "$RC_INDEX"; exit "$RUN_RC" ;;
  *)
    load_projects
    if [ -n "$2" ]; then
      open_project "$1"; resolve_command "$2"; run_command "$RC_INDEX"; exit "$RUN_RC"
    elif [ -t 0 ] && [ -t 1 ]; then
      interactive "$1"
    else
      cmd_list "$1"
    fi ;;
esac
