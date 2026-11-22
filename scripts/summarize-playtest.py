#!/usr/bin/env python3
"""Reads a Spoon Ball playtest recording (JSON Lines, from scripts/pull-playtests.sh) and prints what happened.

    python3 scripts/summarize-playtest.py playtests/spoonball-2026-11-21_15-30-12.jsonl
    python3 scripts/summarize-playtest.py --snaps <file>      also every 5 Hz snapshot in every play
    python3 scripts/summarize-playtest.py --context 8 <file>  seconds of context around each flag (default 5)

First the "felt weird" flags, each with what happened in the seconds around it (snapshots included). Then every
pitch: one line for a ball, strike or foul; for a ball in play, its timeline (seconds since contact, host game
time) and its numbers: contact to first touch, glove to release, throw flight, how long the ball was held, and
the whole play. Standard library only. See TESTING.md, "Playtesting Spoon Ball on a phone".
"""
import argparse
import json
import sys


def num(v, places=2):
    if v is None:
        return "-"
    if isinstance(v, float):
        return f"{v:.{places}f}"
    return str(v)


def pair(v, places=1):
    if not v:
        return "-"
    return "(" + ", ".join(num(float(x), places) for x in v) + ")"


def describe(e):
    """One event as a short line (without its time)."""
    ev = e.get("ev")
    g = e.get
    if ev == "match":
        return f"match on {g('date')} ({g('role')}), players {g('players')}"
    if ev == "me":
        return f"this phone is {g('me')}{' (host)' if g('host') else ''}"
    if ev == "practice":
        s = f"PRACTICE {g('setup')}"
        if g("scripted"):
            v = g("scripted")
            s += f" [scripted v{num(v[0], 0)} la{num(v[1], 0)} spray{num(v[2], 0)}]"
        return s
    if ev == "in" or ev == "rejected":
        a = g("a")
        head = ("REJECTED " if ev == "rejected" else "") + f"{g('by')} {a}"
        if a == "pitch":
            s = f"{head} {g('kind')} aim {pair(g('aim'), 2)} release {num(g('release'), 3)} ({g('verdict') or 'no wind-up'})"
        elif a == "swing":
            s = f"{head} at {num(g('time'), 3)} ring ({num(g('x'), 2)}, {num(g('h'), 2)}) power {num(g('power'))}"
        elif a in ("catch", "dive"):
            s = f"{head} at {num(g('time'), 3)}" + (f" toward {pair(g('toward'), 2)}" if g("toward") else "")
        elif a == "throw":
            s = f"{head} to {g('to')} at {num(g('time'), 3)}" + (f" meter {num(g('release'))}" if g("release") is not None else "") + (" late" if g("late") else "")
        elif a == "stick":
            s = f"{head} #{g('seq')} at {num(g('time'), 3)}" + (f" stick {pair(g('stick'), 2)}" if g("stick") else "") + (f" to {pair(g('to'))}" if g("to") else "")
        elif a in ("run", "back"):
            s = f"{head} {g('runners')}" + (f" to {g('to')}" if g("to") else "") + f" at {num(g('time'), 3)}"
        else:
            s = head
        if ev == "rejected":
            s += f": {g('why')}"
        s += f" (host play clock {num(g('hostPt'), 3)})"
        return s
    if ev == "pitch":
        return (f"pitch #{g('n')} {g('kind')} by {g('by')}: aim {pair(g('aim'), 2)} -> {pair(g('at'), 2)}, "
                f"{g('grade') or 'no grade'}, {'strike' if g('strike') else 'ball'}, at the plate {num(g('plate'))}s"
                + (" (thrown for them)" if g("auto") else ""))
    if ev == "swing":
        if g("scripted"):
            return f"swing by {g('by')} (scripted ball: contact forced)"
        return (f"swing by {g('by')}: timing {num(g('timing'), 3)}s {g('grade')}, ring ({num(g('x'))}, {num(g('h'))}), "
                f"power {num(g('power'))}" + (f", quality {num(g('quality'))} spot {num(g('spot'))} under {num(g('under'))}" if g("quality") is not None else ""))
    if ev == "call":
        return f"call: {g('call')} ({g('count')})"
    if ev == "batted":
        s = f"off the spoon: v{num(g('speed'), 1)} launch {num(g('launch'), 1)} spray {num(g('spray'), 1)}"
        if g("lands") is not None:
            s += f"; lands {num(g('lands'))}s at {pair(g('landAt'))}"
        if g("bounces"):
            s += "; bounces " + " ".join(num(b) for b in g("bounces"))
        if g("wall") is not None:
            s += f"; wall {num(g('wall'))}s"
        if g("over") is not None:
            s += f"; over the wall {num(g('over'))}s"
        if g("foul"):
            s += "; foul"
        if g("kind"):
            s += f"; {g('kind')} for {g('f')} at {num(g('fieldTime'))}s"
        return s
    if ev == "chance":
        return (f"chance: {g('f')} at {pair(g('at'))}, glove {num(g('glove'))}s, window {num(g('window'))}s"
                + (f", hang {num(g('hang'))}s" if g("hang") else ", on the ground") + (", dive" if g("dive") else "")
                + (", foul pop" if g("foul") else "") + f", run by {g('by')}")
    if ev == "chance_end":
        return f"chance over: {g('f')} {'fielded it' if g('fielded') else 'missed it'}" + (" (dropped)" if g("dropped") else "") + (f" misplay {num(g('misplay'))}" if g("misplay") is not None else "")
    if ev == "layout":
        return f"{g('f')} lays out at {num(g('at'))}s"
    if ev == "throw_pick":
        return (f"throw pick for {g('by')}: {g('targets') or 'none'} (auto {g('auto')}), open {num(g('opens'))}-{num(g('closes'))}s"
                + (f", the throw on from {g('relayFrom')}" if g("relayFrom") else "")
                + (", nobody to get: keeps it" if g("keeps") else ""))
    if ev == "steal_throw":
        return f"{g('by')} throws down on the steal: tap {num(g('tap'))}s ({num(g('offCatch'))}s off the catch), release {num(g('release'))}s after the catch"
    if ev == "home_run_scores":
        return f"home run clears the wall at {num(g('pt'))}s: {g('runs')} run(s) on the board"
    if ev == "throw":
        s = f"throw {g('from')} -> {g('to')}: release {num(g('release'))}s, arrives {num(g('arrive'))}s"
        if g("held") is not None:
            s += f" (held {num(g('held'))}s after the glove)"
        if g("relayTo"):
            s += f", on to {g('relayTo')} {num(g('relayRelease'))}-{num(g('relayArrive'))}s"
        if g("wide"):
            s += ", WIDE"
        if g("slow"):
            s += ", slow"
        if g("carried"):
            s += ", run onto the bag (no throw)"
        return s
    if ev == "covers":
        return f"covers ({g('ball')} plays the ball): {g('bags')}"
    if ev == "fly_caught":
        return f"fly caught at {num(g('pt'))}s"
    if ev == "fly_dropped":
        return "fly dropped"
    if ev == "leg":
        return (f"{g('who')} runs from {num(g('from'))} at {num(g('pt'))}s to {g('to')}" + (f" then {g('then')}" if g("then") else "")
                + (f" (leaves {num(g('leaves'))}s)" if g("leaves") is not None else "") + (" (must retouch)" if g("retouch") else ""))
    if ev == "touch":
        return f"{g('who')} touches {g('base')} at {num(g('pt'))}s"
    if ev in ("out", "safe"):
        s = f"{ev.upper()}: {g('who')}" + (f" at {g('base')}" if g("base") else "") + f" ({num(g('pt'))}s)"
        bits = []
        if g("runnerAt") is not None:
            bits.append(f"runner at {num(g('runnerAt'))} bases")
        if g("ballAt") is not None:
            bits.append(f"ball there {num(g('ballAt'))}s")
        if g("coverOn") is not None:
            bits.append(f"cover on the bag {num(g('coverOn'))}s")
        if g("why"):
            bits.append(g("why"))
        return s + (": " + ", ".join(bits) if bits else "")
    if ev == "live_done":
        return f"play put on the board at {num(g('pt'))}s"
    if ev == "board":
        return f"board: {g('inning')}, {g('outs')} out, {g('count')}, {g('bases')}, score {g('score')}"
    if ev == "phase":
        s = f"phase {g('from')} -> {g('to')}"
        if g("batter"):
            s += f" ({g('batter')} bats, {g('pitcher')} pitches)"
        return s
    if ev == "play_end":
        return f"play over after {num(g('len'))}s: {g('call')}" + (f" {g('kind')}" if g("kind") else "") + f", {g('runs')} run(s), {g('outs')} out"
    if ev == "snap":
        s = f"snap pt {num(g('pt'))}: ball {pair(g('ball'))}"
        if g("runners"):
            s += f" | runners {g('runners')}"
        if g("fielders"):
            s += f" | {g('fielders')}"
        return s
    if ev == "flag":
        return ">>> FELT WEIRD <<<" + (f" ({g('phase')}, {num(g('pt'))}s into the play on the phone)" if g("pt") is not None else f" ({g('phase')})") + (f" note: {g('note')}" if g("note") else "")
    if ev == "view":
        s = f"view arrived: {g('phase')} #{g('n')}"
        for k in ("call", "chance", "hit"):
            if g(k):
                s += f" {k} {g(k)}"
        if g("pick"):
            s += " pick"
        if g("calls"):
            s += f" calls {g('calls')}"
        return s
    if ev == "send":
        return f"sent {json.dumps(g('a'), separators=(',', ':'))}"
    if ev == "announce":
        return f"announce: {g('text')}"
    if ev == "left":
        return f"{g('who')} left"
    if ev == "end":
        return f"MATCH OVER {g('score')}: {g('headline')}"
    if ev == "cap":
        return f"(file cap reached at {g('bytes')} bytes: nothing after this was recorded)"
    if ev == "close":
        return "file closed"
    return json.dumps(e)


