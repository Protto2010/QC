#!/usr/bin/env python3
"""qc MCP server: lets AI apps (Claude Desktop, Claude Code and others) list,
add and run qc commands as tools, without typing the commands out.

It speaks MCP over stdio and only calls the qc command line, so everything qc
asks before (commands marked to confirm, untrusted .qc files) still applies.
Start it with:  qc mcp
"""
import json, os, subprocess, sys

# QC_CMD is the whole command as a JSON list (qc for Windows sets it); else QC_BIN or qc on PATH
QC = json.loads(os.environ["QC_CMD"]) if os.environ.get("QC_CMD") else [os.environ.get("QC_BIN") or "qc"]
PROTOCOL = "2025-06-18"
CLIENT = "AI"

TOOLS = [
    {"name": "qc_list",
     "description": "List qc projects and their numbered commands (with labels, the command text, notes, and which ones ask first or need values). Call this first.",
     "inputSchema": {"type": "object", "properties": {
         "project": {"type": "string", "description": "Only this project (name or number)."}}}},
    {"name": "qc_run",
     "description": "Run a saved qc command by project and number or label. Commands marked asks_first only run with confirm=true, which you should set only after the user said yes. Use dry_run=true to see exactly what would run.",
     "inputSchema": {"type": "object", "required": ["project", "command"], "properties": {
         "project": {"type": "string"},
         "command": {"type": "string", "description": "Number or label."},
         "values": {"type": "object", "additionalProperties": {"type": "string"},
                    "description": "Values for {{name}} fields in the command."},
         "confirm": {"type": "boolean", "description": "The user confirmed a command that asks first."},
         "dry_run": {"type": "boolean"},
         "table": {"type": "boolean", "description": "Show the output as a table."},
         "args": {"type": "array", "items": {"type": "string"}, "description": "Extra words passed on to the command."},
         "timeout": {"type": "number", "description": "Seconds before giving up (default 600)."}}}},
    {"name": "qc_add",
     "description": "Save a new command in a project so it can be run by number later. Use {{name}} or {{name:default}} for values that change. Mark dangerous commands with ask_first.",
     "inputSchema": {"type": "object", "required": ["project", "label", "command"], "properties": {
         "project": {"type": "string"}, "label": {"type": "string"},
         "command": {"type": "string", "description": "One or more shell lines."},
         "description": {"type": "string"}, "section": {"type": "string"},
         "ask_first": {"type": "boolean"}, "background": {"type": "boolean"},
         "rcon": {"type": "boolean", "description": "Lines are Minecraft console commands sent over RCON."},
         "table": {"type": "boolean", "description": "Always show this command's output as a table."}}}},
    {"name": "qc_table",
     "description": "Turn text into a table: CSV, tab-separated, rows split with |, JSON, or column output like docker ps. Returns a drawn table, or JSON/CSV/Markdown with out.",
     "inputSchema": {"type": "object", "required": ["data"], "properties": {
         "data": {"type": "string"}, "sort": {"type": "string", "description": "Column name or number."},
         "reverse": {"type": "boolean"}, "columns": {"type": "string", "description": "Comma-separated names or numbers."},
         "out": {"type": "string", "enum": ["table", "json", "csv", "tsv", "md"]}}}},
    {"name": "qc_new",
     "description": "Make a new qc project. Optional folder the commands run in, host (user@pc to run over SSH) and template (see qc templates).",
     "inputSchema": {"type": "object", "required": ["name"], "properties": {
         "name": {"type": "string", "description": "Short name: letters, digits, - or _."},
         "title": {"type": "string"}, "folder": {"type": "string"},
         "host": {"type": "string"}, "template": {"type": "string"}}}},
    {"name": "qc_show",
     "description": "Print one saved command without running it.",
     "inputSchema": {"type": "object", "required": ["project", "command"], "properties": {
         "project": {"type": "string"}, "command": {"type": "string"}}}},
    {"name": "qc_last",
     "description": "What a command printed the last time it ran, so you don't have to run it again.",
     "inputSchema": {"type": "object", "properties": {"project": {"type": "string"}, "command": {"type": "string"}}}},
    {"name": "qc_note",
     "description": "Read a project's notes, or add one (short facts worth remembering, like where a world is stored).",
     "inputSchema": {"type": "object", "required": ["project"], "properties": {
         "project": {"type": "string"}, "text": {"type": "string", "description": "Leave out to read the notes."}}}},
    {"name": "qc_history",
     "description": "What ran lately and whether it worked.",
     "inputSchema": {"type": "object", "properties": {"count": {"type": "integer"}}}},
    {"name": "qc_status",
     "description": "Whether each project's server is up, for projects with a status check.",
     "inputSchema": {"type": "object", "properties": {"project": {"type": "string"}}}},
    {"name": "qc_import",
     "description": "Find commands in a folder (package.json scripts, Makefile targets, compose files, justfile, Cargo, Go) and save them as a qc project. Use dry_run first to see the list.",
     "inputSchema": {"type": "object", "required": ["folder"], "properties": {
         "folder": {"type": "string"}, "project": {"type": "string"}, "dry_run": {"type": "boolean"}}}},
]


