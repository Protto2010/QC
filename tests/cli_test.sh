#!/usr/bin/env bash
# Tests qc's non-interactive commands. Usage: tests/cli_test.sh [path/to/qc]
QC="${1:-$(dirname "$0")/../qc}"; QC="$(cd "$(dirname "$QC")" && pwd)/$(basename "$QC")"
export QC_HOME="$(mktemp -d)/qc"; W="$(mktemp -d)"
pass=0; fail=0
t() {  # t "name" expected-output command...
  local name="$1" want="$2"; shift 2
  local got; got="$("$@" 2>/dev/null </dev/null)"
  if [ "$got" = "$want" ]; then pass=$((pass+1)); echo "PASS $name"
  else fail=$((fail+1)); echo "FAIL $name"; echo "  want: $want"; echo "  got:  $got"; fi
}
rc() { "$@" >/dev/null 2>&1 </dev/null; echo $?; }

bash "$QC" new srv "My server" "$W" 2>/dev/null
bash "$QC" add srv "Where" 'pwd' 2>/dev/null
bash "$QC" add srv "Env" 'echo "$QC_PROJECT $QC_PROJECT_DIR"' 2>/dev/null
printf '%s\n' 'echo a' 'echo b' | bash "$QC" add srv "Two lines" - 2>/dev/null
bash "$QC" add srv '!Danger' 'echo boom' 2>/dev/null
bash "$QC" add srv "Fails" 'exit 7' 2>/dev/null

t "run by number in the project folder" "$W" bash "$QC" srv 1
t "QC_PROJECT and QC_PROJECT_DIR are set" "srv $W" bash "$QC" srv 2
t "multi-line command" "a
b" bash "$QC" srv 3
t "run by label prefix, any case" "a
b" bash "$QC" SRV two
t "project by number" "$W" bash "$QC" 1 1
t "! command refused without -y" "" bash "$QC" srv danger
t "! command runs with -y" "boom" bash "$QC" -y srv danger
t "exit code passes through" "7" rc bash "$QC" srv fails
t "show prints without running" 'echo "$QC_PROJECT $QC_PROJECT_DIR"' bash "$QC" show srv 2
t "unknown project fails" "1" rc bash "$QC" nope 1
t "unknown command fails" "1" rc bash "$QC" srv 99
t "reserved name refused" "1" rc bash "$QC" new list
t "duplicate project refused" "1" rc bash "$QC" new srv
t "# line refused" "1" rc bash "$QC" add srv x '# hi'
t "header-like line refused" "1" rc bash "$QC" add srv x $'echo\n[Hi]'
bash "$QC" rm srv 3 2>/dev/null
t "rm removes the command and renumbers" "boom" bash "$QC" -y srv 3
t "bare qc with no terminal prints the list" "1" sh -c "bash '$QC' | grep -c 'My server'"
printf 'title = CRLF\r\n\r\n[Hi]\r\necho crlf\r\n' > "$QC_HOME/projects/crlf.qc"
t "Windows line endings are fine" "crlf" bash "$QC" crlf 1
mkdir -p "$W/repo"; printf 'title = Repo\n\n[Here]\npwd\n' > "$W/repo/.qc"
t "local .qc runs in its own folder" "$W/repo" sh -c "cd '$W/repo' && bash '$QC' . 1"

echo; echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