def clock_of(e):
    """Seconds on the shared axis: host game time when the line has it, else real time."""
    return e.get("g", e.get("t", 0.0))


def stats(events):
    """Numbers for one ball in play."""
    out = {}
    batted = next((e for e in events if e["ev"] == "batted"), None)
    chance = next((e for e in events if e["ev"] == "chance"), None)
    throws = [e for e in events if e["ev"] == "throw"]
    end = next((e for e in events if e["ev"] == "play_end"), None)
    caught = next((e for e in events if e["ev"] == "fly_caught"), None)
    if chance:
        out["contact to first touch"] = chance.get("glove")
    elif batted and batted.get("fieldTime") is not None:
        out["contact to first touch"] = batted.get("fieldTime")
    if throws:
        first = throws[0]
        if first.get("held") is not None:
            out["glove to release"] = first.get("held")
        if first.get("release") is not None and first.get("arrive") is not None:
            out["throw flight"] = first["arrive"] - first["release"]
        out["throws"] = len(throws)
    if caught:
        out["fly caught at"] = caught.get("pt")
    if end:
        out["play length"] = end.get("len")
        touch = out.get("contact to first touch")
        if touch is not None and end.get("len") is not None:
            # In a glove (or a hand) from the first touch to the end, less the time in the air on throws.
            air = sum((t.get("arrive") or 0) - (t.get("release") or 0) for t in throws)
            out["ball held"] = max(0.0, end["len"] - touch - air)
    return out


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("file")
    parser.add_argument("--snaps", action="store_true", help="show every snapshot in every play")
    parser.add_argument("--context", type=float, default=5.0, help="seconds around each flag (default 5)")
    args = parser.parse_args()

    events = []
    with open(args.file, encoding="utf-8") as f:
        for n, line in enumerate(f, 1):
            line = line.strip()
            if not line:
                continue
            try:
                events.append(json.loads(line))
            except json.JSONDecodeError:
                print(f"(line {n} is not JSON, skipped)", file=sys.stderr)
    if not events:
        sys.exit("empty recording")

    head = [e for e in events if e["ev"] in ("match", "me")]
    for e in head:
        print(describe(e))
    kinds = {}
    for e in events:
        kinds[e["ev"]] = kinds.get(e["ev"], 0) + 1
    print(f"{len(events)} lines: {kinds.get('pitch', 0)} pitches, {kinds.get('batted', 0)} balls in play, "
          f"{kinds.get('flag', 0)} flag(s), {kinds.get('rejected', 0)} rejected input(s)")
    print()

    # Flags first, with their context.
    flags = [i for i, e in enumerate(events) if e["ev"] == "flag"]
    if flags:
        print("=" * 78)
        print(f"FLAGS ({len(flags)})")
        print("=" * 78)
        for k, i in enumerate(flags, 1):
            at = clock_of(events[i])
            print(f"\nFlag {k} at {'game' if 'g' in events[i] else 'real'} {num(at)}s "
                  f"(real {num(events[i].get('t'))}s into the file):")
            for e in events:
                c = clock_of(e)
                if at - args.context <= c <= at + args.context and e["ev"] not in ("match",):
                    mark = ">>" if e is events[i] else "  "
                    print(f"  {mark} {num(c - at):>6}s  {describe(e)}")
        print()

    # Every pitch.
    print("=" * 78)
    print("PITCHES AND PLAYS")
    print("=" * 78)
    starts = []
    for i, e in enumerate(events):
        if e["ev"] in ("pitch", "practice"):
            # The pitcher's own input comes just before its pitch: it starts the chunk.
            before = events[i - 1] if i else {}
            starts.append(i - 1 if before.get("ev") == "in" and before.get("a") == "pitch" else i)
    starts.append(len(events))
    # Anything before the first pitch (board, phase) is skipped; flags there were shown above.
    for a, b in zip(starts, starts[1:]):
        chunk = events[a:b]
        first = next(e for e in chunk if e["ev"] in ("pitch", "practice"))
        if first["ev"] == "practice":
            print(f"\n{describe(first)}")
            continue
        in_play = any(e["ev"] == "batted" for e in chunk)
        call = next((e for e in chunk if e["ev"] == "call"), None)
        swing = next((e for e in chunk if e["ev"] == "swing"), None)
        flagged = any(e["ev"] == "flag" for e in chunk)
        board = next((e for e in reversed(events[:a]) if e["ev"] == "board"), None)
        situation = f"{board['inning']}, {board['outs']} out, {board['count']}, {board['bases']}" if board else "start"
        if not in_play:
            line = f"#{first.get('n')} [{situation}] {first.get('kind')} {first.get('grade') or ''} -> "
            line += (f"swing {num(swing.get('timing'), 3)}s {swing.get('grade')}; " if swing else "")
            line += call["call"] if call else "?"
            print(line + ("   <<< FLAG" if flagged else ""))
            continue
        print(f"\n--- #{first.get('n')} [{situation}] game {num(clock_of(first))}s, real {num(first.get('t'))}s"
              + ("   <<< FLAG" if flagged else ""))
        contact = next(e for e in chunk if e["ev"] == "batted")
        g0 = clock_of(contact)
        for e in chunk:
            if e["ev"] == "snap" and not args.snaps:
                continue
            if e["ev"] in ("view", "send") and not flagged:
                continue
            c = clock_of(e)
            rel = f"+{num(c - g0)}" if c >= g0 else f"{num(c - g0)}"
            print(f"  {rel:>7}  {describe(e)}")
        st = stats(chunk)
        if st:
            print("  numbers: " + ", ".join(f"{k} {num(v) if isinstance(v, float) else v}{'s' if isinstance(v, float) else ''}" for k, v in st.items()))

    end = next((e for e in events if e["ev"] == "end"), None)
    if end:
        print(f"\n{describe(end)}")


if __name__ == "__main__":
    main()
