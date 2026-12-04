#!/usr/bin/env python3
"""Generate HarmonyOS layered app icons and AGC store icons.

Aligns 1:1 with the desktop brand master (taskReminder/src-tauri/icons/source/icon.svg)
while strictly complying with HarmonyOS layered icon & AppGallery Connect requirements:
- Package layered icons (AppScope & entry):
  - background.png: 1024x1024 opaque full-bleed square PNG (no rounded corners / transparent margins)
  - foreground.png: 1024x1024 transparent RGBA PNG with artwork centered inside the 66% safe area
- Launch screen icon (entry):
  - startIcon.png: 256x256 rounded-square RGBA PNG
- AGC store submission icons (docs/icons/):
  - Composite directly from the exact same background + foreground layers (100% consistent with package)
  - Full-bleed square (no rounded corners / transparent margins)
  - app-icon-1024.png (<= 3 MB)
  - app-icon-216.png (<= 3 MB)
  - app-icon-1024.webp (<= 100 KB)
  - app-icon-216.webp (<= 100 KB)

Usage: python3 docs/icons/render.py
Requires: pillow, numpy
"""
from __future__ import annotations

import math
from pathlib import Path
from typing import Iterable, Tuple

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

REPO_ROOT = Path(__file__).resolve().parents[2]
OUT_DIR = Path(__file__).resolve().parent

BASE_SIZE = 1024
SS = 4  # 4x supersampling (4096x4096) for crisp antialiasing
HI = BASE_SIZE * SS

# Visual optical centering offset in 1024 coordinate space
DX = -10.0
DY = -10.0


def hex_to_rgb(h: str) -> Tuple[float, float, float]:
    h = h.lstrip("#")
    return tuple(float(int(h[i : i + 2], 16)) for i in (0, 2, 4))


def cubic_bezier(
    p0: Tuple[float, float],
    p1: Tuple[float, float],
    p2: Tuple[float, float],
    p3: Tuple[float, float],
    steps: int = 128,
) -> list[Tuple[float, float]]:
    pts: list[Tuple[float, float]] = []
    for i in range(1, steps + 1):
        t = i / steps
        mt = 1.0 - t
        x = (
            mt**3 * p0[0]
            + 3 * mt**2 * t * p1[0]
            + 3 * mt * t**2 * p2[0]
            + t**3 * p3[0]
        )
        y = (
            mt**3 * p0[1]
            + 3 * mt**2 * t * p1[1]
            + 3 * mt * t**2 * p2[1]
            + t**3 * p3[1]
        )
        pts.append((x, y))
    return pts


def transform_pts(pts: Iterable[Tuple[float, float]]) -> list[Tuple[float, float]]:
    return [((x + DX) * SS, (y + DY) * SS) for x, y in pts]


def render_background_hi() -> Image.Image:
    """Render full-bleed diagonal gradient + top soft gloss at 4096x4096."""
    c0 = np.array(hex_to_rgb("#5b8cff"), dtype=np.float32)
    c1 = np.array(hex_to_rgb("#5a4ee8"), dtype=np.float32)

    lin = np.linspace(0.0, 1.0, HI, dtype=np.float32)
    # SVG linearGradient x1=0,y1=0 -> x2=1,y2=1: t = (x + y) / 2
    t = 0.5 * (lin[None, :] + lin[:, None])
    rgb = c0 * (1.0 - t[:, :, None]) + c1 * t[:, :, None]

    # Top soft gloss: y from 0..560 in 1024 space, white alpha 0.22 -> 0
    gloss_h = int(560 * SS)
    y_norm = np.linspace(0.0, 1.0, gloss_h, dtype=np.float32)
    alpha = (0.22 * (1.0 - y_norm))[:, None, None]
    rgb[:gloss_h, :, :] = 255.0 * alpha + rgb[:gloss_h, :, :] * (1.0 - alpha)

    rgb_u8 = np.clip(np.rint(rgb), 0, 255).astype(np.uint8)
    return Image.fromarray(rgb_u8)


