#!/usr/bin/env python3
"""Prints what an app's crash reports (.ips files) say, short enough for a CI log: what stopped it, any message, and the
calls that led there.

    scripts/ci-crash-report.py <report.ips>...
"""
import json
import sys

MOST_FRAMES = 40


def frames(report, frames):
    images = report.get("usedImages", [])
    for frame in frames[:MOST_FRAMES]:
        index = frame.get("imageIndex", -1)
        image = images[index].get("name", "?") if 0 <= index < len(images) else "?"
        where = frame.get("symbol") or "+0x%x" % frame.get("imageOffset", 0)
        line = "  (%s:%s)" % (frame["sourceFile"], frame.get("sourceLine", "?")) if "sourceFile" in frame else ""
        yield "    %-28s %s%s" % (image, where, line)


def show(path):
    with open(path, encoding="utf-8", errors="replace") as file:
        header, _, body = file.read().partition("\n")
    report = json.loads(body)
    print("==", path.rsplit("/", 1)[-1])
    print("  launched", report.get("procLaunch"), "stopped", report.get("captureTime"))
    for key in ("exception", "termination", "asi", "vmRegionInfo"):
        if report.get(key):
            print("  %s: %s" % (key, json.dumps(report[key])[:1500]))
    if report.get("lastExceptionBacktrace"):
        print("  the exception was thrown from:")
        print(*frames(report, report["lastExceptionBacktrace"]), sep="\n")
    for number, thread in enumerate(report.get("threads", [])):
        if thread.get("triggered") or number == report.get("faultingThread"):
            print("  thread %d %s:" % (number, thread.get("queue") or thread.get("name") or ""))
            print(*frames(report, thread.get("frames", [])), sep="\n")


for path in sys.argv[1:]:
    try:
        show(path)
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as error:
        print("== %s can't be read: %s" % (path, error))
