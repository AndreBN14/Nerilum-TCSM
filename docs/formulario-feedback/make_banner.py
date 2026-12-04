"""Genera el encabezado del formulario de feedback de Nerilum.

Compone un banner 1600x400 (4:1, tamaño recomendado por Google Forms) a partir
del logo oficial del repositorio y los tokens de color de la marca.

Uso:
    & back\\.venv\\Scripts\\python.exe docs\\formulario-feedback\\make_banner.py
"""

from __future__ import annotations

import math
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[2]
ASSETS = ROOT / "frontend" / "assets"
OUT_DIR = Path(__file__).resolve().parent

WIDTH, HEIGHT = 1600, 400

BACKGROUND = (11, 13, 12)      # #0B0D0C
MINT = (200, 245, 212)          # #C8F5D4
MINT_SECONDARY = (155, 217, 181)  # #9BD9B5


def radial_glow(size: tuple[int, int], center: tuple[int, int], radius: int,
                color: tuple[int, int, int], strength: float) -> Image.Image:
    """Halo radial suave, devuelto como capa RGBA del tamaño del lienzo."""
    mask = Image.radial_gradient("L").resize((radius * 2, radius * 2))
    mask = ImageChops.invert(mask)  # centro blanco, borde negro
    mask = mask.point(lambda v: int(v * strength))

    layer = Image.new("RGBA", size, (0, 0, 0, 0))
    glow = Image.new("RGBA", (radius * 2, radius * 2), color + (255,))
    layer.paste(glow, (center[0] - radius, center[1] - radius), mask)
    return layer


def contour_motif(size: tuple[int, int]) -> Image.Image:
    """Líneas de contorno tenues que evocan un corte de RM, sin cerebro literal."""
    layer = Image.new("RGBA", size, (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)

    rings = 15
    for i in range(rings):
        rx = 95 + i * 34
        ry = 74 + i * 27
        cx = 1490 + 7 * math.sin(i * 0.9)
        cy = 200 + 5 * math.cos(i * 1.2)
        alpha = max(9, 44 - i * 2.2)
        draw.ellipse(
            [cx - rx, cy - ry, cx + rx, cy + ry],
            outline=MINT_SECONDARY + (int(alpha),),
            width=1,
        )

    layer = layer.filter(ImageFilter.GaussianBlur(0.6))

    # Desvanecer hacia la izquierda para que el motivo no invada el logo.
    fade = Image.linear_gradient("L").rotate(90, expand=True).resize(size)
    fade = fade.point(lambda v: int(v * 0.92))
    alpha = layer.getchannel("A")
    layer.putalpha(ImageChops.multiply(alpha, fade))
    return layer


def load_logo(target_width: int) -> Image.Image:
    logo = Image.open(ASSETS / "nerilum-logo-horizontal.png").convert("RGBA")
    bbox = logo.getchannel("A").getbbox()
    if bbox:
        logo = logo.crop(bbox)
    ratio = target_width / logo.width
    return logo.resize((target_width, round(logo.height * ratio)), Image.LANCZOS)


def build() -> Image.Image:
    canvas = Image.new("RGBA", (WIDTH, HEIGHT), BACKGROUND + (255,))

    canvas = Image.alpha_composite(
        canvas, radial_glow((WIDTH, HEIGHT), (430, 210), 620, MINT, 0.15)
    )
    canvas = Image.alpha_composite(canvas, contour_motif((WIDTH, HEIGHT)))

    logo = load_logo(720)
    logo_layer = Image.new("RGBA", (WIDTH, HEIGHT), (0, 0, 0, 0))
    logo_layer.paste(logo, (118, (HEIGHT - logo.height) // 2), logo)
    canvas = Image.alpha_composite(canvas, logo_layer)

    return canvas.convert("RGB")


if __name__ == "__main__":
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    image = build()
    png_path = OUT_DIR / "nerilum-form-header.png"
    image.save(png_path, "PNG", optimize=True)
    print(f"PNG  {png_path}  {image.width}x{image.height}")
