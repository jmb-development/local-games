#!/usr/bin/env python3
"""What each crash report (.ips) says, in a few lines: why, and the code it was in. For CI's log."""
import json
import sys


def summary(path):
    with open(path, encoding="utf-8", errors="replace") as file:
        header, _, body = file.read().partition("\n")
    head, report = json.loads(header), json.loads(body)
    exception, end = report.get("exception", {}), report.get("termination", {})
    yield f"{head.get('app_name', '?')} at {report.get('captureTime', head.get('timestamp', '?'))}"
    yield "  " + " ".join(str(exception[k]) for k in ("type", "signal", "subtype", "message") if k in exception)
    if end:
        yield "  ended by " + " ".join(str(end[k]) for k in ("namespace", "indicator", "byProc") if k in end)
    for said in report.get("asi", {}).values():
        yield "  said: " + " ".join(said)[:600]
    images, threads = report.get("usedImages", []), report.get("threads", [])
    fault = report.get("faultingThread")
    if fault is None or fault >= len(threads):
        return
    thread = threads[fault]
    yield f"  thread {fault} {thread.get('name') or thread.get('queue') or ''}"
    for frame in thread.get("frames", [])[:18]:
        index = frame.get("imageIndex", -1)
        image = images[index].get("name", "?") if 0 <= index < len(images) else "?"
        where = f" ({frame['sourceFile']}:{frame.get('sourceLine', '?')})" if "sourceFile" in frame else ""
        yield f"    {image}  {frame.get('symbol', hex(frame.get('imageOffset', 0)))}{where}"


for path in sys.argv[1:]:
    try:
        print("\n".join(summary(path)))
    except (ValueError, OSError) as error:
        print(f"{path}: {error}")
