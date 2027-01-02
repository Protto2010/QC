# qc guide for AI assistants

qc ("quick commands") is a terminal menu. The user types `qc`, picks a
project by number, then a command by number, and it runs. You can add
projects and commands so the user (and you) can run them in one step,
which saves tokens: `qc <project> <number>` instead of retyping commands.

## Fastest way in

```
qc list --json                   # everything, as JSON (read this first)
qc <project> <n> [name=value]    # run command n, filling {{name}} values
qc -n <project> <n>              # dry run: print exactly what would run
qc -t <project> <n>              # show this run's output as a table
qc <project> <n> -- more words   # extra words go on the end of the command
qc last [project] [n]            # what a command printed last time (don't run it again)
qc note <project> "fact"         # leave a note for the next person or AI
some-command | qc table          # draw any CSV, tabs, | rows, JSON or columns as a table
qc add <project> "Label" "cmd" --by "<your name>"   # save a new command
qc import --by "<your name>" <folder>   # save package.json/Makefile/compose... commands
qc save <project> "Label" -- <command>  # same as qc add, command after --
qc learn --json                  # commands the user types often that aren't saved yet
```

If your app supports MCP, `qc mcp` is an MCP server (stdio) with the tools
qc_list, qc_run, qc_add, qc_new, qc_show, qc_history, qc_status, qc_import.
Example for Claude Desktop or Claude Code: `{"command": "qc", "args": ["mcp"]}`.

## Where things live

- One file per project: `~/.config/qc/projects/<name>.qc`
  (or `$QC_HOME/projects/<name>.qc`; `qc path <project>` prints it).
- Optional per-folder file: `.qc` in a project's own folder. It shows up
  as project "." when qc is run from that folder, and its commands run in
  that folder. qc asks the user before it runs a `.qc` it hasn't seen or
  one that changed (someone else could have written it). After the user
  has read it, `qc trust` accepts it. Never trust one for the user.
- Commands are numbered in the order they appear in the file, starting at
  1. `qc add` adds at the END so existing numbers don't change.
- History, favorites and the change log are in `~/.local/state/qc/`.

## File format

New files start with `format = 1`. qc warns when a file says a higher number.

```
# Lines starting with # are comments.
title = Skybound server          # shown in the menu
dir = ~/servers/skybound         # folder commands run in (optional)
description = NeoForge 1.21.1    # optional, shown under the title
host = demir@homepc              # optional: run every command over SSH there
ssh = -p 2222                    # optional extra ssh options
status = nc -z 127.0.0.1 25565   # optional: exit 0 = up (green dot in the menu)
env JAVA_OPTS = -Xmx6G           # optional environment variables
envfile = .env                   # optional file of NAME=value lines
stay = no                        # yes = go back to the menu after a command

[== Server ==]                   # a section heading (numbers run straight through)

[Start server]
@desc Starts it in tmux; watch it with "Open the console"
@background
./run.sh nogui

[Say something]
@rcon
say {{message}}

[Back up the world]
@notify
tar -czf "backups/world-$(date +%F).tar.gz" world

[!Wipe the test world]
rm -rf world-test
```

Rules:
- Settings (`key = value`) come before the first `[Label]`.
- `[Label]` on its own line starts a command. Everything after it, up to
  the next `[Label]`, is the command. Several lines run as one bash script.
- `[== Name ==]` is a section heading, not a command.
- Options go right under the label, before the command:
  `@desc text` (a note shown in the menu), `@background` (runs in a tmux
  session, else screen, else nohup with a log), `@rcon` (each line is a
  Minecraft console command sent over RCON, using rcon.port and
  rcon.password from server.properties in the folder), `@notify` (a sound
  and desktop notice when it ends; long runs get one anyway), `@ask` (same
  as `!`), `@dir sub/folder`, `@table [options]` (shows the output as a
  table; options as for `qc table`, e.g. `@table --sort cpu -r`),
  `@then 2, 3` (runs those commands after this one works; with @then the
  command lines can be left out), `@key r` (the letter runs it in the menu),
  `@timeout 5m`, `@retry 2`, `@log` (colours errors and warnings),
  `@watch 2` (redraws every 2 seconds), `@dash` (shown in `qc dash`).
