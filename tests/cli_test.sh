#!/usr/bin/env bash
# Tests qc's commands without the menu. Usage: tests/cli_test.sh [path/to/qc]
# Everything runs in temporary folders with harmless test commands (echo,
# files in /tmp). ssh, crontab and notifications are faked, and the RCON
# server is a small fake one, so nothing real is touched.
QC="${1:-$(dirname "$0")/../qc}"; QC="$(cd "$(dirname "$QC")" && pwd)/$(basename "$QC")"
FAKES="$(cd "$(dirname "$0")" && pwd)/fakes"
T="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/qc-test.XXXXXX")" && pwd)"   # pwd tidies paths like /tmp//x
export QC_HOME="$T/home" QC_STATE="$T/state" NO_COLOR=1 QC_NO_NOTIFY=1
export QC_FAKE_SSH_LOG="$T/ssh.log" QC_FAKE_CRONTAB="$T/crontab" QC_FAKE_NOTIFY_LOG="$T/notify.log"
export PATH="$FAKES:$PATH"
W="$T/work"; mkdir -p "$W"
pass=0; fail=0
B="${QC_TEST_BASH:-bash}"
q() { "$B" "$QC" "$@"; }
t() {  # t "name" "expected output" command...
  local name="$1" want="$2" got; shift 2
  got="$("$@" 2>/dev/null </dev/null)"
  if [ "$got" = "$want" ]; then pass=$((pass + 1)); echo "PASS $name"
  else fail=$((fail + 1)); echo "FAIL $name"; echo "  want: $want"; echo "  got:  $got"; fi
}
has() {  # has "name" "text that must appear" command...
  local name="$1" want="$2" got; shift 2
  got="$("$@" 2>&1 </dev/null)"
  case "$got" in *"$want"*) pass=$((pass + 1)); echo "PASS $name" ;;
    *) fail=$((fail + 1)); echo "FAIL $name"; echo "  wanted to see: $want"; echo "  got: $got" | head -20 ;; esac
}
rc() { "$@" >/dev/null 2>&1 </dev/null; echo $?; }

# ---------------------------------------------------------------- basics
q new srv "My server" "$W" 2>/dev/null
q add srv "Where" 'pwd' 2>/dev/null
q add srv "Env" 'echo "$QC_PROJECT $QC_PROJECT_DIR"' 2>/dev/null
printf '%s\n' 'echo a' 'echo b' | q add srv "Two lines" - 2>/dev/null
q add --ask srv 'Danger' 'echo boom' 2>/dev/null
q add srv "Fails" 'exit 7' 2>/dev/null

t "run by number in the project folder" "$W" q srv 1
t "QC_PROJECT and QC_PROJECT_DIR are set" "srv $W" q srv 2
t "multi-line command" "a
b" q srv 3
t "run by label prefix, any case" "a
b" q SRV two
t "project by number" "$W" q 1 1
t "asks-first command refused without -y" "" q srv danger
t "asks-first command runs with -y" "boom" q -y srv danger
t "exit code passes through" "7" rc q srv fails
t "show prints without running" 'echo "$QC_PROJECT $QC_PROJECT_DIR"' q show srv 2
t "unknown project fails" "1" rc q nope 1
t "unknown command fails" "1" rc q srv 99
t "reserved name refused" "1" rc q new list
t "duplicate project refused" "1" rc q new srv
t "duplicate label refused" "1" rc q add srv "where" "pwd"
t "# line refused" "1" rc q add srv x '# hi'
t "header-like line refused" "1" rc q add srv x $'echo\n[Hi]'
t "@ first line refused" "1" rc q add srv x '@bg'
t "bare qc without a terminal prints the list" "1" sh -c "$B '$QC' | grep -c 'My server'"
printf 'title = CRLF\r\n\r\n[Hi]\r\necho crlf\r\n' > "$QC_HOME/projects/crlf.qc"
t "Windows line endings are fine" "crlf" q crlf 1

# ---------------------------------------------------------------- rm keeps the rest intact
q rm srv 3 2>/dev/null
t "rm removes the command and renumbers" "boom" q -y srv 3
t "rm removed the 'added by' line too" "0" sh -c "grep -c 'Two lines' '$QC_HOME/projects/srv.qc'"