def qc(args, stdin=None, timeout=120):
    env = dict(os.environ, NO_COLOR="1", QC_BY=CLIENT, QC_NO_NOTIFY="1")
    try:
        p = subprocess.run([*QC, *args], input=stdin, capture_output=True, text=True, encoding="utf-8", errors="replace",
                           timeout=timeout, env=env, stdin=None if stdin is not None else subprocess.DEVNULL)
    except subprocess.TimeoutExpired as e:
        out = (e.stdout or b"").decode() if isinstance(e.stdout, bytes) else (e.stdout or "")
        return 124, out + "\n(qc: stopped after %s seconds)" % timeout
    except FileNotFoundError:
        return 127, "qc isn't installed or isn't on PATH"
    text = p.stdout
    if p.stderr.strip():
        text = (text + "\n" + p.stderr).strip()
    return p.returncode, text


def call(name, a):
    if name == "qc_list":
        return qc(["list", "--json"] + ([a["project"]] if a.get("project") else []))
    if name == "qc_show":
        return qc(["show", a["project"], str(a["command"])])
    if name == "qc_run":
        args = []
        if a.get("confirm"): args.append("-y")
        if a.get("dry_run"): args.append("-n")
        if a.get("table"): args.append("-t")
        args += ["--", a["project"], str(a["command"])]
        for k, v in (a.get("values") or {}).items():
            args.append("%s=%s" % (k, v))
        if a.get("args"):
            args += ["--"] + [str(x) for x in a["args"]]
        return qc(args, timeout=float(a.get("timeout") or 600))
    if name == "qc_add":
        args = ["add"]
        for flag, key in (("--ask", "ask_first"), ("--background", "background"), ("--rcon", "rcon"), ("--table", "table")):
            if a.get(key): args.append(flag)
        if a.get("description"): args += ["--desc", a["description"]]
        if a.get("section"): args += ["--section", a["section"]]
        args += ["--", a["project"], a["label"], "-"]
        return qc(args, stdin=a["command"])
    if name == "qc_new":
        args = ["new"]
        if a.get("template"): args += ["--template", a["template"]]
        if a.get("host"): args += ["--host", a["host"]]
        args += ["--", a["name"], a.get("title") or a["name"]]
        if a.get("folder"): args.append(a["folder"])
        return qc(args)
    if name == "qc_table":
        args = ["table", "--ascii"]
        if a.get("sort"): args += ["--sort", a["sort"]]
        if a.get("reverse"): args.append("-r")
        if a.get("columns"): args += ["--cols", a["columns"]]
        if a.get("out") and a["out"] != "table": args += ["--out", a["out"]]
        return qc(args, stdin=a["data"])
    if name == "qc_last":
        return qc(["last"] + ([a["project"]] if a.get("project") else []) + ([str(a["command"])] if a.get("command") else []))
    if name == "qc_note":
        if a.get("text"):
            return qc(["note", a["project"], "--", a["text"]])
        return qc(["note", a["project"], "--json"])
    if name == "qc_history":
        return qc(["history", str(int(a.get("count") or 20)), "--json"])
    if name == "qc_status":
        return qc(["status", "--json"] + ([a["project"]] if a.get("project") else []), timeout=30)
    if name == "qc_import":
        args = ["import"] + (["-n"] if a.get("dry_run") else [])
        args += ["--"] + ([a["project"]] if a.get("project") else []) + [a["folder"]]
        return qc(args)
    return 2, "unknown tool %s" % name


def send(msg):
    sys.stdout.write(json.dumps(msg) + "\n")
    sys.stdout.flush()


def main():
    global CLIENT
    for line in sys.stdin:
        # a byte-order mark or stray bytes before the first { (Windows PowerShell adds them) are skipped
        line = line.strip().lstrip("\ufeff\u00ef\u00bb\u00bf\ufffd")
        if not line:
            continue
        if not line.startswith("{") and "{" in line:
            line = line[line.index("{"):]
        try:
            req = json.loads(line)
        except ValueError:
            send({"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "parse error"}})
            continue
        rid, method, params = req.get("id"), req.get("method"), req.get("params") or {}
        if rid is None:
            continue  # notifications need no answer
        if method == "initialize":
            CLIENT = (params.get("clientInfo") or {}).get("name") or "AI"
            send({"jsonrpc": "2.0", "id": rid, "result": {
                "protocolVersion": params.get("protocolVersion") or PROTOCOL,
                "capabilities": {"tools": {}},
                "serverInfo": {"name": "qc", "version": "1.5.0"},
                "instructions": "qc saves terminal commands by number. Use qc_list, then qc_run with a number instead of typing long commands. Save commands the user will repeat with qc_add."}})
        elif method == "ping":
            send({"jsonrpc": "2.0", "id": rid, "result": {}})
        elif method == "tools/list":
            send({"jsonrpc": "2.0", "id": rid, "result": {"tools": TOOLS}})
        elif method == "tools/call":
            try:
                rc, text = call(params.get("name"), params.get("arguments") or {})
            except KeyError as e:
                rc, text = 2, "missing argument %s" % e
            if rc != 0:
                text = (text + "\n(exit code %s)" % rc).strip()
            send({"jsonrpc": "2.0", "id": rid, "result": {
                "content": [{"type": "text", "text": text or "(no output)"}], "isError": rc != 0}})
        else:
            send({"jsonrpc": "2.0", "id": rid, "error": {"code": -32601, "message": "method not found: %s" % method}})


if __name__ == "__main__":
    main()
