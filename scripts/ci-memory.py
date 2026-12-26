#!/usr/bin/env python3
"""Watches the memory the app uses on a simulator, for scripts/ci-screenshots.sh. Mac only.

    scripts/ci-memory.py watch <file>           adds a line every few seconds, until it is stopped
    scripts/ci-memory.py since <file> <time>    the most since then, in words

A simulator draws in a process of its own beside the app (MTLSimDriverHost), so the app's textures and meshes count there.
On a phone they count as the app's. App and graphics together is the nearest thing to what a phone would show.
"""
import re
import subprocess
import sys
import time

EVERY = 3
UNITS = {"B": 1 / 1048576, "K": 1 / 1024, "M": 1, "G": 1024}


def megabytes(text):
    match = re.match(r"([\d.]+)([BKMG])", text)
    return float(match[1]) * UNITS[match[2]] if match else 0


def look():
    """The app's memory, the biggest graphics process's, every graphics process's, and what the Mac has unused."""
    top = subprocess.run(["top", "-l", "1", "-o", "mem", "-n", "40", "-stats", "mem,command"],
                         capture_output=True, text=True, errors="replace", timeout=60).stdout
    unused = re.search(r"([\d.]+[BKMG]) unused", top)
    app, graphics = 0, [0]
    for line in top.splitlines():
        mem, _, command = line.strip().partition(" ")
        command = command.strip()
        if command.startswith("LocalGames"):
            app = max(app, megabytes(mem))
        elif command.startswith("MTLSimDriver"):
            graphics.append(megabytes(mem))
    return app, max(graphics), sum(graphics), megabytes(unused[1]) if unused else 0


def watch(path):
    while True:
        try:
            line = "%d %s\n" % (time.time(), " ".join("%d" % n for n in look()))
            with open(path, "a") as file:
                file.write(line)
        except (OSError, subprocess.SubprocessError):
            pass
        time.sleep(EVERY)


def since(path, start):
    with open(path) as file:
        rows = [[int(n) for n in line.split()] for line in file if line.endswith("\n")]
    rows = [row for row in rows if row[0] >= start]
    if not rows:
        return "memory not measured"
    both = max(rows, key=lambda row: row[1] + row[2])
    return "at most %d MB (app %d, graphics %d), all graphics %d, at least %d unused on the Mac" % (
        both[1] + both[2], both[1], both[2], max(row[3] for row in rows), min(row[4] for row in rows))


if sys.argv[1] == "watch":
    watch(sys.argv[2])
else:
    print(since(sys.argv[2], int(sys.argv[3])))
