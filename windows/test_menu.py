#!/usr/bin/env python3
"""Menu tests for qc for Windows, run with pwsh in a pseudo-terminal (Linux and macOS).
Usage: windows/test_menu.py [path/to/qc.ps1]"""
import fcntl, os, pty, re, select, shutil, struct, subprocess, sys, tempfile, termios, time

QC = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), "qc.ps1"))
PWSH = shutil.which("pwsh") or sys.exit("needs pwsh")
HOME = tempfile.mkdtemp(prefix="qcw-menu.")
WORK = os.path.join(HOME, "work"); os.makedirs(WORK)
BASE = dict(os.environ, QC_HOME=HOME + "/home", QC_STATE=HOME + "/state", QC_NO_UPDATE_CHECK="1", QC_NO_NOTIFY="1",
            TERM="xterm-256color", POWERSHELL_TELEMETRY_OPTOUT="1", LANG="en_US.UTF-8")
BASE.pop("NO_COLOR", None)
results = []

def q(*a, inp=None, env=None):
    return subprocess.run([PWSH, "-NoProfile", "-File", QC, *a], env=dict(BASE, NO_COLOR="1", **(env or {})), input=inp,
                          text=True, capture_output=True).stdout

def session(keys, args=(), env=None, cwd=WORK, wait=3.0):
    pid, fd = pty.fork()
    if pid == 0:
        os.chdir(cwd)
        os.execvpe(PWSH, [PWSH, "-NoProfile", "-File", QC, *args], dict(BASE, **(env or {})))
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 100, 0, 0))
    out = b""
    def pump(t):
        nonlocal out
        end = time.time() + t
        while time.time() < end:
            r, _, _ = select.select([fd], [], [], 0.05)
            if r:
                try:
                    chunk = os.read(fd, 65536)
                except OSError:
                    return True
                out += chunk
                # PowerShell asks the terminal where the cursor is; answer like a real terminal does
                for _ in range(chunk.count(b"\x1b[6n")):
                    os.write(fd, b"\x1b[5;1R")
        return False
    pump(wait)
    for k in keys:
        if isinstance(k, float):
            pump(k); continue
        os.write(fd, k.encode()); pump(0.7)
    pump(2.5)
    st = None
    try:
        p, st = os.waitpid(pid, os.WNOHANG)
        if p == 0:
            os.kill(pid, 9); os.waitpid(pid, 0); st = None
    except OSError:
        pass
    return out.decode("utf-8", "replace"), st

def ran(out):
    return re.findall(r"RAN-[\w-]*\w", re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", out))

def check(name, ok, out=""):
    results.append((name, ok))
    print(("PASS " if ok else "FAIL ") + name)
    if not ok:
        print("  ran:", ran(out)); print("  output:", re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", out)[-900:].replace("\n", "\n  "))

# the commands print RAN-... words; the menu's preview shows the command with "$ " in front, which ran() ignores
q("new", "alpha", "Alpha project", WORK)
for i in range(1, 4):
    q("add", "alpha", f"Alpha cmd {i}", f"Write-Output ('RA' + 'N-alpha-{i}')")
q("new", "beta", "Beta project")
for i in range(1, 13):
    q("add", "beta", f"Beta cmd {i}", f"Write-Output ('RA' + 'N-beta-{i}')")
q("add", "alpha", "Danger", "Write-Output ('RA' + 'N-danger')", "--ask")
q("add", "alpha", "Keyed", "Write-Output ('RA' + 'N-keyed')", "--key", "z")
q("add", "alpha", "Greet", "Write-Output ('RA' + 'N-hi-{{name}}')")

out, st = session(["1", "1"])
check("type 1 then 1 runs Alpha cmd 1", ran(out) == ["RAN-alpha-1"], out)
check("the screen is put back afterwards", "\x1b[?1049l" in out, out)
out, st = session(["1", "\x1b[B", "\x1b[B", "\r"])
check("arrow down twice and Enter runs Alpha cmd 3", ran(out) == ["RAN-alpha-3"], out)
out, st = session(["2", "1", "2"])
check("typing 1 then 2 in a 12-item menu runs cmd 12", ran(out) == ["RAN-beta-12"], out)
out, st = session(["2", "1", "\r"])
check("typing 1 then Enter in a 12-item menu runs cmd 1", ran(out) == ["RAN-beta-1"], out)
out, st = session(["2", "5"])
check("typing 5 in a 12-item menu runs cmd 5 at once", ran(out) == ["RAN-beta-5"], out)
out, st = session(["1", "b", "1", "2"])
check("b goes back to the projects", ran(out) == ["RAN-alpha-2"], out)
out, st = session(["q"])
check("q quits without running anything", ran(out) == [], out)
out, st = session(["2", "/", "c", "m", "d", " ", "7", "\r"])
check("/ searches, Enter runs the match", ran(out) == ["RAN-beta-7"], out)
out, st = session(["1", "4", "n"])
check("an asks-first command stops on n", ran(out) == [] and "Run it?" in out, out)
out, st = session(["1", "4", "y\r"])
check("an asks-first command runs after y", ran(out) == ["RAN-danger"], out)
out, st = session(["z"], ("alpha",))
check("a command's own key (z) runs it", ran(out) == ["RAN-keyed"], out)
out, st = session(["6", "Demir\r"], ("alpha",))
check("a {{value}} is asked for, then it runs", ran(out) == ["RAN-hi-Demir"], out)
out, st = session(["3"], ("beta",))
check("qc beta opens its commands", ran(out) == ["RAN-beta-3"], out)
out, st = session(["*", "q"], ("alpha",))
fav = q("recent")
check("* marks a favorite", "* alpha > Alpha cmd 1" in fav, out + fav)
out, st = session(["r", "1", "\r"])
check("r shows favorites and recent, and runs one", ran(out) == ["RAN-alpha-1"], out)

# first run with no projects: a welcome, and n makes a project for this folder
empty = os.path.join(HOME, "empty"); os.makedirs(empty + "/mine")
out, st = session(["n", "firstone\r"], env={"QC_HOME": empty}, cwd=empty + "/mine")
check("first run shows a welcome, and n makes a project", "Welcome to qc" in out and os.path.exists(empty + "/projects/firstone.qc"), out)

# a pick list: choose a value from what a command prints
q("add", "alpha", "Pick", "Write-Output ('RA' + 'N-vm-{{vm:pick:Write-Output ''ID NAME''; Write-Output ''101 web''; Write-Output ''102 db''}}')")
out, st = session(["7", "2"], ("alpha",))
check("a pick list shows a menu and runs with the choice", ran(out) == ["RAN-vm-102"], out)

# --watch redraws until q
q("add", "alpha", "Tick", "Write-Output ('RA' + 'N-tick-' + (Get-Date).Ticks)")
out, st = session([3.0, "q"], ("-w", "1", "alpha", "tick"))
check("--watch runs it again and again, q stops it", len(set(ran(out))) >= 2, out)

shutil.rmtree(HOME, ignore_errors=True)
fails = [n for n, ok in results if not ok]
print(f"\n{len(results) - len(fails)}/{len(results)} passed")
sys.exit(1 if fails else 0)
