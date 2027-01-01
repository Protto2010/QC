# qc — quick commands

Type `qc`, pick a project, pick a command, and it runs. One keypress
instead of typing (or asking an AI to type) the same commands again.

```
 qc Skybound server
 on demir@homepc, in ~/servers/skybound

  ── Server
 ▌ 1 ★ Start server        ▐
   2   Open the console
   3   Stop server
  ── Backups
   4   Back up the world

 $ ./run.sh nogui
 Starts it in tmux. Watch it with "Open the console".

 type a number or click · ↑↓ Enter · / search · b back · a add · * favorite
```

Works on macOS and Linux (and WSL on Windows) with the bash that's already
there, macOS's old bash 3.2 included. Nothing else is needed. ssh, tmux and
python3 are used for some extras when they're installed.

## Install

One command:

```
curl -fsSL https://raw.githubusercontent.com/Protto2010/QC/main/get.sh | bash
```

Or with Homebrew:

```
brew tap protto2010/qc https://github.com/Protto2010/QC
brew install qc
```

Or by hand:

```
git clone https://github.com/Protto2010/QC.git qc
cd qc
./install.sh
```

The installer copies `qc` to `~/.local/bin`, and adds a line or two to
`~/.zshrc`, `~/.bashrc`, `~/.bash_profile` or fish's `config.fish` so the
folder is on your PATH and Tab completes project names. Open a new terminal
afterwards. `./install.sh --no-path` skips the startup files,
`./install.sh --uninstall` removes qc (your projects stay). Update later
with `qc update` (or `brew upgrade qc`).

## Use

| You type | What happens |
|---|---|
| `qc` | Project menu, then command menu |
| `1` (in a menu) | Runs item 1 at once. With 10+ items, `1` waits for a second digit or Enter |
| click an item | Same as typing its number |
| ↑ ↓, PgUp PgDn, Enter | Move and pick (long lists scroll) |
| `/` | Search: type part of a name, Enter runs the first match |
| `*` | Mark the highlighted command as a favorite |
| `r` (project menu) | Favorites and recently run commands |
| `s` (project menu) | Check the status lights again |
| `b` / `0` / ← | Back |
| `a` / `e` / `q` | Add a command / edit the project file / quit |
| `qc skybound 1` | Runs command 1 with no menu |
| `qc skybound restart` | Runs the command whose label starts with "restart" |
| `qc -n skybound 1` | Dry run: shows exactly what would run, runs nothing |
| `qc -t pelican 3` | Runs command 3 and shows its output as a table |
| `t` (command menu) | Turns table view on or off for the next command |
| `qc again` | Runs the last command again |
| `qc history` / `qc recent` | What ran lately / favorites and recent |
| `qc list` | Everything, numbered (`--json` for programs) |

After a command finishes, qc exits. Put `stay = yes` in a project file (or
set `QC_STAY=1`) to come back to the menu instead.

## Projects

```
qc new skybound "Skybound server" ~/servers/skybound
qc add skybound "Restart server" "sudo systemctl restart skybound"
qc new mc "Minecraft" ~/servers/mc --template minecraft-java
qc import ~/code/my-app        # commands from package.json, Makefile, compose...
```

Each project is one text file in `~/.config/qc/projects/`:

```
title = Skybound server
dir = ~/servers/skybound
host = demir@homepc             # run these on another computer over SSH
status = nc -z 127.0.0.1 25565  # green dot when this succeeds
env JAVA_OPTS = -Xmx6G

[== Server ==]

[Start server]
@desc Starts it in tmux. Watch it with "Open the console".
@background
./run.sh nogui

[Say something]
@rcon
say {{message}}

[!Stop server]
@rcon
stop
```

- `[Label]` starts a command, and the lines under it are the command.
- `!` in front of a label means qc asks "Run it?" first.
- `[== Name ==]` is a section heading.
- `{{name}}` or `{{name:default}}` is a value qc asks for each time (or
  pass it: `qc skybound 2 message=hello`).
- `@background` runs it in a tmux session (else screen, else nohup with a log).
- `@rcon` sends each line to the Minecraft server console over RCON. It reads
  `rcon.port` and `rcon.password` from `server.properties`. `qc rcon skybound list`
  sends one command.