- More settings: `hosts = pc, vm` (runs each command on all of them),
  `shell = zsh`, `metric players = <command that prints a number>`,
  `backups = backups/*.tar.gz` and `backup_days = 2`.
- `{{name:pick:command}}` asks the user to pick from the lines the command
  prints (the first word of the line is the value). `{{secret:name}}` is a
  password saved with `qc secret set name`. Never write a secret into a file.
- Host names saved with `qc hosts add pc user@address` work in `host =`.
- `{{name}}` or `{{name:default}}` is a value asked for when it runs (or
  passed as `name=value`). Values reach the command as variables, so
  quotes and `$` in them are safe. Don't put `{{name}}` inside 'single
  quotes'; use "double quotes".
- A label that starts with `!` asks "Run it? [y/N]" first. Use it for
  anything destructive. Non-interactive runs need `-y`, and you should only
  pass `-y` after the user said yes. With `qc add`, pass `--ask` instead of
  typing `!` (a `!` inside double quotes can trigger the shell's history).
- A command line must not start with `#` and must not look like `[Label]`,
  and a command's first line must not start with `@`.
  (`[ -f x ]` and `[[ ... ]]` are fine.)
- With `host`, `dir` and `~` mean the folder on that host.
- Commands run with `bash -c`. QC_PROJECT and QC_PROJECT_DIR are set.

## Commands for you to use (no menu, safe to script)

```
qc list [project] [--json]       # projects and numbered commands
qc show <project> <n>            # print command n without running it
qc <project> <n|label>           # run it now (add -y for ! commands)
qc -n <project> <n|label>        # dry run
qc new <name> "Title" [folder] [--host user@pc] [--template T]
qc templates                     # minecraft-java, docker-compose, systemd, proxmox...
qc add <project> "Label" "cmd"   # options: --ask --background --rcon
                                 #   --desc "note" --section "Name" --by "you"
printf '%s\n' 'line 1' 'line 2' | qc add <project> "Label" -   # multi-line
qc rm <project> <n|label>        # remove a command
qc import [project] <folder>     # add -n first to see what it would add
qc check                         # find mistakes in project files
qc table [file] [--sort col] [-r] [--cols a,b] [--out json|csv|tsv|md]
qc table "Name|Port" "mc|25565"  # rows straight from the arguments
                                 # also --where cpu>50 --warn cpu>80 --bars cpu --total
qc dash [project] --once         # status, charts and @dash tables, printed once
qc hosts   qc ping   qc push <project|host> <file> [path]   qc pull ...
qc undo [project]                # put back a project file as it was before the last change
qc history [n] [--json]   qc again   qc status [--json]   qc log
```

`qc add` takes a lock on the file, so two AIs adding at once is safe. If
you edit a .qc file by hand instead, run `qc check` afterwards.

## On Windows

The same project files and commands work in qc for Windows (PowerShell).
Commands in a project run in PowerShell there unless the project says
`shell = bash`, `shell = wsl` or `shell = cmd`, or has a `host`. So write a
project's commands for the computer that runs them: PowerShell for a Windows
project, bash for a Mac, Linux or `host = ...` project. `qc`, `qc list --json`
and `qc add` behave the same. From cmd or another program, call `qc.cmd`.

## Good habits

- Run `qc list --json` first so you don't add a duplicate (qc refuses two
  commands with the same label in one project).
- Keep labels short and clear: "Restart server", "Tail logs", "Backup world".
- Pass `--by` with your name, so `qc log` and the file show who added what.
- Tell the user the number you added, e.g. "Added as qc skybound 4".
- Don't put passwords, tokens or keys in .qc files. Use `envfile` for them.
- Mark anything that deletes, wipes, stops or overwrites with `--ask`.
- Use `qc -n` to show the user what a command will do before running it.
- For commands that print lists (usage, players, containers), add
  `--table` so the user sees a table. Print rows as CSV, tabs or `a|b`
  lines, with a header row first, and qc lines them up.
