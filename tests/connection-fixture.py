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
tcp_checks = 0
applied = root / "applied"
port = "17777" if mode.startswith("port-") else os.environ.get("fixture_port", "15555")


def trace(label):
    with (root / "calls").open("a") as f:
        print(label, file=f)


def run(*cmd, **options):
    global tcp_checks
    if cmd[0] == "systemctl":
        require(cmd[-1] == "mihomo")
        trace(cmd[1])
        require(cmd[1] in ("show", "reload", "is-active"))
        if cmd[1] == "is-active":
            require(mode != "stopped")
        if cmd[1] == "show" and mode == "changed-pid" and tcp_checks:
            return b"456"
        if cmd[1] == "reload":
            if mode == "reload-once" and not (root / "injected").exists():
                (root / "injected").touch()
                raise ns["sp"].CalledProcessError(1, cmd)
            if mode == "reload-error":
                raise ns["sp"].CalledProcessError(1, cmd)
            if mode == "reload-timeout":
                require(options["timeout"] == 10)
                raise ns["sp"].TimeoutExpired(cmd, options["timeout"])
            if mode.startswith("port-"):
                applied.touch()
        return b"123"
    if cmd[0] == "ss":
        if cmd[1] == "-Hlntu":
            busy = applied.exists()
            trace("busy" if busy else "free")
            return b"occupied" if busy else b""
        trace(cmd[2])
        if cmd[2] == "-u":
            expect_udp = not (root / "vless").exists()
            if mode == "wrong-udp":
                expect_udp = not expect_udp
            if mode == "port-no-udp" or not expect_udp:
                return b""
        if cmd[2] == "-t":
            tcp_checks += 1
            if mode in ("port-no-tcp", "missing-tcp") or (mode == "delay" and tcp_checks <= 2):
                return b""
            if tcp_checks == 1 and mode == "concurrent":
                cfg.write_bytes(cfg.read_bytes() + b"# concurrent edit\n")
            if tcp_checks == 1 and mode == "record-edit":
                ns["record"].write_bytes(ns["record"].read_bytes() + b"SHORT_ID=\n")
        owner = "456" if mode in ("other-owner", "port-foreign") else "123"
        owners = '("mihomo",pid=%s,fd=9)' % owner
        if mode == "port-ambiguous":
            owners += ',("other",pid=456,fd=7)'
        if mode == "port-unknown":
            owners = ""
        return ('LISTEN 0 128 *:%s *:* users:(%s)' % (port, owners)).encode()
    require(cmd == (ns["binary"], "-t", "-d", str(cfg.parent)))
    trace("validate")
    require(mode != "bad-check")
    if mode == "validate-edit":
        cfg.write_bytes(cfg.read_bytes() + b"# concurrent edit\n")
    return b""


def advance(seconds):
    global clock
    clock += 1


require = ns["require"]
if ns["action"] == "sync" and mode in ("port-retry", "live-retry"):
    replace = os.replace

    def fail_once(src, dst):
        marker = root / "injected"
        if Path(dst) == ns["record"] and not marker.exists():
            if mode == "port-retry":
                require(applied.exists() and tcp_checks > 0)
                trace("save-error")
            marker.touch()
            raise OSError("first write rejected")
        replace(src, dst)

    os.replace = fail_once

if ns["action"] == "sync" and mode in ("live", "live-retry"):
    # Observe the real helper without intercepting any service calls. Do not
    # record argv or payloads. Only the installed validator may launch Mihomo.
    def audit(event, args):
        if event.startswith("socket."):
            trace("socket")
        elif event == "subprocess.Popen":
            cmd = args[1]
            if list(cmd) == [ns["binary"], "-t", "-d", str(cfg.parent)]:
                trace("validate")
            elif cmd[0] not in ("systemctl", "ss"):
                trace("unexpected-client")

    sys.addaudithook(audit)
elif ns["action"] == "sync":
    print("suppressed stdout")
    print("suppressed stderr", file=sys.stderr)
    ns["run"] = run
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
