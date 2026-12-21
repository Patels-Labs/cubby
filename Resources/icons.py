"""Cubby's icons, from one drawing. Edit the geometry or colours here, then run:  python3 Resources/icons.py

The mark is a tilted clipboard drawn as one line, defined once on a 100-unit grid (glyph()). Every asset uses that
same path; only the stroke weight changes with size (heavier when small) and tiny sizes drop a line:

  MenuBarIcon.svg   18 pt tall template, two text lines (black on clear; macOS tints it), loaded as SVG at runtime
  Cubby.icon        the app icon Xcode builds (Icon Composer): cream background, the board and the clip as two
  CubbyDev.icon     layers on the system's Liquid Glass; Dev (debug builds) swaps ink and paper so it's easy to tell apart
  AppIcon.png       Cubby.icon rendered by Icon Composer's ictool, for the README

Needs Xcode (for ictool). Generated files are committed.
"""
import os, subprocess

HERE = os.path.dirname(os.path.abspath(__file__))

PAPER, INK = "#F7E5D2", "#F0391A"
TILT = -8      # degrees, about the glyph's centre


def glyph(stroke, color, lines=3):
    """The clipboard on a 100-unit grid, centred on (50, 50): board, solid clip, text lines."""
    text = ["M35,42 H65", "M35,54 H65", "M35,66 H56"][:lines] if lines == 3 else ["M35,46 H65", "M35,60 H56"]
    return (f'<g transform="rotate({TILT} 50 50)" fill="none" stroke="{color}" stroke-width="{stroke}" '
            f'stroke-linecap="round" stroke-linejoin="round">'
            f'<rect x="25" y="20" width="50" height="66" rx="9"/>'
            f'<rect x="40" y="14" width="20" height="12" rx="4.5" fill="{color}"/>'
            f'<path d="{" ".join(text)}"/></g>')


MASTERS = {
    # Cropped to the tilted clipboard's own bounds, so it stands as tall as other menu bar icons.
    "MenuBarIcon.svg": ('<svg xmlns="http://www.w3.org/2000/svg" width="15" height="18" viewBox="15 6 70 84">'
                        f'{glyph(stroke=8.5, color="#000", lines=2)}</svg>\n'),
}


def layer(part):
    """One part of the drawing on Icon Composer's 1024 canvas, black on clear: icon.json fills it with ink or paper."""
    k = ICON_SCALE
    c = 512 - 50 * k
    board = ('<rect x="25" y="20" width="50" height="66" rx="9" fill="none" stroke="#000" stroke-width="3.8"/>'
             '<path d="M35,42 H65 M35,54 H65 M35,66 H56" fill="none" stroke="#000" stroke-width="3.8" stroke-linecap="round"/>')
    clip = '<rect x="40" y="14" width="20" height="12" rx="4.5" fill="#000" stroke="#000" stroke-width="3.8" stroke-linejoin="round"/>'
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">'
            f'<g transform="translate({c:.1f},{c:.1f}) scale({k}) rotate({TILT} 50 50)">{board if part == "board" else clip}</g></svg>\n')


ICON_SCALE = 7.6 * 1024 / 824 * 0.94  # glyph units -> Icon Composer's 1024 canvas  (the whole body: about the share of it the drawing had before)


def color(hex_):
    r, g, b = (int(hex_[i:i + 2], 16) / 255 for i in (1, 3, 5))
    return f"srgb:{r:.5f},{g:.5f},{b:.5f},1.00000"


def icon_json(background, line):
    """The clip in front (Liquid Glass catches it), the board behind, both filled with the line colour."""
    import json
    doc = {
        "fill": {"solid": color(background)},
        "groups": [{
            "layers": [
                {"name": "clip", "image-name": "clip.svg", "fill": {"solid": color(line)}, "glass": True},
                {"name": "board", "image-name": "board.svg", "fill": {"solid": color(line)}, "glass": False},
            ],
            "shadow": {"kind": "neutral", "opacity": 0.4},
            "translucency": {"enabled": False, "value": 0.5},  # off: the line stays solid ink
        }],
        "supported-platforms": {"squares": "shared"},
    }
    return json.dumps(doc, indent=2, sort_keys=True) + "\n"


def write_icon(name, background, line):
    assets = os.path.join(HERE, name, "Assets")
    os.makedirs(assets, exist_ok=True)
    for part in ("board", "clip"):
        with open(os.path.join(assets, f"{part}.svg"), "w") as f:
            f.write(layer(part))
    with open(os.path.join(HERE, name, "icon.json"), "w") as f:
        f.write(icon_json(background, line))


def render_readme_png():
    dev = subprocess.run(["xcode-select", "-p"], capture_output=True, text=True, check=True).stdout.strip()
    ictool = os.path.join(os.path.dirname(dev), "Applications/Icon Composer.app/Contents/Executables/ictool")
    subprocess.run([ictool, os.path.join(HERE, "Cubby.icon"), "--export-image", "--output-file", os.path.join(HERE, "AppIcon.png"),
                    "--platform", "macOS", "--rendition", "Default", "--width", "512", "--height", "512", "--scale", "2"],
                   check=True, capture_output=True)


def main():
    for name, svg in MASTERS.items():
        with open(os.path.join(HERE, name), "w") as f:
            f.write(svg)
    write_icon("Cubby.icon", PAPER, INK)
    write_icon("CubbyDev.icon", INK, PAPER)
    render_readme_png()
    print("wrote", ", ".join(list(MASTERS) + ["Cubby.icon", "CubbyDev.icon", "AppIcon.png"]))


if __name__ == "__main__":
    main()
