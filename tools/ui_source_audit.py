#!/usr/bin/env python3
"""Check the addon's API and event use against Blizzard's own UI, per client.

Needs local copies of https://github.com/Gethe/wow-ui-source branches:

    for b in live classic_era classic_anniversary classic_titan classic forever; do
        git clone --depth 1 -b $b https://github.com/Gethe/wow-ui-source ui/$b
    done
    python3 tools/ui_source_audit.py ui                 # everything the addon uses
    python3 tools/ui_source_audit.py ui C_Housing.IsInsideHouse PLAYER_SPECIALIZATION_CHANGED

For every client it resolves the files that client really loads: the TOC it
picks by suffix, AllowLoadGameType / ExcludeLoadGameType (whole TOC and per
file), [Game]/[Family] folders and XML includes. A name counts as present when
loaded UI code uses it. That is positive evidence only: engine functions the UI
never calls show as "-" (check Blizzard_APIDocumentationGenerated for those).
"""
import os
import re
import sys

CLIENTS = {  # key: (branch, TOC suffixes in priority order, game types, [Game] folder)
    "retail": ("live", ["Mainline"], {"standard", "mainline", "wowhack"}, "Mainline"),
    "forever": ("forever", ["Camelot", "Mainline"], {"camelot", "mainline"}, "Camelot"),
    "era": ("classic_era", ["Vanilla", "Classic"], {"vanilla", "classic"}, "Vanilla"),
    "tbc": ("classic_anniversary", ["TBC", "Classic"], {"tbc", "classic"}, "TBC"),
    "titan": ("classic_titan", ["Wrath", "Classic"], {"wrath", "classic"}, "Wrath"),
    "mists": ("classic", ["Mists", "Classic"], {"mists", "classic"}, "Mists"),
}
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def tokens(text):
    return set(re.findall(r"[a-z]+", text.lower()))


def read(path):
    try:
        with open(path, encoding="utf-8-sig", errors="ignore") as f:
            return f.read()
    except OSError:
        return ""


def strip_comments(src):
    src = re.sub(r"--\[(=*)\[.*?\]\1\]", "", src, flags=re.S)
    return re.sub(r"--[^\n]*", "", src)


def walk_xml(path, out, seen):
    if path in seen or not os.path.exists(path):
        return
    seen.add(path)
    out.add(path)
    base = os.path.dirname(path)
    for kind, f in re.findall(r'<(Script|Include)\s+file="([^"]+)"', read(path)):
        p = os.path.normpath(os.path.join(base, f.replace("\\", "/")))
        if kind == "Script" or p.endswith(".lua"):
            out.add(p)
        else:
            walk_xml(p, out, seen)


def loaded_files(ui_root, client):
    branch, suffixes, games, game_dir = CLIENTS[client]
    family = "Mainline" if client in ("retail", "forever") else "Classic"
    root = os.path.join(ui_root, branch, "Interface", "AddOns")
    files = set()
    for name in sorted(os.listdir(root)):
        folder = os.path.join(root, name)
        toc = next((os.path.join(folder, f"{name}_{s}.toc") for s in suffixes
                    if os.path.exists(os.path.join(folder, f"{name}_{s}.toc"))), os.path.join(folder, name + ".toc"))
        if not os.path.exists(toc):
            continue
        text = read(toc)
        allow = re.search(r"^## AllowLoadGameType:\s*(.+)$", text, re.M)
        if allow and not tokens(allow.group(1)) & games:
            continue
        exclude = re.search(r"^## ExcludeLoadGameType:\s*(.+)$", text, re.M)
        if exclude and tokens(exclude.group(1)) & games:
            continue
        for line in text.splitlines():
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            tag = re.search(r"\[AllowLoadGameType\s+([^\]]+)\]", line)
            if tag and not tokens(tag.group(1)) & games:
                continue
            tag = re.search(r"\[ExcludeLoadGameType\s+([^\]]+)\]", line)
            if tag and tokens(tag.group(1)) & games:
                continue
            f = re.sub(r"\s*\[[A-Za-z][^\]]*\]", "", line.replace("[Game]", game_dir).replace("[Family]", family))
            if "[" in f:
                continue
            p = os.path.normpath(os.path.join(folder, f.strip().replace("\\", "/")))
            if p.endswith(".xml"):
                walk_xml(p, files, set())
            elif p.endswith(".lua"):
                files.add(p)
    return files


def names_in(path):
    src = read(path)
    if path.endswith(".lua"):
        src = strip_comments(src)
    found = set(m.group(1) + "." + m.group(2) for m in re.finditer(r"\b(C_[A-Za-z]+)\.([A-Za-z_]+)", src))
    found.update(re.findall(r"(?<![.:\w])([A-Za-z_][A-Za-z0-9_]*)\b", src))
    found.update(re.findall(r'"([A-Za-z_][A-Za-z0-9_]*)"', src))
    return found


def addon_names():
    wanted = set()
    for f in sorted(os.listdir(ROOT)):
        if f.endswith(".lua") and f != "ClientSupport.lua":
            src = strip_comments(read(os.path.join(ROOT, f)))
            wanted.update(m.group(1) + "." + m.group(2) for m in re.finditer(r"\b(C_[A-Za-z]+)\.([A-Za-z_]+)", src))
            wanted.update(re.findall(r'"([A-Z][A-Z0-9]+(?:_[A-Z0-9]+)+)"', src))
    return wanted


def main(argv):
    if len(argv) < 2:
        print(__doc__)
        return 2
    ui_root, queries = argv[1], argv[2:]
    present = {}
    for client in CLIENTS:
        seen = set()
        for path in loaded_files(ui_root, client):
            if "APIDocumentation" not in path:
                seen |= names_in(path)
        present[client] = seen
    everywhere_known = set().union(*present.values())
    rows = queries or sorted(n for n in addon_names() if n in everywhere_known)
    order = list(CLIENTS)
    print("%-48s %s" % ("", " ".join("%7s" % c for c in order)))
    for name in rows:
        marks = ["%7s" % ("yes" if name in present[c] else "-") for c in order]
        if queries or "-" in "".join(marks):
            print("%-48s %s" % (name, " ".join(marks)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
