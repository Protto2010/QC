#!/usr/bin/env python3
"""Feed qc thousands of odd project files and check that it never hangs,
never crashes, and always prints valid JSON for `qc list --json`.
Usage: tests/fuzz_test.py path/to/qc [bash] [rounds]"""
import json, os, random, shutil, subprocess, sys, tempfile

QC = os.path.abspath(sys.argv[1])
SHELL = sys.argv[2] if len(sys.argv) > 2 else "bash"
ROUNDS = int(sys.argv[3]) if len(sys.argv) > 3 else 60
random.seed(int(os.environ.get("QC_FUZZ_SEED", "1")))

PIECES = [
    "title = {w}", "dir = {w}", "host = {w}", "hosts = {w}, {w}", "status = {c}", "env A_{n} = {w}",
    "env 9bad = x", "envfile = .env", "metric m{n} = echo {n}", "backups = b/*.tgz", "backup_days = {w}",
    "format = {n}", "shell = bash", "colour = red", "nonsense line", "= = =", "[{w}]", "[!{w}]", "[== {w} ==]",
    "[==]", "[]", "[ ]", "[[x]]", "@desc {w}", "@table --sort {w}", "@then {w}, {n}", "@key {w}", "@key q",
    "@timeout {w}", "@retry {w}", "@watch {n}", "@bogus", "@rcon", "@background", "echo {w}", "echo {{{{{w}}}}}",
    "echo {{{{{w}:{w}}}}}", "echo {{{{secret:{w}}}}}", "echo {{{{x:pick:echo {w}}}}}", "echo {{{{", "}}}}",
    "# comment {w}", "", "   ", "\t", "\\", "'", '"', "$(", "`", "[ -f x ]", "[[ -n x ]]", "a|b|c", "x,y,z",
    "ç ğ ı ö ş ü İ 🚀", "\x00", "\x1b[31m", "\r", "a" * 300,
]
WORDS = ["", "x", "Start", "a b", "ç", "🚀", "-", "--", "=", "[", "]", "{", "}", "9", "0", "*", "?", "$HOME", "~", "..", "q", "r"]

def word():
    return random.choice(WORDS) + random.choice(["", str(random.randint(0, 99))])

def make_file():
    lines = []
    for _ in range(random.randint(0, 40)):
        p = random.choice(PIECES)
        try:
            lines.append(p.format(w=word(), n=random.randint(-3, 30), c=random.choice(["true", "false", "exit 3"])))
        except (IndexError, KeyError, ValueError):
            lines.append(p)
    text = random.choice(["\n", "\r\n"]).join(lines)
    if random.random() < 0.1:
        text += "".join(chr(random.randint(1, 0x2FF)) for _ in range(50))
    return text

def run(args, env, timeout=20):
    try:
        p = subprocess.run([SHELL, QC, *args], env=env, capture_output=True, timeout=timeout, stdin=subprocess.DEVNULL)
        return p.returncode, p.stdout.decode("utf-8", "replace"), p.stderr.decode("utf-8", "replace")
    except subprocess.TimeoutExpired:
        return "timeout", "", ""

bad = 0
tmp = tempfile.mkdtemp(prefix="qc-fuzz.")
for r in range(ROUNDS):
    home = os.path.join(tmp, "h%d" % r)
    os.makedirs(os.path.join(home, "projects"))
    for k in range(random.randint(1, 4)):
        with open(os.path.join(home, "projects", "p%d.qc" % k), "w", encoding="utf-8", errors="replace", newline="") as f:
            f.write(make_file())
    env = dict(os.environ, QC_HOME=home, QC_STATE=os.path.join(home, "state"), NO_COLOR="1",
               QC_NO_UPDATE_CHECK="1", QC_NO_NOTIFY="1", PATH=os.environ["PATH"])
    checks = [(["list", "--json"], True), (["list"], False), (["check"], False), (["list", "p0"], False),
              (["-n", "p0", "1"], False), (["p0", "1"], False), (["__complete", "commands", "p0"], False)]
    for args, want_json in checks:
        rc, out, err = run(args, env)
        problem = None
        if rc == "timeout":
            problem = "hung"
        elif rc not in (0, 1, 3, 7, 124) and not (args == ["p0", "1"]):
            problem = "exit code %s" % rc
        elif "syntax error" in err or "unbound variable" in err or "bad substitution" in err or "command not found" in err and "p0" not in " ".join(args):
            problem = "shell error: " + err.strip().splitlines()[-1][:200]
        elif want_json:
            try:
                json.loads(out)
            except ValueError as e:
                problem = "bad JSON (%s)" % e
        if problem:
            bad += 1
            keep = os.path.join(tmp, "fail%d" % bad)
            shutil.copytree(home, keep)
            print("FAIL round %d: qc %s -> %s (files kept in %s)" % (r, " ".join(args), problem, keep))
    if r % 10 == 0:
        print("round %d ok so far: %s" % (r, "yes" if bad == 0 else "no"))
print("\n%d rounds, %d problems" % (ROUNDS, bad))
if bad == 0:
    shutil.rmtree(tmp, ignore_errors=True)
sys.exit(1 if bad else 0)
