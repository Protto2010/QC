#!/usr/bin/env python3
"""A tiny fake Minecraft RCON server for tests. Usage: rcon_server.py PORTFILE PASSWORD"""
import socket, struct, sys, threading
portfile, password = sys.argv[1], sys.argv[2]
srv = socket.socket(); srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv.bind(("127.0.0.1", 0)); srv.listen(5)
open(portfile, "w").write(str(srv.getsockname()[1]))
def readn(c, n):
    b = b""
    while len(b) < n:
        d = c.recv(n - len(b))
        if not d: raise EOFError
        b += d
    return b
def send(c, i, t, body):
    d = struct.pack("<ii", i, t) + body.encode() + b"\x00\x00"
    c.sendall(struct.pack("<i", len(d)) + d)
def handle(c):
    authed = False
    try:
        while True:
            n = struct.unpack("<i", readn(c, 4))[0]; d = readn(c, n)
            i, t = struct.unpack("<ii", d[:8]); body = d[8:-2].decode()
            if t == 3:
                authed = body == password
                send(c, i if authed else -1, 2, "")
            elif t == 2 and authed:
                send(c, i, 0, "ran: " + body)
    except EOFError:
        pass
    c.close()
while True:
    c, _ = srv.accept()
    threading.Thread(target=handle, args=(c,), daemon=True).start()
