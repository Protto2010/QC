# qc — quick commands

Type `qc`, pick a project, pick a command, and it runs. One keypress
instead of typing (or asking an AI to type) the same commands again.

```
 qc Skybound server
 ~/servers/skybound

 ▌ 1  Restart server       ▐
   2  Server status
   3  Follow the log
   4  Back up the world
   5  Stop server

 $ sudo systemctl restart skybound

 type a number or click · ↑↓ Enter · b back · a add · e edit · q quit
```

Works on macOS and Linux with the bash that's already there (macOS's old
bash 3.2 included). Nothing else to install.

## Install

```
git clone https://github.com/Protto2010/QC.git qc
cd qc
./install.sh
```

(Or download the ZIP from GitHub's green Code button, unzip it, and run
`./install.sh` inside. To update later: `git pull && ./install.sh`.)

This copies `qc` to `~/.local/bin`, and if that folder isn't on your PATH
yet, adds one line to `~/.zshrc` (Mac) or `~/.bashrc` (Linux). Open a new
terminal afterwards. Options: `./install.sh --no-path` to skip the PATH
line, `./install.sh --uninstall` to remove it (your projects stay).

Do this on each computer you want it on (your Mac and the Linux PC).

## Use

| You type | What happens |
|---|---|
| `qc` | Project menu, then command menu |
| `1` (in a menu) | Runs item 1 at once. With 10+ items, `1` waits a moment for a second digit, then Enter |
| click an item | Same as typing its number (where your terminal sends clicks) |
| ↑ ↓ and Enter | Move and pick |
| `b` / `0` / ← | Back |
| `q` | Quit |
| `a` / `e` | Add a command / edit the project file |
| `qc skybound` | Straight to that project's commands |
| `qc skybound 1` | Runs command 1 with no menu |
| `qc skybound restart` | Runs the command whose label starts with "restart" |
| `qc list` | Everything, numbered |

After a command finishes, qc exits. Put `stay = yes` in a project file (or
set `QC_STAY=1`) to come back to the menu instead.

## Adding projects and commands

```
qc new skybound "Skybound server" ~/servers/skybound
qc add skybound "Restart server" "sudo systemctl restart skybound"
```

Or edit the files directly: each project is one text file in
`~/.config/qc/projects/`. `examples/minecraft-server.qc` is a template.

```
title = Skybound server
dir = ~/servers/skybound

[Restart server]
sudo systemctl restart skybound

[!Stop server]
sudo systemctl stop skybound
```

A label starting with `!` asks "Run it? [y/N]" first. From the command
line, use `qc add --ask skybound "Stop server" "..."` for that.

You can also put a `.qc` file in any folder; when you run `qc` there, it
shows up as an extra project called `.`.

## Letting other AIs add commands

`qc guide` prints a short guide written for AI assistants (also saved as
`~/.config/qc/AI_GUIDE.md`). Paste something like this into an AI's
instructions (for example a `CLAUDE.md`):

> This machine has `qc` (quick commands). Run `qc guide` once to learn it.
> Use `qc list` to see saved commands and run them with `qc <project> <n>`.
> When we use a command more than once, save it with
> `qc add <project> "Label" "command"` and tell me its number.

## Mouse clicks

qc turns on mouse reporting, which iTerm2, macOS Terminal, GNOME Terminal,
Konsole, Windows Terminal and most others support, also over SSH. While
the menu is open, normal text selection needs Shift (Linux) or Option
(macOS) held. Don't want it? `export QC_NO_MOUSE=1`. If the menu is taller
than the window, clicks are ignored and typing still works.

## Settings

`QC_HOME` (default `~/.config/qc`), `QC_NO_MOUSE=1`, `QC_STAY=1`,
`QC_SHELL` (shell that runs commands, default `bash`), `NO_COLOR=1`.