# ---------------------------------------------------------------- dry run (6)
q add srv "Make file" "touch '$T/made-by-dry-run'" 2>/dev/null
has "dry run prints what would run" "dry run, nothing ran" q -n srv "make file"
t "dry run ran nothing" "no" sh -c "[ -e '$T/made-by-dry-run' ] && echo yes || echo no"
has "dry run of an asks-first command doesn't ask" "echo boom" q -n srv danger

# ---------------------------------------------------------------- {{values}} (2)
q add srv "Greet" 'echo "hello {{name}} from {{place:Istanbul}}"' 2>/dev/null
t "values from the command line" "hello Demir from Ankara" q srv greet name=Demir place=Ankara
t "default value used when not given" "hello Ada from Istanbul" q srv greet name=Ada
t "missing value without default fails" "1" rc q srv greet
has "missing value says how to pass it" "name=something" q srv greet
t "same value used twice is asked once" "x-x" sh -c "$B '$QC' add srv Twice 'echo {{v}}-{{v}}' 2>/dev/null; $B '$QC' srv twice v=x"
t "a value with \$(...) is never run" 'hello $(touch /tmp/qc-pwned) from Istanbul' q srv greet 'name=$(touch /tmp/qc-pwned)'
t "value with spaces and quotes" "hello it's a \"test\" from Istanbul" q srv greet "name=it's a \"test\""
t "\${HOME} style shell variables aren't values" "$HOME" sh -c "$B '$QC' add srv Home 'echo \${HOME}' 2>/dev/null; $B '$QC' srv home"

# ---------------------------------------------------------------- env and envfile (4)
mkdir -p "$W/envp"; printf 'FROM_FILE=filevalue\n' > "$W/envp/.env"
cat > "$QC_HOME/projects/envp.qc" <<EOF
title = Env project
dir = $W/envp
env GREETING = hi there
env PORT=25565
envfile = .env

[Show]
echo "\$GREETING \$PORT \$FROM_FILE"
EOF
t "env lines and envfile are loaded" "hi there 25565 filevalue" q envp 1

# ---------------------------------------------------------------- sections, notes, @dir (10, 12)
mkdir -p "$W/sect/sub"
cat > "$QC_HOME/projects/sect.qc" <<EOF
title = Sections
dir = $W/sect

[== Server ==]

[Start]
@desc Starts it
echo start

[== Backups ==]

[In sub folder]
@dir sub
pwd
EOF
t "numbers run straight through sections" "$W/sect/sub" q sect 2
has "list shows sections" "── Backups" q list sect
has "list shows notes" "Starts it" q list sect

# ---------------------------------------------------------------- history and again (5)
q srv greet name=Zed >/dev/null 2>&1
t "again repeats the last command with its values" "hello Zed from Istanbul" q again
has "history lists what ran" "srv › Greet" q history
t "history --json is valid JSON" "ok" sh -c "$B '$QC' history --json | python3 -c 'import json,sys; d=json.load(sys.stdin); print(\"ok\" if d and d[-1][\"label\"]==\"Greet\" else d)'"

# ---------------------------------------------------------------- favorites and recent (9)
q fav srv where 2>/dev/null
has "favorites show first in recent" "★ srv › Where" q recent
q fav srv where 2>/dev/null
t "fav again removes it" "0" sh -c "$B '$QC' recent | grep -c '★'"

