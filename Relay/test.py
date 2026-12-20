#!/usr/bin/env python3
"""Offline integration test. Only a temporary socket and mock app are used."""
import os
from pathlib import Path
import signal
import socket
import stat
import subprocess
import tempfile
import time

live = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="xingya-relay-", dir="/tmp") as scratch:
    area = Path(scratch)
    endpoint = area / "socket"
    events = area / "events.log"
    client = area / "XingyaCue"
    server = area / "Server"
    sources = ["-DTRACE_SENDER","-DPATH_COMPILER", str(live / "HandFormula.swift"),str(live / "Motion.swift"), str(live / "MotionRelay.swift"), str(live / "StarRequest.swift")]
    for source, target in [("main.swift", client), ("TestServer.swift", server)]:
        subprocess.run(["swiftc", "-O", *sources, str(live / "Relay" / source), "-o", str(target)], check=True)

    def run(cue, expected=0):
        started = time.monotonic()
        command = [str(client), "--no-launch", "--socket-dir", str(endpoint), cue]
        proc = subprocess.run(command, capture_output=True, text=True, timeout=6)
        assert proc.returncode == expected, (proc.returncode, proc.stdout, proc.stderr)
        if expected == 0:
            assert proc.stdout.startswith("ACCEPTED"), proc.stdout
            print(f"Accepted {cue!r} in {(time.monotonic() - started)*1000:.1f}ms")
        return proc

    def start():
        process = subprocess.Popen([str(server), str(endpoint), str(events)])
        deadline = time.monotonic() + 5
        while not (endpoint / "cue.sock").exists() and time.monotonic() < deadline:
            assert process.poll() is None
            time.sleep(0.01)
        assert (endpoint / "cue.sock").exists()
        return process

    def exchange(payload):
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as connection:
            connection.settimeout(5)
            connection.connect(str(endpoint / "cue.sock"))
            connection.sendall(payload)
            connection.shutdown(socket.SHUT_WR)
            parts = []
            while True:
                part = connection.recv(256)
                if not part:
                    return b"".join(parts)
                parts.append(part)

    assert run("nod", 2).stderr.startswith("UNAVAILABLE")
    process = start()
    try:
        assert stat.S_IMODE(endpoint.stat().st_mode) == 0o700
        assert stat.S_IMODE((endpoint / "cue.sock").stat().st_mode) == 0o600
        run("@motion nod 0 1 0.8 1")
        run("挥右手")
        run("wave your left hand")
        run("扇两次翅膀")
        run("停止动作")
        run("@motion yaw 0 1 0.8 0", 1)
        run("@motion nod 0 200 0.8 1", 1)
        run("search for a file", 1)
        run("don't wave", 1)
        run("@motion nod 0 1 0.8 1\nstop", 1)
        run("x" * 1800, 1)
        for payload in [b"wave\n", b"exec openshell\n", b"@motion nod 0 1 nan 1\n",
                        b"@motion bogus 0 1 1 1\n", b"stop\nstop\n", b"stop\x00\n", b"x"*1800+b"\n"]:
            assert exchange(payload).startswith(b"REJECTED invalid-motion"), payload
        logs = events.read_text().splitlines()
        assert len(logs) == 5, logs
        assert logs[0] == "@motion nod 0 1 0.8 1", logs
        assert "rwave" in logs[1] and "lwave" in logs[2] and "flap" in logs[3] and logs[4] == "stop", logs
        run("用右手在空中写个星字")
        run("draw a heart with your left hand")
        run("画出你的神经活动")
        logs.extend(["@trace 0 26143", "@trace 1 2", "@trace 2 6"])
        assert events.read_text().splitlines()==logs
        for cue in ["@trace 0 0", "@trace 1 44", "@trace 2 063", "@trace 0 -1", "@trace 9 1", "@trace 2 64", "@trace 1 00", "@trace 0 65432", "draw a star?", "write a file"]:
            run(cue,1)
        for cue in [b"@trace -1 2",b"@trace 1 64",b"@trace 1 77 32",b"@trace 2 0x4e00"]:
            assert exchange(cue+b"\n").startswith(b"REJECTED invalid-motion")
        for cue in ["@path left 4 | .6*cos(tau*t) | .6*sin(tau*t) | 0", "@path both 6 | .46*cos(tau*t) | .46*sin(tau*t) | 0 | .55*sin(tau*t) | .24*sin(2*tau*t) | 0"]:
            run(cue)
            logs.append(cue)
        for cue in ["@path", "@path left 1 | 3 | 0 | 0", "@path right 4 | cos(t*t) | 0 | 0", "@path left 5 | 1 / 0 | t | 0", "@path both 5 | t | 0 | 0", "@path left 3 | .4*t | .2 | 0; stop"]:
            run(cue,1)
            assert exchange(cue.encode()+b"\n").startswith(b"REJECTED invalid-motion")
        assert events.read_text().splitlines()==logs
        process.send_signal(signal.SIGUSR1)
        blocked = events.with_suffix(events.suffix + ".blocked")
        deadline = time.monotonic() + 2
        while not blocked.exists() and time.monotonic() < deadline:
            time.sleep(0.01)
        assert blocked.exists()
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as abandoned:
            abandoned.connect(str(endpoint / "cue.sock"))
            abandoned.sendall(b"stop\n")
        assert run("@motion nod 0 1 0.9 1", 1).stderr.startswith("REJECTED expired")
        assert events.read_text().splitlines() == logs
        duplicate_events = area / "duplicate.log"
        duplicate = subprocess.run([str(server), str(endpoint), str(duplicate_events)], capture_output=True, timeout=3)
        assert duplicate.returncode == 2, duplicate
        run("@motion nod 0 1 0.7 1")
        process.kill()
        process.wait(timeout=2)
        assert run("stop", 2).stderr.startswith("UNAVAILABLE")
        assert (endpoint / "cue.sock").exists()  # crash leaves socket metadata only
        # A new server must discard the stale endpoint without replaying cues.
        process = start()
        deadline = time.monotonic() + 5
        while True:
            attempt = subprocess.run([str(client), "--no-launch", "--socket-dir", str(endpoint), "stop"], capture_output=True)
            if attempt.returncode == 0:
                break
            assert time.monotonic() < deadline, attempt
            time.sleep(0.01)
        assert events.read_text().splitlines() == ["stop"]
        process.send_signal(signal.SIGTERM)
        assert process.wait(timeout=3) == 0
        assert not (endpoint / "cue.sock").exists()
        os.chmod(endpoint, 0o755)
        assert run("stop", 2).stderr.startswith("UNAVAILABLE")
        print("PASS: bilingual cues, validation, main-thread acceptance, refusal, expiration, abandoned request, private permissions, lock, crash recovery, graceful cleanup")
    finally:
        if process.poll() is None:
            process.kill()
            process.wait(timeout=2)
