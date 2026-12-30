#!/usr/bin/env python3
"""Runs the flaccovers command on small generated files. Usage: test.py path/to/flaccovers"""
import base64, os, pathlib, struct, subprocess, sys, tempfile

TOOL = os.path.abspath(sys.argv[1])
PNG = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")
AUDIO = bytes(range(256)) * 40

def picture(kind=3, data=PNG, mime=b"image/png"):
    text = "Front café".encode()
    return 6, struct.pack(">II", kind, len(mime)) + mime + struct.pack(">I", len(text)) + text + bytes(16) + struct.pack(">I", len(data)) + data

def comments(*fields):
    out = struct.pack("<I", 4) + b"test" + struct.pack("<I", len(fields))
    for f in fields: out += struct.pack("<I", len(f.encode())) + f.encode()
    return 4, out

def flac(*blocks):
    blocks = ((0, bytes(34)),) + blocks
    return b"fLaC" + b"".join(bytes([t | (128 if i == len(blocks) - 1 else 0)]) + len(b).to_bytes(3, "big") + b for i, (t, b) in enumerate(blocks)) + AUDIO

def frames(data):
    assert data[:5] == b"ID3\x04\0", data[:5]
    size = lambda b: b[0] << 21 | b[1] << 14 | b[2] << 7 | b[3]
    end, at, out = 10 + size(data[6:10]), 10, {}
    while at < end:
        n = size(data[at+4:at+8]); out[data[at:at+4].decode()] = data[at+10:at+10+n]; at += 10 + n
    assert at == end
    return out, data[end:]

def run(command, folder):
    r = subprocess.run([TOOL, command, str(folder)], capture_output=True, text=True)
    return r.returncode, r.stdout

def case(name):
    def wrap(f):
        with tempfile.TemporaryDirectory() as d: f(pathlib.Path(d))
        print("ok  ", name)
    return wrap

@case("adds cover and text, keeps every FLAC byte, removal restores the file")
def _(d):
    original = flac(comments("title=Björk – Jóga 音楽", "ARTIST=A", "ARTIST=B", "ALBUM=X", "DATE=2013-06-18", "TRACKNUMBER=2", "TRACKTOTAL=10"), picture())
    f = d / "a.FLAC"; f.write_bytes(original); os.utime(f, (1e9, 1e9)); subprocess.run(["xattr", "-w", "test.x", "1", f], check=True)
    assert run("add", d) == (0, "added: 1\n")
    tag, rest = frames(f.read_bytes())
    assert rest == original
    assert tag["TIT2"] == b"\x03" + "Björk – Jóga 音楽".encode() and tag["TPE1"] == b"\x03A; B"
    assert tag["TDRC"] == b"\x032013-06-18" and tag["TRCK"] == b"\x032/10" and tag["APIC"].endswith(b"\x03\0" + PNG)
    assert subprocess.check_output(["xattr", "-p", "test.x", f]) == b"1\n"
    assert run("add", d) == (0, "skipped: 1\n") and run("scan", d) == (0, "done: 1\n")
    assert run("remove", d) == (0, "removed: 1\n") and f.read_bytes() == original
    assert os.listdir(d) == ["a.FLAC"]

@case("prefers the front cover, skips linked pictures")
def _(d):
    (d / "a.flac").write_bytes(flac(picture(4, PNG + b"back"), picture(3, b"http://x", b"-->"), picture(3, PNG + b"front")))
    run("add", d); assert frames((d / "a.flac").read_bytes())[0]["APIC"].endswith(b"front")

@case("refreshes the tag after the FLAC metadata was edited")
def _(d):
    f = d / "a.flac"; f.write_bytes(flac(comments("TITLE=old"), picture())); run("add", d)
    new = flac(comments("TITLE=new"), picture()); tagged = f.read_bytes()
    f.write_bytes(tagged[:len(tagged) - len(frames(tagged)[1])] + new)
    assert run("scan", d) == (0, "to do: 1\n"); run("add", d)
    tag, rest = frames(f.read_bytes()); assert tag["TIT2"] == b"\x03new" and rest == new

@case("never touches files with another ID3 tag, without a cover, or that are not FLAC")
def _(d):
    files = {"foreign.flac": b"ID3\x03\0\0\0\0\0\x0a" + bytes(10) + flac(picture()), "nocover.flac": flac(comments("TITLE=x")),
             "fake.flac": b"not a flac at all", "empty.flac": b"", "cut.flac": flac(picture())[:80], "badimage.flac": flac(picture(3, b"garbage")), "song.mp3": b"x"}
    for n, b in files.items(): (d / n).write_bytes(b)
    code, out = run("add", d); assert code == 1 and "failed: 4" in out and "skipped: 2" in out, out
    run("remove", d); assert {n: (d / n).read_bytes() for n in files} == files and len(os.listdir(d)) == len(files)

@case("leaves symlinks, hard links and read-only folders alone")
def _(d):
    out = d / "out"; out.mkdir(); (out / "real").write_bytes(flac(picture()))
    a = d / "in"; a.mkdir(); (a / "link.flac").symlink_to(out / "real")
    (a / "h1.flac").write_bytes(flac(picture())); os.link(a / "h1.flac", a / "h2.flac")
    code, text = run("add", a); assert code == 1 and "failed: 2" in text and "added" not in text, text
    ro = d / "ro"; ro.mkdir(); (ro / "a.flac").write_bytes(flac(picture())); ro.chmod(0o555)
    code, text = run("add", ro); ro.chmod(0o755)
    assert code == 1 and (ro / "a.flac").read_bytes() == flac(picture()) and (out / "real").read_bytes() == flac(picture())