# ---------------------------------------------------------------- JSON for AIs (19)
t "list --json is valid and complete" "ok" sh -c "$B '$QC' list --json | python3 -c '
import json,sys
d=json.load(sys.stdin)
p=[x for x in d[\"projects\"] if x[\"name\"]==\"srv\"][0]
c=[x for x in p[\"commands\"] if x[\"label\"]==\"Greet\"][0]
assert c[\"values\"]==[{\"name\":\"name\",\"default\":\"\"},{\"name\":\"place\",\"default\":\"Istanbul\"}], c
assert [x for x in p[\"commands\"] if x[\"label\"]==\"Danger\"][0][\"asks_first\"] is True
print(\"ok\")'"
t "list <project> --json is valid" "Sections" sh -c "$B '$QC' list sect --json | python3 -c 'import json,sys; print(json.load(sys.stdin)[\"title\"])'"

# ---------------------------------------------------------------- trust check for .qc files (21)
mkdir -p "$W/repo"; printf 'title = Repo\n\n[Here]\npwd\n' > "$W/repo/.qc"
t "a new .qc file is not run" "1" sh -c "cd '$W/repo' && $B '$QC' . 1 >/dev/null 2>&1; echo \$?"
has "it says how to trust it" "qc trust" sh -c "cd '$W/repo' && $B '$QC' . 1"
t "qc trust needs -y without a terminal" "1" sh -c "cd '$W/repo' && $B '$QC' trust >/dev/null 2>&1; echo \$?"
sh -c "cd '$W/repo' && $B '$QC' trust -y" >/dev/null 2>&1
t "after trusting, it runs in its own folder" "$W/repo" sh -c "cd '$W/repo' && $B '$QC' . 1"
printf '\n[Sneaky]\necho changed\n' >> "$W/repo/.qc"
t "a changed .qc file must be trusted again" "1" sh -c "cd '$W/repo' && $B '$QC' . 1 >/dev/null 2>&1; echo \$?"
sh -c "cd '$W/repo' && $B '$QC' trust -y" >/dev/null 2>&1
sh -c "cd '$W/repo' && $B '$QC' add . 'Added by qc' 'echo ok'" >/dev/null 2>&1
t "qc add keeps a trusted .qc trusted" "ok" sh -c "cd '$W/repo' && $B '$QC' . 'added by qc'"

# ---------------------------------------------------------------- change log and --by (22)
q add srv "From AI" "echo ai" --by "Claude" 2>/dev/null
has "the change log names who added it" "Claude" q log
t "the file notes who added it" "1" sh -c "grep -c '# added by Claude' '$QC_HOME/projects/srv.qc'"

# ---------------------------------------------------------------- file check (24)
cat > "$QC_HOME/projects/broken.qc" <<'EOF'
title = Broken
colour = red

[Empty]

[Bad value]
echo {{oops
EOF
t "qc check finds problems" "1" rc q check
has "qc check names an unknown setting" "unknown setting 'colour'" q check
has "qc check names an empty command" "[Empty] has no command" q check
has "qc check names a broken value" "{{...}} value has a mistake" q check
rm -f "$QC_HOME/projects/broken.qc"
q add srv "Docker format" 'docker ps --format "{{.Names}}|{{.Status}}"' 2>/dev/null
t "qc check passes on good files (docker {{.Format}} is fine)" "0" rc q check
mkdir "$QC_HOME/projects/srv.qc.lock"
has "a locked file is not written" "being changed by someone else" q add srv "Locked" "echo x"
rmdir "$QC_HOME/projects/srv.qc.lock"

# ---------------------------------------------------------------- import (23)
mkdir -p "$W/app"
cat > "$W/app/package.json" <<'EOF'
{ "name": "app", "scripts": { "dev": "vite", "build": "vite build" } }
EOF
printf 'build:\n\tgo build\n.PHONY: build\ntest: build\n\tgo test\nVAR = 1\n' > "$W/app/Makefile"
printf 'services:\n  web:\n    image: nginx\n' > "$W/app/compose.yaml"
has "import dry run lists what it would add" "npm: dev" q -n import "$W/app"
q import "$W/app" >/dev/null 2>&1
has "import made a project with npm scripts" "npm run build" q list app
has "import found Makefile targets" "make test" q list app
has "import added compose commands" "docker compose up -d" q list app
has "a second import skips what's there" "skipped" q import "$W/app"

# ---------------------------------------------------------------- templates (27)
mkdir -p "$W/mc"
q new mc "My Minecraft" "$W/mc" --template minecraft-java 2>/dev/null
has "template made a project" "Start server" q list mc
t "template file passes qc check" "0" sh -c "$B '$QC' check >/dev/null 2>&1; echo \$?"
has "template uses the project name in commands" "tmux attach -t qc-mc-start-server" q show mc "open the console"
q new pve "Proxmox" --template proxmox --host root@pve 2>/dev/null
t "template with --host keeps the host" "1" sh -c "grep -c '^host = root@pve' '$QC_HOME/projects/pve.qc'"
t "unknown template fails" "1" rc q new zz --template nope

# ---------------------------------------------------------------- remote host over ssh (1)
cat > "$QC_HOME/projects/remote.qc" <<'EOF'
title = Remote
host = me@pc
ssh = -p 2222
dir = ~/qc-remote-test
env WHO = it's me

[Where and who]
echo "$PWD|$WHO"

[Quote test]
echo 'single' "double" $((1+2))
EOF
mkdir -p "$HOME/qc-remote-test"
t "remote command runs over ssh in ~/dir" "$HOME/qc-remote-test|it's me" q remote 1
t "quotes survive the trip" "single double 3" q remote 2
t "ssh got the host" "yes" sh -c "grep -q '^host=me@pc' '$QC_FAKE_SSH_LOG' && echo yes"
has "dry run shows the ssh step" "ssh -p 2222 me@pc" q -n remote 1
rmdir "$HOME/qc-remote-test" 2>/dev/null

# ---------------------------------------------------------------- status lights (25)
cat > "$QC_HOME/projects/upp.qc" <<'EOF'
title = Up project
status = true
[X]
true
EOF
cat > "$QC_HOME/projects/downp.qc" <<'EOF'
title = Down project
status = exit 1
[X]
true
EOF
cat > "$QC_HOME/projects/slowp.qc" <<'EOF'
title = Slow project
status = sleep 30
[X]
true
EOF
has "status shows up" "Up project  (upp) up" q status
has "status shows down" "Down project  (downp) down" q status
t "status --json" "ok" sh -c "$B '$QC' status --json | python3 -c 'import json,sys; d={x[\"name\"]:x[\"status\"] for x in json.load(sys.stdin)}; print(\"ok\" if d[\"upp\"]==\"up\" and d[\"downp\"]==\"down\" and d[\"slowp\"]==\"down\" else d)'"
start=$(date +%s); q status >/dev/null 2>&1; took=$(( $(date +%s) - start ))
t "a hanging status check gives up after a few seconds" "ok" sh -c "[ $took -le 8 ] && echo ok || echo slow:$took"
rm -f "$QC_HOME/projects/upp.qc" "$QC_HOME/projects/downp.qc" "$QC_HOME/projects/slowp.qc"

# ---------------------------------------------------------------- RCON (26)
mkdir -p "$W/mcs"
python3 "$FAKES/rcon_server.py" "$T/rcon.port" secret & RCON_PID=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$T/rcon.port" ] && break; sleep 0.2; done
printf 'enable-rcon=true\nrcon.port=%s\nrcon.password=secret\n' "$(cat "$T/rcon.port")" > "$W/mcs/server.properties"
cat > "$QC_HOME/projects/mcs.qc" <<EOF
title = MC
dir = $W/mcs

[Say]
@rcon
say {{msg:hello}}
save-all
EOF
t "@rcon sends each line to the server" "ran: say hi
ran: save-all" q mcs say msg=hi
t "qc rcon sends one command" "ran: list" q rcon mcs list
printf 'enable-rcon=true\nrcon.port=%s\nrcon.password=wrong\n' "$(cat "$T/rcon.port")" > "$W/mcs/server.properties"
has "a wrong RCON password is reported" "password was refused" q rcon mcs list
kill "$RCON_PID" 2>/dev/null

# ---------------------------------------------------------------- background runs (3)
if command -v tmux >/dev/null 2>&1; then
  q add srv "Slow job" "sleep 3; echo finished > '$T/bg-done'" --background 2>/dev/null
  has "background run starts a tmux session" "started in tmux session qc-srv-slow-job" q srv "slow job"
  has "running it again says it's already running" "already running" q srv "slow job"
  sleep 4
  t "the background job finished on its own" "finished" cat "$T/bg-done"
  has "a finished session can be started again" "started in tmux session" q srv "slow job"
  tmux kill-session -t qc-srv-slow-job 2>/dev/null
fi
# without tmux or screen it falls back to nohup and a log file
NOTMUX="$T/notmux"; mkdir -p "$NOTMUX"
for d in $(printf '%s' "$PATH" | tr ':' ' '); do
  for f in "$d"/*; do
    b="${f##*/}"; case "$b" in tmux|screen) continue ;; esac
    [ -x "$f" ] && [ ! -e "$NOTMUX/$b" ] && ln -s "$f" "$NOTMUX/$b" 2>/dev/null
  done
done
q add srv "Nohup job" "echo from-nohup" --background 2>/dev/null
has "without tmux it uses nohup and a log" "Its output goes to" env PATH="$NOTMUX" "$B" "$QC" srv "nohup job"
sleep 1
t "the nohup log has the output" "from-nohup" cat "$QC_STATE/logs/qc-srv-nohup-job.log" 2>/dev/null
[ -f "$QC_STATE/logs/qc-srv-nohup-job.log" ] || t "the nohup log has the output (XDG path)" "from-nohup" cat "$HOME/.local/state/qc/logs/qc-srv-nohup-job.log"

# ---------------------------------------------------------------- done alerts (28)
q add srv "Alert me" "echo done" 2>/dev/null
cat >> "$QC_HOME/projects/srv.qc" <<'EOF'

[Alert option]
@notify
echo done
EOF
QC_NO_NOTIFY= DISPLAY=:0 q srv "alert option" >/dev/null 2>&1
t "@notify sends a desktop notification" "1" sh -c "grep -c 'Alert option finished' '$QC_FAKE_NOTIFY_LOG'"

# ---------------------------------------------------------------- schedules (29)
has "schedule adds a cron line" "scheduled \"Where\"" q schedule srv where "0 4 * * *"
has "schedule list shows it" "srv > Where" q schedule list
t "the cron line runs the command" "$W" sh -c "line=\$(grep '# qc:' '$QC_FAKE_CRONTAB' | head -n 1); cmd=\$(printf '%s' \"\$line\" | cut -d' ' -f6-); cmd=\${cmd%%>>*}; HOME='$HOME' sh -c \"\$cmd\""
t "a bad cron time is refused" "1" rc q schedule srv where "every day"
t "a command needing a value without default can't be scheduled" "1" rc q schedule srv greet "@daily"
q unschedule 1 2>/dev/null
t "unschedule removes it" "0" sh -c "grep -c '# qc:' '$QC_FAKE_CRONTAB'"

# ---------------------------------------------------------------- sync (30)
if command -v git >/dev/null 2>&1; then
  git init -q --bare "$T/sync.git"
  q sync init "$T/sync.git" >/dev/null 2>&1
  t "sync init pushed the projects" "yes" sh -c "git --git-dir='$T/sync.git' log --oneline -1 main >/dev/null 2>&1 && echo yes"
  export QC_HOME2="$T/home2"
  QC_HOME="$QC_HOME2" "$B" "$QC" sync init "$T/sync.git" >/dev/null 2>&1
  t "a second computer gets the projects" "$W" env QC_HOME="$QC_HOME2" "$B" "$QC" srv 1
  QC_HOME="$QC_HOME2" "$B" "$QC" add srv "From computer two" "echo two" >/dev/null 2>&1
  QC_HOME="$QC_HOME2" "$B" "$QC" sync >/dev/null 2>&1
  q sync >/dev/null 2>&1
  t "changes come back with qc sync" "two" q srv "from computer two"
fi

# ---------------------------------------------------------------- completion (11)
has "completion lists projects" "srv" q __complete projects
t "completion lists command numbers" "1" sh -c "$B '$QC' __complete numbers srv | head -n 1"
has "zsh completion names commands" "1:Where" q __complete commands srv
t "bash completion script is valid" "0" sh -c "$B '$QC' completion bash | bash -n; echo \$?"
t "bash completion works" "srv" "$B" -c "export PATH='$(dirname "$QC")':\$PATH; qc() { $B '$QC' \"\$@\"; }; eval \"\$($B '$QC' completion bash)\"; COMP_WORDS=(qc sr); COMP_CWORD=1; _qc; printf '%s\n' \"\${COMPREPLY[@]}\""

# ---------------------------------------------------------------- tables
export LANG=C.UTF-8
t "table from CSV with quotes, numbers right-aligned" "┌──────────────┬───────┐
│ NAME         │ CPU % │
├──────────────┼───────┤
│ pelican      │  12.5 │
│ mc, skybound │    87 │
└──────────────┴───────┘" sh -c "printf 'NAME,CPU %%\npelican,12.5\n\"mc, skybound\",87\n' | $B '$QC' table"
t "table from arguments with | and Turkish letters and emoji" "┌─────────────┬────────┐
│ Sunucu      │ Durum  │
├─────────────┼────────┤
│ Skybound 🚀 │ açık   │
│ Lobi        │ kapalı │
└─────────────┴────────┘" q table "Sunucu|Durum" "Skybound 🚀|açık" "Lobi|kapalı"
t "table from docker-style columns, sorted" "NAMES  STATUS
db     Up 5 minutes
web    Up 2 hours" sh -c "printf 'CONTAINER ID   IMAGE          STATUS         NAMES\nabc123         nginx:latest   Up 2 hours     web\ndef456         postgres:16    Up 5 minutes   db\n' | $B '$QC' table --sort names --cols names,status --plain"
t "numbers sort as numbers, -r reverses" "10
 9
 1" sh -c "printf 'n\n9\n10\n1\n' | $B '$QC' table --sort n -r --plain | tail -n 3"
t "table from JSON, --cols picks columns" "name     cpu
pelican  12.5
mc         87" sh -c "echo '[{\"name\":\"pelican\",\"cpu\":12.5,\"up\":true},{\"name\":\"mc\",\"cpu\":87,\"up\":false}]' | $B '$QC' table --cols name,cpu --plain"
t "table --json for AIs" '[{"a":"1","b":"x y"}]' sh -c "printf 'a\tb\n1\tx y\n' | $B '$QC' table --json"
t "table --out csv quotes what needs it" 'a,b
1,"x, y"' sh -c "printf 'a|b\n1|x, y\n' | $B '$QC' table --out csv"
t "markdown tables are read" "A  B
x  y" sh -c "printf '| A | B |\n|---|---|\n| x | y |\n' | $B '$QC' table --plain"
t "ascii style without UTF-8" "+---+
| A |
+---+
| x |
+---+" sh -c "printf 'A\nx\n' | LANG=C LC_ALL=C $B '$QC' table"
t "unknown column is explained" "1" rc q table --cols nope "a|b" "1|2"
printf '\n[Usage]\n@table --sort cpu -r --plain\nprintf %s\n' "'name,cpu\\nmc,87\\npelican,12.5\\nwings,3\\n'" >> "$QC_HOME/projects/srv.qc"
t "@table shows a command's output as a table" "name     cpu
mc         87
pelican  12.5
wings       3" q srv usage
printf '\n[Plain rows]\nprintf %s\n' "'a|b\\n1|2\\n'" >> "$QC_HOME/projects/srv.qc"
has "-t shows any command as a table" "│ a │ b │" q -t srv "plain rows"
t "without -t it's plain output" "a|b
1|2" q srv "plain rows"
q add srv "Tbl fail" "echo x; exit 5" --table 2>/dev/null
t "exit code passes through @table" "5" rc q srv "tbl fail"

# ---------------------------------------------------------------- MCP server (20)
if command -v python3 >/dev/null 2>&1; then
  mcp_out="$(printf '%s\n' \
    '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","clientInfo":{"name":"TestAI"}}}' \
    '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
    '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
    '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"qc_add","arguments":{"project":"srv","label":"Via MCP","command":"echo \"mcp {{word}}\""}}}' \
    '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"qc_run","arguments":{"project":"srv","command":"via mcp","values":{"word":"works"}}}}' \
    '{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"qc_run","arguments":{"project":"srv","command":"danger"}}}' \
    '{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"qc_list","arguments":{}}}' \
    '{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"qc_table","arguments":{"data":"a,b\n1,2\n","out":"json"}}}' \
    | QC_BIN="$QC" python3 "$(dirname "$QC")/mcp/qc_mcp.py")"
  t "MCP server answers every request" "ok" python3 -c '
import json,sys
r={m["id"]:m for m in map(json.loads,sys.argv[1].splitlines())}
assert r[1]["result"]["serverInfo"]["name"]=="qc"
assert len(r[2]["result"]["tools"])>=8
assert not r[3]["result"]["isError"], r[3]
assert "mcp works" in r[4]["result"]["content"][0]["text"], r[4]
assert r[5]["result"]["isError"] and "confirm" in r[5]["result"]["content"][0]["text"], r[5]
json.loads(r[6]["result"]["content"][0]["text"])
assert json.loads(r[7]["result"]["content"][0]["text"])==[{"a":"1","b":"2"}], r[7]
print("ok")' "$mcp_out"
  t "MCP adds are logged with the AI's name" "1" sh -c "grep -c 'TestAI' '$QC_HOME/projects/srv.qc'"
fi

# ---------------------------------------------------------------- doctor, help, version
has "doctor runs" "tools:" q doctor
has "help mentions dry run" "dry run" q help
t "version" "qc 1.2.0" q --version

echo; echo "$pass passed, $fail failed"
rm -rf "$T"
[ "$fail" -eq 0 ]
