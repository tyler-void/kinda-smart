#!/usr/bin/env python3
"""Publish gate (FR-17): fail if anything reachable from REV must not be public. Standard library + gitleaks.

    python3 -I scripts/publish_gate.py [REV ...]      (default: all refs)

Checks every commit (identity, message) and every blob and path in the history for home paths, private
network addresses, this machine's hostname, session links, unknown e-mail addresses, private terms and
secrets. Archives and models are refused, because their contents are not scanned.
Private terms live outside the repo: $KS_GATE_TERMS, one "scope<TAB>name|lit|re<TAB>value" per line.
Exit 0 = pass, 1 = leak found, 2 = the gate could not run.
"""
import os, re, socket, subprocess, sys, unicodedata
from pathlib import Path

ALIAS = "Tyler <code@tyler-void.dev>"
EMAILS_OK = {"code@tyler-void.dev", "noreply@anthropic.com", "git@github.com"}
TERMS = Path(os.environ.get("KS_GATE_TERMS", Path.home() / ".config/kinda-polite/gate-terms.txt"))
FORBIDDEN = re.compile(r"(^|/)(llama\.cpp[^/]*|models)/|^ui/dist/|^local/|(^|/)(spec-[^/]*|notes|report[^/]*)\.md$|conversations|_conv_|-chat/"
                       r"|\.(zip|gz|tgz|tar|xz|zst|bz2|7z|rar|gguf|safetensors|env)$", re.I)
IP = r"(?<![\d.])(?:10(?:\.\d{1,3}){3}|192\.168(?:\.\d{1,3}){2}|172\.(?:1[6-9]|2\d|3[01])(?:\.\d{1,3}){2}|100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7])(?:\.\d{1,3}){2})(?![\d.])"
EMAIL = re.compile(r"[a-z0-9._%+-]+@[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,}")


def git(*a):
    r = subprocess.run(["git", *a], capture_output=True)
    if r.returncode:
        raise RuntimeError(f"git {a[0]}: {r.stderr.decode(errors='replace').strip()}")
    return r.stdout


def fold(t):
    t = unicodedata.normalize("NFKD", t)
    return "".join(c for c in t if not unicodedata.combining(c)).replace("đ", "d").replace("Đ", "D").lower()


def rules():
    out = [("home path", re.compile(r"/(?:home|users)/[a-z0-9._-]+/")), ("private network address", re.compile(IP)),
           ("tailnet hostname", re.compile(r"[a-z0-9-]+\.ts\.net\b")), ("session link", re.compile(r"claude\.ai/code/session|^claude-session\s*:", re.M)),
           ("hostname", re.compile(r"(?<![a-z0-9])" + re.escape(fold(socket.gethostname())) + r"(?![a-z0-9])"))]
    n = 0
    for i, line in enumerate(TERMS.read_text(encoding="utf-8").splitlines(), 1):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        _, kind, value = line.split("\t")
        rx = {"name": lambda v: r"[\s._\-]*".join(map(re.escape, fold(v).split())), "lit": lambda v: re.escape(fold(v)), "re": lambda v: v}[kind](value)
        out.append((f"private term (line {i} of the terms file)", re.compile(rx))); n += 1
    if not n:
        raise RuntimeError(f"no terms in {TERMS}")
    return out


def results_folders(tip):
    """Every results/ folder named in results/README.md (and linked from README.md) must be tracked at the pushed tip."""
    missing = []
    try:
        idx = git("show", f"{tip}:results/README.md").decode()
    except RuntimeError:
        return missing
    tracked = {p.split("/")[1] for p in git("ls-tree", "-r", "--name-only", tip, "results/").decode().split() if p.count("/") >= 2}
    names = set()
    for line in idx.splitlines():
        if not line.startswith("| `"):
            continue
        toks = re.findall(r"`([^`]+)`", line.split("|")[1])
        if not toks:
            continue
        base = toks[0]; names.add(base)
        for t in toks[1:]:
            if t.startswith("-"):
                # shorthand: `2026-12-26-b12`, `-b12-probe` or `...-ac3-load-1`, `-load-2`
                head = "-" + t[1:].split("-")[0]
                i = base.rfind(head)
                names.add((base[:i] if i > 0 else base[:10]) + t)
            else:
                names.add(t)
    try:
        names |= set(re.findall(r"\(results/([^/)\s]+)/\)", git("show", f"{tip}:README.md").decode()))
    except RuntimeError:
        pass
    for n in sorted(names):
        if re.match(r"\d{4}-\d{2}-\d{2}-", n) and n not in tracked:
            missing.append(f"results/{n}/ is named in the README but not tracked")
    return missing


def main():
    revs = sys.argv[1:] or ["--all"]
    checks, bad = rules(), set()

    def scan(where, data):
        text = fold(data.decode("utf-8", "ignore"))
        for name, rx in checks:
            if rx.search(text):
                bad.add(f"{where}: {name}")           # never prints the match itself
        if any(m not in EMAILS_OK for m in EMAIL.findall(text)):
            bad.add(f"{where}: e-mail address")

    commits = git("rev-list", *revs).decode().split()
    for c in commits:
        who = git("show", "-s", "--format=%an <%ae>%n%cn <%ce>", c).decode().splitlines()
        if set(who) != {ALIAS}:
            bad.add(f"commit {c[:9]}: identity is not the alias")
        scan(f"commit {c[:9]} message", git("show", "-s", "--format=%B", c))
    blobs = 0
    for line in git("rev-list", "--objects", *revs).decode("utf-8", "replace").splitlines():
        sha, _, path = line.partition(" ")
        if not path:
            continue
        scan(f"path {path}", path.encode())
        if git("cat-file", "-t", sha).strip() != b"blob":
            continue
        blobs += 1
        if FORBIDDEN.search(path):
            bad.add(f"{path}: must not be in this repo")
        else:
            scan(f"{path} ({sha[:9]})", git("cat-file", "blob", sha))
    r = subprocess.run(["gitleaks", "git", "--no-banner", "--redact", "--log-opts", " ".join(revs)], capture_output=True)
    if r.returncode:
        bad.add("gitleaks: " + r.stderr.decode(errors="replace").strip().splitlines()[-1])
    tip = revs[-1] if revs != ["--all"] else "HEAD"
    gaps = results_folders(tip)
    for b in sorted(bad):
        print("LEAK", b, file=sys.stderr)
    for g in gaps:
        print("MISSING", g, file=sys.stderr)
    if gaps: bad.add("missing results folders")
    print(f"publish gate: {'FAIL' if bad else 'pass'} ({len(commits)} commits, {blobs} blobs, {len(checks)} rules)", file=sys.stderr)
    return 1 if bad else 0


try:
    sys.exit(main())
except (RuntimeError, OSError, ValueError, KeyError) as e:
    print(f"publish gate could not run: {e}", file=sys.stderr)
    sys.exit(2)