def build_bell_mask_hi() -> Image.Image:
    """Render bell silhouette (top knob + bell body + clapper) as L mask at 4096x4096."""
    mask = Image.new("L", (HI, HI), 0)
    draw = ImageDraw.Draw(mask)

    # Top knob: circle (512, 248, r=40)
    kx, ky, kr = (512 + DX) * SS, (248 + DY) * SS, 40 * SS
    draw.ellipse((kx - kr, ky - kr, kx + kr, ky + kr), fill=255)

    # Bell body path
    poly: list[Tuple[float, float]] = [(512.0, 264.0)]
    poly += cubic_bezier((512, 264), (388, 264), (300, 356), (300, 482))
    poly.append((300.0, 588.0))
    poly += cubic_bezier((300, 588), (300, 622), (282, 648), (256, 670))
    poly += cubic_bezier((256, 670), (232, 690), (244, 728), (276, 728))
    poly.append((748.0, 728.0))
    poly += cubic_bezier((748, 728), (780, 728), (792, 690), (768, 670))
    poly += cubic_bezier((768, 670), (742, 648), (724, 622), (724, 588))
    poly.append((724.0, 482.0))
    poly += cubic_bezier((724, 482), (724, 356), (636, 264), (512, 264))
    draw.polygon(transform_pts(poly), fill=255)

    # Clapper bottom semicircle: M436 764 A76 76 0 0 0 588 764 Z
    clapper: list[Tuple[float, float]] = []
    steps = 128
    for i in range(steps + 1):
        # Angle from pi (left: 436, 764) through pi/2 (bottom: 512, 840) to 0 (right: 588, 764)
        ang = math.pi * (1.0 - i / steps)
        x = 512.0 + 76.0 * math.cos(ang)
        y = 764.0 + 76.0 * math.sin(ang)
        clapper.append((x, y))
    draw.polygon(transform_pts(clapper), fill=255)

    return mask


def dist_to_segment(
    px: np.ndarray,
    py: np.ndarray,
    ax: float,
    ay: float,
    bx: float,
    by: float,
) -> np.ndarray:
    abx = bx - ax
    aby = by - ay
    apx = px - ax
    apy = py - ay
    ab_len2 = abx * abx + aby * aby
    t = np.clip((apx * abx + apy * aby) / ab_len2, 0.0, 1.0)
    cx = ax + t * abx
    cy = ay + t * aby
    return np.hypot(px - cx, py - cy)


