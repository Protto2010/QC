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