- `@table` shows the output as a table (see Tables below).
- `@notify` plays a sound and shows a notice when it's done. Anything that
  takes longer than 20 seconds gets one anyway.
- `qc templates` lists ready-made projects: minecraft-java, minecraft-systemd,
  docker-compose, systemd, proxmox and node.

You can also put a `.qc` file in any folder. When you run `qc` there it shows
up as project `.`. Because a downloaded folder could contain someone else's
commands, qc shows you the file and asks before it runs one it hasn't seen
(or one that changed). `qc trust` accepts it.

## Tables

`qc table` draws data as a table. It reads CSV, tab-separated text, rows
split with `|`, Markdown tables, JSON, and column output like `docker ps`
or `df -h`. Turkish letters and emoji line up.

```
docker stats --no-stream | qc table --sort "CPU %" -r
qc table "Server|Players" "Skybound|12" "Lobby|0"
qc table usage.csv --cols name,cpu --sort cpu
```

```
┌─────────┬──────┬──────┐
│ name    │  cpu │ ram  │
├─────────┼──────┼──────┤
│ pelican │ 12.5 │ 2.1G │
│ wings   │    3 │ 512M │
└─────────┴──────┴──────┘
```

Put `@table` under a command's label and its output always shows as a
table. Options go on the same line, for example `@table --sort cpu -r`.
Other options: `--cols a,b` (pick columns), `--no-header`, `--title "..."`,
`--plain` (no lines), `--ascii`, and `--out csv|tsv|md|json` to turn the
data into another format. A command can print rows as simple `a|b` lines
and qc does the lining up:

```
[CPU and RAM usage]
@table --sort cpu -r
echo "name|cpu|ram"
docker stats --no-stream --format "{{.Name}}|{{.CPUPerc}}|{{.MemUsage}}"
```

## More

- **Schedules:** `qc schedule skybound 4 "0 4 * * *"` runs command 4 every day
  at 04:00 (cron). `qc schedule list`, `qc unschedule 1`.
- **Same projects on every computer:** make an empty private GitHub repository,
  then `qc sync init git@github.com:you/qc-projects.git` on each computer, and
  `qc sync` whenever you want to swap changes.
- **Checks:** `qc check` finds mistakes in project files. `qc doctor` shows what
  qc can use on this computer (tmux, ssh, mouse inside tmux and so on).
- **Who changed what:** `qc log` lists every add and remove with who did it.

## Letting other AIs add commands

`qc guide` prints a short guide written for AI assistants. Paste something
like this into an AI's instructions (for example a `CLAUDE.md`):

> This machine has `qc` (quick commands). Run `qc guide` once to learn it.
> Use `qc list --json` to see saved commands and run them with
> `qc <project> <n>`. When we use a command more than once, save it with
> `qc add <project> "Label" "command" --by <your name>` and tell me its number.

AI apps that support MCP can use qc directly as tools. Add this server to
the app's MCP settings (Claude Desktop, Claude Code and others):

```json
{ "mcpServers": { "qc": { "command": "qc", "args": ["mcp"] } } }
```

It can list, run (with dry runs), add and import commands. Commands marked
with `!` still need the user's yes.

## Terminals

Clicks work in iTerm2, macOS Terminal, GNOME Terminal, Konsole, Windows
Terminal, VS Code's terminal and most others, also over SSH. Inside tmux, add
`set -g mouse on` to `~/.tmux.conf`. While the menu is open, hold Shift (Linux)
or Option (macOS) to select text. `QC_NO_MOUSE=1` turns clicking off.

Turkish letters and emoji in labels line up as long as the terminal uses
UTF-8 (`qc doctor` tells you).

## Settings

`QC_HOME` (default `~/.config/qc`), `QC_NO_MOUSE=1`, `QC_STAY=1`,
`QC_SHELL` (shell that runs commands, default `bash`),
`QC_NOTIFY_AFTER` (seconds, default 20), `QC_NO_NOTIFY=1`, `NO_COLOR=1`.

## Tests

`tests/cli_test.sh` and `tests/tui_test.py` run on every change, on Linux and
on macOS with its bash 3.2. They only use harmless test commands in
temporary folders.
