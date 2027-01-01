#!/usr/bin/env bash
# qc - quick commands
#
# Pick a project, then a numbered command, and it runs. Projects and commands
# live in plain text files that people and AIs can edit (see `qc guide`).
#
# Works with bash 3.2 (the macOS default) and newer, on macOS and Linux.
# Needs only bash and the usual tools. Optional: ssh (remote projects),
# tmux or screen (background runs), python3 (RCON and the MCP server).

QC_VERSION="1.2.0"
QC_REPO="${QC_REPO:-Protto2010/QC}"
QC_HOME="${QC_HOME:-$HOME/.config/qc}"
QC_PROJECTS="$QC_HOME/projects"
QC_STATE="${QC_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/qc}"
QC_LOCAL_FILE=".qc"           # per-folder project file, shown as project "."
QC_RUN_SHELL="${QC_SHELL:-bash}"
QC_NOTIFY_AFTER="${QC_NOTIFY_AFTER:-20}"

CR=$'\r'; NL=$'\n'; TAB=$'\t'; US=$'\x1f'
RESERVED=" list ls new add rm remove show edit path guide help version run run-file here history again recent fav status check trust import templates completion doctor update schedule unschedule sync log mcp rcon table "

# Resolve this script's real path (for cron lines, finding mcp/, and qc update)
QC_SELF="$0"
case "$QC_SELF" in */*) ;; *) QC_SELF="$(command -v -- "$0" 2>/dev/null || echo "$0")" ;; esac
_d="$(cd "$(dirname "$QC_SELF")" 2>/dev/null && pwd)"; [ -n "$_d" ] && QC_SELF="$_d/$(basename "$QC_SELF")"
while [ -L "$QC_SELF" ]; do
  _l="$(readlink "$QC_SELF")"
  case "$_l" in /*) QC_SELF="$_l" ;; *) QC_SELF="$(dirname "$QC_SELF")/$_l" ;; esac
done
QC_SELF_DIR="$(cd "$(dirname "$QC_SELF")" 2>/dev/null && pwd)"

# ---------------------------------------------------------------- colours
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_B=$'\e[1m'; C_DIM=$'\e[2m'; C_R=$'\e[0m'; C_REV=$'\e[7m'
  C_GRN=$'\e[32m'; C_RED=$'\e[31m'; C_YEL=$'\e[33m'; C_CYN=$'\e[36m'
else
  C_B=""; C_DIM=""; C_R=""; C_REV=""; C_GRN=""; C_RED=""; C_YEL=""; C_CYN=""
fi

die()  { printf '%sqc:%s %s\n' "$C_RED" "$C_R" "$*" >&2; exit 1; }
note() { printf '%sqc:%s %s\n' "$C_CYN" "$C_R" "$*" >&2; }
warn() { printf '%sqc:%s %s\n' "$C_YEL" "$C_R" "$*" >&2; }

lc() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

trim() {  # trim "text" -> TRIMMED
  local t="$1"
  t="${t#"${t%%[![:space:]]*}"}"
  t="${t%"${t##*[![:space:]]}"}"
  TRIMMED="$t"
}

is_number() { case "$1" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }

sq() {  # sq "text" -> SQ, the text in single quotes, safe for any POSIX shell
  local s="$1" out=""
  while :; do
    case "$s" in
      *"'"*) out="$out${s%%"'"*}'\\''"; s="${s#*"'"}" ;;
      *) out="$out$s"; break ;;
    esac
  done
  SQ="'$out'"
}

replace_all() {  # replace_all "text" "from" "to" -> REPLACED (no pattern magic)
  local s="$1" from="$2" to="$3" out=""
  while :; do
    case "$s" in
      *"$from"*) out="$out${s%%"$from"*}$to"; s="${s#*"$from"}" ;;
      *) out="$out$s"; break ;;
    esac
  done
  REPLACED="$out"
}

b64() { printf '%s' "$1" | base64 | tr -d '\n'; }

json_str() {  # json_str "text" -> JSON (a quoted JSON string)
  local s="$1" out="" c i h
  case "$s" in
    *'"'*|*'\'*|*[[:cntrl:]]*) ;;
    *) JSON="\"$s\""; return ;;
  esac
  for ((i = 0; i < ${#s}; i++)); do
    c="${s:i:1}"
    case "$c" in
      '"') out="$out"'\"' ;;
      '\') out="$out"'\\' ;;
      "$NL") out="$out"'\n' ;;
      "$TAB") out="$out"'\t' ;;
      "$CR") out="$out"'\r' ;;
      [[:cntrl:]]) printf -v h '\\u%04x' "'$c"; out="$out$h" ;;
      *) out="$out$c" ;;
    esac
  done
  JSON="\"$out\""
}

slugify() {  # slugify "text" -> SLUG (lowercase, a-z0-9 and -)
  local s; s="$(lc "$1")"
  s="$(printf '%s' "$s" | tr -c 'a-z0-9' '-' | tr -s '-')"
  s="${s#-}"; s="${s%-}"
  SLUG="${s:0:40}"
}

file_hash() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  elif command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1
  elif command -v openssl >/dev/null 2>&1; then openssl dgst -sha256 "$1" | sed 's/.*= //'
  else cksum "$1" | cut -d' ' -f1-2 | tr ' ' '-'
  fi
}

now() { date '+%Y-%m-%d %H:%M'; }
who() { printf '%s' "${QC_BY:-${USER:-you}}"; }

# Display width: Turkish letters count 1, emoji (4-byte UTF-8) count 2.
byte_len() { local LC_ALL=C; BYTES=${#1}; }
str_width() {  # str_width "text" -> WIDTH
  local s="$1" chars i
  chars=${#s}
  byte_len "$s"
  if [ "$BYTES" = "$chars" ]; then WIDTH=$chars; return; fi
  WIDTH=0
  for ((i = 0; i < chars; i++)); do
    byte_len "${s:i:1}"
    if [ "$BYTES" -ge 4 ]; then WIDTH=$((WIDTH + 2)); else WIDTH=$((WIDTH + 1)); fi
  done
}

pad_to() {  # pad_to "text" width -> PADDED (text + spaces to width)
  local s="$1" w="$2" n sp=""
  str_width "$s"; n=$((w - WIDTH))
  [ "$n" -gt 0 ] && printf -v sp '%*s' "$n" ''
  PADDED="$s$sp"
}

clip() {  # clip "text" width -> CLIPPED (single line, cut to fit)
  local t="$1" w="$2"
  t="${t%%"$NL"*}"
  str_width "$t"
  if [ "$WIDTH" -gt "$w" ]; then
    t="${t:0:$w}"
    str_width "$t"
    while [ "$WIDTH" -gt $((w - 1)) ] && [ "${#t}" -gt 0 ]; do t="${t%?}"; str_width "$t"; done
    t="$t…"
  fi
  CLIPPED="$t"
}

expand_dir() {  # expand_dir "dir" "base-for-relative" -> EXPANDED (local paths)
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

# ---------------------------------------------------------------- state files
state_init() { mkdir -p "$QC_STATE" 2>/dev/null; }

with_lock() {  # with_lock FILE command... : run while holding FILE.lock
  local f="$1" lock="$1.lock" i=0 rc; shift
  while ! mkdir "$lock" 2>/dev/null; do
    i=$((i + 1))
    if [ "$i" -gt 50 ]; then
      # a lock older than a minute is left over from a crash
      if [ -n "$(find "$lock" -maxdepth 0 -mmin +1 2>/dev/null)" ]; then rmdir "$lock" 2>/dev/null; i=0; continue; fi
      die "$f is being changed by someone else right now. Try again in a moment."
    fi
    sleep 0.1
  done
  "$@"; rc=$?
  rmdir "$lock" 2>/dev/null
  return $rc
}

log_change() {  # log_change action project label
  state_init
  printf '%s\t%s\t%s\t%s\t%s\n' "$(now)" "$(who)" "$1" "$2" "$3" >> "$QC_STATE/changes.log"
}

# ---------------------------------------------------------------- projects
# load_projects -> P_FILES P_SLUGS P_TITLES P_TRUST (parallel arrays)
load_projects() {
  P_FILES=(); P_SLUGS=(); P_TITLES=(); P_TRUST=()
  local f slug
  if [ -d "$QC_PROJECTS" ]; then
    for f in "$QC_PROJECTS"/*.qc; do
      [ -f "$f" ] || continue
      slug="${f##*/}"; slug="${slug%.qc}"
      P_FILES+=("$f"); P_SLUGS+=("$slug"); P_TRUST+=(1)
      P_TITLES+=("$(project_title "$f" "$slug")")
    done
  fi
  # A .qc file in the current folder is listed last, as project "."
  if [ -f "./$QC_LOCAL_FILE" ]; then
    P_FILES+=("$PWD/$QC_LOCAL_FILE"); P_SLUGS+=(".")
    if is_trusted "$PWD/$QC_LOCAL_FILE"; then
      P_TRUST+=(1); P_TITLES+=("$(project_title "$PWD/$QC_LOCAL_FILE" "${PWD##*/}") (this folder)")
    else
      P_TRUST+=(0); P_TITLES+=("$(project_title "$PWD/$QC_LOCAL_FILE" "${PWD##*/}") (this folder, not trusted yet)")
    fi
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

# load_project FILE -> PJ_* and C_* arrays (one entry per command)
load_project() {
  local file="$1" raw line re_head='^\[([^][[:space:]].*)\]$' re_sect='^=+[[:space:]]*(.*[^=[:space:]])[[:space:]]*=*$'
  local label="" body="" in_cmd=0 key val fdir lineno=0 hdr_line=0 section=""
  local o_desc="" o_bg=0 o_ask=0 o_dir="" o_rcon=0 o_notify=0 o_table=""
  PJ_FILE="$file"; PJ_TITLE=""; PJ_DIR=""; PJ_DESC=""; PJ_STAY=""; PJ_HOST=""; PJ_SSH=""
  PJ_STATUS=""; PJ_ENVFILE=""; PJ_ENV_K=(); PJ_ENV_V=(); PJ_WARN=()
  C_LABELS=(); C_RAW=(); C_CMDS=(); C_DESC=(); C_BG=(); C_ASK=(); C_DIR=(); C_SECT=(); C_RCON=(); C_NOTIFY=(); C_LINE=(); C_TABLE=()
  while IFS= read -r raw || [ -n "$raw" ]; do
    lineno=$((lineno + 1))
    raw="${raw%"$CR"}"
    trim "$raw"; line="$TRIMMED"
    case "$line" in '#'*) continue ;; esac
    if [[ $line =~ $re_head ]]; then
      _flush_cmd
      trim "${BASH_REMATCH[1]}"; label="$TRIMMED"; body=""; in_cmd=1; hdr_line=$lineno
      o_desc=""; o_bg=0; o_ask=0; o_dir=""; o_rcon=0; o_notify=0; o_table=""
      if [[ $label =~ $re_sect ]]; then section="${BASH_REMATCH[1]}"; label=""; fi
      continue
    fi
    if [ "$in_cmd" -eq 0 ]; then
      [ -z "$line" ] && continue
      case "$line" in *=*) ;; *) PJ_WARN+=("line $lineno: '$line' isn't a 'key = value' setting"); continue ;; esac
      key="${line%%=*}"; val="${line#*=}"
      trim "$key"; key="$(lc "$TRIMMED")"; trim "$val"; val="$TRIMMED"
      case "$key" in
        title) PJ_TITLE="$val" ;;
        dir|directory|folder) PJ_DIR="$val" ;;
        description|desc) PJ_DESC="$val" ;;
        stay) PJ_STAY="$val" ;;
        host) PJ_HOST="$val" ;;
        ssh) PJ_SSH="$val" ;;
        status) PJ_STATUS="$val" ;;
        envfile|env_file) PJ_ENVFILE="$val" ;;
        env\ *)
          key="${line%%=*}"; trim "${key#*[Ee][Nn][Vv]}"; key="$TRIMMED"
          case "$key" in ''|[0-9]*|*[!A-Za-z0-9_]*) PJ_WARN+=("line $lineno: '$key' can't be an environment variable name") ;;
            *) PJ_ENV_K+=("$key"); PJ_ENV_V+=("$val") ;; esac ;;
        *) PJ_WARN+=("line $lineno: unknown setting '$key'") ;;
      esac
    else
      if [ -z "$label" ]; then [ -n "$line" ] && PJ_WARN+=("line $lineno: text after a section line belongs to no command"); continue; fi
      if [ -z "$body" ]; then
        [ -z "$line" ] && continue
        case "$line" in
          @*)
            key="$(lc "${line%%[[:space:]]*}")"; val="${line#"${line%%[[:space:]]*}"}"; trim "$val"; val="$TRIMMED"
            case "$key" in
              @desc|@description|@note) o_desc="$val" ;;
              @background|@bg) o_bg=1 ;;
              @confirm|@ask) o_ask=1 ;;
              @dir) o_dir="$val" ;;
              @rcon) o_rcon=1 ;;
              @notify) o_notify=1 ;;
              @table) o_table="${val:- }" ;;
              *) PJ_WARN+=("line $lineno: unknown option '$key'") ;;
            esac
            continue ;;
        esac
        body="$raw"
      else
        body="$body$NL$raw"
      fi
    fi
  done < "$file"
  _flush_cmd
  fdir="${file%/*}"
  case "$PJ_HOST" in *[[:space:]]*) PJ_WARN+=("host '$PJ_HOST' has a space in it") ;; esac
  if [ "${file##*/}" = "$QC_LOCAL_FILE" ] && [ -z "$PJ_HOST" ]; then expand_dir "$PJ_DIR" "$fdir"; PJ_DIR="$EXPANDED"; fi
  if [ -z "$PJ_HOST" ]; then expand_dir "$PJ_DIR" ""; PJ_DIR_EXPANDED="$EXPANDED"; else PJ_DIR_EXPANDED=""; fi
}

_flush_cmd() {  # uses load_project's locals
  [ -z "$label" ] && return
  while :; do
    case "$body" in *"$NL") body="${body%"$NL"}" ;; *) break ;; esac
  done
  trim "$body"
  if [ -z "$TRIMMED" ]; then PJ_WARN+=("line $hdr_line: [$label] has no command under it"); label=""; return; fi
  C_RAW+=("$label"); C_LABELS+=("$(strip_bang "$label")"); C_CMDS+=("$body")
  C_DESC+=("$o_desc"); C_BG+=("$o_bg"); C_DIR+=("$o_dir"); C_SECT+=("$section")
  C_RCON+=("$o_rcon"); C_NOTIFY+=("$o_notify"); C_LINE+=("$hdr_line"); C_TABLE+=("$o_table")
  if [ "${label#!}" != "$label" ] || [ "$o_ask" = 1 ]; then C_ASK+=(1); else C_ASK+=(0); fi
  label=""
}

strip_bang() { local s="$1"; s="${s#!}"; trim "$s"; printf '%s' "$TRIMMED"; }

asks_first() { [ "$1" = 1 ] && printf '  %s(asks first)%s' "$C_YEL" "$C_R"; return 0; }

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
    if [ "$(lc "${C_LABELS[$i]}")" = "$want" ]; then RC_INDEX=$i; return; fi
  done
  for ((i = 0; i < n; i++)); do
    case "$(lc "${C_LABELS[$i]}")" in "$want"*) hits=$((hits + 1)); hit=$i ;; esac
  done
  [ "$hits" -eq 1 ] && { RC_INDEX=$hit; return; }
  [ "$hits" -gt 1 ] && die "'$arg' matches more than one command. Try: qc list $PJ_SLUG"
  die "project '$PJ_SLUG' has no command called '$arg'. Try: qc list $PJ_SLUG"
}

open_project() {  # open_project ARG -> loads it, sets PJ_SLUG (checks trust)
  resolve_project "$1"
  open_project_index "$RP_INDEX"
}

open_project_index() {
  PJ_SLUG="${P_SLUGS[$1]}"
  if [ "${P_TRUST[$1]}" != 1 ]; then ensure_trusted "${P_FILES[$1]}" || exit 1; P_TRUST[$1]=1; fi
  load_project "${P_FILES[$1]}"
  [ -z "$PJ_TITLE" ] && PJ_TITLE="$PJ_SLUG"
}

