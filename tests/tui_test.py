#!/usr/bin/env python3
"""Drive qc's interactive menu through a pseudo-terminal and check what runs."""
import os, pty, sys, time, select, fcntl, termios, struct, re, shutil, subprocess

QC = os.path.abspath(sys.argv[1])
SHELL = sys.argv[2] if len(sys.argv) > 2 else "bash"
HOME = "/tmp/qc-tui"

def setup():
    shutil.rmtree(HOME, ignore_errors=True)
    os.makedirs(HOME + "/work")
    env = dict(os.environ, QC_HOME=HOME, QC_STATE=HOME + "/state")
    def q(*a, inp=None):
        subprocess.run([SHELL, QC, *a], env=env, input=inp, text=True, check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    q("new", "alpha", "Alpha project", HOME + "/work")
    for i in range(1, 4):
        q("add", "alpha", f"Alpha cmd {i}", f"echo RAN-alpha-{i} in $PWD")
    q("new", "beta", "Beta project")
    for i in range(1, 13):   # 12 commands, to test two-digit numbers
        q("add", "beta", f"Beta cmd {i}", f"echo RAN-beta-{i}")
    q("add", "alpha", "!Danger", "echo RAN-danger")

def session(keys, args=(), rows=40, cols=100, env_extra=None):
    pid, fd = pty.fork()
    if pid == 0:
        env = dict(os.environ, QC_HOME=HOME, QC_STATE=HOME + "/state", TERM="xterm-256color", QC_NO_NOTIFY="1")
        env.update(env_extra or {})
        os.execvpe(SHELL, [SHELL, QC, *args], env)
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
    out = b""
    def pump(t):
        nonlocal out
        end = time.time() + t
        while time.time() < end:
            r, _, _ = select.select([fd], [], [], 0.05)
            if r:
                try:
                    d = os.read(fd, 65536)
                except OSError:
                    return
                if not d:
                    return
                out += d
    pump(0.8)
    for k in keys:
        if isinstance(k, float):
            pump(k); continue
        try:
            os.write(fd, k.encode() if isinstance(k, str) else k)
        except OSError:      # qc already exited (macOS reports EIO)
            break
        pump(0.4)
    pump(1.0)
    try:
        _, status = os.waitpid(pid, os.WNOHANG)
        if _ == 0:
            os.kill(pid, 9); os.waitpid(pid, 0); status = None
    except ChildProcessError:
        status = None
    return out.decode("utf-8", "replace"), status

def ran(out):
    # only real output lines, not the dimmed "$ echo RAN-..." previews
    return re.findall(r"(?m)^(RAN-[a-z]+-?\d*(?: in [^\s$]+)?)\r?$", out)

results = []
def check(name, cond, out=""):
    results.append((name, cond))
    print(("PASS " if cond else "FAIL ") + name)
    if not cond:
        print("   output tail:", repr(out[-600:]))

setup()

# 1. pick project 1 by typing, then command 1 runs at once
out, st = session(["1", "1"])
check("type 1 then 1 runs Alpha cmd 1 in its folder", ran(out) == [f"RAN-alpha-1 in {HOME}/work"], out)
check("terminal restored (mouse off, normal screen)", "\x1b[?1000l" in out and "\x1b[?1049l" in out, out)
check("qc exited after the command", st is not None, out)

# 2. arrows + Enter
out, st = session(["2", "\x1b[B", "\x1b[B", "\r"][0:0] + ["1", "\x1b[B", "\x1b[B", "\r"])
check("arrow down twice + Enter runs Alpha cmd 3", ran(out) == [f"RAN-alpha-3 in {HOME}/work"], out)

# 3. two-digit numbers: beta has 12 commands
out, st = session(["2", "1", "2"])
check("typing 1 then 2 in a 12-item menu runs cmd 12", ran(out) == ["RAN-beta-12"], out)
out, st = session(["2", "1", "\r"])
check("typing 1 then Enter in a 12-item menu runs cmd 1", ran(out) == ["RAN-beta-1"], out)
out, st = session(["2", "5"])
check("typing 5 in a 12-item menu runs cmd 5 at once", ran(out) == ["RAN-beta-5"], out)

# 4. back and quit
out, st = session(["2", "b", "1", "2"])
check("b goes back to projects, then 1 2 runs Alpha cmd 2", ran(out) == [f"RAN-alpha-2 in {HOME}/work"], out)
out, st = session(["q"])
check("q quits without running anything", ran(out) == [] and st is not None, out)

# 5. mouse: SGR click. Layout: row1 title, row2 sub, row3 blank, row4 = item 1
out, st = session(["\x1b[<0;10;5M", "\x1b[<0;10;5m", "\x1b[<0;10;6M", "\x1b[<0;10;6m"])
check("SGR click on row 5 opens project 2, click row 6 runs Beta cmd 3", ran(out) == ["RAN-beta-3"], out)
out, st = session(["\x1b[M" + chr(32) + chr(42) + chr(36), "\x1b[M" + chr(35) + chr(42) + chr(36),
                   "\x1b[M" + chr(32) + chr(42) + chr(37)])
check("old-style (X10) click works too", ran(out) == [f"RAN-alpha-2 in {HOME}/work"], out)
out, st = session(["\x1b[<0;10;2M", "\x1b[<0;10;2m", "1", "1"])
check("click outside the list does nothing", ran(out) == [f"RAN-alpha-1 in {HOME}/work"], out)
out, st = session(["\x1b[<65;10;5M", "\r", "\x1b[<65;10;5M", "\x1b[<65;10;5M", "\r"])
check("mouse wheel moves the highlight", ran(out) == ["RAN-beta-3"], out)
out, st = session(["1"], env_extra={"QC_NO_MOUSE": "1"})
check("QC_NO_MOUSE=1 never turns mouse reporting on", "\x1b[?1000h" not in out, out)

# 6. confirm command: ! label asks first
out, st = session(["1", "4", "n\r"])
check("! command asks first and n cancels", ran(out) == [] and "Run it?" in out, out)
out, st = session(["1", "4", "y\r"])
check("! command runs after y", ran(out) == ["RAN-danger"], out)

# 7. qc <project> opens straight to its commands
out, st = session(["3"], args=["beta"])
check("qc beta then 3 runs Beta cmd 3", ran(out) == ["RAN-beta-3"], out)

# 8. add a command from inside the menu
out, st = session(["1", "a", "Added here\r", "echo RAN-added-1\r", 0.5, "5"])
check("a adds a command from the menu and 5 runs it", ran(out) == ["RAN-added-1"], out)

# 9. one project only -> skip the project menu
shutil.rmtree(HOME + "/projects/beta.qc", ignore_errors=True)
os.remove(HOME + "/projects/beta.qc")
out, st = session(["2"])
check("with one project, qc opens its commands directly", ran(out) == [f"RAN-alpha-2 in {HOME}/work"], out)

# 10. small terminal: list taller than screen -> clicks off, typing still works
out, st = session(["\x1b[<0;10;5M", "\x1b[<0;10;5m", "3"], rows=6)
check("in a tiny window a click is ignored, typing still works", ran(out) == [f"RAN-alpha-3 in {HOME}/work"], out)

# 11. Ctrl-C restores the terminal
out, st = session(["\x03"])
check("Ctrl-C leaves cleanly", "\x1b[?1049l" in out and st is not None and ran(out) == [], out)

# 12. local .qc file shows up as project "."
os.makedirs(HOME + "/repo", exist_ok=True)
with open(HOME + "/repo/.qc", "w") as f:
    f.write("title = My repo\n\n[Where]\necho RAN-local in $PWD\n")
pid, fd = None, None
cwd = os.getcwd(); os.chdir(HOME + "/repo")
out, st = session(["2", "1"])
check("a new .qc file is not run until you trust it", ran(out) == [] and "Trust them and continue" in out, out)
out, st = session(["2", "y\r", 0.5, "1"])
os.chdir(cwd)
check("after you say yes, the .qc runs in its own folder",
      ran(out) in ([f"RAN-local in {HOME}/repo"], [f"RAN-local in {os.path.realpath(HOME)}/repo"]), out)

# 13. e opens the editor, then the menu comes back
out, st = session(["1", "e", 0.5, "1"], env_extra={"EDITOR": "true"})
check("e opens the editor and the menu comes back", ran(out) == [f"RAN-alpha-1 in {HOME}/work"], out)

# 14. QC_STAY=1 returns to the menu after a command
out, st = session(["1", 0.3, "\r", 0.3, "2", 0.3, "q\r"], env_extra={"QC_STAY": "1"})
check("QC_STAY=1 goes back to the menu after a command",
      ran(out) == [f"RAN-alpha-1 in {HOME}/work", f"RAN-alpha-2 in {HOME}/work"], out)

# ---- version 1.1 menu features
env = dict(os.environ, QC_HOME=HOME, QC_STATE=HOME + "/state")
def q(*a):
    return subprocess.run([SHELL, QC, *a], env=env, text=True, capture_output=True).stdout

# 15. / searches, Enter runs the first match
out, st = session(["/", "cmd 2", "\r"])
check("/ searches and Enter runs the match", ran(out) == [f"RAN-alpha-2 in {HOME}/work"], out)

# 16. mouse wheel moves the highlight
out, st = session(["\x1b[<65;10;5M", "\r"])
check("the mouse wheel moves down a line", ran(out) == [f"RAN-alpha-2 in {HOME}/work"], out)

# 17. * marks a favorite, which then shows in qc recent
out, st = session(["\x1b[B", "*", "q"])
check("* marks a favorite", "★ alpha › Alpha cmd 2" in q("recent"), out)

# 18. long lists scroll, with sections and numbers that still work
with open(HOME + "/projects/gamma.qc", "w") as f:
    f.write("title = Gamma\n\n[== First half ==]\n")
    for i in range(1, 31):
        if i == 16:
            f.write("[== Second half ==]\n")
        f.write(f"[Gamma cmd {i}]\n@desc note for {i}\necho RAN-gamma-{i}\n\n")
out, st = session(["2", "25"], rows=15)
check("in a long list, typing 25 runs number 25", ran(out) == ["RAN-gamma-25"], out)
check("a long list shows that there is more below", "more below" in out, out)
out, st = session(["2", "\x1b[F", "\r"], rows=15)
check("End jumps to the last command", ran(out) == ["RAN-gamma-30"], out)
check("sections and notes show in the menu", "── First half" in out and "note for 30" in out, out)

# 19. a click works on a scrolled list (row of the highlighted item)
out, st = session(["2", "\x1b[F"], rows=15)
m = list(re.finditer(r"\x1b\[7m\s*30 ", out))
rowtext = out[:m[-1].start()].split("\x1b[H\x1b[2J")[-1] if m else ""
row = rowtext.count("\n") + 1
out, st = session(["2", "\x1b[F", f"\x1b[<0;10;{row}M", f"\x1b[<0;10;{row}m"], rows=15)
check("clicking works on a scrolled list", ran(out) == ["RAN-gamma-30"], out)

# 21. Turkish letters and emoji keep the highlight lined up
with open(HOME + "/projects/gamma.qc", "a") as f:
    f.write("[Sunucuyu yeniden başlat 🚀]\necho RAN-turkish\n")
out, st = session(["2", "\x1b[F"], rows=60)
line = [l for l in out.split("\n") if "başlat" in l][-1]
check("Turkish letters and emoji are shown", "Sunucuyu yeniden başlat 🚀" in line, out)
out, st = session(["2", "\x1b[F", "\r"], rows=60)
check("a command with Turkish letters and emoji runs", ran(out) == ["RAN-turkish"], out)

# 22. t turns table view on for the next command
with open(HOME + "/projects/gamma.qc", "a") as f:
    f.write("[Rows]\nprintf 'RANCOL|b\\n1|2\\n'\n")
out, st = session(["2", "t", "\x1b[F", "\r"], rows=60)
check("t in the menu shows the output as a table", "│      1 │ 2 │" in out, out)

# 23. --watch redraws until q
with open(HOME + "/projects/gamma.qc", "a") as f:
    f.write("[Counter]\n@key z\necho RAN-tick-$(date +%s%N)\n")
out, st = session([2.6, "q"], args=("-w", "1", "gamma", "counter"))
ticks = len(set(re.findall(r"RAN-tick-\d+", out)))
check("--watch 1 runs the command again and again, q stops it", ticks >= 2 and st is not None, out)

# 24. a command's own key runs it from the menu
out, st = session(["2", "z"], rows=60)
check("a command's own key (z) runs it from the menu", "RAN-tick-" in out, out)

# 25. qc save asks which project and a label, then saves
out, st = session(["1\r", "Saved from shell\r"], args=("save",), env_extra={"QC_LAST_CMD": "echo RAN-saved"})
listing = q("list", "alpha")
check("qc save asks for the project and label, then saves", "Saved from shell" in listing, out + listing)

# 26. qc learn lists often-typed commands and saves the ones you pick
hist = HOME + "/hist"
with open(hist, "w") as f:
    f.write(": 1:0;printf RAN-learned-one\n" * 3 + ": 2:0;printf RAN-learned-two\n" * 4)
out, st = session(["1\r", 0.5, "1\r", "Learned two\r"], args=("learn",), env_extra={"QC_HISTFILE": hist, "HISTFILE": "/dev/null", "HOME": HOME + "/nohome"})
listing = q("list", "alpha")
check("qc learn saves the command you pick", "Learned two" in listing and "printf RAN-learned-two" in listing, out + listing)

# 27. first run with no projects: welcome, then n makes a project for this folder
empty = HOME + "/empty"
os.makedirs(empty + "/projects", exist_ok=True)
out, st = session(["n", "firstone\r"], env_extra={"QC_HOME": empty, "QC_STATE": empty + "/state"})
made = os.path.exists(empty + "/projects/firstone.qc")
check("first run shows a welcome, and n makes a project", "Welcome to qc" in out and made, out)

fails = [n for n, ok in results if not ok]
print(f"\n{len(results) - len(fails)}/{len(results)} passed")
sys.exit(1 if fails else 0)
