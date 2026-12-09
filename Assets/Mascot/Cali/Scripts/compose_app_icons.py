#!/usr/bin/env python3
"""
compose_app_icons.py — builds the CaliLock Mac and Watch app icons from the CALI padlock render.

The art is CALI's graphite helmet as the lock body, a bone-vinyl shackle and the volt pill eyes, rendered
with render_app_icon.py into Renders/app_icon/cali_lock_alpha_2k.png:

  /Applications/Blender.app/Contents/MacOS/Blender --background Assets/Mascot/Cali/CaliMascot.blend \
      --python Assets/Mascot/Cali/Scripts/render_app_icon.py -- \
      --out Assets/Mascot/Cali/Renders/app_icon/cali_lock_alpha_2k.png \
      --variant lock --res 2048 --samples 256 --shackle_w 0.080 --shackle_h 0.118 --tube 0.025

This script lays it on the Studio Black ground with the warm key light behind CALI and writes:
  - Apps/CaliLockMac/Branding/AppIcon.icon  (Icon Composer layers; bundle-app.sh compiles it with actool)
  - Apps/CaliLockWatch/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png  (opaque; watchOS masks the circle)

Usage (repo root): python3 Assets/Mascot/Cali/Scripts/compose_app_icons.py
"""

import os

import numpy as np
from PIL import Image, ImageFilter

REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "..", ".."))
ART = os.path.join(REPO, "Assets/Mascot/Cali/Renders/app_icon/cali_lock_alpha_2k.png")
MAC_ICON = os.path.join(REPO, "Apps/CaliLockMac/Branding/AppIcon.icon/Assets")
WATCH_ICON = os.path.join(REPO, "Apps/CaliLockWatch/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png")

KEY_LIGHT = (255, 238, 210)  # StudioPalette.keyLight


def ground(size, glow_c, glow_r, glow_a, top=(24, 23, 20), bot=(6, 6, 5)):
    """Warm-black vertical gradient with a soft key-light glow, plus fine grain so it never bands."""
    y = np.linspace(0, 1, size)[:, None]
    x = np.linspace(0, 1, size)[None, :]
    t = (y ** 1.2)[..., None]
    img = np.array(top)[None, None, :] * (1 - t) + np.array(bot)[None, None, :] * t
    d = np.sqrt((x - glow_c[0]) ** 2 + (y - glow_c[1]) ** 2) / glow_r
    g = (np.exp(-(d ** 2) * 1.6) * glow_a)[..., None]
    img = img * (1 - g) + np.array(KEY_LIGHT)[None, None, :] * g
    img = img + np.random.default_rng(7).normal(0, 0.6, img.shape)
    return Image.fromarray(np.clip(img, 0, 255).astype(np.uint8)).convert("RGBA")


def trim(im):
    a = np.array(im)[..., 3]
    ys, xs = np.where(a > 8)
    return im.crop((xs.min(), ys.min(), xs.max() + 1, ys.max() + 1))


def lock_layer(size, height_frac, cy_frac):
    """Transparent layer with the lock scaled to `height_frac` of the canvas and a soft drop shadow."""
    art = trim(Image.open(ART).convert("RGBA"))
    s = height_frac * size / art.size[1]
    art = art.resize((round(art.size[0] * s), round(art.size[1] * s)), Image.LANCZOS)
    x = (size - art.size[0]) // 2
    y = round(cy_frac * size - art.size[1] / 2)
    alpha = np.array(art)[..., 3].astype(np.float32) / 255
    shadow = Image.new("L", (size, size), 0)
    shadow.paste(Image.fromarray((alpha * 255 * 0.55).astype(np.uint8)), (x, y + round(0.022 * size)))
    shadow = shadow.filter(ImageFilter.GaussianBlur(0.03 * size))
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    layer.putalpha(shadow)
    layer.alpha_composite(art, (x, y))
    return layer


def main():
    # Mac: separate layers so Icon Composer / actool can apply the squircle and system appearances.
    os.makedirs(MAC_ICON, exist_ok=True)
    ground(1024, glow_c=(0.5, 0.40), glow_r=0.50, glow_a=0.30).convert("RGB").save(
        os.path.join(MAC_ICON, "StudioGround.png"))
    lock_layer(1024, 0.72, 0.53).save(os.path.join(MAC_ICON, "CaliLock.png"))

    # Watch: one flat opaque square; watchOS crops it to a circle, so the lock stays well inside.
    watch = ground(1024, glow_c=(0.5, 0.42), glow_r=0.46, glow_a=0.32)
    watch.alpha_composite(lock_layer(1024, 0.68, 0.52))
    watch.convert("RGB").save(WATCH_ICON)
    print("Wrote", MAC_ICON, "and", WATCH_ICON)


if __name__ == "__main__":
    main()
