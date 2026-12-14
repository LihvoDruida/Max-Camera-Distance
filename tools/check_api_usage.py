#!/usr/bin/env python3
"""Check the addon's Blizzard API usage against each official client's API docs.

Blizzard ships machine-readable API documentation with every client
(Interface/AddOns/Blizzard_APIDocumentationGenerated). The Gethe/wow-ui-source
mirror publishes it per client branch. This tool:

  1. collects every namespaced function (C_Foo.Bar) the addon calls and every
     event Core.lua / GamePad.lua registers;
  2. reports, per client branch, which of them the client documents;
  3. fails when something is documented by NO client at all (removed API or a
     typo) unless it is a known fallback probed with a type() check;
  4. lists the used functions and events whose documented definition
     (arguments, returns, secret-value rules) differs between Retail live and
     the PTR, so API changes are reviewed before the patch ships.

Undocumented globals (GetCameraZoom, CameraZoomIn, SetView...) are not listed:
Blizzard does not document them, so absence from the docs proves nothing.
Classic docs are also less complete than Retail's, so a function missing on a
Classic branch is reported, not failed: every such call is feature-detected.

Usage:
  check_api_usage.py                     clone the mirror (sparse) into a cache
  check_api_usage.py --source DIR        use DIR/<branch>/ checkouts
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MIRROR = "https://github.com/Gethe/wow-ui-source"
DOCS = "Interface/AddOns/Blizzard_APIDocumentationGenerated"
# branch -> client key in tools/official_clients.json
BRANCHES = {
    "live": "retail",
    "ptr2": "retail PTR",
    "classic": "mists",
    "classic_anniversary": "tbc",
    "classic_era": "era",
    "forever": "forever",
    "classic_titan": "titan",
}
# Called only after a type()/nil check, with a documented replacement.
KNOWN_FALLBACKS = {
    "C_Console.GetAllCommands",  # pre-10.0 name of ConsoleGetAllCommands
    "C_Timer.CancelTimer",       # local C_Timer is ns.Timer (Timer.lua), which has it
}


def addon_sources() -> list[Path]:
    return [p for p in ROOT.rglob("*.lua") if not ({"tests", "libs", "tools", ".git", ".release", ".api-cache"} & set(p.relative_to(ROOT).parts))]


def used_functions() -> set[str]:
    found: set[str] = set()
    for path in addon_sources():
        text = path.read_text(encoding="utf-8", errors="replace")
        found.update(re.findall(r"\b(C_[A-Za-z]+\.[A-Z][A-Za-z0-9_]+)", text))
    return found


def used_events() -> set[str]:
    events = set(re.findall(r"eventHandlers\.([A-Z_]+)\s*=", (ROOT / "Core.lua").read_text(encoding="utf-8")))
    gamepad = (ROOT / "GamePad.lua").read_text(encoding="utf-8")
    block = re.search(r"GamePad\.EVENTS\s*=\s*\{(.*?)\}", gamepad, re.S)
    if block:
        events.update(re.findall(r'"([A-Z_]+)"', block.group(1)))
    return events


def ensure_checkouts(cache: Path) -> None:
    for branch in BRANCHES:
        target = cache / branch
        if not (target / ".git").exists():
            subprocess.run(["git", "clone", "-q", "--depth", "1", "--filter=blob:none", "--sparse",
                            "-b", branch, MIRROR, str(target)], check=True)
            subprocess.run(["git", "-C", str(target), "sparse-checkout", "set", DOCS], check=True)
        else:
            subprocess.run(["git", "-C", str(target), "pull", "-q", "--depth", "1"], check=False)


ENTRY = re.compile(r'\n\t\t\{\n\t\t\tName = "([^"]+)",\n\t\t\tType = "(Function|Event)",(.*?)\n\t\t\},', re.S)


def index_docs(branch_dir: Path) -> tuple[set[str], set[str], dict[str, str]]:
    """Return documented functions, event names and each entry's definition text."""
    functions: set[str] = set()
    events: set[str] = set()
    definitions: dict[str, str] = {}
    for doc in sorted((branch_dir / DOCS).glob("*.lua")):
        text = doc.read_text(encoding="utf-8", errors="replace")
        ns_match = re.search(r'Namespace\s*=\s*"([^"]+)"', text)
        namespace = ns_match.group(1) if ns_match else None
        for name in re.findall(r'Name\s*=\s*"([^"]+)",\s*\n\s*Type\s*=\s*"Function"', text):
            functions.add(f"{namespace}.{name}" if namespace else name)
        events.update(re.findall(r'LiteralName\s*=\s*"([A-Z_0-9]+)"', text))
        for name, kind, body in ENTRY.findall(text):
            if kind == "Function":
                definitions[f"{namespace}.{name}" if namespace else name] = body
            else:
                literal = re.search(r'LiteralName\s*=\s*"([A-Z_0-9]+)"', body)
                if literal:
                    definitions[literal.group(1)] = body
    return functions, events, definitions


def version_of(branch_dir: Path) -> str:
    result = subprocess.run(["git", "-C", str(branch_dir), "log", "-1", "--format=%s"],
                            capture_output=True, text=True, check=False)
    return result.stdout.strip() or "?"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--source", type=Path, help="directory holding <branch>/ checkouts")
    args = parser.parse_args()

    cache = args.source or (ROOT / ".api-cache")
    if args.source is None:
        ensure_checkouts(cache)

    indexes = {}
    for branch in BRANCHES:
        if not (cache / branch / DOCS).is_dir():
            print(f"missing checkout: {cache / branch}", file=sys.stderr)
            return 2
        indexes[branch] = index_docs(cache / branch)
        print(f"{branch:20s} {BRANCHES[branch]:11s} {version_of(cache / branch)}")

    functions, events = sorted(used_functions()), sorted(used_events())
    problems: list[str] = []

    print("\nAPI / event".ljust(46) + " ".join(b[:7].ljust(7) for b in BRANCHES))
    for name in functions + [f"EVENT {e}" for e in events]:
        is_event = name.startswith("EVENT ")
        key = name[6:] if is_event else name
        present = [key in indexes[b][1 if is_event else 0] for b in BRANCHES]
        print(name.ljust(45) + " " + " ".join(("yes" if p else "-").ljust(7) for p in present))
        if not any(present) and key not in KNOWN_FALLBACKS:
            problems.append(f"{name}: documented by no official client")

    # Signature, nilability or secret-value rules of a used API changing on the
    # PTR is exactly what has to be reviewed before the patch goes live.
    live_defs, ptr_defs = indexes["live"][2], indexes["ptr2"][2]
    changed = [key for key in functions + events
               if key in live_defs and live_defs.get(key) != ptr_defs.get(key)]
    print("\nUsed APIs/events whose definition changes on the PTR:",
          ", ".join(changed) if changed else "none")

    if problems:
        print("\nFAIL")
        for line in problems:
            print(" - " + line)
        return 1
    print("\nOK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
