"""waddle-import: Firefox, Chrome and bookmarks.html into Waddle's Bookmarks.json.

Each source is built the way the browser writes it (Firefox's places.sqlite
tables and its mozLz4 session file, Chrome's Bookmarks JSON with 1601-based
microsecond times, a Netscape bookmarks.html), imported into a temporary Waddle
profile, and the result read back in Waddle's format (version 2, items of
type bookmark/folder with ids and millisecond times).
"""
from __future__ import annotations

import importlib.machinery
import importlib.util
import json
import sqlite3
import struct
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "buildroot-external" / "board" / "desktop" / "rootfs-overlay" / "usr" / "bin" / "waddle-import"


def load():
    loader = importlib.machinery.SourceFileLoader("waddle_import", str(SCRIPT))
    spec = importlib.util.spec_from_loader("waddle_import", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


wi = load()


def lz4_literals(data: bytes) -> bytes:
    """A valid LZ4 block holding everything as one literal run."""
    n = len(data)
    if n < 15:
        return bytes([n << 4]) + data
    rest, ext = n - 15, bytearray()
    while rest >= 255:
        ext.append(255)
        rest -= 255
    ext.append(rest)
    return bytes([0xF0]) + bytes(ext) + data


def mozlz4(data: bytes, block: bytes | None = None) -> bytes:
    return b"mozLz40\0" + struct.pack("<I", len(data)) + (block if block is not None else lz4_literals(data))


def make_firefox(root: Path, session: dict | None = None) -> Path:
    prof = root / "abcd.default-release"
    prof.mkdir(parents=True)
    (root / "profiles.ini").write_text(
        "[Install4F96D1932A9F858E]\nDefault=abcd.default-release\nLocked=1\n\n"
        "[Profile0]\nName=default-release\nIsRelative=1\nPath=abcd.default-release\n")
    db = sqlite3.connect(prof / "places.sqlite")
    db.executescript("""
        CREATE TABLE moz_places (id INTEGER PRIMARY KEY, url TEXT, title TEXT);
        CREATE TABLE moz_bookmarks (id INTEGER PRIMARY KEY, type INTEGER, fk INTEGER, parent INTEGER,
                                    position INTEGER, title TEXT, dateAdded INTEGER, guid TEXT);
        INSERT INTO moz_places VALUES (1,'https://pengyos.catbee.ca/','PengyOS'),
                                      (2,'https://example.com/a','A'),
                                      (3,'place:sort=8&maxResults=10','Recent'),
                                      (4,'https://example.com/b','B'),
                                      (5,'https://example.com/tagged','T');
        INSERT INTO moz_bookmarks VALUES
          (1,2,NULL,0,0,'',0,'root________'),
          (2,2,NULL,1,0,'menu',0,'menu________'),
          (3,2,NULL,1,1,'toolbar',0,'toolbar_____'),
          (4,2,NULL,1,2,'tags',0,'tags________'),
          (5,2,NULL,1,3,'unfiled',0,'unfiled_____'),
          (6,2,NULL,1,4,'mobile',0,'mobile______'),
          (10,1,1,3,1,'PengyOS',1700000000000000,'g10'),
          (11,2,NULL,3,0,'Work',1700000000000000,'g11'),
          (12,1,2,11,0,'Site A',1700000000000000,'g12'),
          (13,1,3,3,2,'Recent',1700000000000000,'g13'),
          (14,3,NULL,3,3,NULL,1700000000000000,'g14'),
          (15,1,4,2,0,'Site B',1700000000000000,'g15'),
          (16,2,NULL,4,0,'mytag',0,'g16'),
          (17,1,5,16,0,NULL,0,'g17'),
          (18,2,NULL,5,0,'Empty',0,'g18');
    """)
    db.commit()
    db.close()
    if session is not None:
        (prof / "sessionstore-backups").mkdir()
        (prof / "sessionstore-backups" / "recovery.jsonlz4").write_bytes(
            mozlz4(json.dumps(session).encode()))
    return prof


SESSION = {"windows": [
    {"tabs": [
        {"entries": [{"url": "https://old.example/", "title": "old"},
                     {"url": "https://news.example/", "title": "News"}], "index": 2},
        {"entries": [{"url": "about:newtab", "title": "New Tab"}], "index": 1},
    ]},
    {"tabs": [{"entries": [{"url": "https://mail.example/", "title": "Mail"}], "index": 1}]},
]}


def titles(items):
    return [it.get("title") for it in items]


def find(items, title):
    return next(it for it in items if it.get("title") == title)


def test_mozlz4_with_overlapping_match():
    # "abcabcabcabc": literals "abc", then a match of 9 at offset 3 (overlaps itself).
    block = bytes([(3 << 4) | (9 - 4)]) + b"abc" + struct.pack("<H", 3)
    assert wi.mozlz4_decode(mozlz4(b"abc" * 4, block)) == b"abc" * 4
    long = bytes(range(256)) * 3
    assert wi.mozlz4_decode(mozlz4(long)) == long
    with pytest.raises(wi.ImportError_):
        wi.mozlz4_decode(b"notmozlz" + bytes(8))


def test_firefox_bookmarks_and_tabs(tmp_path, monkeypatch):
    ff = tmp_path / "ff"
    make_firefox(ff, SESSION)
    monkeypatch.setattr(wi, "FIREFOX_ROOTS", [ff])
    monkeypatch.setattr(wi, "waddle_running", lambda: False)
    waddle = tmp_path / "waddle"
    assert wi.main(["firefox", "--to", str(waddle)]) == 0

    store = json.loads((waddle / "Bookmarks.json").read_text())
    assert store["version"] == 2
    imp = find(store["items"], "Imported from Firefox")
    # Toolbar first, tags and empty folders left out, place: queries and separators dropped.
    assert titles(imp["children"]) == ["Bookmarks Toolbar", "Bookmarks Menu", "Open tabs"]
    toolbar = find(imp["children"], "Bookmarks Toolbar")
    assert titles(toolbar["children"]) == ["Work", "PengyOS"]
    assert find(toolbar["children"], "Work")["children"][0]["url"] == "https://example.com/a"
    assert find(toolbar["children"], "PengyOS")["dateAdded"] == 1700000000000
    tabs = find(imp["children"], "Open tabs")
    assert titles(tabs["children"]) == ["Window 1", "Window 2"]
    # The current entry of each tab (index is 1-based), about: pages skipped.
    assert [t["url"] for t in tabs["children"][0]["children"]] == ["https://news.example/"]
    for it in [imp, toolbar]:
        assert it["type"] == "folder" and it["id"] and isinstance(it["dateAdded"], int)


def test_rerun_replaces_folder_and_keeps_backup(tmp_path, monkeypatch):
    ff = tmp_path / "ff"
    make_firefox(ff)
    monkeypatch.setattr(wi, "FIREFOX_ROOTS", [ff])
    monkeypatch.setattr(wi, "waddle_running", lambda: False)
    waddle = tmp_path / "waddle"
    waddle.mkdir()
    own = {"id": "x", "dateAdded": 1, "lastModified": 1, "type": "bookmark", "url": "https://mine.example/"}
    (waddle / "Bookmarks.json").write_text(json.dumps({"version": 2, "items": [own]}))
    assert wi.main(["firefox", "--to", str(waddle)]) == 0
    assert wi.main(["firefox", "--to", str(waddle)]) == 0
    items = json.loads((waddle / "Bookmarks.json").read_text())["items"]
    assert items[0] == own
    assert titles(items).count("Imported from Firefox") == 1
    backup = json.loads((waddle / "Bookmarks.json.before-import").read_text())["items"]
    assert titles(backup) == [None, "Imported from Firefox"]


def test_refuses_while_waddle_runs_and_dry_run_writes_nothing(tmp_path, monkeypatch):
    ff = tmp_path / "ff"
    make_firefox(ff)
    monkeypatch.setattr(wi, "FIREFOX_ROOTS", [ff])
    waddle = tmp_path / "waddle"
    monkeypatch.setattr(wi, "waddle_running", lambda: True)
    assert wi.main(["firefox", "--to", str(waddle)]) == 2
    assert wi.main(["firefox", "--to", str(waddle), "--dry-run"]) == 0
    assert not (waddle / "Bookmarks.json").exists()


def test_chrome(tmp_path, monkeypatch):
    root = tmp_path / "google-chrome"
    (root / "Profile 1").mkdir(parents=True)
    (root / "Local State").write_text(json.dumps({"profile": {"last_used": "Profile 1"}}))
    t = str(wi.CHROME_EPOCH_OFFSET_US + 1700000000000000)
    (root / "Profile 1" / "Bookmarks").write_text(json.dumps({"roots": {
        "bookmark_bar": {"children": [
            {"type": "url", "name": "PengyOS", "url": "https://pengyos.catbee.ca/", "date_added": t},
            {"type": "folder", "name": "Dev", "children": [
                {"type": "url", "name": "Ext", "url": "chrome://extensions/"},
                {"type": "url", "name": "Docs", "url": "https://docs.example/"}]}]},
        "other": {"children": []},
        "synced": {"children": [{"type": "url", "name": "M", "url": "https://m.example/"}]}}}))
    monkeypatch.setattr(wi, "CHROME_ROOTS", [root])
    monkeypatch.setattr(wi, "waddle_running", lambda: False)
    waddle = tmp_path / "waddle"
    assert wi.main(["chrome", "--to", str(waddle)]) == 0
    imp = find(json.loads((waddle / "Bookmarks.json").read_text())["items"], "Imported from Chrome")
    assert titles(imp["children"]) == ["Bookmarks Bar", "Mobile Bookmarks"]
    bar = imp["children"][0]["children"]
    assert bar[0]["dateAdded"] == 1700000000000
    assert [b["url"] for b in find(bar, "Dev")["children"]] == ["https://docs.example/"]


def test_bookmarks_html(tmp_path, monkeypatch):
    f = tmp_path / "bookmarks.html"
    f.write_text("""<!DOCTYPE NETSCAPE-Bookmark-file-1>
<META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
<TITLE>Bookmarks</TITLE>
<H1>Bookmarks</H1>
<DL><p>
    <DT><H3 ADD_DATE="1700000000">Toolbar</H3>
    <DL><p>
        <DT><A HREF="https://pengyos.catbee.ca/" ADD_DATE="1700000000">PengyOS &amp; co</A>
        <DT><H3>Nested</H3>
        <DL><p>
            <DT><A HREF="https://deep.example/">Deep</A>
        </DL><p>
        <DT><A HREF="javascript:alert(1)">Bookmarklet</A>
    </DL><p>
    <DT><A HREF="https://top.example/">Top</A>
    <DT><H3>Empty</H3>
    <DL><p>
    </DL><p>
</DL>
""")
    monkeypatch.setattr(wi, "waddle_running", lambda: False)
    waddle = tmp_path / "waddle"
    assert wi.main(["html", str(f), "--to", str(waddle)]) == 0
    imp = find(json.loads((waddle / "Bookmarks.json").read_text())["items"], "Imported from bookmarks.html")
    assert titles(imp["children"]) == ["Toolbar", "Top"]
    toolbar = imp["children"][0]
    assert toolbar["dateAdded"] == 1700000000000
    assert titles(toolbar["children"]) == ["PengyOS & co", "Nested"]
    assert toolbar["children"][1]["children"][0]["url"] == "https://deep.example/"


def test_missing_profile_is_a_clear_error(tmp_path, monkeypatch, capsys):
    monkeypatch.setattr(wi, "FIREFOX_ROOTS", [tmp_path / "nowhere"])
    assert wi.main(["firefox", "--to", str(tmp_path / "w")]) == 1
    assert "no Firefox profile found" in capsys.readouterr().err


def test_default_profile_follows_the_installed_browser(tmp_path, monkeypatch):
    monkeypatch.setattr(wi, "CONFIG", tmp_path)
    have = set()
    monkeypatch.setattr(wi.shutil, "which", lambda name: f"/usr/bin/{name}" if name in have else None)
    have.update({"ladybird"})                       # before Waddle: Ladybird's folder
    assert wi.waddle_profile(None) == tmp_path / "Ladybird" / "Profiles" / "default"
    have.add("waddle")
    assert wi.waddle_profile(None) == tmp_path / "Waddle" / "Profiles" / "default"
    (tmp_path / "Ladybird").mkdir()                 # not yet moved by Waddle's first start
    assert wi.waddle_profile(None) == tmp_path / "Ladybird" / "Profiles" / "default"
    (tmp_path / "Waddle").mkdir()
    assert wi.waddle_profile(None) == tmp_path / "Waddle" / "Profiles" / "default"
