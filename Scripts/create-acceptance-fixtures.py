import argparse
import csv
import json
from pathlib import Path
import plistlib
import struct
import zlib


def write_json(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def write_plist(path, value):
    with path.open("wb") as output:
        plistlib.dump(value, output)


def create_preferences(directory):
    write_plist(directory / "Ice.plist", {
        "AutoRehide": True,
        "RehideStrategy": 1,
        "RehideInterval": 7,
        "Hotkeys": {"ToggleHiddenSection": b"[122,5]"},
        "Sections": json.dumps([
            {"name": "Visible", "controlItem": {"autosaveName": "Old Entrance"}},
            {"name": "Hidden", "controlItem": {"autosaveName": "Duplicate"}},
            {"name": "Always Hidden", "controlItem": {"autosaveName": "Duplicate"}},
        ]).encode(),
        "NSStatusItem Preferred Position SItem": 42,
        "NSStatusItem Preferred Position Clock": 85,
    })
    write_plist(directory / "Scroll-Reverser.plist", {
        "ReverseX": False,
        "ReverseY": True,
        "ReverseMouse": True,
        "ReverseTrackpad": False,
        "DiscreteScrollStepSize": 3,
        "InvertScrollingOn": True,
    })
    write_plist(directory / "KeySwitch-Local.plist", {"left": True, "right": False, "hotkeyIndex": 1})
    write_plist(directory / "KeySwitch-Remote.plist", {
        "remote.mapping.v1": b'{"control":"control","option":"command","command":"option"}',
        "remote.tap.position.v3": "sessionHead",
        "remote.replay.v3": False,
        "remote.shortcut.disabled": True,
    })


def create_launcher(directory):
    titles = ("微信", "重庆", "Atlas Workspace", "Café")
    queries = ("wx", "cq", "Atlas", "cafe")
    with (directory / "Launcher-1000.csv").open("w", newline="", encoding="utf-8") as items, \
            (directory / "Launcher-queries.csv").open("w", newline="", encoding="utf-8") as proof:
        item_writer, query_writer = csv.writer(items), csv.writer(proof)
        item_writer.writerow(("name", "type", "path"))
        query_writer.writerow(("query", "expected_first_item"))
        for index in range(1000):
            token = f"sample{index:04d}"
            family = index % len(titles)
            name = f"{titles[family]} {token}"
            item_writer.writerow((name, "url", f"https://example.test/{token}"))
            if index < 100:
                query_writer.writerow((f"{queries[family]} {token}", name))

    targets = directory / "Launcher-Targets"
    targets.mkdir()
    document = targets / "Fixture.txt"
    document.write_text("Synthetic file target for acceptance.\n", encoding="utf-8")
    script = targets / "Fixture.sh"
    script.write_text("#!/bin/sh\nprintf '%s\\n' 'MacTools acceptance fixture'\n", encoding="utf-8")
    script.chmod(0o700)
    examples = [
        {"name": "Finder", "kind": "app", "url": "file:///System/Library/CoreServices/Finder.app"},
        {"name": "Fixture File", "kind": "file", "url": document.resolve().as_uri()},
        {"name": "Fixture Folder", "kind": "folder", "url": targets.resolve().as_uri()},
        {"name": "Fixture Website", "kind": "url", "url": "https://example.com/"},
        {"name": "Fixture Script", "kind": "script", "url": script.resolve().as_uri()},
        {"name": "Fixture Display Sleep", "kind": "system", "systemAction": "displaySleep"},
        {"name": "Missing Windows File", "kind": "file", "url": "file:///C:/Fixtures/obsolete.txt"},
    ]
    for index, item in enumerate(examples, start=301):
        item["id"] = identifier(index)
    write_json(directory / "Launcher-Targets.json", {
        "schemaVersion": 1, "groups": [{"id": identifier(300), "name": "Acceptance Targets", "items": examples}],
    })


def identifier(index):
    return f"00000000-0000-4000-8000-{index:012d}"


def png_chunk(kind, contents):
    return struct.pack(">I", len(contents)) + kind + contents + struct.pack(">I", zlib.crc32(kind + contents))


def create_image(path, index):
    side = 64
    pixel = bytes((40 + index * 10, 130, 185))
    scanline = b"\0" + pixel * side
    header = png_chunk(b"IHDR", struct.pack(">IIBBBBB", side, side, 8, 2, 0, 0, 0))
    pixels = png_chunk(b"IDAT", zlib.compress(scanline * side))
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + header + pixels + png_chunk(b"IEND", b""))


def create_notes(directory):
    workspace = directory / "PA-Notes-Performance"
    for child in ("notes", "assets", ".recovery"):
        (workspace / child).mkdir(parents=True)
    group = identifier(100)
    entries = {}
    paper = ("yellow", "blue", "green", "rose")
    note_sizes = {1: 32 * 1024, 2: 256 * 1024}
    for index in range(1, 14):
        note_id = identifier(index)
        size = note_sizes.get(index, 1024)
        title = f"Fixture Note {index:02d}"
        image = f"sample-{index:02d}.png"
        create_image(workspace / "assets" / image, index)
        prefix = f"# {title}\n\n- [ ] 中文与 emoji 🧪\n\n![Fixture](../assets/{image})\n\n".encode()
        line = b"This is a synthetic Markdown performance fixture for the MacTools editor.\n"
        body = (prefix + line * (size // len(line) + 1))[:size]
        (workspace / "notes" / f"{note_id}.md").write_bytes(body)
        entries[note_id] = {"title": title, "open": index <= 12, "pinned": index % 2 == 0, "trashed": index == 13,
                            "group": group, "paper": paper[index % len(paper)]}
    write_json(workspace / "workspace.json", {"version": 1, "id": identifier(200), "name": "Synthetic Notes",
                                               "groups": {group: "Acceptance"}, "notes": entries})
    (workspace / ".recovery" / f"{identifier(1)}.previous.md").write_text("Previous synthetic revision.\n", encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description="Create synthetic MacTools acceptance fixtures.")
    parser.add_argument("output", type=Path)
    directory = parser.parse_args().output
    directory.mkdir(parents=True, exist_ok=False)
    create_preferences(directory)
    create_launcher(directory)
    create_notes(directory)
    print(directory)


if __name__ == "__main__":
    main()
