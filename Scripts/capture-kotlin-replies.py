#!/usr/bin/env python3
"""Fills the "reply" field of every line of a corpus file with the reply of the Kotlin JVM conformance server.

Usage: capture-kotlin-replies.py <path to run-server.sh> <corpus.jsonl> [more corpus files...]

Each file is replayed on a fresh server, one request at a time in file order: the next request is sent only after
the previous one was answered, or after a short wait when it gets no reply (unanswerable input). The file is
rewritten in place with the captured replies (null for no reply); every other field is kept.

Used for Tests/JSBridgeCoreTests/Vectors/sample-probes.jsonl and
Tests/JSBridgeConformanceTests/Corpus/edge-cases.jsonl. To add a case, append a line
{"case": "<plain description>", "request": "<raw request text>", "reply": null} and run the script. The golden
vectors are the protocol document's own captures; leave them as they are.
"""

import json
import os
import re
import queue
import subprocess
import sys
import threading

ANSWER_TIMEOUT = 3.0  # seconds to wait for a request that has an id
NO_REPLY_WAIT = 1.0  # seconds to wait before concluding that a request gets no reply


def request_id(raw):
    """The request's string id and whether the request is strict JSON. For text that is not strict JSON (the
    Kotlin host reads some of it leniently), the id is taken from the first `"id":"..."` in the text."""
    try:
        value = json.loads(raw)
    except ValueError:
        match = re.search(r'"id"\s*:\s*"([^"\\]+)"', raw)
        return (match.group(1) if match else None), False
    if isinstance(value, dict) and isinstance(value.get("id"), str) and value["id"]:
        return value["id"], True
    return None, True


def capture(server, path):
    with open(path, encoding="utf-8") as f:
        entries = [json.loads(line) for line in f if line.strip()]
    env = dict(os.environ, JAVA_TOOL_OPTIONS="-Dfile.encoding=UTF-8")
    process = subprocess.Popen(
        [server], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=env,
        encoding="utf-8", errors="surrogateescape", bufsize=1)
    lines = queue.Queue()

    def pump():
        for line in process.stdout:
            lines.put(line.rstrip("\n"))
        lines.put(None)

    threading.Thread(target=pump, daemon=True).start()
    if lines.get(timeout=30) != "READY":
        sys.exit("server did not print READY")
    replies = {}  # id -> list of replies not yet claimed

    def collect(timeout):
        line = lines.get(timeout=timeout)
        if line is None:
            sys.exit("server exited early")
        if line.startswith("OUT:"):
            reply = json.loads(line[4:])
            replies.setdefault(reply.get("id"), []).append(reply)

    for entry in entries:
        raw = entry["request"]
        rid, strict = request_id(raw)
        process.stdin.write("IN:" + raw + "\n")
        process.stdin.flush()
        timeout = ANSWER_TIMEOUT if rid is not None and strict else NO_REPLY_WAIT
        try:
            while not replies.get(rid):
                collect(timeout)
        except queue.Empty:
            pass
        claimed = replies.get(rid) or []
        entry["reply"] = claimed.pop(0) if claimed else None
        if rid is None and claimed:
            sys.exit("a request without an id got a reply: " + raw)
    process.stdin.write("QUIT\n")
    process.stdin.flush()
    process.wait(timeout=10)
    leftovers = {k: v for k, v in replies.items() if v}
    if leftovers:
        sys.exit("unclaimed replies: %r" % leftovers)
    with open(path, "w", encoding="utf-8") as f:
        for entry in entries:
            f.write(json.dumps(entry, ensure_ascii=False, separators=(",", ":")) + "\n")
    print("%s: %d requests, %d answered" % (path, len(entries), sum(e["reply"] is not None for e in entries)))


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    for corpus in sys.argv[2:]:
        capture(sys.argv[1], corpus)
