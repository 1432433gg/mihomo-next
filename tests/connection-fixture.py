"""Inject service and filesystem outcomes into the installer helper under test."""
import os
import sys
from pathlib import Path

# stdin contains the trusted Python heredoc in install.sh. YAML only ever goes
# through the installer's parser via its path argument.
ns = {"__name__": "fixture"}
exec(compile(sys.stdin.read(), "installer helper", "exec"), ns)
mode = os.environ["scenario"]
root = Path(os.environ["root"])
cfg = ns["config"]
clock = 0
calls = 0


def trace(label):
    with (root / "calls").open("a") as f:
        print(label, file=f)


def run(*cmd, **options):
    if cmd[0] == "systemctl":
        require(cmd[-1] == "mihomo")
        trace(cmd[1])
        require(cmd[1] in ("show", "reload", "is-active"))
        if cmd[1] == "is-active":
            require(mode != "stopped")
        if cmd[1] == "reload":
            require(mode != "reload-error")
        return b"123"
    if cmd[0] == "ss":
        trace(cmd[2])
        owner = "456" if mode == "other-owner" else "123"
        return ('LISTEN 0 128 *:15555 *:* users:(("mihomo",pid=%s,fd=9))' % owner).encode()
    require(cmd == (ns["binary"], "-t", "-d", str(cfg.parent)))
    trace("validate")
    require(mode != "bad-check")
    if mode == "validate-edit":
        cfg.write_bytes(cfg.read_bytes() + b"# concurrent edit\n")
    return b""


def probe(settings):
    global calls
    calls += 1
    trace("probe")
    require(settings["SS_PORT"] == "15555")
    if mode == "concurrent":
        cfg.write_bytes(cfg.read_bytes() + b"# concurrent edit\n")
    if mode == "record-edit":
        ns["record"].write_bytes(ns["record"].read_bytes() + b"SHORT_ID=\n")
    return mode != "unchanged" and (mode != "delay" or calls > 2)


def advance(seconds):
    global clock
    clock += 1


require = ns["require"]
if ns["action"] == "sync":
    print("suppressed stdout")
    print("suppressed stderr", file=sys.stderr)
    ns.update(run=run, local_probe=probe)
    ns["time"].monotonic = lambda: clock
    ns["time"].sleep = advance
    if mode == "save":
        def fail(*args):
            raise OSError("write failure")
        os.replace = fail
    if mode == "readback":
        read = ns["read"]
        previous = read(ns["record"])

        def changed_read(path):
            data = read(path)
            if path == ns["record"] and data != previous:
                return b"mismatch"
            return data
        ns["read"] = changed_read
ns["main"]()
