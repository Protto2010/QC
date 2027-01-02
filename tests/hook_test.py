#!/usr/bin/env python3
"""Install qc into a temporary home, open a real interactive shell (bash or
zsh), run a command, then `qc save`, and check that the command was saved.
Usage: tests/hook_test.py path/to/repo bash|zsh|fish"""
import os, pty, select, shutil, subprocess, sys, tempfile, time

repo = os.path.abspath(sys.argv[1]); shell = sys.argv[2]
home = tempfile.mkdtemp(prefix="qc-hook.")
env = dict(PATH=os.environ["PATH"], HOME=home, ZDOTDIR=home, SHELL="/bin/" + shell, TERM="xterm", BASH_SILENCE_DEPRECATION_WARNING="1",
           QC_NO_UPDATE_CHECK="1", LANG="en_US.UTF-8", USER="test")
subprocess.run(["bash", os.path.join(repo, "install.sh")], env=env, check=True, stdout=subprocess.DEVNULL)
# the installer writes to ~/.bash_profile on a Mac (Terminal opens login shells) and ~/.bashrc elsewhere
bashrc = os.path.join(home, ".bash_profile" if sys.platform == "darwin" else ".bashrc")
args = [shell, "--rcfile", bashrc, "-i"] if shell == "bash" else [shell, "-i"]
if shell == "zsh":
    # Ubuntu's /etc/zsh/zshrc runs its own compinit, which stops to ask on CI machines; qc's own uses -i
    with open(os.path.join(home, ".zshenv"), "w") as f:
        f.write("skip_global_compinit=1\n")
pid, fd = pty.fork()
if pid == 0:
    os.execvpe(shell, args, dict(env, PS1="$ ", PROMPT="$ "))
out = b""
def pump(t):
    global out
    end = time.time() + t
    while time.time() < end:
        r, _, _ = select.select([fd], [], [], 0.05)
        if r:
            try:
                chunk = os.read(fd, 65536)
            except OSError:
                return
            out += chunk
            if b"\x1b[0c" in chunk or b"\x1b[c" in chunk:   # fish 4 asks what the terminal is and waits
                os.write(fd, b"\x1b[?62;22c")
pump(2.0)
for k in ["echo hello-from-%s-hook\n" % shell, "qc save\n", "1\n", "Hook test\n", "exit\n"]:
    os.write(fd, k.encode()); pump(1.5)
listing = subprocess.run([os.path.join(home, ".local/bin/qc"), "list", "example"], env=env, capture_output=True, text=True).stdout
ok = "Hook test" in listing and ("echo hello-from-%s-hook" % shell) in listing and b"read from your history file" not in out
print(out.decode("utf-8", "replace")[-1200:])
print("PASS" if ok else "FAIL", "qc save in a real %s saves the command just run" % shell)
shutil.rmtree(home, ignore_errors=True)
sys.exit(0 if ok else 1)
