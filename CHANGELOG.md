# What changed in qc

## 1.5.0
- qc for Windows is now the full qc: every command and option from the Mac and Linux qc, in PowerShell 5.1 and 7.
- One-line install in PowerShell: `irm https://raw.githubusercontent.com/Protto2010/QC/main/get.ps1 | iex`. `qc.cmd` runs it from cmd.
- Schedules use Task Scheduler, secrets use Windows' own encryption, notices show as Windows notifications.
- Tab completion, `qc save` and `qc learn` in PowerShell; `shell = bash`, `wsl` or `cmd` per project.
- Fixed on every system: a `{{value}}` inside 'single quotes' is now filled in (it was left as a variable name).
- Tests on GitHub now run qc for Windows in PowerShell 7 and 5.1, and its menu with real key presses.

## 1.4.0
- `qc save` keeps the command you just ran. It asks only which project and a label, and offers to ask first for commands that stop or delete things.
- `qc learn` finds commands you type often in your zsh, bash or fish history and offers to save them. It skips ones that look like they hold a password or token.
- Project files now say `format = 1`, and qc warns about files written for a newer qc.
- Faster: running a command takes about a quarter of the time, and `qc list` a fifth, with many projects.
- Ctrl-C stops the running command but not qc, so its output and history are still saved.
- Fixed: table bars and sorting with units like 2G and 512M.
- A full guide on the website.
- First run with no projects now offers three ways to start: learn from your history, a project for this folder, or a template.
- New tests: qc save in a real bash and zsh, and a speed check that fails if qc gets slow.
- qc save in zsh (the Mac default) and fish now finds the command you just ran (fish gets functions/qc.fish).
- zsh completion no longer stops to warn about folder permissions (compinit -i).


## 1.3.0
- Tables: `--where` keeps matching rows, `--warn` and `--good` colour cells, `--bars` draws small bars, `--total` adds a totals row, `--save` and `--copy`.
- `qc -w 2 <project> <n>` (or `@watch 2`) runs a command again and again and redraws it.
- `qc dash` shows a live dashboard; `metric name = command` with `qc sample` and `qc chart` keeps small charts.
- `qc alerts on` sends a notice when a server goes down; `qc uptime` shows how long each one has been up.
- `@log` colours errors and warnings; `command | qc colorlog` does the same for any output.
- `backups = ...` with `qc backups` warns when the newest backup is too old.
- `hosts = pc, vm` runs a command on several computers at once; `qc hosts` saves host names.
- `qc push`, `qc pull` and `qc ping`. Tab completes saved hosts and names from ~/.ssh/config.
- `{{name:pick:command}}` lets you choose a value from a list (the Proxmox template uses it for VMs).
- `@then` chains commands, `@key r` gives a command its own key, `qc <p> <n> -- words` passes extra words.
- `qc last` shows what a command printed last time. `@timeout` and `@retry` set time limits and retries.
- `{{secret:name}}` with `qc secret set` keeps passwords in the Keychain (or another secret store).
- `qc share` and `qc get` pass projects around, with the trust check. `qc note` keeps notes. `qc undo` puts back the last change.
- Plugins: `qc plugins new <name>` makes your own `qc <name>` command.
- A Windows (PowerShell) version in `windows/`.
- qc checks once a day for a newer version and says so in the menu. `qc update --check` looks now and shows what changed.

## 1.2.0
- `qc table` draws CSV, tab-separated text, `|` rows, JSON and column output as a table.
- `@table`, `qc -t` and the `t` key show a command's output as a table.

## 1.1.0
- SSH hosts, `{{values}}`, background runs, search, favorites, sections, tab completion, JSON output, an MCP server, the trust check, RCON, templates, schedules, sync, Homebrew and more.

## 1.0.0
- The first qc: numbered projects and commands, clicks, and `qc add` for AIs.
