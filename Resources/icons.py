"""Cubby's icons, from one drawing. Edit the geometry or colours here, then run:  python3 Resources/icons.py

The mark is a tilted clipboard drawn as one line, defined once on a 100-unit grid (glyph()). Every asset uses that
same path; only the stroke weight changes with size (heavier when small) and tiny sizes drop a line:

  AppIcon.svg       1024 master: cream body, red line         -> AppIcon.icns (64 px and up), AppIcon.png
  AppIcon-small.svg 16 and 32 px: heavier line, two text lines     -> AppIcon.icns (16, 32)
  MenuBarIcon.svg   18 pt tall template, two text lines (black on clear; macOS tints it), loaded as SVG at runtime

Needs only macOS: `sips` renders SVG and `iconutil` packs the .icns. Generated files are committed.
"""
import os, subprocess, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))

PAPER, INK = "#F7E5D2", "#F0391A"
TILT = -8      # degrees, about the glyph's centre
SCALE = 7.6    # glyph units -> 1024 px: the clipboard fills ~70% of the icon body


def glyph(stroke, color, lines=3):
    """The clipboard on a 100-unit grid, centred on (50, 50): board, solid clip, text lines."""
    text = ["M35,42 H65", "M35,54 H65", "M35,66 H56"][:lines] if lines == 3 else ["M35,46 H65", "M35,60 H56"]
    return (f'<g transform="rotate({TILT} 50 50)" fill="none" stroke="{color}" stroke-width="{stroke}" '
            f'stroke-linecap="round" stroke-linejoin="round">'
            f'<rect x="25" y="20" width="50" height="66" rx="9"/>'
            f'<rect x="40" y="14" width="20" height="12" rx="4.5" fill="{color}"/>'
            f'<path d="{" ".join(text)}"/></g>')


# The icon body must be exactly Apple's grid shape: an 824 x 824 rounded rect at (100, 100), radius 185.4.
# macOS applies its own continuous corners to that; any other shape (even a close superellipse) gets shown
# shrunk inside a grey tile, and a full-bleed square gets shrunk to fit.
BODY = '<rect x="100" y="100" width="824" height="824" rx="185.4" fill="{fill}"/>'


def app_icon(stroke, lines):
    k, c = SCALE, 512 - 50 * SCALE
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">'
            + BODY.format(fill=PAPER)
            + f'<g transform="translate({c:.1f},{c:.1f}) scale({k})">{glyph(stroke, INK, lines)}</g></svg>\n')


MASTERS = {
    "AppIcon.svg": app_icon(stroke=3.8, lines=3),
    "AppIcon-small.svg": app_icon(stroke=6.5, lines=2),
    # Cropped to the tilted clipboard's own bounds, so it stands as tall as other menu bar icons.
    "MenuBarIcon.svg": ('<svg xmlns="http://www.w3.org/2000/svg" width="15" height="18" viewBox="15 6 70 84">'
                        f'{glyph(stroke=8.5, color="#000", lines=2)}</svg>\n'),
}


def render(svg, px, out):
    subprocess.run(["sips", "-s", "format", "png", "-z", str(px), str(px), svg, "--out", out], check=True, capture_output=True)


def main():
    for name, svg in MASTERS.items():
        with open(os.path.join(HERE, name), "w") as f:
            f.write(svg)
    big, small = os.path.join(HERE, "AppIcon.svg"), os.path.join(HERE, "AppIcon-small.svg")
    with tempfile.TemporaryDirectory() as tmp:
        iconset = os.path.join(tmp, "AppIcon.iconset")
        os.mkdir(iconset)
        for size in (16, 32, 128, 256, 512):
            for scale in (1, 2):
                px = size * scale
                name = f"icon_{size}x{size}{'@2x' if scale == 2 else ''}.png"
                render(small if px <= 32 else big, px, os.path.join(iconset, name))
        subprocess.run(["iconutil", "-c", "icns", iconset, "-o", os.path.join(HERE, "AppIcon.icns")], check=True)
    render(big, 1024, os.path.join(HERE, "AppIcon.png"))
    print("wrote", ", ".join(list(MASTERS) + ["AppIcon.icns", "AppIcon.png"]))


if __name__ == "__main__":
    main()
