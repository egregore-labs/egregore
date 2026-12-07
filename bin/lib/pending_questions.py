#!/usr/bin/env python3
import json
import os
import re
import sys

FIELD = re.compile(r"^(to|status|from|topic|harvest_id):[ \t]*(.*)$")
MAX_BYTES = 256 * 1024


def read_fields(path):
    with open(path, "rb") as stream:
        raw = stream.read(MAX_BYTES + 1)
    if len(raw) > MAX_BYTES:
        raise ValueError("question file exceeds size bound")

    fields = {}
    for line in raw.decode("utf-8", "replace").split("\n"):
        match = FIELD.match(line)
        if match and match.group(1) not in fields:
            fields[match.group(1)] = match.group(2).replace('"', "")
            if len(fields) == 5:
                break
    return fields


def recipient(value):
    words = value.lower().split()
    return words[0] if words else ""


def collect(question_dir, root, identities):
    accepted = {identity.lower() for identity in identities if identity}
    records = []
    for name in sorted(os.listdir(question_dir)):
        if not name.endswith(".md"):
            continue
        path = os.path.join(question_dir, name)
        if not os.path.isfile(path):
            continue
        try:
            fields = read_fields(path)
        except (OSError, ValueError):
            continue
        if recipient(fields.get("to", "")) not in accepted:
            continue
        if fields.get("status", "") != "pending":
            continue
        records.append({
            "from": fields.get("from", ""),
            "topic": fields.get("topic", ""),
            "harvest_id": fields.get("harvest_id", ""),
            "file": os.path.relpath(path, root),
        })
    return records


def main():
    if len(sys.argv) != 7:
        raise SystemExit(2)
    question_dir, root, *identities = sys.argv[1:]
    try:
        records = collect(question_dir, root, identities)
    except OSError:
        records = []
    json.dump(records, sys.stdout, ensure_ascii=False, separators=(",", ":"))
    sys.stdout.write("\n")


if __name__ == "__main__":
    main()