open_project_file() {  # open_project_file FILE (for history, favorites, schedules)
  local f="$1" i
  [ -f "$f" ] || die "the project file $f no longer exists"
  load_projects
  for ((i = 0; i < ${#P_FILES[@]}; i++)); do
    if [ "${P_FILES[$i]}" = "$f" ]; then open_project_index "$i"; return; fi
  done
  # a .qc in another folder
  if [ "${f##*/}" = "$QC_LOCAL_FILE" ] && ! is_trusted "$f"; then ensure_trusted "$f" || exit 1; fi
  PJ_SLUG="${f##*/}"; PJ_SLUG="${PJ_SLUG%.qc}"; [ -z "$PJ_SLUG" ] && PJ_SLUG="."
  load_project "$f"; [ -z "$PJ_TITLE" ] && PJ_TITLE="$PJ_SLUG"
}

# ---------------------------------------------------------------- trust
is_trusted() {
  local f="$1" h
  [ -f "$QC_STATE/trusted" ] || return 1
  h="$(file_hash "$f")"
  grep -qxF "$h$TAB$f" "$QC_STATE/trusted" 2>/dev/null
}

trust_file() {
  local f="$1" h tmp
  state_init
  h="$(file_hash "$f")"
  tmp="$QC_STATE/trusted.tmp.$$"
  { [ -f "$QC_STATE/trusted" ] && grep -vF "$TAB$f" "$QC_STATE/trusted"; printf '%s\t%s\n' "$h" "$f"; } > "$tmp"
  mv "$tmp" "$QC_STATE/trusted"
}

ensure_trusted() {  # ask before using a .qc file qc hasn't seen (or that changed)
  local f="$1" ans
  if [ "$ASSUME_YES" = 1 ] && [ "$TRUST_FLAG" = 1 ]; then trust_file "$f"; return 0; fi
  tui_end
  if [ -t 0 ] && [ -t 1 ]; then
    printf '%sThis folder has a .qc file that qc hasn'"'"'t seen before, or it changed:%s\n  %s\n\n' "$C_YEL$C_B" "$C_R" "$f"
    sed 's/^/  | /' "$f"
    printf '\nWhoever made this folder could have written these commands.\nTrust them and continue? [y/N] '
    IFS= read -r ans </dev/tty
    case "$ans" in y|Y|yes|YES) trust_file "$f"; return 0 ;; esac
    echo "Not trusted. Nothing ran."
    return 1
  fi
  printf 'qc: the .qc file in this folder is new or changed, so qc won'"'"'t run it yet.\n    Read it first (cat %s), then trust it with: qc trust\n' "$f" >&2
  return 1
}

cmd_trust() {
  local f="${1:-$PWD/$QC_LOCAL_FILE}" ans
  case "$f" in /*) ;; *) f="$PWD/$f" ;; esac
  [ -f "$f" ] || die "no .qc file at $f"
  if [ "$ASSUME_YES" != 1 ]; then
    [ -t 0 ] || die "read the file first, then run: qc trust -y"
    sed 's/^/  | /' "$f"
    printf '\nTrust these commands? [y/N] '; IFS= read -r ans
    case "$ans" in y|Y|yes|YES) ;; *) echo "Not trusted."; return 1 ;; esac
  fi
  trust_file "$f"
  note "trusted $f (qc asks again if it changes)"
}

# ---------------------------------------------------------------- favorites & history
is_fav() { [ -f "$QC_STATE/favorites" ] && grep -qxF "$1$TAB$2" "$QC_STATE/favorites"; }

toggle_fav() {  # toggle_fav FILE LABEL -> FAV_NOW (1 added, 0 removed)
  local tmp
  state_init
  if is_fav "$1" "$2"; then
    tmp="$QC_STATE/favorites.tmp.$$"; grep -vxF "$1$TAB$2" "$QC_STATE/favorites" > "$tmp"; mv "$tmp" "$QC_STATE/favorites"; FAV_NOW=0
  else
    printf '%s\t%s\n' "$1" "$2" >> "$QC_STATE/favorites"; FAV_NOW=1
  fi
}

history_add() {  # history_add result
  state_init
  local vals="" i
  for ((i = 0; i < ${#V_NAMES[@]}; i++)); do vals="$vals${V_NAMES[$i]}=${V_VALS[$i]}$US"; done
  replace_all "$vals" "$NL" " "; replace_all "$REPLACED" "$TAB" " "; vals="$REPLACED"
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$(now)" "$PJ_SLUG" "${C_LABELS[$RUN_INDEX]}" "$1" "$PJ_FILE" "$vals" >> "$QC_STATE/history"
}

# ---------------------------------------------------------------- {{values}}
V_NAMES=(); V_VALS=()
value_of() {  # value_of name -> VALUE (returns 1 if not set)
  local i
  for ((i = 0; i < ${#V_NAMES[@]}; i++)); do
    if [ "${V_NAMES[$i]}" = "$1" ]; then VALUE="${V_VALS[$i]}"; return 0; fi
  done
  return 1
}
set_value() {
  local i
  for ((i = 0; i < ${#V_NAMES[@]}; i++)); do
    if [ "${V_NAMES[$i]}" = "$1" ]; then V_VALS[$i]="$2"; return; fi
  done
  V_NAMES+=("$1"); V_VALS+=("$2")
}

RE_PH='\{\{([A-Za-z_][A-Za-z0-9_]*)(:([^}]*))?\}\}'

placeholders_in() {  # placeholders_in "cmd" -> PH_NAMES PH_DEFS (unique, in order)
  local rest="$1" tok name def j seen
  PH_NAMES=(); PH_DEFS=()
  while [[ $rest =~ $RE_PH ]]; do
    tok="${BASH_REMATCH[0]}"; name="${BASH_REMATCH[1]}"; def="${BASH_REMATCH[3]}"
    seen=0
    for ((j = 0; j < ${#PH_NAMES[@]}; j++)); do [ "${PH_NAMES[$j]}" = "$name" ] && seen=1; done
    [ "$seen" = 0 ] && { PH_NAMES+=("$name"); PH_DEFS+=("$def"); }
    rest="${rest#*"$tok"}"
  done
}

# Values go into shell commands as variables (QC_VAL_name), so quotes, spaces
# and $ in a value can never change what the command does. In RCON lines
# (raw: $2 = 1) the text is put in as it is.
fill_placeholders() {  # fill_placeholders "cmd" [raw] -> FILLED (asks for missing values)
  local rest="$1" raw="${2:-0}" out="" tok name def ans
  while [[ $rest =~ $RE_PH ]]; do
    tok="${BASH_REMATCH[0]}"; name="${BASH_REMATCH[1]}"; def="${BASH_REMATCH[3]}"
    out="$out${rest%%"$tok"*}"; rest="${rest#*"$tok"}"
    if ! value_of "$name"; then
      if [ "$DRY_RUN" = 1 ] && [ -z "$def" ]; then out="$out$tok"; continue; fi
      if [ -t 0 ] && [ "$DRY_RUN" != 1 ]; then
        if [ -n "$def" ]; then printf '%s%s%s [%s]: ' "$C_B" "$name" "$C_R" "$def" >/dev/tty; else printf '%s%s%s: ' "$C_B" "$name" "$C_R" >/dev/tty; fi
        IFS= read -r ans </dev/tty
        [ -z "$ans" ] && ans="$def"
        [ -z "$ans" ] && die "'$name' needs a value. Nothing ran."
      else
        [ -n "$def" ] || die "this command needs a value for '$name'. Pass it like: $name=something"
        ans="$def"
      fi
      set_value "$name" "$ans"; VALUE="$ans"
    fi
    if [ "$raw" = 1 ]; then out="$out$VALUE"; else out="$out\${QC_VAL_$name}"; fi
  done
  FILLED="$out$rest"
}

# ---------------------------------------------------------------- building what runs
dir_expr() {  # dir_expr "dir" -> DIR_EXPR / DIR_WORD (shell text; ~ works on remote hosts)
  local d="$1"
  case "$d" in
    '') DIR_WORD="" ;;
    '~') DIR_WORD='"$HOME"' ;;
    '~/'*) sq "${d#\~/}"; DIR_WORD="\"\$HOME\"/$SQ" ;;
    *) sq "$d"; DIR_WORD="$SQ" ;;
  esac
  DIR_EXPR=""; [ -n "$DIR_WORD" ] && DIR_EXPR="cd $DIR_WORD"
}

RCON_PY='import os,socket,struct,sys
props=sys.argv[1]; cmds=sys.argv[2:]; cfg={}
try:
    for line in open(props):
        line=line.strip()
        if line and not line.startswith("#") and "=" in line:
            k,v=line.split("=",1); cfg[k.strip()]=v.strip()
except OSError:
    pass
host=os.environ.get("QC_RCON_HOST") or "127.0.0.1"
port=int(os.environ.get("QC_RCON_PORT") or cfg.get("rcon.port") or 25575)
pw=os.environ.get("QC_RCON_PASSWORD") or cfg.get("rcon.password","")
if not pw:
    sys.exit("qc: no RCON password. Set enable-rcon=true and rcon.password in server.properties, or QC_RCON_PASSWORD.")
try:
    s=socket.create_connection((host,port),5)
except OSError as e:
    sys.exit("qc: can not reach RCON on %s:%s (%s). Is the server running with enable-rcon=true?" % (host,port,e))
def send(i,t,b):
    d=struct.pack("<ii",i,t)+b.encode("utf-8")+b"\x00\x00"
    s.sendall(struct.pack("<i",len(d))+d)
def readn(n):
    b=b""
    while len(b)<n:
        c=s.recv(n-len(b))
        if not c: raise SystemExit("qc: the server closed the RCON connection")
        b+=c
    return b
def recv():
    n=struct.unpack("<i",readn(4))[0]; d=readn(n)
    i,t=struct.unpack("<ii",d[:8]); return i,t,d[8:-2].decode("utf-8","replace")
send(1,3,pw)
i,t,_=recv()
if t==0: i,t,_=recv()
if i==-1: sys.exit("qc: the RCON password was refused")
for c in cmds:
    send(2,2,c); _,_,body=recv()
    if body: print(body)
'

build_script() {  # build_script "command" dir rcon(0/1) -> SCRIPT (a bash script)
  local cmd="$1" d="$2" rcon="$3" i line args=""
  SCRIPT=""
  dir_expr "$d"; [ -n "$DIR_EXPR" ] && SCRIPT="$DIR_EXPR || exit 1$NL"
  for ((i = 0; i < ${#PJ_ENV_K[@]}; i++)); do
    sq "${PJ_ENV_V[$i]}"; SCRIPT="${SCRIPT}export ${PJ_ENV_K[$i]}=$SQ$NL"
  done
  if [ -n "$PJ_ENVFILE" ]; then
    dir_expr "$PJ_ENVFILE"
    SCRIPT="${SCRIPT}if [ -f $DIR_WORD ]; then set -a; . $DIR_WORD; set +a; fi$NL"
  fi
  sq "$PJ_SLUG"; SCRIPT="${SCRIPT}export QC_PROJECT=$SQ QC_PROJECT_DIR=\"\$PWD\"$NL"
  if [ "$rcon" != 1 ]; then
    for ((i = 0; i < ${#V_NAMES[@]}; i++)); do sq "${V_VALS[$i]}"; SCRIPT="${SCRIPT}QC_VAL_${V_NAMES[$i]}=$SQ$NL"; done
  fi
  if [ "$rcon" = 1 ]; then
    while IFS= read -r line; do trim "$line"; [ -n "$TRIMMED" ] && { sq "$TRIMMED"; args="$args $SQ"; }; done <<EOF
$cmd
EOF
    sq "$RCON_PY"; SCRIPT="${SCRIPT}python3 -c $SQ server.properties$args$NL"
  else
    SCRIPT="$SCRIPT$cmd$NL"
  fi
}

bg_wrapper() {  # bg_wrapper "script" session [local] -> WRAPPER (starts it in tmux/screen/nohup)
  local b n logd='"${XDG_STATE_HOME:-$HOME/.local/state}/qc/logs"'
  b="$(b64 "$1")"; sq "$2"; n="$SQ"
  [ "$3" = local ] && { sq "$QC_STATE/logs"; logd="$SQ"; }
  WRAPPER="n=$n
run=\"bash -c \\\"\\\$(printf %s $b | (base64 -d 2>/dev/null || base64 -D))\\\"\"
if command -v tmux >/dev/null 2>&1; then
  if tmux has-session -t \"=\$n\" 2>/dev/null; then
    if [ \"\$(tmux list-panes -t \"=\$n\" -F '#{pane_dead}' 2>/dev/null | head -n 1)\" = 1 ]; then tmux kill-session -t \"=\$n\"
    else echo \"qc: already running in tmux session \$n. Watch it with: tmux attach -t \$n\"; exit 3; fi
  fi
  tmux new-session -d -s \"\$n\" \"\$run\" || exit 1
  tmux set-option -w -t \"\$n\" remain-on-exit on >/dev/null 2>&1 || tmux set-option -t \"\$n\" remain-on-exit on >/dev/null 2>&1
  echo \"qc: started in tmux session \$n. Watch it with: tmux attach -t \$n  (leave again with Ctrl-b then d)\"
elif command -v screen >/dev/null 2>&1; then
  screen -dmS \"\$n\" bash -c \"\$run\" || exit 1
  echo \"qc: started in screen session \$n. Watch it with: screen -r \$n  (leave again with Ctrl-a then d)\"
else
  d=$logd; mkdir -p \"\$d\"; log=\"\$d/\$n.log\"
  nohup bash -c \"\$run\" >\"\$log\" 2>&1 </dev/null &
  echo \"qc: started in the background (process \$!). Its output goes to \$log\"
fi
"
}

session_name() { slugify "$PJ_SLUG"; local a="$SLUG"; slugify "$1"; SESSION="qc-${a:-here}-$SLUG"; }

ssh_cmd() {  # ssh_cmd "script" tty(0/1) -> runs it on PJ_HOST, RUN_RC
  local b remote
  b="$(b64 "$1")"
  remote="bash -c \"\$(printf %s $b | (base64 -d 2>/dev/null || base64 -D))\""
  command -v ssh >/dev/null 2>&1 || { warn "ssh isn't installed, so qc can't reach $PJ_HOST"; RUN_RC=127; return; }
  if [ "$2" = 1 ]; then
    # shellcheck disable=SC2086
    ssh $PJ_SSH -t "$PJ_HOST" "$remote"
  else
    # shellcheck disable=SC2086
    ssh $PJ_SSH -T -o BatchMode=yes -o ConnectTimeout=5 "$PJ_HOST" "$remote" </dev/null
  fi
  RUN_RC=$?
}

exec_script() {  # exec_script "script" -> RUN_RC (here, or on PJ_HOST)
  if [ -n "$PJ_HOST" ]; then
    if [ -t 0 ] && [ -t 1 ]; then ssh_cmd "$1" 1; else ssh_cmd "$1" 0; fi
  else
    ( exec "$QC_RUN_SHELL" -c "$1" )
    RUN_RC=$?
  fi
}

notify_done() {  # notify_done label rc seconds
  local msg t="$1"
  replace_all "$t" '"' ''; replace_all "$REPLACED" '\' ''; t="$REPLACED"
  if [ "$2" = 0 ]; then msg="$t finished"; else msg="$t failed (code $2)"; fi
  [ -t 1 ] && printf '\a'
  if command -v osascript >/dev/null 2>&1; then
    osascript -e "display notification \"$msg after $3 s\" with title \"qc\"" >/dev/null 2>&1 &
  elif command -v notify-send >/dev/null 2>&1 && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
    notify-send "qc" "$msg after $3 s" >/dev/null 2>&1 &
  fi
}

# run_command INDEX -> exit code in RUN_RC
run_command() {
  local i="$1" label="${C_LABELS[$1]}" cmd="${C_CMDS[$1]}" ans d where="" start took shown
  RUN_INDEX="$i"
  fill_placeholders "$cmd" "${C_RCON[$i]}"; cmd="$FILLED"
  if [ "${C_ASK[$i]}" = 1 ] && [ "$ASSUME_YES" != 1 ] && [ "$DRY_RUN" != 1 ]; then
    if [ -t 0 ]; then
      printf '%s%s%s asks to be confirmed. Run it? [y/N] ' "$C_YEL" "$label" "$C_R"
      IFS= read -r ans </dev/tty
      case "$ans" in y|Y|yes|YES) ;; *) echo "Cancelled."; RUN_RC=1; return ;; esac
    else
      printf 'qc: "%s" is marked to be confirmed. Run again with -y to confirm.\n' "$label" >&2
      RUN_RC=1; return
    fi
  fi
  if [ -n "$PJ_HOST" ]; then
    d="$PJ_DIR"
    if [ -n "${C_DIR[$i]}" ]; then
      case "${C_DIR[$i]}" in /*|'~'*) d="${C_DIR[$i]}" ;; *) d="${PJ_DIR:+$PJ_DIR/}${C_DIR[$i]}" ;; esac
    fi
  else
    d="$PJ_DIR_EXPANDED"
    if [ -n "${C_DIR[$i]}" ]; then expand_dir "${C_DIR[$i]}" "$PJ_DIR_EXPANDED"; d="$EXPANDED"; fi
    if [ -n "$d" ] && [ ! -d "$d" ] && [ "$DRY_RUN" != 1 ]; then
      printf '%sqc:%s folder not found: %s\n' "$C_RED" "$C_R" "$d" >&2
      RUN_RC=1; return
    fi
  fi
  build_script "$cmd" "$d" "${C_RCON[$i]}"
  [ -n "$PJ_HOST" ] && where=" on $PJ_HOST"
  if [ "${C_BG[$i]}" = 1 ]; then session_name "$label"; if [ -n "$PJ_HOST" ]; then bg_wrapper "$SCRIPT" "$SESSION"; else bg_wrapper "$SCRIPT" "$SESSION" local; fi; fi

  if [ "$DRY_RUN" = 1 ]; then
    printf '%s(dry run, nothing ran)%s %s%s\n' "$C_YEL" "$C_R" "$label" "$where"
    [ "${C_BG[$i]}" = 1 ] && echo "It would start in the background as session $SESSION (tmux, else screen, else nohup)."
    if [ -n "$PJ_HOST" ]; then echo "It would connect with: ssh ${PJ_SSH:+$PJ_SSH }$PJ_HOST, then run this script there:"
    else echo "This script would run:"; fi
    printf '%s' "$SCRIPT" | sed 's/^/  /'
    RUN_RC=0; return
  fi

  shown="$cmd"; [ "${C_RCON[$i]}" = 1 ] && shown="$(printf '%s' "$cmd" | sed 's/^/rcon> /')"
  printf '%s▶ %s%s %s(%s%s)%s\n' "$C_GRN$C_B" "$label" "$C_R" "$C_DIM" "$PJ_TITLE" "$where" "$C_R" >&2
  printf '%s%s%s\n' "$C_DIM" "$(printf '%s' "$shown" | sed 's/^/  $ /')" "$C_R" >&2
  start=$SECONDS
  if [ "${C_BG[$i]}" = 1 ]; then
    if [ -n "$PJ_HOST" ]; then ssh_cmd "$WRAPPER" 0; else ( exec bash -c "$WRAPPER" ); RUN_RC=$?; fi
    history_add "bg:$RUN_RC"
  elif [ -n "${C_TABLE[$i]}" ] || [ "$OPT_TABLE" = 1 ]; then
    # @table [options], or qc -t / t in the menu: show the output as a table
    local topts
    set -f; topts=(${C_TABLE[$i]}); set +f
    ( exec_script "$SCRIPT"; exit "$RUN_RC" ) | ( JSON_OUT=0; cmd_table "${topts[@]}" )
    RUN_RC=${PIPESTATUS[0]}
    history_add "$RUN_RC"
  else
    exec_script "$SCRIPT"
    history_add "$RUN_RC"
  fi
  took=$((SECONDS - start))
  if [ "$RUN_RC" -ne 0 ]; then
    printf '%s✖ exited with code %s%s\n' "$C_RED" "$RUN_RC" "$C_R" >&2
  fi
  if [ "${C_BG[$i]}" != 1 ] && [ "${QC_NO_NOTIFY:-}" != 1 ]; then
    if [ "${C_NOTIFY[$i]}" = 1 ] || { [ "$took" -ge "$QC_NOTIFY_AFTER" ] && [ -t 1 ]; }; then
      notify_done "$label" "$RUN_RC" "$took"
    fi
  fi
}

# ---------------------------------------------------------------- status lights
status_script() {  # for the loaded project -> SCRIPT, or 1 if it has no status check
  [ -n "$PJ_STATUS" ] || return 1
  if [ -n "$PJ_HOST" ]; then build_script "$PJ_STATUS" "$PJ_DIR" 0; else build_script "$PJ_STATUS" "$PJ_DIR_EXPANDED" 0; fi
  return 0
}

refresh_status() {  # refresh_status -> P_STATUS[] (up / down / "" for no check)
  local i n=${#P_FILES[@]} tmpd pids="" waited=0 left f
  P_STATUS=()
  for ((i = 0; i < n; i++)); do P_STATUS[$i]=""; done
  tmpd="$(mktemp -d "${TMPDIR:-/tmp}/qc.XXXXXX")" || return
  for ((i = 0; i < n; i++)); do
    [ "${P_TRUST[$i]}" = 1 ] || continue
    PJ_SLUG="${P_SLUGS[$i]}"; load_project "${P_FILES[$i]}"
    status_script || continue
    P_STATUS[$i]="?"
    (
      if [ -n "$PJ_HOST" ]; then ssh_cmd "$SCRIPT" 0 >/dev/null 2>&1; echo "$RUN_RC" > "$tmpd/$i"
      else ( exec "$QC_RUN_SHELL" -c "$SCRIPT" ) >/dev/null 2>&1 </dev/null; echo $? > "$tmpd/$i"; fi
    ) &
    pids="$pids $!"
  done
  while [ "$waited" -lt 40 ]; do
    left=0
    for ((i = 0; i < n; i++)); do [ "${P_STATUS[$i]}" = "?" ] && [ ! -s "$tmpd/$i" ] && left=1; done
    [ "$left" = 0 ] && break
    sleep 0.1; waited=$((waited + 1))
  done
  for ((i = 0; i < n; i++)); do
    [ "${P_STATUS[$i]}" = "?" ] || continue
    if [ -s "$tmpd/$i" ] && [ "$(cat "$tmpd/$i")" = 0 ]; then P_STATUS[$i]=up; else P_STATUS[$i]=down; fi
  done
  for f in $pids; do kill "$f" 2>/dev/null; done
  rm -rf "$tmpd"
}

cmd_status() {
  local i first=1 only=-1
  load_projects
  if [ -n "$1" ]; then resolve_project "$1"; only=$RP_INDEX; fi
  refresh_status
  if [ "$JSON_OUT" = 1 ]; then
    printf '['
    for ((i = 0; i < ${#P_FILES[@]}; i++)); do
      [ "$only" -ge 0 ] && [ "$i" != "$only" ] && continue
      [ -z "${P_STATUS[$i]}" ] && continue
      [ "$first" = 1 ] || printf ','; first=0
      json_str "${P_SLUGS[$i]}"; printf '{"name":%s,"status":"%s"}' "$JSON" "${P_STATUS[$i]}"
    done
    printf ']\n'; return
  fi
  for ((i = 0; i < ${#P_FILES[@]}; i++)); do
    [ "$only" -ge 0 ] && [ "$i" != "$only" ] && continue
    case "${P_STATUS[$i]}" in
      up) printf '%s●%s %s  (%s) up\n' "$C_GRN" "$C_R" "${P_TITLES[$i]}" "${P_SLUGS[$i]}" ;;
      down) printf '%s●%s %s  (%s) down\n' "$C_RED" "$C_R" "${P_TITLES[$i]}" "${P_SLUGS[$i]}" ;;
      *) printf '%s○%s %s  (%s) no status check (add: status = <command>)\n' "$C_DIM" "$C_R" "${P_TITLES[$i]}" "${P_SLUGS[$i]}" ;;
    esac
  done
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
  return 0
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

# read_key -> KEY: a single char, or ENTER UP DOWN LEFT RIGHT PGUP PGDN HOME END
#                  BACKSPACE ESC CLICK (sets MOUSE_ROW) WHEELUP WHEELDOWN NONE
read_key() {
  local c c2 seq="" b y n
  KEY=NONE
  IFS= read -rsn1 c </dev/tty || { KEY=EOF; return; }
  case "$c" in
    '') KEY=ENTER; return ;;
    "$NL"|"$CR") KEY=ENTER; return ;;
    $'\x7f'|$'\b') KEY=BACKSPACE; return ;;
    $'\e') ;;
    *) KEY="$c"; return ;;
  esac
  IFS= read -rsn1 -t 1 c2 </dev/tty || { KEY=ESC; return; }
  case "$c2" in
    '['|'O') ;;
    *) KEY=ESC; return ;;
  esac
  n=0
  while IFS= read -rsn1 -t 1 c </dev/tty; do
    seq="$seq$c"; n=$((n + 1))
    case "$c" in [@A-Za-z~]) break ;; esac
    [ "$n" -gt 32 ] && break
  done
  case "$seq" in
    A) KEY=UP ;; B) KEY=DOWN ;; C) KEY=RIGHT ;; D) KEY=LEFT ;;
    H|1~|7~) KEY=HOME ;; F|4~|8~) KEY=END ;; 5~) KEY=PGUP ;; 6~) KEY=PGDN ;;
    M)  # X10 mouse report, three raw bytes follow
      IFS= read -rsn1 -t 1 b </dev/tty; IFS= read -rsn1 -t 1 c </dev/tty; IFS= read -rsn1 -t 1 y </dev/tty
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
  [ "$3" = "m" ] && return          # ignore button release
  case "$1" in
    0) KEY=CLICK; MOUSE_ROW="$2" ;;
    64) KEY=WHEELUP ;;
    65) KEY=WHEELDOWN ;;
  esac
}

# menu: MENU_TITLE MENU_SUB MENU_ITEMS[] MENU_SECT[] MENU_MARK[] MENU_MARKC[]
#       MENU_PREVIEW[] MENU_DESC[] MENU_KEYS ("letter=label ...") MENU_START
#  -> MENU_RESULT: item number (1-based), or a letter from MENU_KEYS, or q / b
#     MENU_SEL: the highlighted item (0-based)
menu() {
  local n=${#MENU_ITEMS[@]} sel=0 buf="" msg="" filter="" fmode=0 pos i lcf nv
  MENU_OFF=0
  [ -n "$MENU_START" ] && [ "$MENU_START" -lt "$n" ] && sel="$MENU_START"
  MENU_LC=()
  if [ "$n" -gt 0 ]; then
    while IFS= read -r i; do MENU_LC+=("$i"); done <<EOF
$(for ((i = 0; i < n; i++)); do printf '%s %s\n' "${MENU_ITEMS[$i]}" "${MENU_SECT[$i]}"; done | tr '[:upper:]' '[:lower:]')
EOF
  fi
  while :; do
    VIS=()
    if [ -z "$filter" ]; then
      for ((i = 0; i < n; i++)); do VIS+=("$i"); done
    else
      lcf="$(lc "$filter")"
      for ((i = 0; i < n; i++)); do case "${MENU_LC[$i]}" in *"$lcf"*) VIS+=("$i") ;; esac; done
    fi
    nv=${#VIS[@]}
    pos=-1
    for ((i = 0; i < nv; i++)); do [ "${VIS[$i]}" = "$sel" ] && pos=$i; done
    if [ "$pos" -lt 0 ] && [ "$nv" -gt 0 ]; then pos=0; sel="${VIS[0]}"; fi
    MENU_SEL=$sel
    _draw_menu "$sel" "$buf" "$msg" "$filter" "$fmode"; msg=""
    read_key
    if [ "$fmode" = 1 ]; then
      case "$KEY" in
        EOF) MENU_RESULT=q; return ;;
        ENTER) if [ "$nv" -gt 0 ]; then MENU_RESULT=$((sel + 1)); return; fi; fmode=0 ;;
        BACKSPACE) filter="${filter%?}"; [ -z "$filter" ] && fmode=0 ;;
        ESC) filter=""; fmode=0 ;;
        UP|WHEELUP) [ "$pos" -gt 0 ] && sel="${VIS[$((pos - 1))]}" ;;
        DOWN|WHEELDOWN) [ "$pos" -ge 0 ] && [ $((pos + 1)) -lt "$nv" ] && sel="${VIS[$((pos + 1))]}" ;;
        CLICK) _menu_click && return ;;
        NONE|LEFT|RIGHT|PGUP|PGDN|HOME|END) ;;
        ?) filter="$filter$KEY" ;;
      esac
      continue
    fi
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
        if [ "$nv" -gt 0 ]; then MENU_RESULT=$((sel + 1)); return; fi ;;
      BACKSPACE)
        if [ -n "$buf" ]; then buf="${buf%?}"; elif [ -n "$filter" ]; then filter=""; else MENU_RESULT=b; return; fi ;;
      /) fmode=1; buf="" ;;
      UP|k|WHEELUP)   buf=""; [ "$nv" -gt 0 ] && sel="${VIS[$(((pos - 1 + nv) % nv))]}" ;;
      DOWN|j|WHEELDOWN) buf=""; [ "$nv" -gt 0 ] && sel="${VIS[$(((pos + 1) % nv))]}" ;;
      PGUP) buf=""; i=$((pos - MENU_PAGE)); [ "$i" -lt 0 ] && i=0; [ "$nv" -gt 0 ] && sel="${VIS[$i]}" ;;
      PGDN) buf=""; i=$((pos + MENU_PAGE)); [ "$i" -ge "$nv" ] && i=$((nv - 1)); [ "$i" -ge 0 ] && sel="${VIS[$i]}" ;;
      HOME) [ "$nv" -gt 0 ] && sel="${VIS[0]}" ;;
      END) [ "$nv" -gt 0 ] && sel="${VIS[$((nv - 1))]}" ;;
      LEFT|b|ESC) if [ -n "$filter" ]; then filter=""; else MENU_RESULT=b; return; fi ;;
      RIGHT) if [ "$nv" -gt 0 ]; then MENU_RESULT=$((sel + 1)); return; fi ;;
      q|Q) MENU_RESULT=q; return ;;
      CLICK) _menu_click && return ;;
      NONE) ;;
      *)
        case " $MENU_KEYS " in *" $KEY="*) MENU_RESULT="$KEY"; return ;; esac ;;
    esac
  done
}

_menu_click() {
  local idx="${SCREEN_ITEM[$MOUSE_ROW]}"
  [ -n "$idx" ] || return 1
  MENU_RESULT=$((idx + 1)); MENU_SEL=$idx
  return 0
}

_draw_menu() {
  local sel="$1" buf="$2" msg="$3" filter="$4" fmode="$5"
  local out row=1 w line pv desc k nl="$NL" head foot avail total r selrow=0 idx prev="" cnt start end mark
  local showpv=1
  term_size
  w=$((TERM_COLS - 9)); [ "$w" -lt 10 ] && w=10
  SCREEN_ITEM=()
  # ---- display rows: section headers + items
  ROWK=(); ROWV=()
  for idx in "${VIS[@]}"; do
    if [ -n "${MENU_SECT[$idx]}" ] && [ "${MENU_SECT[$idx]}" != "$prev" ]; then ROWK+=(s); ROWV+=("${MENU_SECT[$idx]}"); fi
    prev="${MENU_SECT[$idx]}"
    [ "$idx" = "$sel" ] && selrow=${#ROWK[@]}
    ROWK+=(i); ROWV+=("$idx")
  done
  total=${#ROWK[@]}
  pv="${MENU_PREVIEW[$sel]}"; desc="${MENU_DESC[$sel]}"
  head=3; [ -z "$MENU_SUB" ] && head=2
  if [ "$fmode" = 1 ] || [ -n "$filter" ]; then head=$((head + 1)); fi
  foot=2; [ -n "$pv" ] && foot=$((foot + 2)); [ -n "$desc" ] && foot=$((foot + 1))
  if [ -n "$buf" ] || [ -n "$msg" ]; then foot=$((foot + 1)); fi
  avail=$((TERM_ROWS - head - foot))
  if [ "$avail" -lt 4 ] && [ -n "$pv" ]; then showpv=0; foot=$((foot - 2)); avail=$((avail + 2)); fi
  [ "$avail" -lt 3 ] && avail=3
  MENU_PAGE=$((avail - 2)); [ "$MENU_PAGE" -lt 1 ] && MENU_PAGE=1
  # ---- scrolling window
  if [ "$total" -le "$avail" ]; then
    start=0; end=$total
  else
    cnt=$((avail - 2)); [ "$cnt" -lt 1 ] && cnt=1
    [ "$MENU_OFF" -gt "$selrow" ] && MENU_OFF=$selrow
    [ $((MENU_OFF + cnt)) -le "$selrow" ] && MENU_OFF=$((selrow - cnt + 1))
    if [ "$MENU_OFF" -gt 0 ] && [ "$MENU_OFF" = "$selrow" ] && [ "${ROWK[$((MENU_OFF - 1))]}" = s ]; then MENU_OFF=$((MENU_OFF - 1)); fi
    [ $((MENU_OFF + cnt)) -gt "$total" ] && MENU_OFF=$((total - cnt))
    [ "$MENU_OFF" -lt 0 ] && MENU_OFF=0
    start=$MENU_OFF; end=$((MENU_OFF + cnt))
  fi
  # ---- header
  out=$'\e[H\e[2J'
  clip "$MENU_TITLE" $((TERM_COLS - 6))
  out="$out ${C_B}${C_CYN}qc${C_R} ${C_B}$CLIPPED${C_R}$nl"; row=$((row + 1))
  if [ -n "$MENU_SUB" ]; then
    clip "$MENU_SUB" $((TERM_COLS - 2)); out="$out ${C_DIM}$CLIPPED${C_R}$nl"; row=$((row + 1))
  fi
  if [ "$fmode" = 1 ] || [ -n "$filter" ]; then
    out="$out ${C_YEL}/ $filter${C_R}"; [ "$fmode" = 1 ] && out="${out}_"
    out="$out  ${C_DIM}(${#VIS[@]} found)${C_R}$nl"; row=$((row + 1))
  fi
  out="$out$nl"; row=$((row + 1))
  MENU_FIRST_ROW=$row
  if [ "${#MENU_ITEMS[@]}" -eq 0 ]; then
    out="$out   ${C_DIM}(nothing here yet)${C_R}$nl"; row=$((row + 1))
  elif [ "$total" -eq 0 ]; then
    out="$out   ${C_DIM}(nothing matches)${C_R}$nl"; row=$((row + 1))
  fi
  if [ "$start" -gt 0 ]; then out="$out   ${C_DIM}↑ more above${C_R}$nl"; row=$((row + 1)); fi
  for ((r = start; r < end; r++)); do
    case "${ROWK[$r]}" in
      s)
        clip "${ROWV[$r]}" $((TERM_COLS - 10))
        out="$out  ${C_CYN}── $CLIPPED${C_R}$nl" ;;
      i)
        idx="${ROWV[$r]}"
        mark="${MENU_MARK[$idx]}"; [ -z "$mark" ] && mark=" "
        clip "${MENU_ITEMS[$idx]}" $((w - 2))
        if [ "$idx" -eq "$sel" ]; then
          printf -v line '%3s %s %s' "$((idx + 1))" "$mark" "$CLIPPED"
          pad_to "$line" $((w + 6)); out="$out ${C_REV}$PADDED${C_R}$nl"
        else
          printf -v line '%3s %s %s' "$((idx + 1))" "${MENU_MARKC[$idx]}$mark$C_R" "$CLIPPED"
          out="$out $line$nl"
        fi
        SCREEN_ITEM[$row]="$idx" ;;
    esac
    row=$((row + 1))
  done
  if [ "$end" -lt "$total" ]; then out="$out   ${C_DIM}↓ more below${C_R}$nl"; row=$((row + 1)); fi
  # ---- footer
  out="$out$nl"; row=$((row + 1))
  if [ -n "$pv" ] && [ "$showpv" = 1 ]; then
    clip "$pv" $((TERM_COLS - 6)); out="$out ${C_DIM}\$ $CLIPPED${C_R}$nl"; row=$((row + 1))
  fi
  if [ -n "$desc" ]; then clip "$desc" $((TERM_COLS - 4)); out="$out ${C_CYN}$CLIPPED${C_R}$nl"; row=$((row + 1)); fi
  if [ -n "$pv" ] && [ "$showpv" = 1 ]; then out="$out$nl"; row=$((row + 1)); fi
  if [ "$fmode" = 1 ]; then
    line="type to search · ↑↓ Enter · Esc clear"
  else
    line="type a number"
    [ -z "${QC_NO_MOUSE:-}" ] && line="$line or click"
    line="$line · ↑↓ Enter · / search"
    for k in $MENU_KEYS; do line="$line · ${k%%=*} ${k#*=}"; done
  fi
  clip "$line" $((TERM_COLS - 2))
  out="$out ${C_DIM}$CLIPPED${C_R}$nl"; row=$((row + 1))
  if [ -n "$buf" ]; then out="$out ${C_YEL}> ${buf}_  (Enter to run)${C_R}$nl"; row=$((row + 1)); fi
  if [ -n "$msg" ]; then out="$out ${C_RED}$msg${C_R}$nl"; row=$((row + 1)); fi
  # Rows only map to clicks while everything fits on screen.
  [ "$row" -gt $((TERM_ROWS + 1)) ] && SCREEN_ITEM=()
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
  return 0
}

after_run() {  # after a command from the menu: stay, or exit with its code
  local stay ans
  stay="$(lc "${PJ_STAY:-${QC_STAY:-}}")"
  case "$stay" in 1|yes|true|on)
    printf '%sPress Enter to go back to the menu, q to quit.%s ' "$C_DIM" "$C_R"
    IFS= read -r ans </dev/tty
    [ "$ans" = "q" ] && exit "$RUN_RC"
    tui_start; return 0 ;;
  esac
  exit "$RUN_RC"
}

interactive() {
  local want_project="$1" pi=-1 i
  load_projects
  if [ "${#P_SLUGS[@]}" -eq 0 ] && [ -z "$want_project" ]; then
    echo "qc has no projects yet."
    echo "Make one with:      qc new myserver \"My server\" ~/servers/my"
    echo "Or from a template: qc templates"
    echo "Then add a command: qc add myserver \"Restart server\" \"systemctl restart my\""
    echo "Projects live in: $QC_PROJECTS"
    exit 0
  fi
  if [ -n "$want_project" ]; then resolve_project "$want_project"; pi=$RP_INDEX; fi
  [ "$pi" -lt 0 ] && [ "${#P_SLUGS[@]}" -eq 1 ] && pi=0
  STATUS_DONE=0
  tui_start
  while :; do
    if [ "$pi" -lt 0 ]; then
      load_projects
      if [ "$STATUS_DONE" = 0 ]; then refresh_status; STATUS_DONE=1; fi
      MENU_TITLE="Projects"; MENU_SUB="Pick a project"; MENU_ITEMS=("${P_TITLES[@]}")
      MENU_SECT=(); MENU_PREVIEW=(); MENU_DESC=(); MENU_MARK=(); MENU_MARKC=()
      for ((i = 0; i < ${#P_FILES[@]}; i++)); do
        case "${P_STATUS[$i]}" in
          up) MENU_MARK[$i]="●"; MENU_MARKC[$i]="$C_GRN" ;;
          down) MENU_MARK[$i]="●"; MENU_MARKC[$i]="$C_RED" ;;
          *) MENU_MARK[$i]=" "; MENU_MARKC[$i]="" ;;
        esac
      done
      MENU_KEYS="r=recent n=new s=status q=quit"; MENU_START="${LAST_PI:-0}"
      menu
      case "$MENU_RESULT" in
        q|b) tui_end; exit 0 ;;
        n) new_project_prompt; continue ;;
        s) STATUS_DONE=0; continue ;;
        r) recent_menu; continue ;;
        *) pi=$((MENU_RESULT - 1)) ;;
      esac
    fi
    LAST_PI=$pi
    if [ "${P_TRUST[$pi]}" != 1 ]; then
      if ! ensure_trusted "${P_FILES[$pi]}"; then prompt_line "Press Enter to go back."; tui_start; pi=-1; continue; fi
      P_TRUST[$pi]=1; tui_start
    fi
    PJ_SLUG="${P_SLUGS[$pi]}"; load_project "${P_FILES[$pi]}"
    [ -z "$PJ_TITLE" ] && PJ_TITLE="$PJ_SLUG"
    MENU_TITLE="$PJ_TITLE"
    if [ -n "$PJ_HOST" ]; then MENU_SUB="${PJ_DESC:-on $PJ_HOST${PJ_DIR:+, in $PJ_DIR}}"
    else MENU_SUB="${PJ_DESC:-${PJ_DIR_EXPANDED:-runs in the current folder}}"; fi
    MENU_ITEMS=("${C_LABELS[@]}"); MENU_SECT=("${C_SECT[@]}"); MENU_DESC=("${C_DESC[@]}")
    MENU_PREVIEW=(); MENU_MARK=(); MENU_MARKC=()
    for ((i = 0; i < ${#C_LABELS[@]}; i++)); do
      if [ "${C_RCON[$i]}" = 1 ]; then MENU_PREVIEW[$i]="rcon> ${C_CMDS[$i]%%"$NL"*}"; else MENU_PREVIEW[$i]="${C_CMDS[$i]}"; fi
      if is_fav "$PJ_FILE" "${C_LABELS[$i]}"; then MENU_MARK[$i]="★"; MENU_MARKC[$i]="$C_YEL"
      elif [ "${C_BG[$i]}" = 1 ]; then MENU_MARK[$i]="&"; MENU_MARKC[$i]="$C_DIM"
      else MENU_MARK[$i]=" "; MENU_MARKC[$i]=""; fi
    done
    if [ "$OPT_TABLE" = 1 ]; then MENU_KEYS="b=back a=add *=favorite t=table:on e=edit q=quit"; else MENU_KEYS="b=back a=add *=favorite t=table e=edit q=quit"; fi
    MENU_START="${CMD_START:-0}"; CMD_START=0
    menu
    case "$MENU_RESULT" in
      q) tui_end; exit 0 ;;
      b) pi=-1 ;;
      a) add_command_prompt ;;
      e) tui_end; edit_file "$PJ_FILE"; tui_start ;;
      '*') toggle_fav "$PJ_FILE" "${C_LABELS[$MENU_SEL]}"; CMD_START=$MENU_SEL ;;
      t) if [ "$OPT_TABLE" = 1 ]; then OPT_TABLE=0; else OPT_TABLE=1; fi; CMD_START=$MENU_SEL ;;
      *)
        tui_end
        V_NAMES=(); V_VALS=()
        run_command $((MENU_RESULT - 1))
        after_run ;;
    esac
  done
}

recent_list() {  # -> R_FILES R_LABELS R_TITLES R_FAV (favorites first, then recent)
  local f l t rc file vals seen k j
  R_FILES=(); R_LABELS=(); R_TITLES=(); R_FAV=()
  if [ -f "$QC_STATE/favorites" ]; then
    while IFS="$TAB" read -r f l; do
      [ -f "$f" ] || continue
      R_FILES+=("$f"); R_LABELS+=("$l"); R_FAV+=(1)
      t="${f##*/}"; t="${t%.qc}"; [ -z "$t" ] && t="."
      R_TITLES+=("$t › $l")
    done < "$QC_STATE/favorites"
  fi
  [ -f "$QC_STATE/history" ] || return 0
  while IFS="$TAB" read -r t k l rc file vals; do
    [ -n "$file" ] && [ -f "$file" ] || continue
    seen=0
    for ((j = 0; j < ${#R_FILES[@]}; j++)); do [ "${R_FILES[$j]}" = "$file" ] && [ "${R_LABELS[$j]}" = "$l" ] && seen=1; done
    [ "$seen" = 1 ] && continue
    R_FILES+=("$file"); R_LABELS+=("$l"); R_FAV+=(0); R_TITLES+=("$k › $l")
    [ "${#R_FILES[@]}" -ge 20 ] && break
  done <<EOF
$(tail -n 300 "$QC_STATE/history" | awk '{ a[NR] = $0 } END { for (i = NR; i >= 1; i--) print a[i] }')
EOF
}

recent_menu() {
  local i
  recent_list
  MENU_TITLE="Favorites and recent"; MENU_SUB="★ favorites (mark one with * inside a project), then what ran lately"
  MENU_ITEMS=("${R_TITLES[@]}"); MENU_SECT=(); MENU_PREVIEW=(); MENU_DESC=(); MENU_MARK=(); MENU_MARKC=()
  for ((i = 0; i < ${#R_FILES[@]}; i++)); do
    if [ "${R_FAV[$i]}" = 1 ]; then MENU_MARK[$i]="★"; MENU_MARKC[$i]="$C_YEL"; MENU_SECT[$i]="Favorites"
    else MENU_MARK[$i]=" "; MENU_MARKC[$i]=""; MENU_SECT[$i]="Recent"; fi
  done
  MENU_KEYS="b=back q=quit"; MENU_START=0
  menu
  case "$MENU_RESULT" in
    q) tui_end; exit 0 ;;
    b) return ;;
    *)
      i=$((MENU_RESULT - 1))
      tui_end
      V_NAMES=(); V_VALS=()
      open_project_file "${R_FILES[$i]}"
      run_label "${R_LABELS[$i]}"
      after_run ;;
  esac
}

run_label() {  # run_label LABEL (exact) in the loaded project
  local i
  for ((i = 0; i < ${#C_LABELS[@]}; i++)); do
    if [ "${C_LABELS[$i]}" = "$1" ]; then run_command "$i"; return; fi
  done
  die "\"$1\" is no longer in $PJ_TITLE"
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

# ---------------------------------------------------------------- templates
template_text() {
  case "$1" in
    minecraft-java) cat <<'EOF'
# A Minecraft server that qc starts in a tmux session, controlled with RCON.
# RCON needs enable-rcon=true and rcon.password=... in server.properties.
title = %TITLE%
dir = %DIR%
status = nc -z 127.0.0.1 25565

[== Server ==]

[Start server]
@background
@desc Starts the server in the background. Watch it with "Open the console".
if [ -x ./run.sh ]; then ./run.sh nogui; else java -Xmx{{ram:6G}} -jar server.jar nogui; fi

[Open the console]
@desc Leave the console with Ctrl-b then d. The server keeps running.
tmux attach -t qc-%SLUG%-start-server

[!Stop server]
@rcon
stop

[Say something in chat]
@rcon
say {{message}}

[Save the world now]
@rcon
save-all

[Who is online]
@rcon
list

[== Backups ==]

[Back up the world]
@notify
mkdir -p backups && tar -czf "backups/world-$(date +%Y%m%d-%H%M).tar.gz" world

[List backups]
ls -lh backups
EOF
    ;;
    minecraft-systemd) cat <<'EOF'
# A Minecraft server run by systemd (service name: %SLUG%).
title = %TITLE%
dir = %DIR%
status = systemctl is-active --quiet %SLUG%

[== Server ==]

[Restart server]
sudo systemctl restart %SLUG%

[Server status]
systemctl status %SLUG% --no-pager

[Follow the log]
journalctl -u %SLUG% -f

[!Stop server]
sudo systemctl stop %SLUG%

[== Backups ==]

[Back up the world]
@notify
mkdir -p backups && tar -czf "backups/world-$(date +%Y%m%d-%H%M).tar.gz" world
EOF
    ;;
    docker-compose) cat <<'EOF'
# A Docker Compose app.
title = %TITLE%
dir = %DIR%
status = docker compose ps --status running --quiet | grep -q .

[Start]
docker compose up -d

[Status]
docker compose ps

[Follow the logs]
docker compose logs -f --tail=100

[Restart]
docker compose restart

[Update and restart]
docker compose pull && docker compose up -d

[!Stop]
docker compose down
EOF
    ;;
    systemd) cat <<'EOF'
# Any systemd service (name: %SLUG%).
title = %TITLE%
status = systemctl is-active --quiet %SLUG%

[Restart]
sudo systemctl restart %SLUG%

[Status]
systemctl status %SLUG% --no-pager

[Follow the log]
journalctl -u %SLUG% -f

[Start]
sudo systemctl start %SLUG%

[!Stop]
sudo systemctl stop %SLUG%
EOF
    ;;
    proxmox) cat <<'EOF'
# Proxmox VMs. Usually used with host = <your Proxmox host>, logged in as root.
title = %TITLE%

[List VMs]
qm list

[Start a VM]
qm start {{vmid}}

[Shut down a VM]
qm shutdown {{vmid}}

[VM status]
qm status {{vmid}}

[!Force stop a VM]
qm stop {{vmid}}

[Memory on the host]
free -h
EOF
    ;;
    node) cat <<'EOF'
# A Node.js project.
title = %TITLE%
dir = %DIR%

[Install packages]
npm install

[Start dev server]
npm run dev

[Run tests]
npm test

[Build]
npm run build
EOF
    ;;
    *) return 1 ;;
  esac
}

cmd_templates() {
  echo "Templates. Use one with: qc new <name> \"Title\" [folder] --template <template>"
  echo "  minecraft-java      a Minecraft server qc starts in tmux, with RCON commands"
  echo "  minecraft-systemd   a Minecraft server run as a systemd service"
  echo "  docker-compose      start, stop, logs and update a Compose app"
  echo "  systemd             restart, status and logs of any service"
  echo "  proxmox             list, start and stop VMs (asks for the VM id)"
  echo "  node                npm install, dev, test, build"
}

# ---------------------------------------------------------------- tables
# qc table draws rows of data as a table. Rows come from the arguments, a file
# or stdin. It reads CSV, tab-separated text, rows split with |, Markdown
# tables, JSON (a list of objects or of lists), and column output like
# `docker ps` or `df -h`.

split_csv() {  # split_csv "line" -> CELLS (handles "quoted, fields" and "" escapes)
  local s="$1" c cell="" inq=0 i n=${#1}
  CELLS=()
  case "$s" in *'"'*) ;; *)
    while :; do
      case "$s" in *,*) CELLS+=("${s%%,*}"); s="${s#*,}" ;; *) CELLS+=("$s"); break ;; esac
    done
    return ;;
  esac
  for ((i = 0; i < n; i++)); do
    c="${s:i:1}"
    if [ "$inq" = 1 ]; then
      if [ "$c" = '"' ]; then
        if [ "${s:i+1:1}" = '"' ]; then cell="$cell\""; i=$((i + 1)); else inq=0; fi
      else cell="$cell$c"; fi
    else
      case "$c" in
        '"') inq=1 ;;
        ,) CELLS+=("$cell"); cell="" ;;
        *) cell="$cell$c" ;;
      esac
    fi
  done
  CELLS+=("$cell")
}