def render_foreground_hi() -> Image.Image:
    """Render transparent foreground layer (bell + shadow + check + badge) at 4096x4096."""
    canvas = Image.new("RGBA", (HI, HI), (0, 0, 0, 0))

    # 1. Bell silhouette & drop shadow (dx=0, dy=18, stdDeviation=22, #1e1b6b @ 0.35)
    bell_mask = build_bell_mask_hi()

    shadow_mask = Image.new("L", (HI, HI), 0)
    shadow_mask.paste(bell_mask, (0, int(18 * SS)))
    shadow_blurred = shadow_mask.filter(ImageFilter.GaussianBlur(radius=22.0 * SS))
    shadow_alpha = np.asarray(shadow_blurred, dtype=np.float32) * 0.35
    shadow_rgba = np.zeros((HI, HI, 4), dtype=np.uint8)
    shadow_rgba[:, :, 0] = 0x1E
    shadow_rgba[:, :, 1] = 0x1B
    shadow_rgba[:, :, 2] = 0x6B
    shadow_rgba[:, :, 3] = np.clip(np.rint(shadow_alpha), 0, 255).astype(np.uint8)
    canvas = Image.alpha_composite(canvas, Image.fromarray(shadow_rgba))

    # 2. Bell vertical linear gradient (#ffffff -> #e6ecff across bell bbox y: 208..840)
    y0 = (208.0 + DY) * SS
    y1 = (840.0 + DY) * SS
    ys = np.arange(HI, dtype=np.float32)
    tb = np.clip((ys - y0) / (y1 - y0), 0.0, 1.0)
    b0 = np.array(hex_to_rgb("#ffffff"), dtype=np.float32)
    b1 = np.array(hex_to_rgb("#e6ecff"), dtype=np.float32)
    bell_col = b0 * (1.0 - tb[:, None]) + b1 * tb[:, None]  # (HI, 3)

    bell_rgba = np.zeros((HI, HI, 4), dtype=np.uint8)
    bell_rgba[:, :, :3] = np.clip(np.rint(bell_col[:, None, :]), 0, 255).astype(np.uint8)
    bell_rgba[:, :, 3] = np.asarray(bell_mask, dtype=np.uint8)
    canvas = Image.alpha_composite(canvas, Image.fromarray(bell_rgba))

    # 3. Checkmark stroke: M416 500 L486 570 L612 444, stroke-width=62, round cap/join
    p0 = ((416.0 + DX) * SS, (500.0 + DY) * SS)
    p1 = ((486.0 + DX) * SS, (570.0 + DY) * SS)
    p2 = ((612.0 + DX) * SS, (444.0 + DY) * SS)
    radius = (62.0 / 2.0) * SS

    # Compute only inside bounding box for speed and precision
    pad = int(math.ceil(radius + 8))
    min_x = max(0, int(min(p0[0], p1[0], p2[0])) - pad)
    max_x = min(HI, int(max(p0[0], p1[0], p2[0])) + pad)
    min_y = max(0, int(min(p0[1], p1[1], p2[1])) - pad)
    max_y = min(HI, int(max(p0[1], p1[1], p2[1])) + pad)

    xs_roi = np.arange(min_x, max_x, dtype=np.float32)[None, :]
    ys_roi = np.arange(min_y, max_y, dtype=np.float32)[:, None]
    d1 = dist_to_segment(xs_roi, ys_roi, p0[0], p0[1], p1[0], p1[1])
    d2 = dist_to_segment(xs_roi, ys_roi, p1[0], p1[1], p2[0], p2[1])
    d = np.minimum(d1, d2)
    # 1px subpixel antialias edge at 4x resolution
    check_a = np.clip((radius + 0.5 - d), 0.0, 1.0)

    # Diagonal gradient #4f7cff -> #5b4fe6 across checkmark objectBoundingBox
    gx0, gx1 = min(p0[0], p1[0], p2[0]), max(p0[0], p1[0], p2[0])
    gy0, gy1 = min(p0[1], p1[1], p2[1]), max(p0[1], p1[1], p2[1])
    tx = np.clip((xs_roi - gx0) / max(1.0, gx1 - gx0), 0.0, 1.0)
    ty = np.clip((ys_roi - gy0) / max(1.0, gy1 - gy0), 0.0, 1.0)
    tc = 0.5 * (tx + ty)
    ck0 = np.array(hex_to_rgb("#4f7cff"), dtype=np.float32)
    ck1 = np.array(hex_to_rgb("#5b4fe6"), dtype=np.float32)
    ck_rgb = ck0 * (1.0 - tc[:, :, None]) + ck1 * tc[:, :, None]

    check_patch = np.zeros((max_y - min_y, max_x - min_x, 4), dtype=np.uint8)
    check_patch[:, :, :3] = np.clip(np.rint(ck_rgb), 0, 255).astype(np.uint8)
    check_patch[:, :, 3] = np.clip(np.rint(check_a * 255.0), 0, 255).astype(np.uint8)

    check_layer = Image.new("RGBA", (HI, HI), (0, 0, 0, 0))
    check_layer.paste(Image.fromarray(check_patch), (min_x, min_y))
    canvas = Image.alpha_composite(canvas, check_layer)

    # 4. Reminder badge: circle cx=736, cy=300, r=82, fill=#ffb020, stroke=#ffffff width=28
    # SVG centered stroke: outer white radius = 82 + 14 = 96, inner orange radius = 82 - 14 = 68
    bx = (736.0 + DX) * SS
    by = (300.0 + DY) * SS
    r_outer = (82.0 + 14.0) * SS
    r_inner = (82.0 - 14.0) * SS

    b_pad = int(math.ceil(r_outer + 8))
    b_min_x, b_max_x = max(0, int(bx) - b_pad), min(HI, int(bx) + b_pad)
    b_min_y, b_max_y = max(0, int(by) - b_pad), min(HI, int(by) + b_pad)
    bxs = np.arange(b_min_x, b_max_x, dtype=np.float32)[None, :]
    bys = np.arange(b_min_y, b_max_y, dtype=np.float32)[:, None]
    bd = np.hypot(bxs - bx, bys - by)

    outer_a = np.clip(r_outer + 0.5 - bd, 0.0, 1.0)
    inner_a = np.clip(r_inner + 0.5 - bd, 0.0, 1.0)

    orange = np.array(hex_to_rgb("#ffb020"), dtype=np.float32)
    white = np.array([255.0, 255.0, 255.0], dtype=np.float32)
    badge_rgb = orange * inner_a[:, :, None] + white * (1.0 - inner_a[:, :, None])

    badge_patch = np.zeros((b_max_y - b_min_y, b_max_x - b_min_x, 4), dtype=np.uint8)
    badge_patch[:, :, :3] = np.clip(np.rint(badge_rgb), 0, 255).astype(np.uint8)
    badge_patch[:, :, 3] = np.clip(np.rint(outer_a * 255.0), 0, 255).astype(np.uint8)

    badge_layer = Image.new("RGBA", (HI, HI), (0, 0, 0, 0))
    badge_layer.paste(Image.fromarray(badge_patch), (b_min_x, b_min_y))
    canvas = Image.alpha_composite(canvas, badge_layer)

    return canvas


