#!/usr/bin/env python3
"""Draw the addon's settings window without the game.

    python3 tools/render_settings.py OUT.png retail ukUA standalone overview [extra]
    python3 tools/render_settings.py --metrics      # refresh diagnostics/font_metrics.lua

The real SettingsWindow.lua runs in the emulator, diagnostics/layout.lua resolves
its anchors and this script paints the result. It is a preview, not a screenshot
of the client: fonts differ (the game's are not free) and there is no world
behind the window. Needs Pillow, lua5.1 and the Inter and WenQuanYi fonts.
extra: choices | confirm | defaults | search=TEXT | scroll=PIXELS
"""
import glob
import re
import subprocess
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
LATIN = "/usr/share/fonts/opentype/inter/Inter-Medium.otf"
CJK = "/usr/share/fonts/truetype/wqy/wqy-zenhei.ttc"
SCALE, LINE = 2, 1.15
fonts = {}


def font(path, size):
    return fonts.setdefault((path, size), ImageFont.truetype(path, round(size * SCALE)))


def write_metrics():
    face = ImageFont.truetype(LATIN, 1000)
    chars = {chr(c) for c in range(32, 127)}
    for name in [*glob.glob(str(ROOT / "*.lua")), *glob.glob(str(ROOT / "locale/*.lua"))]:
        chars |= set(Path(name).read_text(encoding="utf-8"))
    target = ROOT / "diagnostics/font_metrics.lua"
    out = [line for line in target.read_text(encoding="utf-8").splitlines() if line.startswith("--")] + ["return {"]
    row = ""
    for ch in sorted(c for c in chars if 32 <= ord(c) < 0x2E80):
        entry = '["%s"]=%d,' % (ch.replace("\\", "\\\\").replace('"', '\\"'), round(face.getlength(ch)))
        if len(row) + len(entry) > 110:
            out.append("    " + row)
            row = ""
        row += entry
    target.write_text("\n".join([*out, "    " + row, "}"]) + "\n", encoding="utf-8")


def rgba(text):
    return tuple(round(max(0, min(1, float(v))) * 255) for v in text.split(","))


def box(text):
    return [float(v) * SCALE for v in text.split(",")]


def runs(line, base):
    """Split |cAARRGGBB...|r colour codes; yields (text, colour)."""
    colour = base
    for part in re.split(r"(\|c[0-9a-fA-F]{8}|\|r)", line):
        if part == "|r":
            colour = base
        elif part.startswith("|c") and len(part) == 10:
            colour = tuple(int(part[i:i + 2], 16) for i in (4, 6, 8)) + (base[3],)
        elif part:
            yield part, colour


def draw_text(draw, x, y, text, size, colour):
    for ch_run in re.findall(r"[\u2e80-\uffef]+|[^\u2e80-\uffef]+", text):
        face = font(CJK if ord(ch_run[0]) >= 0x2E80 else LATIN, size)
        draw.text((x, y), ch_run, font=face, fill=colour, anchor="lm")
        x += face.getlength(ch_run)
    return x


def width(line, size):
    plain = re.sub(r"\|c[0-9a-fA-F]{8}|\|r", "", line)
    return sum(font(CJK if ord(c) >= 0x2E80 else LATIN, size).getlength(c) for c in plain)


def render(out, *args):
    done = subprocess.run(["lua5.1", str(ROOT / "diagnostics/render.lua"), *args], cwd=ROOT,
                          capture_output=True, text=True, check=True)
    if done.stderr:
        sys.exit(done.stderr)
    canvas = None
    for raw in done.stdout.splitlines():
        kind, *f = raw.split("\t")
        if kind == "size":
            canvas = Image.new("RGBA", tuple(round(float(v) * SCALE) for v in f), (0, 0, 0, 255))
            continue
        layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
        draw = ImageDraw.Draw(layer)
        l, t, r, b = box(f[0])
        if kind in ("box", "fill") and r > l and b > t:
            draw.rectangle((l, t, r - 1, b - 1), fill=rgba(f[2]), outline=rgba(f[3]) if kind == "box" else None, width=SCALE)
        elif kind == "image" and r > l:
            name = f[3].replace("\\", "/").split("/")[-1]
            if name == "icon":
                art = Image.open(ROOT / "assets/icon.blp").convert("RGBA").resize((round(r - l), round(b - t)))
                layer.paste(art, (round(l), round(t)))
            else:  # a game texture: only the drop-down arrow and the scrollbar knob
                cx, cy, s = (l + r) / 2, (t + b) / 2, (r - l) / 4
                if "ExpandArrow" in name:
                    draw.polygon([(cx - s, cy - s / 2), (cx + s, cy - s / 2), (cx, cy + s * 0.7)], fill=(230, 190, 90, 255))
        elif kind == "text":
            colour, size, justify, vertical = rgba(f[2]), float(f[3]), f[4], f[5]
            spacing, inset, lines = float(f[6]) * SCALE, float(f[7]) * SCALE, f[8].split("\\n")
            step = size * LINE * SCALE + spacing
            total = len(lines) * step - spacing
            y = t if vertical == "TOP" else (t + b - total) / 2
            for line in lines:
                w = width(line, size)
                x = l + inset if justify == "LEFT" else (r - w if justify == "RIGHT" else (l + r - w) / 2)
                for part, tint in runs(line, colour):
                    x = draw_text(draw, x, y + size * LINE * SCALE / 2, part, size, tint)
                y += step
        if f[1] != "-":
            cl, ct, cr, cb = (round(v) for v in box(f[1]))
            mask = Image.new("L", canvas.size, 0)
            ImageDraw.Draw(mask).rectangle((cl, ct, cr - 1, cb - 1), fill=255)
            layer = Image.composite(layer, Image.new("RGBA", canvas.size, (0, 0, 0, 0)), mask)
        canvas.alpha_composite(layer)
    canvas.convert("RGB").save(out)


if __name__ == "__main__":
    if sys.argv[1:] == ["--metrics"]:
        write_metrics()
    elif len(sys.argv) >= 6:
        render(*sys.argv[1:])
    else:
        sys.exit(__doc__)