split_on() {  # split_on "line" "sep" -> CELLS (sep is literal; "  " = 2+ spaces, " " = any blanks)
  local s="$1" sep="$2" t
  CELLS=()
  case "$sep" in
    " ")
      set -f
      # shellcheck disable=SC2086
      set -- $s
      set +f
      CELLS=("$@"); return ;;
    "  ")
      trim "$s"; s="$TRIMMED"
      while :; do
        case "$s" in
          *"  "*) t="${s%%"  "*}"; CELLS+=("$t"); s="${s#*"  "}"; trim "$s"; s="$TRIMMED" ;;
          *) CELLS+=("$s"); break ;;
        esac
      done
      return ;;
  esac
  while :; do
    case "$s" in
      *"$sep"*) t="${s%%"$sep"*}"; trim "$t"; CELLS+=("$TRIMMED"); s="${s#*"$sep"}" ;;
      *) trim "$s"; CELLS+=("$TRIMMED"); break ;;
    esac
  done
}

table_gaps() {  # table_gaps lines... -> CUTS (start of each column), or 1 if none found
  local maxl=0 l p k line
  local -a SP=() starts=() keep=()
  for line in "$@"; do [ "${#line}" -gt "$maxl" ] && maxl=${#line}; done
  for ((p = 0; p < maxl; p++)); do SP[$p]=1; done
  for line in "$@"; do
    l=${#line}
    for ((p = 0; p < l; p++)); do [ "${line:p:1}" = " " ] || SP[$p]=0; done
  done
  # a column starts where a non-space position follows a space (or the start)
  for ((p = 0; p < maxl; p++)); do
    if [ "${SP[$p]}" = 0 ] && { [ "$p" = 0 ] || [ "${SP[$((p - 1))]}" = 1 ]; }; then starts+=("$p"); fi
  done
  [ "${#starts[@]}" -ge 2 ] || return 1
  # a piece that only the header reaches (like "ID" in "CONTAINER ID") joins the one before
  local s e body has
  keep=("${starts[0]}")
  for ((k = 1; k < ${#starts[@]}; k++)); do
    s=${starts[$k]}; e=$maxl; [ $((k + 1)) -lt ${#starts[@]} ] && e=${starts[$((k + 1))]}
    has=0
    for body in "${@:2}"; do
      line="${body:s:e-s}"; [ -n "${line// /}" ] && { has=1; break; }
    done
    [ "$has" = 1 ] && keep+=("$s")
  done
  [ "${#keep[@]}" -ge 2 ] || return 1
  CUTS=("${keep[@]}")
}

split_cuts() {  # split_cuts "line" -> CELLS, cut at CUTS
  local k s e
  CELLS=()
  for ((k = 0; k < ${#CUTS[@]}; k++)); do
    s=${CUTS[$k]}; e=""
    [ $((k + 1)) -lt ${#CUTS[@]} ] && e=${CUTS[$((k + 1))]}
    if [ -n "$e" ]; then trim "${1:s:e-s}"; else trim "${1:s}"; fi
    CELLS+=("$TRIMMED")
  done
}

TABLE_JSON_PY='import json,sys
try:
    d=json.load(sys.stdin)
except ValueError as e:
    sys.exit("qc: that JSON could not be read (%s)" % e)
if isinstance(d,dict):
    for k in ("items","data","rows","results","projects"):
        if isinstance(d.get(k),list): d=d[k]; break
    else: d=[d]
def cell(v):
    if v is None: return ""
    if isinstance(v,bool): return "yes" if v else "no"
    if isinstance(v,(dict,list)): return json.dumps(v,ensure_ascii=False)
    return str(v)
def clean(s): return cell(s).replace("\t"," ").replace("\n"," ").replace("\r"," ")
if d and all(isinstance(r,dict) for r in d):
    keys=[]
    for r in d:
        for k in r:
            if k not in keys: keys.append(k)
    print("\t".join(clean(k) for k in keys))
    for r in d: print("\t".join(clean(r.get(k)) for k in keys))
elif d and all(isinstance(r,list) for r in d):
    for r in d: print("\t".join(clean(v) for v in r))
else:
    for r in d: print(clean(r))
'

is_num_cell() {
  case "$1" in
    ''|*[!0-9.,%+-]*) return 1 ;;
    *[0-9]*) return 0 ;;
  esac
  return 1
}

cmd_table() {
  local sep="" header=1 sort="" rev=0 cols="" fmt="" style="" a src="" title=""
  local -a rows_in=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --sep|-s) shift; sep="$1" ;;
      --csv) sep="," ;;
      --tsv|--tabs) sep="$TAB" ;;
      --no-header) header=0 ;;
      --sort) shift; sort="$1" ;;
      --reverse|-r) rev=1 ;;
      --cols|--columns) shift; cols="$1" ;;
      --title) shift; title="$1" ;;
      --ascii) style=ascii ;;
      --plain) style=plain ;;
      --out) shift; fmt="$1" ;;
      --file|-f) shift; src="$1" ;;
      --) shift; while [ "$#" -gt 0 ]; do rows_in+=("$1"); shift; done; break ;;
      *) rows_in+=("$1") ;;
    esac
    shift
  done
  [ "$JSON_OUT" = 1 ] && fmt=json
  if [ -z "$src" ] && [ "${#rows_in[@]}" -eq 1 ] && [ -f "${rows_in[0]}" ]; then src="${rows_in[0]}"; rows_in=(); fi
  [ -n "$src" ] && [ ! -f "$src" ] && die "no file $src"

  # ---- read the lines
  local -a lines=()
  local line first=""
  if [ "${#rows_in[@]}" -gt 0 ]; then
    lines=("${rows_in[@]}")
  else
    if [ -z "$src" ] && [ -t 0 ]; then
      die "usage: qc table [file]   or   command | qc table   or   qc table \"Name|Port\" \"mc|25565\"
  reads CSV, tabs, | rows, JSON or column output (like docker ps)
  options: --sep X --no-header --sort <col> -r --cols a,b --title T --ascii --plain --out csv|tsv|md|json"
    fi
    while IFS= read -r line || [ -n "$line" ]; do
      line="${line%"$CR"}"
      lines+=("$line")
    done < "${src:-/dev/stdin}"
  fi
  # drop empty lines at the ends
  while [ "${#lines[@]}" -gt 0 ] && { trim "${lines[0]}"; [ -z "$TRIMMED" ]; }; do lines=("${lines[@]:1}"); done
  while [ "${#lines[@]}" -gt 0 ] && { trim "${lines[${#lines[@]}-1]}"; [ -z "$TRIMMED" ]; }; do unset "lines[$((${#lines[@]} - 1))]"; done
  [ "${#lines[@]}" -eq 0 ] && { [ "$fmt" = json ] && echo "[]"; return 0; }

  # ---- JSON in: turn it into tab-separated lines first
  trim "${lines[0]}"; first="$TRIMMED"
  if [ -z "$sep" ]; then case "$first" in '['*|'{'*)
    command -v python3 >/dev/null 2>&1 || die "reading JSON needs python3"
    local joined
    joined="$(printf '%s\n' "${lines[@]}" | python3 -c "$TABLE_JSON_PY")" || exit 1
    lines=()
    while IFS= read -r line; do lines+=("$line"); done <<EOF