def make_rounded_icon(composite_hi: Image.Image, size: int, radius_ratio: float = 0.225) -> Image.Image:
    """Create a smooth rounded-square RGBA icon for startWindowIcon."""
    mask_hi = Image.new("L", (HI, HI), 0)
    draw = ImageDraw.Draw(mask_hi)
    r = int(round(HI * radius_ratio))
    draw.rounded_rectangle((0, 0, HI - 1, HI - 1), radius=r, fill=255)
    rgba = composite_hi.convert("RGBA")
    rgba.putalpha(mask_hi)
    return rgba.resize((size, size), Image.Resampling.LANCZOS)


def save_png(img: Image.Image, path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    img.save(path, format="PNG", optimize=True)


def save_webp_under_limit(img: Image.Image, path: Path, max_bytes: int = 100 * 1024) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    for quality in (95, 92, 88, 84, 80, 75):
        img.save(path, format="WEBP", quality=quality, method=6)
        if path.stat().st_size <= max_bytes:
            return
    raise RuntimeError(f"Failed to compress {path} under {max_bytes} bytes")


def main() -> None:
    print("Rendering 4096x4096 layers...")
    bg_hi = render_background_hi()
    fg_hi = render_foreground_hi()
    composite_hi = Image.alpha_composite(bg_hi.convert("RGBA"), fg_hi).convert("RGB")

    # 1. Downsample layered icons for HarmonyOS package (1024x1024)
    bg_1024 = bg_hi.resize((1024, 1024), Image.Resampling.LANCZOS)
    fg_1024 = fg_hi.resize((1024, 1024), Image.Resampling.LANCZOS)

    # Also build exact composite of the 1024 layers so AGC store icon is pixel-identical to package
    app_1024 = Image.alpha_composite(bg_1024.convert("RGBA"), fg_1024).convert("RGB")
    app_216 = composite_hi.resize((216, 216), Image.Resampling.LANCZOS)
    start_icon = make_rounded_icon(composite_hi, 256, radius_ratio=0.225)

    # 2. Write HarmonyOS package icons (AppScope & entry)
    package_targets = [
        (REPO_ROOT / "AppScope/resources/base/media/background.png", bg_1024),
        (REPO_ROOT / "AppScope/resources/base/media/foreground.png", fg_1024),
        (REPO_ROOT / "entry/src/main/resources/base/media/background.png", bg_1024),
        (REPO_ROOT / "entry/src/main/resources/base/media/foreground.png", fg_1024),
        (REPO_ROOT / "entry/src/main/resources/base/media/startIcon.png", start_icon),
    ]
    for path, img in package_targets:
        save_png(img, path)

    # 3. Write AGC store submission icons (full-bleed square, PNG & WEBP, 1024 & 216)
    save_png(app_1024, OUT_DIR / "app-icon-1024.png")
    save_png(app_216, OUT_DIR / "app-icon-216.png")
    save_webp_under_limit(app_1024, OUT_DIR / "app-icon-1024.webp", max_bytes=100 * 1024)
    save_webp_under_limit(app_216, OUT_DIR / "app-icon-216.webp", max_bytes=100 * 1024)

    print("Generated icons:")
    all_files = [p for p, _ in package_targets] + [
        OUT_DIR / "app-icon-1024.png",
        OUT_DIR / "app-icon-216.png",
        OUT_DIR / "app-icon-1024.webp",
        OUT_DIR / "app-icon-216.webp",
    ]
    for f in all_files:
        im = Image.open(f)
        size_kb = f.stat().st_size / 1024.0
        extra = f" bbox={im.getbbox()}" if f.name == "foreground.png" else ""
        print(f"  {f.relative_to(REPO_ROOT)}: {im.size[0]}x{im.size[1]} {im.mode} {size_kb:.1f} KB{extra}")


if __name__ == "__main__":
    main()
