"""SurePesa mark, drawn in the SURECOM style: a red U-shield with an orange tick cutting through it.

One set of shapes feeds every output, so the SVG and the PNG icons always match:
    python tools/brand/make_logo.py            # writes all assets
    python tools/brand/make_logo.py preview    # writes a preview sheet to tools/brand/preview.png
"""

import math
import sys
from pathlib import Path

from PIL import Image, ImageDraw

RED = "#EC2434"  # SURECOM red
ORANGE = "#F28220"  # SURECOM orange
TILE = "#1A0F0B"  # app's warm near-black, the icon background
GAP = 3.2  # knockout between the tick and the shield, in mark units (mark box is 100)

ROOT = Path(__file__).resolve().parents[2]


def arc(cx, cy, r, a0, a1, steps=48):
    return [(cx + r * math.cos(math.radians(a0 + (a1 - a0) * i / steps)), cy + r * math.sin(math.radians(a0 + (a1 - a0) * i / steps))) for i in range(steps + 1)]


# U-shield: walls 22 wide, a round bottom.
SHIELD = [(16, 12), (39, 12), (39, 54)] + arc(50, 54, 11, 180, 0)[1:-1] + [(61, 54), (61, 12), (84, 12), (84, 54)] + arc(50, 54, 34, 0, 180)[1:-1] + [(16, 54)]
# Tapered tick: short arm from the left, vertex low in the U, long arm out past the top right.
TICK = [(19, 47), (27, 41), (46, 62), (86, 3), (94, 9), (47, 80)]

SVG_SHIELD = "M16 12H39V54A11 11 0 0 0 61 54V12H84V54A34 34 0 0 1 16 54Z"
SVG_TICK = "M19 47L27 41L46 62L86 3L94 9L47 80Z"


def mark_svg(tile: bool = False) -> str:
    """The mark as SVG. With [tile], on the dark rounded square used for app icons."""
    body = (
        '<defs><mask id="spk"><rect x="-10" y="-10" width="120" height="120" fill="#fff"/>'
        f'<path d="{SVG_TICK}" fill="#000" stroke="#000" stroke-width="{GAP * 2}" stroke-linejoin="round"/></mask></defs>'
        f'<path d="{SVG_SHIELD}" fill="{RED}" mask="url(#spk)"/>'
        f'<path d="{SVG_TICK}" fill="{ORANGE}"/>'
    )
    if tile:
        return (
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
            f'<rect width="100" height="100" rx="22" fill="{TILE}"/><g transform="translate(16 18) scale(.68)">{body}</g></svg>'
        )
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">{body}</svg>'


def render(size: int, tile: str | None = None, inset: float = 0.0, radius: float = 0.22) -> Image.Image:
    """Mark as a PNG of [size]. [tile] fills a background (rounded by [radius], 0 = full bleed);
    [inset] is the share of the edge kept clear around the mark."""
    s = 8  # supersample
    big = size * s
    img = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    if tile:
        if radius > 0:
            d.rounded_rectangle([0, 0, big - 1, big - 1], radius=int(big * radius), fill=tile)
        else:
            d.rectangle([0, 0, big, big], fill=tile)
    span = big * (1 - 2 * inset)
    k = span / 100
    ox = big * inset
    oy = big * inset + k * 3  # the mark sits a touch low in its box; centre it optically

    def pts(poly):
        return [(ox + x * k, oy + y * k) for x, y in poly]

    shield = Image.new("L", (big, big), 0)
    ImageDraw.Draw(shield).polygon(pts(SHIELD), fill=255)
    cut = Image.new("L", (big, big), 0)
    cd = ImageDraw.Draw(cut)
    cd.polygon(pts(TICK), fill=255)
    cd.line(pts(TICK) + [pts(TICK)[0]], fill=255, width=int(GAP * 2 * k), joint="curve")
    shield = Image.composite(Image.new("L", (big, big), 0), shield, cut)
    img.paste(Image.new("RGBA", (big, big), RED), (0, 0), shield)
    tick = Image.new("L", (big, big), 0)
    ImageDraw.Draw(tick).polygon(pts(TICK), fill=255)
    img.paste(Image.new("RGBA", (big, big), ORANGE), (0, 0), tick)
    return img.resize((size, size), Image.LANCZOS)


def write_all():
    web = ROOT / "mobile" / "web"
    render(512, TILE, 0.16).convert("RGB").save(web / "icons" / "Icon-512.png")
    render(192, TILE, 0.16).convert("RGB").save(web / "icons" / "Icon-192.png")
    # Maskable icons: full-bleed background, mark inside the 80% safe zone.
    render(512, TILE, 0.22, radius=0).save(web / "icons" / "Icon-maskable-512.png")
    render(192, TILE, 0.22, radius=0).save(web / "icons" / "Icon-maskable-192.png")
    render(32, TILE, 0.12).save(web / "favicon.png")
    for app in ("admin", "merchant", "landing"):
        (ROOT / app / ("" if app == "landing" else "public")).mkdir(exist_ok=True)
        folder = ROOT / app / ("" if app == "landing" else "public")
        (folder / "favicon.svg").write_text(mark_svg(tile=True), encoding="utf-8")
        render(180, TILE, 0.16, radius=0).convert("RGB").save(folder / "apple-touch-icon.png")
    (ROOT / "tools" / "brand" / "surepesa-mark.svg").write_text(mark_svg(), encoding="utf-8")
    (ROOT / "tools" / "brand" / "surepesa-icon.svg").write_text(mark_svg(tile=True), encoding="utf-8")


def write_mobile():
    """Source art for the native app's launcher icon and splash (flutter_launcher_icons and
    flutter_native_splash render the per-density assets from these). One mark, every surface."""
    out = ROOT / "mobile" / "assets" / "branding"
    out.mkdir(parents=True, exist_ok=True)
    # Full-bleed square on the dark tile: iOS app icon and the legacy Android launcher icon.
    render(1024, TILE, 0.16, radius=0).convert("RGB").save(out / "icon.png")
    # Android adaptive foreground: the bare mark on transparency. The launcher-icons plugin adds
    # a further 16% inset, so a small inset here lands the mark in the adaptive safe zone.
    render(1024, None, 0.10).save(out / "icon_foreground.png")
    # Native splash logo: the bare mark, centred on the splash colour by the plugin.
    render(1024, None, 0.32).save(out / "splash.png")


def preview():
    sheet = Image.new("RGBA", (900, 320), "#ffffff")
    sheet.paste(render(256), (20, 30), render(256))
    dark = Image.new("RGBA", (300, 300), TILE)
    dark.alpha_composite(render(256), (22, 22))
    sheet.paste(dark, (300, 10))
    sheet.alpha_composite(render(192, TILE, 0.16), (640, 20))
    sheet.alpha_composite(render(32, TILE, 0.12), (850, 40))
    sheet.alpha_composite(render(64, TILE, 0.12), (650, 230))
    sheet.save(ROOT / "tools" / "brand" / "preview.png")


if __name__ == "__main__":
    arg = sys.argv[1:]
    if arg == ["preview"]:
        preview()
    elif arg == ["mobile"]:
        write_mobile()
    else:
        write_all()
        write_mobile()