$joined
EOF
    sep="$TAB"; trim "${lines[0]}"; first="$TRIMMED" ;;
  esac; fi

  # ---- pick the separator
  local md=0
  if [ -z "$sep" ]; then
    case "$first" in
      *"$TAB"*) sep="$TAB" ;;
      '|'*'|') sep="|"; md=1 ;;
      *'|'*) sep="|" ;;
      *,*) sep="," ;;
      *"  "*) sep="  " ;;
      *) sep=" " ;;
    esac
  else
    case "$sep" in tab|'\t') sep="$TAB" ;; space) sep=" " ;; comma) sep="," ;; esac
  fi
  case "$first" in '|'*'|') [ "$sep" = "|" ] && md=1 ;; esac

  # ---- aligned columns (docker ps, df -h...): cut where every line has a space
  local -a CUTS=()
  if { [ "$sep" = "  " ] || [ "$sep" = " " ]; } && [ "${#lines[@]}" -ge 2 ]; then
    table_gaps "${lines[@]}" && sep="cuts"
  fi

  # ---- split every line into cells (stored joined by US)
  local -a R=()
  local ncol=0 i j n
  for line in "${lines[@]}"; do
    trim "$line"
    [ -z "$TRIMMED" ] && continue
    if [ "$md" = 1 ]; then
      line="$TRIMMED"; line="${line#|}"; line="${line%|}"
      a="${line//[ :|-]/}"; [ -z "$a" ] && continue   # the |---|---| line
    fi
    if [ "$sep" = "," ]; then split_csv "$line"
    elif [ "$sep" = cuts ]; then split_cuts "$line"
    else split_on "$line" "$sep"; fi
    [ "${#CELLS[@]}" -gt "$ncol" ] && ncol=${#CELLS[@]}
    a=""
    for ((j = 0; j < ${#CELLS[@]}; j++)); do
      replace_all "${CELLS[$j]}" "$US" " "; replace_all "$REPLACED" "$TAB" " "
      a="$a$REPLACED$US"
    done
    R+=("$a")
  done
  n=${#R[@]}
  [ "$n" -eq 0 ] && return 0

  # ---- cells into a grid: G[row*ncol+col]
  local -a G=() H=()
  local r c rest cell
  for ((r = 0; r < n; r++)); do
    rest="${R[$r]}"
    for ((c = 0; c < ncol; c++)); do
      cell="${rest%%"$US"*}"
      case "$rest" in *"$US"*) rest="${rest#*"$US"}" ;; *) rest="" ;; esac
      G[$((r * ncol + c))]="$cell"
    done
  done
  if [ "$header" = 1 ]; then
    for ((c = 0; c < ncol; c++)); do H[$c]="${G[$c]}"; [ -z "${H[$c]}" ] && H[$c]="col$((c + 1))"; done
  else
    for ((c = 0; c < ncol; c++)); do H[$c]="$((c + 1))"; done
  fi
  local start=$header
  # body row order
  local -a ORDER=()
  for ((r = start; r < n; r++)); do ORDER+=("$r"); done

  # ---- --cols: pick and order columns by name or number
  local -a CI=()
  if [ -n "$cols" ]; then
    local want w k found
    local IFS_SAVE="$IFS"; IFS=,
    # shellcheck disable=SC2206
    set -f; local -a wants=($cols); set +f
    IFS="$IFS_SAVE"
    for want in "${wants[@]}"; do
      trim "$want"; w="$TRIMMED"; found=-1
      if is_number "$w" && [ "$w" -ge 1 ] && [ "$w" -le "$ncol" ]; then found=$((w - 1))
      else
        for ((k = 0; k < ncol; k++)); do [ "$(lc "${H[$k]}")" = "$(lc "$w")" ] && { found=$k; break; }; done
      fi
      [ "$found" -ge 0 ] || die "no column called '$w'. The columns are: $(IFS=,; echo "${H[*]}")"
      CI+=("$found")
    done
  else
    for ((c = 0; c < ncol; c++)); do CI+=("$c"); done
  fi

  # ---- --sort by a column (numbers sort as numbers)
  if [ -n "$sort" ] && [ "${#ORDER[@]}" -gt 1 ]; then
    local sc=-1 k numeric=1 keyed
    if is_number "$sort" && [ "$sort" -ge 1 ] && [ "$sort" -le "$ncol" ]; then sc=$((sort - 1))
    else for ((k = 0; k < ncol; k++)); do [ "$(lc "${H[$k]}")" = "$(lc "$sort")" ] && { sc=$k; break; }; done; fi
    [ "$sc" -ge 0 ] || die "no column called '$sort' to sort by. The columns are: $(IFS=,; echo "${H[*]}")"
    for r in "${ORDER[@]}"; do cell="${G[$((r * ncol + sc))]}"; [ -z "$cell" ] || is_num_cell "$cell" || numeric=0; done
    keyed=""
    for r in "${ORDER[@]}"; do
      cell="${G[$((r * ncol + sc))]}"
      if [ "$numeric" = 1 ]; then cell="${cell//,/}"; cell="${cell%\%}"; [ -z "$cell" ] && cell=0; fi
      keyed="$keyed$cell$TAB$r$NL"
    done
    ORDER=()
    local -a sflags=(-s -t "$TAB" -k1,1)
    [ "$numeric" = 1 ] && sflags+=(-g)
    [ "$rev" = 1 ] && sflags+=(-r)
    while IFS="$TAB" read -r cell r; do [ -n "$r" ] && ORDER+=("$r"); done <<EOF
$(printf '%s' "$keyed" | LC_ALL=C sort "${sflags[@]}")
EOF
  elif [ "$rev" = 1 ]; then
    local -a REV=()
    for ((k = ${#ORDER[@]} - 1; k >= 0; k--)); do REV+=("${ORDER[$k]}"); done
    ORDER=("${REV[@]}")
  fi

  # ---- other outputs (for AIs and scripts)
  case "$fmt" in
    ''|table) ;;
    json)
      printf '['
      local firstrow=1
      for r in "${ORDER[@]}"; do
        [ "$firstrow" = 1 ] || printf ','; firstrow=0
        printf '{'
        for ((k = 0; k < ${#CI[@]}; k++)); do
          c=${CI[$k]}; [ "$k" -gt 0 ] && printf ','
          json_str "${H[$c]}"; printf '%s:' "$JSON"; json_str "${G[$((r * ncol + c))]}"; printf '%s' "$JSON"
        done
        printf '}'
      done
      printf ']\n'; return 0 ;;
    csv|tsv|md)
      local out rowv q
      _emit_row() {  # uses fmt; args: cells...
        local o="" v first=1
        for v in "$@"; do
          case "$fmt" in
            csv) case "$v" in *[,\"]*|*" "*) replace_all "$v" '"' '""'; v="\"$REPLACED\"" ;; esac
                 [ "$first" = 1 ] && o="$v" || o="$o,$v" ;;
            tsv) [ "$first" = 1 ] && o="$v" || o="$o$TAB$v" ;;
            md) replace_all "$v" "|" "\\|"; o="$o| $REPLACED " ;;
          esac
          first=0
        done
        [ "$fmt" = md ] && o="$o|"
        printf '%s\n' "$o"
      }
      local -a hv=() bv=()
      for c in "${CI[@]}"; do hv+=("${H[$c]}"); done
      [ "$header" = 1 ] || [ "$fmt" = md ] && _emit_row "${hv[@]}"
      if [ "$fmt" = md ]; then out="|"; for c in "${CI[@]}"; do out="$out---|"; done; echo "$out"; fi
      for r in "${ORDER[@]}"; do
        bv=(); for c in "${CI[@]}"; do bv+=("${G[$((r * ncol + c))]}"); done
        _emit_row "${bv[@]}"
      done
      return 0 ;;
    *) die "--out can be csv, tsv, md or json" ;;
  esac

  # ---- column widths (Turkish letters and emoji measured right)
  local -a W=() NUM=()
  local k cw
  for ((k = 0; k < ${#CI[@]}; k++)); do
    c=${CI[$k]}
    str_width "${H[$c]}"; W[$k]=$WIDTH; NUM[$k]=1; cw=0
    for r in "${ORDER[@]}"; do
      cell="${G[$((r * ncol + c))]}"
      str_width "$cell"; [ "$WIDTH" -gt "${W[$k]}" ] && W[$k]=$WIDTH
      if [ -n "$cell" ]; then is_num_cell "$cell" || NUM[$k]=0; cw=1; fi
    done
    [ "$cw" = 0 ] && NUM[$k]=0
  done
  # fit the terminal: shrink the widest columns first
  local total maxw=0 widest cols_now
  if [ -t 1 ]; then cols_now="$(stty size </dev/tty 2>/dev/null)"; cols_now="${cols_now##* }"; fi
  is_number "$cols_now" || cols_now="${COLUMNS:-0}"
  is_number "$cols_now" || cols_now=0
  if [ "$cols_now" -gt 20 ]; then
    while :; do
      total=1; widest=0; maxw=0
      for ((k = 0; k < ${#W[@]}; k++)); do
        total=$((total + W[k] + 3))
        [ "${W[$k]}" -gt "$maxw" ] && { maxw=${W[$k]}; widest=$k; }
      done
      [ "$total" -le "$cols_now" ] || [ "$maxw" -le 4 ] && break
      W[$widest]=$((W[widest] - 1))
    done
  fi

  # ---- draw
  local utf=0
  case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in *[Uu][Tt][Ff]-8*|*[Uu][Tt][Ff]8*) utf=1 ;; esac
  [ -z "$style" ] && { [ "$utf" = 1 ] && style=box || style=ascii; }
  local tl tm tr ml mm mr bl bm br hz vt
  if [ "$style" = box ]; then tl="┌" tm="┬" tr="┐" ml="├" mm="┼" mr="┤" bl="└" bm="┴" br="┘" hz="─" vt="│"
  else tl="+" tm="+" tr="+" ml="+" mm="+" mr="+" bl="+" bm="+" br="+" hz="-" vt="|"; fi
  _rule() {  # left mid right
    local o="$1" k seg
    for ((k = 0; k < ${#W[@]}; k++)); do
      printf -v seg '%*s' $((W[k] + 2)) ''; replace_all "$seg" " " "$hz"
      o="$o$REPLACED"; [ "$k" -lt $((${#W[@]} - 1)) ] && o="$o$2"
    done
    printf '%s%s\n' "$o" "$3"
  }
  _cells() {  # bold(0/1) then the row's values
    local b="$1" o k v pad; shift
    if [ "$style" = plain ]; then o=""; else o="$vt"; fi
    k=0
    for v in "$@"; do
      clip "$v" "${W[$k]}"; v="$CLIPPED"
      str_width "$v"; printf -v pad '%*s' $((W[k] - WIDTH)) ''
      if [ "$b" = 1 ]; then v="$C_B$v$C_R"; fi
      if [ "${NUM[$k]}" = 1 ] && [ "$b" != 1 ]; then v="$pad$v"; else v="$v$pad"; fi
      if [ "$style" = plain ]; then o="$o$v  "; else o="$o $v $vt"; fi
      k=$((k + 1))
    done
    [ "$style" = plain ] && o="${o%"${o##*[! ]}"}"
    printf '%s\n' "$o"
  }
  local -a hv=() bv=()
  for c in "${CI[@]}"; do hv+=("${H[$c]}"); done
  [ -n "$title" ] && printf '%s%s%s\n' "$C_B" "$title" "$C_R"
  [ "$style" != plain ] && _rule "$tl" "$tm" "$tr"
  if [ "$header" = 1 ]; then
    _cells 1 "${hv[@]}"
    [ "$style" != plain ] && _rule "$ml" "$mm" "$mr"
  fi
  for r in "${ORDER[@]}"; do
    bv=(); for c in "${CI[@]}"; do bv+=("${G[$((r * ncol + c))]}"); done
    _cells 0 "${bv[@]}"
  done
  [ "$style" != plain ] && _rule "$bl" "$bm" "$br"
  return 0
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
  local slug="$1" title="$2" dir="$3" f text
  [ -n "$slug" ] || die "usage: qc new <name> [\"Title\"] [folder] [--template T] [--host user@pc]"
  valid_slug "$slug" || die "'$slug' can't be a project name. Use letters, digits, - or _, not only digits, and not a qc word like list or add."
  mkdir -p "$QC_PROJECTS" || die "can't create $QC_PROJECTS"
  f="$QC_PROJECTS/$slug.qc"
  [ -e "$f" ] && die "project '$slug' already exists: $f"
  case "$title$dir$OPT_HOST" in *"$NL"*) die "title, folder and host must be one line" ;; esac
  if [ -n "$OPT_TEMPLATE" ]; then
    text="$(template_text "$OPT_TEMPLATE")" || die "no template called '$OPT_TEMPLATE'. See: qc templates"
    replace_all "$text" "%TITLE%" "${title:-$slug}"; replace_all "$REPLACED" "%SLUG%" "$slug"; text="$REPLACED"
    if [ -n "$dir" ]; then replace_all "$text" "%DIR%" "$dir"; text="$REPLACED"
    else text="$(printf '%s\n' "$text" | grep -v '^dir = %DIR%$')"; fi
    {
      printf '%s\n' "$text" | sed -n '1,/^title = /p'
      if [ -n "$OPT_HOST" ]; then echo "host = $OPT_HOST"; fi
      printf '%s\n' "$text" | sed '1,/^title = /d'
    } > "$f" || die "can't write $f"
  else
    {
      echo "# qc project file. Format: run 'qc guide'."
      echo "title = ${title:-$slug}"
      if [ -n "$dir" ]; then echo "dir = $dir"; fi
      if [ -n "$OPT_HOST" ]; then echo "host = $OPT_HOST"; fi
    } > "$f" || die "can't write $f"
  fi
  log_change new "$slug" "${title:-$slug}"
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
  trim "${1%%"$NL"*}"
  case "$TRIMMED" in @*) die "a command can't start with @ (that's how options are written)" ;; esac
}

_append_command() {  # file label cmd
  local f="$1" label="$2" cmd="$3" lastsect=""
  if [ -s "$f" ] && [ "$(tail -c 1 "$f" | od -An -c | tr -d ' ')" != '\n' ]; then echo >> "$f"; fi
  if [ -n "$OPT_SECTION" ]; then
    lastsect="$(grep -E '^[[:space:]]*\[=+' "$f" | tail -n 1 | sed -E 's/^[[:space:]]*\[=+[[:space:]]*//; s/[[:space:]]*=*\][[:space:]]*$//')"
  fi
  {
    if [ -n "$OPT_SECTION" ] && [ "$lastsect" != "$OPT_SECTION" ]; then echo ""; echo "[== $OPT_SECTION ==]"; fi
    echo ""
    echo "# added by $(who) on $(date '+%Y-%m-%d')"
    echo "[$label]"
    if [ -n "$OPT_DESC" ]; then echo "@desc $OPT_DESC"; fi
    if [ "$OPT_TABLE" = 1 ]; then echo "@table"; fi
    if [ "$OPT_BG" = 1 ]; then echo "@background"; fi
    if [ "$OPT_RCON" = 1 ]; then echo "@rcon"; fi
    printf '%s\n' "$cmd"
  } >> "$f"
}

cmd_add() {
  local proj="$1" label="$2" cmd="$3" f was_trusted i
  [ -n "$proj" ] && [ -n "$label" ] || die "usage: qc add <project> \"Label\" \"command\"   (use - as the command to read it from stdin)"
  if [ "$cmd" = "-" ] || { [ -z "$cmd" ] && [ ! -t 0 ]; }; then cmd="$(cat)"; fi
  trim "$cmd"; [ -n "$TRIMMED" ] || die "the command is empty"
  case "$label$OPT_DESC$OPT_SECTION" in *"$NL"*) die "the label, description and section must be one line" ;; esac
  trim "$label"; label="$TRIMMED"
  [ "$ADD_ASK" = 1 ] && [ "${label#!}" = "$label" ] && label="!$label"
  case "$label" in '['*|*']'|=*) die "the label can't start with [ or =, or end with ]" ;; esac
  check_command_text "$cmd"
  load_projects
  resolve_project "$proj"
  f="${P_FILES[$RP_INDEX]}"; PJ_SLUG="${P_SLUGS[$RP_INDEX]}"; was_trusted="${P_TRUST[$RP_INDEX]}"
  load_project "$f"
  for ((i = 0; i < ${#C_LABELS[@]}; i++)); do
    [ "$(lc "${C_LABELS[$i]}")" = "$(lc "$(strip_bang "$label")")" ] && die "'$PJ_SLUG' already has a command called \"$(strip_bang "$label")\" (number $((i + 1)))"
  done
  with_lock "$f" _append_command "$f" "$label" "$cmd" || die "can't write $f"
  load_project "$f"
  # A .qc that was trusted stays trusted after qc itself changes it.
  [ "$PJ_SLUG" = "." ] && [ "$was_trusted" = 1 ] && trust_file "$f"
  log_change add "$PJ_SLUG" "$(strip_bang "$label")"
  note "added \"$(strip_bang "$label")\" to '$PJ_SLUG' as number ${#C_LABELS[@]}"
}

_remove_lines() {  # file from to (1-based, inclusive)
  local f="$1" tmp="$1.qc-tmp.$$"
  awk -v a="$2" -v b="$3" 'NR < a || NR > b' "$f" > "$tmp" && mv "$tmp" "$f"
}

cmd_rm() {
  local proj="$1" which="$2" f from to total prev
  [ -n "$proj" ] && [ -n "$which" ] || die "usage: qc rm <project> <number|label>"
  load_projects; open_project "$proj"; resolve_command "$which"
  f="$PJ_FILE"
  from="${C_LINE[$RC_INDEX]}"
  total=$(wc -l < "$f" | tr -d ' ')
  # the block ends just before the next [header] line (or a comment right above it)
  to=$(awk -v s="$from" 'NR > s { t = $0; sub(/^[[:space:]]+/, "", t); sub(/[[:space:]]+$/, "", t)
         if (t ~ /^\[[^] \t[]/ && t ~ /\]$/) { print (c ? c : NR) - 1; exit }
         if (t ~ /^#/) { if (!c) c = NR } else if (t != "") c = 0 }' "$f")
  [ -z "$to" ] && to=$((total + 1))
  [ "$to" -lt "$from" ] && to=$from
  prev=$(sed -n "$((from - 1))p" "$f" 2>/dev/null)
  case "$prev" in '# added by '*) from=$((from - 1)) ;; esac
  with_lock "$f" _remove_lines "$f" "$from" "$to" || die "can't change $f"
  [ "$PJ_SLUG" = "." ] && trust_file "$f"
  log_change rm "$PJ_SLUG" "${C_LABELS[$RC_INDEX]}"
  note "removed \"${C_LABELS[$RC_INDEX]}\" from '$PJ_SLUG'"
}

json_bool() { if [ "$1" = 1 ]; then printf true; else printf false; fi; }

json_project() {  # the loaded project as JSON -> stdout
  local i j
  json_str "$PJ_SLUG"; printf '{"name":%s' "$JSON"
  json_str "$PJ_TITLE"; printf ',"title":%s' "$JSON"
  json_str "${PJ_DIR_EXPANDED:-$PJ_DIR}"; printf ',"dir":%s' "$JSON"
  json_str "$PJ_HOST"; printf ',"host":%s' "$JSON"
  json_str "$PJ_DESC"; printf ',"description":%s' "$JSON"
  json_str "$PJ_FILE"; printf ',"file":%s,"commands":[' "$JSON"
  for ((i = 0; i < ${#C_LABELS[@]}; i++)); do
    [ "$i" -gt 0 ] && printf ','
    printf '{"number":%s' "$((i + 1))"
    json_str "${C_LABELS[$i]}"; printf ',"label":%s' "$JSON"
    json_str "${C_CMDS[$i]}"; printf ',"command":%s' "$JSON"
    json_str "${C_DESC[$i]}"; printf ',"description":%s' "$JSON"
    json_str "${C_SECT[$i]}"; printf ',"section":%s' "$JSON"
    printf ',"asks_first":%s,"background":%s,"rcon":%s,"table":%s' "$(json_bool "${C_ASK[$i]}")" "$(json_bool "${C_BG[$i]}")" "$(json_bool "${C_RCON[$i]}")" "$( [ -n "${C_TABLE[$i]}" ] && printf true || printf false)"
    placeholders_in "${C_CMDS[$i]}"; printf ',"values":['
    for ((j = 0; j < ${#PH_NAMES[@]}; j++)); do
      [ "$j" -gt 0 ] && printf ','
      json_str "${PH_NAMES[$j]}"; printf '{"name":%s' "$JSON"; json_str "${PH_DEFS[$j]}"; printf ',"default":%s}' "$JSON"
    done
    printf ']}'
  done
  printf ']}'
}

cmd_list() {
  local i j sect=""
  load_projects
  if [ -n "$1" ]; then
    open_project "$1"
    if [ "$JSON_OUT" = 1 ]; then json_project; echo; return; fi
    printf '%s%s%s  (%s)\n' "$C_B" "$PJ_TITLE" "$C_R" "$PJ_SLUG"
    [ -n "$PJ_DESC" ] && printf '  %s\n' "$PJ_DESC"
    [ -n "$PJ_HOST" ] && printf '  %shost:   %s%s\n' "$C_DIM" "$PJ_HOST" "$C_R"
    printf '  %sfolder: %s%s\n' "$C_DIM" "${PJ_DIR_EXPANDED:-${PJ_DIR:-(wherever qc is run)}}" "$C_R"
    printf '  %sfile:   %s%s\n' "$C_DIM" "$PJ_FILE" "$C_R"
    [ "${#C_LABELS[@]}" -eq 0 ] && echo "  (no commands yet)"
    for ((i = 0; i < ${#C_LABELS[@]}; i++)); do
      if [ -n "${C_SECT[$i]}" ] && [ "${C_SECT[$i]}" != "$sect" ]; then printf '  %s── %s%s\n' "$C_CYN" "${C_SECT[$i]}" "$C_R"; fi
      sect="${C_SECT[$i]}"
      printf '%4s  %s%s' "$((i + 1))" "${C_LABELS[$i]}" "$(asks_first "${C_ASK[$i]}")"
      [ "${C_BG[$i]}" = 1 ] && printf '  %s(background)%s' "$C_DIM" "$C_R"
      [ -n "${C_TABLE[$i]}" ] && printf '  %s(shows a table)%s' "$C_DIM" "$C_R"
      echo
      [ -n "${C_DESC[$i]}" ] && printf '        %s%s%s\n' "$C_CYN" "${C_DESC[$i]}" "$C_R"
      if [ "${C_RCON[$i]}" = 1 ]; then printf '%s' "${C_CMDS[$i]}" | sed "s/^/        ${C_DIM}rcon> /;s/\$/${C_R}/"
      else printf '%s' "${C_CMDS[$i]}" | sed "s/^/        ${C_DIM}\$ /;s/\$/${C_R}/"; fi
      echo
    done
    return
  fi
  if [ "$JSON_OUT" = 1 ]; then
    printf '{"version":"%s","projects":[' "$QC_VERSION"
    for ((i = 0; i < ${#P_SLUGS[@]}; i++)); do
      [ "$i" -gt 0 ] && printf ','
      if [ "${P_TRUST[$i]}" = 1 ]; then
        PJ_SLUG="${P_SLUGS[$i]}"; load_project "${P_FILES[$i]}"; [ -z "$PJ_TITLE" ] && PJ_TITLE="$PJ_SLUG"
        printf '{"number":%s,"trusted":true,' "$((i + 1))"; json_project | sed 's/^{//'
      else
        json_str "${P_SLUGS[$i]}"; printf '{"number":%s,"trusted":false,"name":%s' "$((i + 1))" "$JSON"
        json_str "${P_FILES[$i]}"; printf ',"file":%s,"commands":[]}' "$JSON"
      fi
    done
    printf ']}\n'; return
  fi
  if [ "${#P_SLUGS[@]}" -eq 0 ]; then
    echo "No projects yet. Make one with: qc new <name> \"Title\" [folder]"
    echo "Projects live in: $QC_PROJECTS"
    return
  fi
  for ((i = 0; i < ${#P_SLUGS[@]}; i++)); do
    printf '%4s  %s%s%s  (%s)\n' "$((i + 1))" "$C_B" "${P_TITLES[$i]}" "$C_R" "${P_SLUGS[$i]}"
    if [ "${P_TRUST[$i]}" != 1 ]; then echo "        (not trusted yet: read the file, then run qc trust)"; continue; fi
    load_project "${P_FILES[$i]}"
    [ "${#C_LABELS[@]}" -eq 0 ] && echo "        (no commands yet)"
    for ((j = 0; j < ${#C_LABELS[@]}; j++)); do
      printf '        %s. %s%s\n' "$((j + 1))" "${C_LABELS[$j]}" "$(asks_first "${C_ASK[$j]}")"
    done
  done
  printf '\n%sRun one with: qc <project> <number>, e.g. qc %s 1%s\n' "$C_DIM" "${P_SLUGS[0]}" "$C_R"
}

cmd_show() {
  [ -n "$1" ] && [ -n "$2" ] || die "usage: qc show <project> <number|label>"
  load_projects; open_project "$1"; resolve_command "$2"
  printf '%s\n' "${C_CMDS[$RC_INDEX]}"
}

cmd_history() {
  local n="${1:-20}" t s l rc f v first=1
  is_number "$n" || n=20
  if [ ! -f "$QC_STATE/history" ]; then
    if [ "$JSON_OUT" = 1 ]; then echo "[]"; else echo "Nothing has run yet."; fi
    return
  fi
  if [ "$JSON_OUT" = 1 ]; then
    printf '['
    while IFS="$TAB" read -r t s l rc f v; do
      [ -n "$t" ] || continue
      [ "$first" = 1 ] || printf ','; first=0
      json_str "$t"; printf '{"time":%s' "$JSON"; json_str "$s"; printf ',"project":%s' "$JSON"
      json_str "$l"; printf ',"label":%s' "$JSON"; json_str "$rc"; printf ',"result":%s}' "$JSON"
    done <<EOF
$(tail -n "$n" "$QC_STATE/history")
EOF
    printf ']\n'; return
  fi
  while IFS="$TAB" read -r t s l rc f v; do
    [ -n "$t" ] || continue
    case "$rc" in
      0) printf '%s✓%s %s  %s › %s\n' "$C_GRN" "$C_R" "$t" "$s" "$l" ;;
      bg:0) printf '%s&%s %s  %s › %s  %s(started in the background)%s\n' "$C_CYN" "$C_R" "$t" "$s" "$l" "$C_DIM" "$C_R" ;;
      *) printf '%s✖%s %s  %s › %s  %s(code %s)%s\n' "$C_RED" "$C_R" "$t" "$s" "$l" "$C_DIM" "${rc#bg:}" "$C_R" ;;
    esac
  done <<EOF
$(tail -n "$n" "$QC_STATE/history")
EOF
}

cmd_again() {
  local last t s l rc f v pair
  [ -s "$QC_STATE/history" ] || die "nothing has run yet"
  last="$(tail -n 1 "$QC_STATE/history")"
  IFS="$TAB" read -r t s l rc f v <<EOF
$last
EOF
  open_project_file "$f"
  V_NAMES=(); V_VALS=()
  while [ -n "$v" ]; do
    pair="${v%%"$US"*}"
    case "$v" in *"$US"*) v="${v#*"$US"}" ;; *) v="" ;; esac
    [ -n "$pair" ] && set_value "${pair%%=*}" "${pair#*=}"
  done
  run_label "$l"
  exit "$RUN_RC"
}

cmd_recent() {
  local i
  recent_list
  [ "${#R_FILES[@]}" -eq 0 ] && { echo "No favorites or recent commands yet."; return; }
  for ((i = 0; i < ${#R_FILES[@]}; i++)); do
    if [ "${R_FAV[$i]}" = 1 ]; then printf '%s★%s %s\n' "$C_YEL" "$C_R" "${R_TITLES[$i]}"; else printf '  %s\n' "${R_TITLES[$i]}"; fi
  done
}

cmd_fav() {
  [ -n "$1" ] && [ -n "$2" ] || die "usage: qc fav <project> <number|label>   (adds or removes a favorite)"
  load_projects; open_project "$1"; resolve_command "$2"
  toggle_fav "$PJ_FILE" "${C_LABELS[$RC_INDEX]}"
  if [ "$FAV_NOW" = 1 ]; then note "★ \"${C_LABELS[$RC_INDEX]}\" is a favorite now"; else note "\"${C_LABELS[$RC_INDEX]}\" is no longer a favorite"; fi
}

cmd_check() {
  local i j k problems=0 total=0 d rest bad
  local -a issues
  load_projects
  [ "${#P_FILES[@]}" -eq 0 ] && { echo "No projects to check."; return 0; }
  for ((i = 0; i < ${#P_FILES[@]}; i++)); do
    if [ "${P_TRUST[$i]}" != 1 ]; then printf '%s?%s %s  not trusted yet, so not checked\n' "$C_YEL" "$C_R" "${P_SLUGS[$i]}"; continue; fi
    PJ_SLUG="${P_SLUGS[$i]}"; load_project "${P_FILES[$i]}"
    issues=("${PJ_WARN[@]}")
    for ((j = 0; j < ${#C_LABELS[@]}; j++)); do
      for ((k = j + 1; k < ${#C_LABELS[@]}; k++)); do
        [ "$(lc "${C_LABELS[$j]}")" = "$(lc "${C_LABELS[$k]}")" ] && issues+=("two commands are called \"${C_LABELS[$j]}\" (numbers $((j + 1)) and $((k + 1))); only the first can be run by name")
      done
      case "${C_CMDS[$j]}" in *'{{'*)
        rest="${C_CMDS[$j]}"
        while [[ $rest =~ $RE_PH ]]; do rest="${rest/"${BASH_REMATCH[0]}"/}"; done
        if [[ $rest =~ \{\{[A-Za-z_] ]]; then issues+=("\"${C_LABELS[$j]}\": a {{...}} value has a mistake (write {{name}} or {{name:default}})"); fi ;;
      esac
      if [ "${C_RCON[$j]}" = 1 ] && [ -z "$PJ_HOST" ] && ! command -v python3 >/dev/null 2>&1; then issues+=("\"${C_LABELS[$j]}\" uses RCON, which needs python3"); fi
      if [ "${C_BG[$j]}" = 1 ] && [ -z "$PJ_HOST" ] && ! command -v tmux >/dev/null 2>&1 && ! command -v screen >/dev/null 2>&1; then
        issues+=("note: \"${C_LABELS[$j]}\" runs in the background; without tmux or screen it uses nohup and a log file")
      fi
    done
    if [ -z "$PJ_HOST" ] && [ -n "$PJ_DIR_EXPANDED" ] && [ ! -d "$PJ_DIR_EXPANDED" ]; then issues+=("folder not found: $PJ_DIR_EXPANDED"); fi
    if [ -n "$PJ_HOST" ] && ! command -v ssh >/dev/null 2>&1; then issues+=("host is set but ssh isn't installed"); fi
    total=$((total + 1))
    bad=0
    for d in "${issues[@]}"; do case "$d" in note:*) ;; *) bad=1 ;; esac; done
    if [ "$bad" = 0 ]; then
      printf '%s✓%s %s  (%s commands)\n' "$C_GRN" "$C_R" "${P_SLUGS[$i]}" "${#C_LABELS[@]}"
    else
      printf '%s✖%s %s  %s\n' "$C_RED" "$C_R" "${P_SLUGS[$i]}" "${P_FILES[$i]}"
    fi
    for d in "${issues[@]}"; do
      case "$d" in note:*) printf '    %s%s%s\n' "$C_DIM" "$d" "$C_R" ;; *) printf '    - %s\n' "$d"; problems=$((problems + 1)) ;; esac
    done
  done
  echo
  if [ "$problems" -eq 0 ]; then echo "All $total project files look right."; return 0; fi
  echo "$problems problem(s) found."; return 1
}

cmd_log() {
  local n="${1:-30}" t w a p l
  [ -f "$QC_STATE/changes.log" ] || { echo "No changes logged yet."; return; }
  is_number "$n" || n=30
  while IFS="$TAB" read -r t w a p l; do
    [ -n "$t" ] && printf '%s  %-12s %-9s %s › %s\n' "$t" "$w" "$a" "$p" "$l"
  done <<EOF
$(tail -n "$n" "$QC_STATE/changes.log")
EOF
}

# ---- import (mostly for AIs): commands from package.json, Makefile, compose files...
cmd_import() {
  local proj="" dir="" f pm="npm" added=0 skipped=0 i j dirabs name a exists=0 have
  for a in "$@"; do
    if [ -z "$dir" ] && [ -d "$a" ]; then dir="$a"; elif [ -z "$proj" ]; then proj="$a"; else dir="$a"; fi
  done
  dir="${dir:-.}"
  dirabs="$(cd "$dir" 2>/dev/null && pwd)" || die "no folder $dir"
  IMP_L=(); IMP_C=(); IMP_S=()
  if [ -f "$dirabs/package.json" ]; then
    [ -f "$dirabs/pnpm-lock.yaml" ] && pm=pnpm
    [ -f "$dirabs/yarn.lock" ] && pm=yarn
    { [ -f "$dirabs/bun.lockb" ] || [ -f "$dirabs/bun.lock" ]; } && pm=bun
    while IFS= read -r name; do
      [ -n "$name" ] || continue
      IMP_L+=("$pm: $name"); IMP_C+=("$pm run $name"); IMP_S+=("From package.json")
    done <<EOF
$(if command -v python3 >/dev/null 2>&1; then
    python3 -c 'import json,sys
try: print("\n".join(json.load(open(sys.argv[1])).get("scripts",{}).keys()))
except Exception: pass' "$dirabs/package.json"
  else
    awk '/"scripts"[[:space:]]*:[[:space:]]*\{/ { s = 1; next } s && /\}/ { s = 0 } s && match($0, /"[^"]+"[[:space:]]*:/) { k = substr($0, RSTART + 1, RLENGTH - 1); sub(/"[[:space:]]*:$/, "", k); print k }' "$dirabs/package.json"
  fi)
EOF
  fi
  for f in Makefile makefile GNUmakefile; do
    [ -f "$dirabs/$f" ] || continue
    while IFS= read -r name; do
      [ -n "$name" ] && { IMP_L+=("make $name"); IMP_C+=("make $name"); IMP_S+=("From the Makefile"); }
    done <<EOF
$(awk -F: '/^[A-Za-z0-9][A-Za-z0-9_.\/-]*:([^=]|$)/ && $1 !~ /^\./ && $1 !~ /%/ { if (!seen[$1]++) print $1 }' "$dirabs/$f")
EOF
    break
  done
  for f in compose.yaml compose.yml docker-compose.yml docker-compose.yaml; do
    [ -f "$dirabs/$f" ] || continue
    IMP_L+=("Compose: start" "Compose: status" "Compose: logs" "Compose: restart" "!Compose: stop")
    IMP_C+=("docker compose up -d" "docker compose ps" "docker compose logs -f --tail=100" "docker compose restart" "docker compose down")
    IMP_S+=("From $f" "From $f" "From $f" "From $f" "From $f")
    break
  done
  for f in justfile Justfile; do
    [ -f "$dirabs/$f" ] || continue
    while IFS= read -r name; do
      [ -n "$name" ] && { IMP_L+=("just $name"); IMP_C+=("just $name"); IMP_S+=("From the justfile"); }
    done <<EOF
$(awk '/^[A-Za-z][A-Za-z0-9_-]*([[:space:]][^:=]*)?:([^=]|$)/ { n = $0; sub(/[[:space:]:].*/, "", n); if (!seen[n]++) print n }' "$dirabs/$f")
EOF
    break
  done
  if [ -f "$dirabs/Cargo.toml" ]; then IMP_L+=("cargo build" "cargo test" "cargo run"); IMP_C+=("cargo build" "cargo test" "cargo run"); IMP_S+=("From Cargo.toml" "From Cargo.toml" "From Cargo.toml"); fi
  if [ -f "$dirabs/go.mod" ]; then IMP_L+=("go build" "go test"); IMP_C+=("go build ./..." "go test ./..."); IMP_S+=("From go.mod" "From go.mod"); fi
  [ "${#IMP_L[@]}" -eq 0 ] && die "found nothing to import in $dirabs (looked for package.json, Makefile, compose files, justfile, Cargo.toml, go.mod)"

  if [ -z "$proj" ]; then slugify "${dirabs##*/}"; proj="${SLUG:-imported}"; fi
  load_projects
  for ((i = 0; i < ${#P_SLUGS[@]}; i++)); do [ "${P_SLUGS[$i]}" = "$proj" ] && exists=1; done
  if [ "$DRY_RUN" = 1 ]; then
    if [ "$exists" = 1 ]; then echo "(dry run) Would add to project '$proj':"; else echo "(dry run) Would make project '$proj' (folder $dirabs) with:"; fi
    for ((i = 0; i < ${#IMP_L[@]}; i++)); do printf '  %-28s $ %s\n' "$(strip_bang "${IMP_L[$i]}")" "${IMP_C[$i]}"; done
    return
  fi
  [ "$exists" = 0 ] && cmd_new "$proj" "${dirabs##*/}" "$dirabs"
  load_projects; resolve_project "$proj"; PJ_SLUG="$proj"; load_project "${P_FILES[$RP_INDEX]}"
  for ((i = 0; i < ${#IMP_L[@]}; i++)); do
    have=0
    for ((j = 0; j < ${#C_CMDS[@]}; j++)); do [ "${C_CMDS[$j]}" = "${IMP_C[$i]}" ] && have=1; done
    for ((j = 0; j < ${#C_LABELS[@]}; j++)); do [ "${C_LABELS[$j]}" = "$(strip_bang "${IMP_L[$i]}")" ] && have=1; done
    if [ "$have" = 1 ]; then skipped=$((skipped + 1)); continue; fi
    OPT_SECTION="${IMP_S[$i]}"
    with_lock "${P_FILES[$RP_INDEX]}" _append_command "${P_FILES[$RP_INDEX]}" "${IMP_L[$i]}" "${IMP_C[$i]}"
    added=$((added + 1))
  done
  log_change import "$proj" "$added commands from $dirabs"
  if [ "$skipped" -gt 0 ]; then note "imported $added command(s) into '$proj' and skipped $skipped already there. See: qc list $proj"
  else note "imported $added command(s) into '$proj'. See: qc list $proj"; fi
}

# ---- tab completion
cmd_completion() {
  case "$1" in
    bash) cat <<'EOF'
# qc tab completion for bash
_qc() {
  local cur="${COMP_WORDS[COMP_CWORD]}" words=() w i
  for ((i = 1; i < COMP_CWORD; i++)); do w="${COMP_WORDS[$i]}"; case "$w" in -*) ;; *) words+=("$w") ;; esac; done
  local subs="list new add rm show edit path guide history again recent fav status check trust import templates completion doctor update schedule unschedule sync log mcp rcon table help"
  case "${#words[@]}" in
    0) COMPREPLY=( $(compgen -W "$(qc __complete projects 2>/dev/null) $subs" -- "$cur") ) ;;
    1) case "${words[0]}" in
         list|ls|show|rm|fav|edit|path|status|rcon|schedule|add) COMPREPLY=( $(compgen -W "$(qc __complete projects 2>/dev/null)" -- "$cur") ) ;;
         completion) COMPREPLY=( $(compgen -W "bash zsh fish" -- "$cur") ) ;;
         new|import|templates|again|recent|check|log|history|doctor|update|sync|mcp|trust|help|guide|unschedule) ;;
         *) COMPREPLY=( $(compgen -W "$(qc __complete numbers "${words[0]}" 2>/dev/null)" -- "$cur") ) ;;
       esac ;;
    2) case "${words[0]}" in
         show|rm|fav|schedule) COMPREPLY=( $(compgen -W "$(qc __complete numbers "${words[1]}" 2>/dev/null)" -- "$cur") ) ;;
       esac ;;
  esac
}
complete -F _qc qc
EOF
    ;;
    zsh) cat <<'EOF'
# qc tab completion for zsh
(( $+functions[compdef] )) || { autoload -Uz compinit && compinit; }
_qc() {
  local -a args projs cmds subs
  local w
  for w in ${words[2,CURRENT-1]}; do [[ $w == -* ]] || args+=("$w"); done
  subs=(list new add rm show edit path guide history again recent fav status check trust import templates completion doctor update schedule unschedule sync log mcp rcon table help)
  if (( ${#args} == 0 )); then
    projs=("${(@f)$(qc __complete projects-described 2>/dev/null)}")
    _describe 'project' projs; compadd -a subs
  elif (( ${#args} == 1 )); then
    case $args[1] in
      list|ls|show|rm|fav|edit|path|status|rcon|schedule|add)
        projs=("${(@f)$(qc __complete projects-described 2>/dev/null)}"); _describe 'project' projs ;;
      completion) compadd bash zsh fish ;;
      new|import|templates|again|recent|check|log|history|doctor|update|sync|mcp|trust|help|guide|unschedule) ;;
      *) cmds=("${(@f)$(qc __complete commands "$args[1]" 2>/dev/null)}"); _describe -V 'command' cmds ;;
    esac
  elif (( ${#args} == 2 )); then
    case $args[1] in
      show|rm|fav|schedule) cmds=("${(@f)$(qc __complete commands "$args[2]" 2>/dev/null)}"); _describe -V 'command' cmds ;;
    esac
  fi
}
compdef _qc qc
EOF
    ;;
    fish) cat <<'EOF'
# qc tab completion for fish
function __qc_args
    set -l t (commandline -opc); set -e t[1]
    for w in $t; string match -q -- '-*' $w; or echo $w; end
end
complete -c qc -f
complete -c qc -n 'test (count (__qc_args)) -eq 0' -a '(qc __complete projects-fish)'
complete -c qc -n 'test (count (__qc_args)) -eq 0' -a 'list new add rm show edit path guide history again recent fav status check trust import templates completion doctor update schedule unschedule sync log mcp rcon table help'
complete -c qc -n 'test (count (__qc_args)) -eq 1; and contains -- (__qc_args)[1] list ls show rm fav edit path status rcon schedule add' -a '(qc __complete projects-fish)'
complete -c qc -n 'test (count (__qc_args)) -eq 1; and not contains -- (__qc_args)[1] list ls show rm fav edit path status rcon schedule add new import templates again recent check log history doctor update sync mcp trust help guide unschedule completion' -a '(qc __complete commands-fish (__qc_args)[1])'
complete -c qc -n 'test (count (__qc_args)) -eq 2; and contains -- (__qc_args)[1] show rm fav schedule' -a '(qc __complete commands-fish (__qc_args)[2])'
EOF
    ;;
    *) die "usage: qc completion bash|zsh|fish" ;;
  esac
}

cmd___complete() {  # hidden helper for the completion scripts (never asks anything)
  local i l
  load_projects
  case "$1" in
    projects) for ((i = 0; i < ${#P_SLUGS[@]}; i++)); do [ "${P_SLUGS[$i]}" != "." ] && echo "${P_SLUGS[$i]}"; done ;;
    projects-described)
      for ((i = 0; i < ${#P_SLUGS[@]}; i++)); do
        [ "${P_SLUGS[$i]}" = "." ] && continue
        replace_all "${P_TITLES[$i]}" ":" "\\:"; echo "${P_SLUGS[$i]}:$REPLACED"
      done ;;
    projects-fish) for ((i = 0; i < ${#P_SLUGS[@]}; i++)); do [ "${P_SLUGS[$i]}" != "." ] && printf '%s\t%s\n' "${P_SLUGS[$i]}" "${P_TITLES[$i]}"; done ;;
    numbers|commands|commands-fish)
      [ -n "$2" ] || return 0
      ( resolve_project "$2" ) >/dev/null 2>&1 || return 0
      resolve_project "$2"
      [ "${P_TRUST[$RP_INDEX]}" = 1 ] || return 0
      PJ_SLUG="${P_SLUGS[$RP_INDEX]}"; load_project "${P_FILES[$RP_INDEX]}"
      for ((i = 0; i < ${#C_LABELS[@]}; i++)); do
        l="${C_LABELS[$i]}"
        case "$1" in
          numbers) echo "$((i + 1))" ;;
          commands) replace_all "$l" ":" "\\:"; echo "$((i + 1)):$REPLACED" ;;
          commands-fish) printf '%s\t%s\n' "$((i + 1))" "$l" ;;
        esac
      done ;;
  esac
  return 0
}

# ---- doctor: what qc sees on this machine
cmd_doctor() {
  local t ok="${C_GRN}✓${C_R}" no="${C_YEL}–${C_R}"
  echo "${C_B}qc $QC_VERSION${C_R}  ($QC_SELF)"
  echo "bash:     $BASH_VERSION"
  echo "system:   $(uname -sr 2>/dev/null)"
  echo "terminal: TERM=${TERM:-?}${TERM_PROGRAM:+, $TERM_PROGRAM}"
  case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in
    *[Uu][Tt][Ff]-8*|*[Uu][Tt][Ff]8*) echo "letters:  UTF-8 $ok (Turkish letters and emoji line up)" ;;
    *) echo "letters:  ${C_YEL}not UTF-8${C_R} (set LANG=en_US.UTF-8 or tr_TR.UTF-8 so labels line up)" ;;
  esac
  if [ -n "${TMUX:-}" ]; then
    t="$(tmux show-options -gv mouse 2>/dev/null)"
    if [ "$t" = on ]; then echo "tmux:     inside tmux with mouse on $ok (clicks reach qc)"
    else echo "tmux:     inside tmux with mouse ${C_YEL}off${C_R}: clicks won't reach qc. Add 'set -g mouse on' to ~/.tmux.conf"; fi
  fi
  [ -n "${STY:-}" ] && echo "screen:   inside GNU screen (clicks may not reach qc; typing works)"
  [ -n "${SSH_CONNECTION:-}" ] && echo "ssh:      connected over SSH (clicks work if your terminal app sends them)"
  [ -n "${QC_NO_MOUSE:-}" ] && echo "mouse:    turned off by QC_NO_MOUSE"
  echo "tools:"
  for t in ssh tmux screen python3 git curl crontab base64 nc; do
    if command -v "$t" >/dev/null 2>&1; then printf '  %s %s\n' "$ok" "$t"; else
      case "$t" in
        ssh) printf '  %s ssh (needed for host = ...)\n' "$no" ;;
        tmux) printf '  %s tmux (background runs use screen or nohup instead)\n' "$no" ;;
        python3) printf '  %s python3 (needed for RCON and the MCP server)\n' "$no" ;;
        git) printf '  %s git (needed for qc sync)\n' "$no" ;;
        curl) printf '  %s curl (needed for qc update)\n' "$no" ;;
        crontab) printf '  %s crontab (needed for qc schedule)\n' "$no" ;;
        *) printf '  %s %s\n' "$no" "$t" ;;
      esac
    fi
  done
  case ":$PATH:" in *":$QC_SELF_DIR:"*) echo "PATH:     $ok $QC_SELF_DIR is on your PATH" ;; *) echo "PATH:     ${C_YEL}$QC_SELF_DIR isn't on your PATH${C_R}" ;; esac
  echo "projects: $QC_PROJECTS"
  echo "state:    $QC_STATE"
  echo
  cmd_check
}

# ---- update
cmd_update() {
  local ans
  case "$QC_SELF" in *Cellar*|*/homebrew/*|*linuxbrew*) echo "qc was installed with Homebrew. Update it with: brew upgrade qc"; return 0 ;; esac
  command -v curl >/dev/null 2>&1 || die "qc update needs curl"
  echo "This downloads the newest qc from github.com/$QC_REPO and runs its installer."
  if [ -t 0 ] && [ "$ASSUME_YES" != 1 ]; then
    printf 'Go ahead? [y/N] '; IFS= read -r ans
    case "$ans" in y|Y|yes|YES) ;; *) echo "Cancelled."; return 1 ;; esac
  fi
  curl -fsSL "https://raw.githubusercontent.com/$QC_REPO/main/get.sh" | QC_BIN="$QC_SELF_DIR" bash -s -- --no-path
}

# ---- schedules (cron)
cmd_schedule() {
  local proj="$1" which="$2" when="$3" line label cur logd j
  command -v crontab >/dev/null 2>&1 || die "this computer has no crontab, so qc can't schedule commands"
  if [ "$proj" = list ] || [ -z "$proj" ]; then
    cur="$(crontab -l 2>/dev/null | grep -F '# qc:')"
    [ -z "$cur" ] && { echo "Nothing scheduled. Add one with: qc schedule <project> <number> \"0 4 * * *\""; return 0; }
    printf '%s\n' "$cur" | awk '{ n++; c = $0; sub(/.*# qc:/, "", c); w = $0; sub(/[[:space:]]+PATH=.*/, "", w); printf "%3d  %-16s %s\n", n, w, c }'
    return 0
  fi
  [ -n "$which" ] && [ -n "$when" ] || die "usage: qc schedule <project> <number|label> \"<when>\"   e.g. \"0 4 * * *\" = every day at 04:00, or @daily, @hourly, @reboot"
  case "$when" in
    @reboot|@yearly|@annually|@monthly|@weekly|@daily|@midnight|@hourly) ;;
    *) set -f; set -- $when; set +f; [ "$#" -eq 5 ] || die "\"$when\" isn't a cron time. Use 5 fields like \"0 4 * * *\" (minute hour day month weekday) or @daily" ;;
  esac
  load_projects; open_project "$proj"; resolve_command "$which"
  label="${C_LABELS[$RC_INDEX]}"
  placeholders_in "${C_CMDS[$RC_INDEX]}"
  for ((j = 0; j < ${#PH_DEFS[@]}; j++)); do
    [ -z "${PH_DEFS[$j]}" ] && die "\"$label\" asks for {{${PH_NAMES[$j]}}}, which needs a default ({{${PH_NAMES[$j]}:value}}) to run on a schedule"
  done
  logd="$QC_STATE/logs"; mkdir -p "$logd"
  sq "$label"; local ql="$SQ"; sq "$PJ_FILE"; local qf="$SQ"; sq "$QC_SELF"; local qs="$SQ"
  line="$when PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:\$HOME/.local/bin QC_NO_NOTIFY=1 $qs -y run-file $qf $ql >> '$logd/schedule.log' 2>&1 # qc:$PJ_SLUG > $label"
  { crontab -l 2>/dev/null; echo "$line"; } | crontab - || die "couldn't save the schedule"
  log_change schedule "$PJ_SLUG" "$label ($when)"
  note "scheduled \"$label\" ($when). Output goes to $logd/schedule.log. See all with: qc schedule list"
}

cmd_unschedule() {
  local n="$1" keep
  command -v crontab >/dev/null 2>&1 || die "this computer has no crontab"
  is_number "$n" || die "usage: qc unschedule <number from qc schedule list>"
  keep="$(crontab -l 2>/dev/null | awk -v n="$n" '/# qc:/ { c++; if (c == n) { gone = 1; next } } { print } END { if (!gone) exit 3 }')" || die "there's no schedule number $n. See: qc schedule list"
  printf '%s\n' "$keep" | crontab - || die "couldn't change the schedules"
  note "removed schedule $n"
}

# ---- sync projects with a git repository
cmd_sync() {
  command -v git >/dev/null 2>&1 || die "qc sync needs git"
  mkdir -p "$QC_PROJECTS"
  if [ "$1" = init ]; then
    [ -n "$2" ] || die "usage: qc sync init <git repository address>   (make an empty private repository first)"
    if [ ! -d "$QC_PROJECTS/.git" ]; then git -C "$QC_PROJECTS" init -q && git -C "$QC_PROJECTS" checkout -q -b main 2>/dev/null; fi
    git -C "$QC_PROJECTS" remote remove origin 2>/dev/null
    git -C "$QC_PROJECTS" remote add origin "$2" || die "couldn't add the repository"
    git -C "$QC_PROJECTS" add -A
    git -C "$QC_PROJECTS" -c user.name="${USER:-qc}" -c user.email="qc@localhost" commit -qm "qc projects from $(hostname 2>/dev/null)" >/dev/null 2>&1
    if git -C "$QC_PROJECTS" ls-remote --exit-code origin main >/dev/null 2>&1; then
      git -C "$QC_PROJECTS" -c user.name="${USER:-qc}" -c user.email="qc@localhost" pull -q --rebase origin main 2>/dev/null \
        || git -C "$QC_PROJECTS" -c user.name="${USER:-qc}" -c user.email="qc@localhost" pull -q --no-rebase --allow-unrelated-histories origin main \
        || die "couldn't merge with the repository. Fix it in $QC_PROJECTS, then run qc sync"
    fi
    git -C "$QC_PROJECTS" push -q -u origin main || die "couldn't push to $2"
    note "projects are synced with $2. Run qc sync on each computer to stay up to date."
    return 0
  fi
  [ -d "$QC_PROJECTS/.git" ] || die "sync isn't set up yet. Run: qc sync init <git repository address>"
  git -C "$QC_PROJECTS" add -A
  git -C "$QC_PROJECTS" diff --cached --quiet || git -C "$QC_PROJECTS" -c user.name="${USER:-qc}" -c user.email="qc@localhost" commit -qm "qc projects from $(hostname 2>/dev/null)" >/dev/null
  git -C "$QC_PROJECTS" -c user.name="${USER:-qc}" -c user.email="qc@localhost" pull -q --rebase || die "couldn't get changes from your other computers. Fix it in $QC_PROJECTS"
  git -C "$QC_PROJECTS" push -q || die "couldn't send your changes"
  note "projects synced"
}

cmd_mcp() {
  local f
  for f in "$QC_SELF_DIR/mcp/qc_mcp.py" "$QC_SELF_DIR/../share/qc/mcp/qc_mcp.py" "$QC_HOME/mcp/qc_mcp.py"; do
    if [ -f "$f" ]; then
      command -v python3 >/dev/null 2>&1 || die "the MCP server needs python3"
      QC_BIN="$QC_SELF" exec python3 "$f"
    fi
  done
  die "can't find qc_mcp.py. Reinstall qc with its install.sh."
}

cmd_rcon() {
  local proj="$1" d; shift
  [ -n "$proj" ] && [ "$#" -gt 0 ] || die "usage: qc rcon <project> <minecraft command>   e.g. qc rcon skybound say hello"
  load_projects; open_project "$proj"
  d="$PJ_DIR_EXPANDED"; [ -n "$PJ_HOST" ] && d="$PJ_DIR"
  build_script "$*" "$d" 1
  if [ "$DRY_RUN" = 1 ]; then echo "(dry run, nothing sent) would send over RCON to $PJ_TITLE: $*"; return 0; fi
  exec_script "$SCRIPT"; exit "$RUN_RC"
}

cmd_help() {
  cat <<EOF
${C_B}qc${C_R} - quick commands (version $QC_VERSION)

  qc                         open the menu: pick a project, then a command
  qc <project>               open one project's commands
  qc <project> <n|label> [name=value ...]
                             run a command right away (e.g. qc skybound 1)
  qc -n <project> <n>        dry run: show exactly what would run, run nothing
  qc -t <project> <n>        show this run's output as a table
  qc again                   run the last command again
  qc list [project] [--json] print projects and their numbered commands
  qc show <project> <n>      print a command without running it

  Adding
  qc new <name> ["Title"] [folder] [--template T] [--host user@pc]
  qc add <project> "Label" "command"   (- reads the command from stdin)
         options: --ask --background --rcon --table --desc "..." --section "..." --by "name"
  qc rm <project> <n|label>  remove a command
  qc import [project] [folder]   commands from package.json, Makefile, compose...
  qc templates               ready-made projects (Minecraft, Docker, Proxmox...)
  qc edit [project]          open a project file in your editor

  Everyday
  qc history [n]   qc recent   qc fav <project> <n>   qc status [project]
  qc rcon <project> <minecraft command>
  qc table [file]            draw CSV, tabs, | rows, JSON or column output as a table
         e.g. docker ps | qc table    qc table "Name|Port" "mc|25565"
         options: --sort col -r --cols a,b --sep X --no-header --title T
                  --ascii --plain --out csv|tsv|md|json
  qc schedule <project> <n> "0 4 * * *"   qc schedule list   qc unschedule <n>
  qc sync init <git address>   qc sync

  Upkeep
  qc check   qc doctor   qc log   qc trust   qc update   qc path [project]
  qc completion bash|zsh|fish   qc mcp   qc guide (the format, for AIs)

  In the menu: type the number (it runs at once), click it, or use the arrow
  keys and Enter. / searches, b goes back, * marks a favorite, q quits.

  Projects live in: $QC_PROJECTS
  A .qc file in the current folder shows up as project "." once you trust it.
  Settings: QC_HOME, QC_NO_MOUSE=1, QC_STAY=1, QC_SHELL, QC_NOTIFY_AFTER (seconds, default 20), NO_COLOR=1.
EOF
}

cmd_guide() {
  local f
  for f in "$QC_SELF_DIR/AI_GUIDE.md" "$QC_HOME/AI_GUIDE.md" "$QC_SELF_DIR/../share/qc/AI_GUIDE.md"; do
    if [ -f "$f" ]; then cat "$f"; return 0; fi
  done
  echo "The guide is AI_GUIDE.md in the qc repository: https://github.com/$QC_REPO"
}

# ---------------------------------------------------------------- main
ASSUME_YES=0; DRY_RUN=0; JSON_OUT=0; ADD_ASK=0; OPT_BG=0; OPT_RCON=0; TRUST_FLAG=0; OPT_TABLE=0
OPT_DESC=""; OPT_SECTION=""; OPT_TEMPLATE=""; OPT_HOST=""
ARGS=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    -y|--yes) ASSUME_YES=1 ;;
    -n|--dry-run) DRY_RUN=1 ;;
    --json) JSON_OUT=1 ;;
    --ask|--confirm) ADD_ASK=1 ;;
    --background|--bg) OPT_BG=1 ;;
    --rcon) OPT_RCON=1 ;;
    -t|--table) OPT_TABLE=1 ;;
    --trust) TRUST_FLAG=1 ;;
    --desc|--description) shift; OPT_DESC="$1" ;;
    --section) shift; OPT_SECTION="$1" ;;
    --template) shift; OPT_TEMPLATE="$1" ;;
    --host) shift; OPT_HOST="$1" ;;
    --by) shift; QC_BY="$1" ;;
    --) shift; while [ "$#" -gt 0 ]; do ARGS+=("$1"); shift; done; break ;;
    *) ARGS+=("$1") ;;
  esac
  shift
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
  history) cmd_history "$2" ;;
  again) cmd_again ;;
  recent) cmd_recent ;;
  fav) shift; cmd_fav "$@" ;;
  status) cmd_status "$2" ;;
  check) cmd_check ;;
  trust) cmd_trust "$2" ;;
  import) shift; cmd_import "$@" ;;
  templates) cmd_templates ;;
  completion) cmd_completion "$2" ;;
  __complete) shift; cmd___complete "$@" ;;
  doctor) cmd_doctor ;;
  update) cmd_update ;;
  schedule) shift; cmd_schedule "$@" ;;
  unschedule) cmd_unschedule "$2" ;;
  sync) shift; cmd_sync "$@" ;;
  log) cmd_log "$2" ;;
  mcp) cmd_mcp ;;
  rcon) shift; cmd_rcon "$@" ;;
  table) shift; cmd_table "$@" ;;
  path)
    if [ -n "$2" ]; then load_projects; resolve_project "$2"; echo "${P_FILES[$RP_INDEX]}"; else echo "$QC_PROJECTS"; fi ;;
  edit)
    if [ -n "$2" ]; then load_projects; resolve_project "$2"; edit_file "${P_FILES[$RP_INDEX]}"
    else mkdir -p "$QC_PROJECTS"; edit_file "$QC_PROJECTS"; fi ;;
  run-file)  # used by schedules: qc -y run-file <file> <label>
    open_project_file "$2"; run_label "$3"; exit "$RUN_RC" ;;
  *)
    [ "$1" = run ] && shift
    load_projects
    if [ -n "$2" ]; then
      open_project "$1"; resolve_command "$2"
      shift 2
      for a in "$@"; do
        case "$a" in *=*) set_value "${a%%=*}" "${a#*=}" ;; *) die "extra word '$a'. Values go like name=value" ;; esac
      done
      run_command "$RC_INDEX"; exit "$RUN_RC"
    elif [ -t 0 ] && [ -t 1 ]; then
      interactive "$1"
    else
      cmd_list "$1"
    fi ;;
esac
