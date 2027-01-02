#!/usr/bin/env python3
"""How fast qc opens with 20 projects of 20 commands. Fails if it is very slow.
Usage: tests/speed_test.py path/to/qc [bash]"""
import fcntl, os, pty, select, struct, subprocess, sys, tempfile, termios, time
QC = os.path.abspath(sys.argv[1]); SHELL = sys.argv[2] if len(sys.argv) > 2 else "bash"
home = tempfile.mkdtemp(prefix="qc-speed.")
env = dict(os.environ, QC_HOME=home, QC_STATE=home + "/state", NO_COLOR="1", QC_NO_UPDATE_CHECK="1", TERM="xterm")
os.makedirs(home + "/projects")
for p in range(1, 21):
    with open("%s/projects/p%d.qc" % (home, p), "w") as f:
        f.write("title = Project %d\n%s" % (p, "status = true\n" if p == 1 else ""))
        for c in range(1, 21):
            f.write("\n[Command %d]\n@desc something\necho %d\n" % (c, c))
def timed(args):
    t = time.time(); subprocess.run([SHELL, QC, *args], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); return time.time() - t
def menu(args):
    start = time.time(); pid, fd = pty.fork()
    if pid == 0:
        os.execvpe(SHELL, [SHELL, QC, *args], env)
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 50, 120, 0, 0))
    out = b""
    while time.time() - start < 20:
        r, _, _ = select.select([fd], [], [], 0.01)
        if r:
            try:
                out += os.read(fd, 65536)
            except OSError:
                break
            if b"type a number" in out or b"Type a number" in out:
                break
    took = time.time() - start
    os.write(fd, b"q"); time.sleep(0.3)
    try:
        os.kill(pid, 9)
    except OSError:
        pass
    return took
res = {"run a command": timed(["p5", "3"]), "qc list": timed(["list"]), "qc list --json": timed(["list", "--json"]),
       "project menu": menu([]), "command menu": menu(["p5"])}
for k, v in res.items():
    print("%-16s %.3f s" % (k, v))
slow = [k for k, v in res.items() if v > 3]
print("too slow: " + ", ".join(slow) if slow else "speed ok")
sys.exit(1 if slow else 0)
