#!/usr/bin/env python3
"""
compose_cali_outputs.py — Flagship Editorial Sheet & Direction C Compositor for CALI

Assembles all final high-resolution production deliverables from Cycles render plates:
  - cali_hero_sheet.png       (2400x1350 two-pose hero sheet on #0B0B0A)
  - cali_turnaround_4view.png (2400x900 4-view studio turnaround: Front · 3/4 · Side · Back)
  - cali_closeup_craft.png    (1920x1080 diptych macro craft sheet)
  - cali_6patterns_grid.png   (2400x1600 3x2 editorial calisthenics + Victory grid)
  - cali_squat_strip.png      (2400x480 6-frame animation keyframe contact strip)
  - cali_box_squat_loop.mp4   (36 frames @ 24 FPS, 1080x1080 H.264 seamless loop)
  - cali_in_direction_c.png   (2880x1800 2x Retina Direction C — Mirror with real Cycles CALI)
"""

import argparse
import json
import math
import os
import subprocess
from PIL import Image, ImageDraw, ImageFont, ImageFilter

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
CALI_ROOT = os.path.dirname(SCRIPT_DIR)
RENDERS_ROOT = os.path.join(CALI_ROOT, "Renders")
PLATES_DIR = os.path.join(RENDERS_ROOT, "plates")
ANIM_FRAMES_DIR = os.path.join(RENDERS_ROOT, "squat_frames")
FINAL_DIR = os.path.join(RENDERS_ROOT, "final")

os.makedirs(FINAL_DIR, exist_ok=True)

# CaliLock Direction C Palette
BG_HEX = (11, 11, 10)          # #0B0B0A
BONE_HEX = (242, 240, 234)     # #F2F0EA
VOLT_HEX = (212, 240, 76)      # #D4F04C
DIM1_HEX = (163, 160, 151)     # #A3A097
DIM2_HEX = (103, 100, 93)      # #67645D
DIM3_HEX = (46, 45, 42)        # #2E2D2A
LINE_RGBA = (242, 240, 234, 30)

# Native macOS Fonts matching Direction C CSS stack
FONT_COND_HEAVY = "/System/Library/Fonts/Avenir Next Condensed.ttc"
FONT_SANS = "/System/Library/Fonts/HelveticaNeue.ttc"
FONT_MONO = "/System/Library/Fonts/Menlo.ttc"
FONT_SF = "/System/Library/Fonts/SFNS.ttf"


def f_cond(size, heavy=True):
    return ImageFont.truetype(FONT_COND_HEAVY, size, index=8 if heavy else 0)


def f_sans(size, weight="regular"):
    idx = {"regular": 0, "bold": 1, "medium": 10, "light": 7}.get(weight, 0)
    return ImageFont.truetype(FONT_SANS, size, index=idx)


def f_mono(size, bold=False):
    return ImageFont.truetype(FONT_MONO, size, index=1 if bold else 0)


def f_sf(size):
    return ImageFont.truetype(FONT_SF, size)


def draw_tracked_text(draw, xy, text, font, fill, tracking=0.0, anchor="la"):
    """Draw cleanly letter-spaced editorial typography."""
    if abs(tracking) < 0.01:
        draw.text(xy, text, font=font, fill=fill, anchor=anchor)
        return
    # Measure total tracked width
    widths = [draw.textlength(ch, font=font) for ch in text]
    total_w = sum(widths) + tracking * max(0, len(text) - 1)
    x, y = xy
    if anchor[0] == "m":
        x -= total_w / 2.0
    elif anchor[0] == "r":
        x -= total_w
    v_anchor = "l" + anchor[1]
    cx = x
    for ch, w in zip(text, widths):
        draw.text((cx, y), ch, font=font, fill=fill, anchor=v_anchor)
        cx += w + tracking


def compose_hero_sheet():
    left_p = os.path.join(PLATES_DIR, "hero_left_standing.png")
    right_p = os.path.join(PLATES_DIR, "hero_right_squat.png")
    im_l = Image.open(left_p).convert("RGB").resize((1200, 1350), Image.Resampling.LANCZOS)
    im_r = Image.open(right_p).convert("RGB").resize((1200, 1350), Image.Resampling.LANCZOS)

    # Seamless wide cross-blend across the center 120px margin by matching the true dark background
    # of both plates (zero grey vertical stripe!)
    canvas = Image.new("RGB", (2400, 1350), (0, 0, 0))
    canvas.paste(im_l, (0, 0))
    canvas.paste(im_r, (1200, 0))

    # Smooth row-by-row horizontal interpolation across x=1120..1280 so floor & backdrop join invisibly!
    px = canvas.load()
    x_a, x_b = 1110, 1290
    span = float(x_b - x_a)
    for y in range(1350):
        c_l = px[x_a, y]
        c_r = px[x_b, y]
        for x in range(x_a, x_b + 1):
            t = (x - x_a) / span
            # Smoothstep
            t = t * t * (3.0 - 2.0 * t)
            px[x, y] = (
                int(c_l[0] * (1.0 - t) + c_r[0] * t),
                int(c_l[1] * (1.0 - t) + c_r[1] * t),
                int(c_l[2] * (1.0 - t) + c_r[2] * t),
            )

    out_p = os.path.join(FINAL_DIR, "cali_hero_sheet.png")
    canvas.save(out_p, "PNG", optimize=True)
    print(f"[COMPOSE] Saved {out_p} ({os.path.getsize(out_p)/1024:.1f} KB)")


def compose_turnaround_4view():
    files = [
        ("turn_01_front.png", "01", "FRONT"),
        ("turn_02_34.png",    "02", "3/4 HERO"),
        ("turn_03_side.png",  "03", "SIDE PROFILE"),
        ("turn_04_back.png",  "04", "BACK"),
    ]
    canvas = Image.new("RGBA", (2400, 900), (*BG_HEX, 255))
    for i, (fn, idx_txt, label) in enumerate(files):
        im = Image.open(os.path.join(PLATES_DIR, fn)).convert("RGBA").resize((600, 900), Image.Resampling.LANCZOS)
        canvas.alpha_composite(im, (i * 600, 0))

    draw = ImageDraw.Draw(canvas)
    # Subtle hairlines + crisp minimal editorial labels
    for i in range(1, 4):
        draw.line([(i * 600, 44), (i * 600, 856)], fill=(242, 240, 234, 22), width=1)

    font_num = f_mono(15, bold=True)
    font_lbl = f_mono(15, bold=False)
    for i, (_, idx_txt, label) in enumerate(files):
        x0 = i * 600 + 36
        draw.text((x0, 848), idx_txt, font=font_num, fill=VOLT_HEX, anchor="la")
        draw_tracked_text(draw, (x0 + 30, 848), f"·  {label}", font=font_lbl, fill=DIM1_HEX, tracking=2.2, anchor="la")

    # Top-left discreet title
    draw_tracked_text(draw, (36, 36), "CALI  ·  STUDIO TURNAROUND", font=f_mono(15, bold=True), fill=DIM1_HEX, tracking=2.4)
    draw_tracked_text(draw, (2364, 36), "1.16M DESIGNER VINYL  ·  CYCLES AgX", font=f_mono(14), fill=DIM2_HEX, tracking=1.8, anchor="ra")

    out_p = os.path.join(FINAL_DIR, "cali_turnaround_4view.png")
    canvas.convert("RGB").save(out_p, "PNG", optimize=True)
    print(f"[COMPOSE] Saved {out_p} ({os.path.getsize(out_p)/1024:.1f} KB)")


def compose_closeup_craft():
    canvas = Image.new("RGBA", (1920, 1080), (*BG_HEX, 255))
    im_l = Image.open(os.path.join(PLATES_DIR, "craft_left_head_seams.png")).convert("RGBA").resize((960, 1080), Image.Resampling.LANCZOS)
    im_r = Image.open(os.path.join(PLATES_DIR, "craft_right_sneaker_hand.png")).convert("RGBA").resize((960, 1080), Image.Resampling.LANCZOS)
    canvas.alpha_composite(im_l, (0, 0))
    canvas.alpha_composite(im_r, (960, 0))

    # Subtle bottom obsidian scrim so editorial captions remain 100% razor-legible over bright cream vinyl!
    scrim = Image.new("RGBA", (1920, 110), (0, 0, 0, 0))
    sd = ImageDraw.Draw(scrim, "RGBA")
    for yy in range(110):
        a = int(215 * ((yy / 109.0) ** 1.45))
        sd.line([(0, yy), (1920, yy)], fill=(8, 8, 7, a))
    canvas.alpha_composite(scrim, (0, 970))

    draw = ImageDraw.Draw(canvas, "RGBA")
    draw.line([(960, 36), (960, 1044)], fill=(242, 240, 234, 32), width=1)

    draw.text((36, 1024), "01", font=f_mono(16, bold=True), fill=VOLT_HEX)
    draw_tracked_text(
        draw, (70, 1024), "MATTE-GRAPHITE HELMET  ·  VOLT PILL EYES  ·  ARTICULATED VINYL SEAMS",
        font=f_mono(14), fill=BONE_HEX, tracking=1.6,
    )
    draw.text((996, 1024), "02", font=f_mono(16, bold=True), fill=VOLT_HEX)
    draw_tracked_text(
        draw, (1030, 1024), "5-FINGER VINYL HAND  ·  3-STRAP LACED VOLT-SOLE TRAINERS",
        font=f_mono(14), fill=BONE_HEX, tracking=1.6,
    )

    out_p = os.path.join(FINAL_DIR, "cali_closeup_craft.png")
    canvas.convert("RGB").save(out_p, "PNG", optimize=True)
    print(f"[COMPOSE] Saved {out_p} ({os.path.getsize(out_p)/1024:.1f} KB)")


def compose_6patterns_grid():
    tiles = [
        ("grid_01_box_squat.png",      "01", "BOX SQUAT",       "SQUAT · 92° PARALLEL DEPTH"),
        ("grid_02_incline_pushup.png", "02", "INCLINE PUSH-UP", "PUSH · STRAIGHT LINE · 90° ELBOW"),
        ("grid_03_wall_angels.png",    "03", "WALL ANGELS",     "PULL · POSTURE · W/Y OVERHEAD SLIDE"),
        ("grid_04_glute_bridge.png",   "04", "GLUTE BRIDGE",    "HINGE · KNEE-HIP-SHOULDER ALIGNMENT"),
        ("grid_05_forearm_plank.png",  "05", "FOREARM PLANK",   "CORE · 175° ISOMETRIC HOLD"),
        ("grid_06_victory.png",        "06", "SESSION COMPLETE", "CELEBRATION · HAPPY VOLT-LIME EYES"),
    ]
    canvas = Image.new("RGBA", (2400, 1600), (*BG_HEX, 255))
    for idx, (fn, num, title, sub) in enumerate(tiles):
        col = idx % 3
        row = idx // 3
        im = Image.open(os.path.join(PLATES_DIR, fn)).convert("RGBA").resize((800, 800), Image.Resampling.LANCZOS)
        canvas.alpha_composite(im, (col * 800, row * 800))

    # Subtle top caption scrim across tile headers so labels read cleanly even over matte studio wall!
    hdr_scrim = Image.new("RGBA", (800, 96), (0, 0, 0, 0))
    hsd = ImageDraw.Draw(hdr_scrim, "RGBA")
    for yy in range(96):
        a = int(175 * ((1.0 - yy / 95.0) ** 1.5))
        hsd.line([(0, yy), (800, yy)], fill=(8, 8, 7, a))
    for idx in range(len(tiles)):
        canvas.alpha_composite(hdr_scrim, ((idx % 3) * 800, (idx // 3) * 800))

    draw = ImageDraw.Draw(canvas, "RGBA")
    # Clean gallery hairlines
    draw.line([(800, 28), (800, 1572)], fill=(242, 240, 234, 24), width=1)
    draw.line([(1600, 28), (1600, 1572)], fill=(242, 240, 234, 24), width=1)
    draw.line([(28, 800), (2372, 800)], fill=(242, 240, 234, 24), width=1)

    for idx, (_, num, title, sub) in enumerate(tiles):
        col = idx % 3
        row = idx // 3
        x0 = col * 800 + 34
        y0 = row * 800 + 30
        draw.text((x0, y0), num, font=f_cond(28, heavy=True), fill=VOLT_HEX)
        draw.text((x0 + 38, y0), title, font=f_cond(28, heavy=True), fill=BONE_HEX)
        draw_tracked_text(draw, (x0, y0 + 34), sub, font=f_mono(12), fill=DIM1_HEX, tracking=1.3)

    out_p = os.path.join(FINAL_DIR, "cali_6patterns_grid.png")
    canvas.convert("RGB").save(out_p, "PNG", optimize=True)
    print(f"[COMPOSE] Saved {out_p} ({os.path.getsize(out_p)/1024:.1f} KB)")


def compose_squat_video_and_strip():
    # 1. Encode crisp 36-frame @ 24 FPS seamless H.264 MP4 via ffmpeg
    mp4_path = os.path.join(FINAL_DIR, "cali_box_squat_loop.mp4")
    cmd = [
        "/opt/homebrew/bin/ffmpeg", "-y",
        "-framerate", "24",
        "-i", os.path.join(ANIM_FRAMES_DIR, "frame_%03d.png"),
        "-c:v", "libx264",
        "-pix_fmt", "yuv420p",
        "-crf", "15",
        "-preset", "slow",
        "-movflags", "+faststart",
        mp4_path,
    ]
    subprocess.run(cmd, check=True)
    print(f"[FFMPEG] Encoded {mp4_path} ({os.path.getsize(mp4_path)/1024:.1f} KB)")

    # 2. Build 6-frame keyframe contact strip (2400x480)
    keyframes = [
        (1,  "F01 · READY"),
        (7,  "F07 · HINGE"),
        (13, "F13 · DESCENT"),
        (18, "F18 · 92° PEAK"),
        (30, "F30 · RISE + BLINK"),
        (35, "F35 · STAND"),
    ]
    canvas = Image.new("RGBA", (2400, 480), (*BG_HEX, 255))
    draw = ImageDraw.Draw(canvas)
    for i, (fnum, lbl) in enumerate(keyframes):
        fp = os.path.join(ANIM_FRAMES_DIR, f"frame_{fnum:03d}.png")
        im = Image.open(fp).convert("RGBA").resize((400, 400), Image.Resampling.LANCZOS)
        canvas.alpha_composite(im, (i * 400, 20))
        if i > 0:
            draw.line([(i * 400, 20), (i * 400, 460)], fill=(242, 240, 234, 24), width=1)
        color = VOLT_HEX if fnum in (18, 30) else DIM1_HEX
        draw_tracked_text(draw, (i * 400 + 200, 444), lbl, font=f_mono(14, bold=(fnum == 18)), fill=color, tracking=1.6, anchor="ma")

    strip_path = os.path.join(FINAL_DIR, "cali_squat_strip.png")
    canvas.convert("RGB").save(strip_path, "PNG", optimize=True)
    print(f"[COMPOSE] Saved {strip_path} ({os.path.getsize(strip_path)/1024:.1f} KB)")


def compose_direction_c_retina():
    """
    Render pixel-faithful 2880x1800 (2x Retina of 1440x900) Direction C — Mirror UI
    with our real Cycles transparent-alpha 92-deg Box Squat CALI + geometric volt-lime
    92-degree knee protractor aligned mathematically to CALI's real 3D joints!
    """
    S = 2  # 2x Retina scale factor (1440x900 -> 2880x1800)
    W, H = 1440 * S, 900 * S
    canvas = Image.new("RGBA", (W, H), (*BG_HEX, 255))
    draw = ImageDraw.Draw(canvas, "RGBA")

    # --- 1. TOP HEADER BAR (SessionHeader) ---
    draw.text((40 * S, 30 * S), "CALILOCK", font=f_cond(18 * S, heavy=True), fill=BONE_HEX)
    draw_tracked_text(draw, (40 * S, 55 * S), "STAGE 1 · IGNITION", font=f_sans(10.5 * S, "medium"), fill=DIM1_HEX, tracking=1.6 * S)

    # Center calm autonomous coaching line
    h1_x, h1_y = 250 * S, 30 * S
    h1_part1 = "Your 5-min Ignition reset is ready. "
    h1_part2 = "Move the way your"
    h1_line2 = "body wants today."
    f_h1_med = f_sans(21.5 * S, "medium")
    f_h1_reg = f_sans(21.5 * S, "regular")
    draw.text((h1_x, h1_y), h1_part1, font=f_h1_med, fill=BONE_HEX)
    w1 = draw.textlength(h1_part1, font=f_h1_med)
    draw.text((h1_x + w1, h1_y), h1_part2, font=f_h1_reg, fill=DIM1_HEX)
    draw.text((h1_x, h1_y + 27 * S), h1_line2, font=f_h1_reg, fill=DIM1_HEX)

    # Top-right Hybrid Sensor Telemetry (Watch · Verified · Blend · Camera)
    tele_y = 30 * S
    f_dt = f_mono(10 * S)
    f_dd = f_cond(23 * S, heavy=True)
    f_sm = f_mono(10 * S)

    # Watch 118 BPM
    tx = 1002 * S
    draw_tracked_text(draw, (tx, tele_y), "WATCH", font=f_dt, fill=DIM2_HEX, tracking=1.4 * S)
    draw.ellipse([tx, tele_y + 23 * S, tx + 7 * S, tele_y + 30 * S], fill=VOLT_HEX)
    draw.text((tx + 14 * S, tele_y + 15 * S), "118", font=f_dd, fill=BONE_HEX)
    draw.text((tx + 60 * S, tele_y + 25 * S), "BPM", font=f_sm, fill=DIM1_HEX)

    # Verified 91%
    tx = 1124 * S
    draw_tracked_text(draw, (tx, tele_y), "VERIFIED", font=f_dt, fill=DIM2_HEX, tracking=1.4 * S)
    draw.text((tx, tele_y + 15 * S), "91", font=f_dd, fill=BONE_HEX)
    draw.text((tx + 34 * S, tele_y + 25 * S), "%", font=f_sm, fill=DIM1_HEX)

    # Blend W38 · P62
    tx = 1216 * S
    draw_tracked_text(draw, (tx, tele_y), "BLEND", font=f_dt, fill=DIM2_HEX, tracking=1.4 * S)
    bar_y = tele_y + 18 * S
    draw.rectangle([tx, bar_y, tx + 35 * S, bar_y + 7 * S], fill=BONE_HEX)
    draw.rectangle([tx + 37 * S, bar_y, tx + 94 * S, bar_y + 7 * S], fill=DIM3_HEX)
    draw_tracked_text(draw, (tx, bar_y + 14 * S), "W38 · P62", font=f_mono(9.5 * S), fill=DIM1_HEX, tracking=0.8 * S)

    # Camera 12 FPS
    tx = 1344 * S
    draw_tracked_text(draw, (tx, tele_y), "CAMERA", font=f_dt, fill=DIM2_HEX, tracking=1.4 * S)
    draw.text((tx, tele_y + 15 * S), "12", font=f_dd, fill=BONE_HEX)
    draw.text((tx + 34 * S, tele_y + 25 * S), "FPS", font=f_sm, fill=DIM1_HEX)

    # --- 2. LEFT STATION RAIL (01..05) ---
    rail_x = 40 * S
    rail_top = 152 * S
    rail_h = 540 * S
    # Vertical indicator track on far left & subtle divider on right
    draw.line([(rail_x, rail_top), (rail_x, rail_top + rail_h)], fill=(242, 240, 234, 24), width=2 * S)
    draw.line([(208 * S, rail_top), (208 * S, rail_top + rail_h)], fill=(242, 240, 234, 20), width=1 * S)
    # Active volt bar on station 02
    draw.rectangle([rail_x - 1 * S, rail_top + 106 * S, rail_x + 2.5 * S, rail_top + 214 * S], fill=VOLT_HEX)

    stations = [
        ("01", "Wall Push-Up", "10 reps ✓",   False, True),
        ("02", "Box Squat",    "Now · 2 of 5", True,  False),
        ("03", "Wall Angels",  "Pull · posture", False, False),
        ("04", "Hip Hinge",    "Hinge",       False, False),
        ("05", "Dead Bug",     "Core",        False, False),
    ]
    for i, (num, title, sub, is_now, is_done) in enumerate(stations):
        sy = rail_top + 8 * S + i * 107 * S
        num_col = VOLT_HEX if is_now else (DIM1_HEX if is_done else DIM2_HEX)
        ttl_col = BONE_HEX if is_now else (DIM1_HEX if is_done else DIM2_HEX)
        sub_col = DIM1_HEX if is_now else DIM2_HEX
        draw.text((rail_x + 18 * S, sy), num, font=f_cond(34 * S, heavy=True), fill=num_col)
        draw.text((rail_x + 18 * S, sy + 43 * S), title, font=f_sans(13.5 * S, "medium"), fill=ttl_col)
        draw.text((rail_x + 18 * S, sy + 62 * S), sub, font=f_sf(11.5 * S), fill=sub_col)

    # --- 3. HERO EXERCISE TYPOGRAPHY & REP COUNTER (Left-Center) ---
    tx = 250 * S
    draw_tracked_text(draw, (tx, 152 * S), "WORK", font=f_mono(11 * S, bold=True), fill=VOLT_HEX, tracking=1.6 * S)
    draw_tracked_text(draw, (tx + 54 * S, 152 * S), "SQUAT · TIER 1 · STATION 2 OF 5", font=f_mono(11 * S), fill=DIM1_HEX, tracking=1.5 * S)

    f_hero = f_cond(84 * S, heavy=True)
    draw.text((tx, 174 * S), "CHAIR-", font=f_hero, fill=BONE_HEX)
    draw.text((tx, 248 * S), "ASSISTED", font=f_hero, fill=BONE_HEX)
    draw.text((tx, 322 * S), "BOX SQUAT", font=f_hero, fill=BONE_HEX)

    # Giant volt-lime "07" + "/10 REPS"
    draw.text((tx - 4 * S, 412 * S), "07", font=f_cond(190 * S, heavy=True), fill=VOLT_HEX)
    draw.text((tx + 244 * S, 536 * S), "/10 REPS", font=f_cond(26 * S, heavy=True), fill=BONE_HEX)
    draw.text((tx + 244 * S, 570 * S), "Leave 2–3 in the tank", font=f_sans(13 * S, "regular"), fill=DIM1_HEX)

    # --- 4. CENTER MIRROR STAGE: REAL BLENDER CYCLES CALI + 92-DEG PROTRACTOR ---
    # Load transparent-alpha Cycles render of CALI in 92-deg Box Squat facing RIGHT!
    cali_alpha_p = os.path.join(PLATES_DIR, "direction_c_cali_alpha.png")
    joints_p = os.path.join(PLATES_DIR, "direction_c_joints.json")
    cali_im = Image.open(cali_alpha_p).convert("RGBA")
    with open(joints_p) as jf:
        joints = json.load(jf)

    # Place CALI proudly in the center mirror zone (x: ~600..1120 in 1x, y: ~118..645 in 1x)
    stage_size = int(560 * S)
    scale_j = stage_size / float(cali_im.width)
    cali_resized = cali_im.resize((stage_size, stage_size), Image.Resampling.LANCZOS)
    ox = int(608 * S)
    oy = int(124 * S)

    def jpt(name):
        px, py = joints[name]
        return (ox + px * scale_j, oy + py * scale_j)

    p_hip = jpt("thigh_R")
    p_knee = jpt("shin_R")
    p_ank = jpt("foot_R")
    p_toe = jpt("toe_R")
    p_sh = jpt("upper_arm_R")
    p_el = jpt("forearm_R")
    p_wr = jpt("hand_R")
    p_head = jpt("head")

    # Compute floor Y cleanly aligned to CALI's grounded sneaker sole
    floor_y = p_ank[1] + 45 * S
    depth_y = p_knee[1]
    plumb_x = p_toe[0] + 20 * S

    # Draw architectural background mirror guides BEHIND CALI first:
    guide_x0, guide_x1 = 636 * S, 1138 * S
    # Floor baseline
    draw.line([(guide_x0, floor_y), (guide_x1, floor_y)], fill=(242, 240, 234, 48), width=1 * S)
    # Dashed volt-lime DEPTH line
    dash = 6 * S
    x_cur = guide_x0
    while x_cur < guide_x1:
        draw.line([(x_cur, depth_y), (min(guide_x1, x_cur + dash), depth_y)], fill=(212, 240, 76, 115), width=1 * S)
        x_cur += dash * 2
    draw_tracked_text(draw, (guide_x1 - 4 * S, depth_y - 16 * S), "DEPTH ✓", font=f_mono(10.5 * S, bold=True), fill=VOLT_HEX, tracking=1.4 * S, anchor="ra")

    # Vertical dashed KNEE <= TOE plumb line
    y_cur = p_knee[1] - 66 * S
    while y_cur < floor_y:
        draw.line([(plumb_x, y_cur), (plumb_x, min(floor_y, y_cur + dash))], fill=(242, 240, 234, 65), width=1 * S)
        y_cur += dash * 2
    draw_tracked_text(draw, (plumb_x + 6 * S, p_knee[1] - 72 * S), "KNEE ≤ TOE", font=f_mono(10.5 * S), fill=DIM1_HEX, tracking=1.2 * S, anchor="la")

    # Feather the outer 12% bottom/side perimeter of shadow catcher alpha so ZERO grey box edge appears!
    r_c, g_c, b_c, a_c = cali_resized.split()
    a_px = a_c.load()
    sz = cali_resized.width
    for yy in range(sz):
        # Smooth vertical fade below sneaker soles (bottom 8% of square plate)
        fy = 1.0 if yy < int(sz * 0.90) else max(0.0, 1.0 - (yy - sz * 0.90) / (sz * 0.09))
        for xx in range(sz):
            fx = 1.0
            if xx < int(sz * 0.06):
                fx = xx / (sz * 0.06)
            elif xx > int(sz * 0.94):
                fx = (sz - xx) / (sz * 0.06)
            if fx < 1.0 or fy < 1.0:
                a_px[xx, yy] = int(a_px[xx, yy] * fx * fy)
    cali_clean = Image.merge("RGBA", (r_c, g_c, b_c, a_c))
    canvas.alpha_composite(cali_clean, (ox, oy))

    # Draw translucent geometric 92-degree volt-lime knee protractor + biomechanical HUD on a
    # DEDICATED RGBA overlay layer so `alpha_composite` yields true silky translucent glass!
    hud = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    hdraw = ImageDraw.Draw(hud, "RGBA")

    ang_hip = math.degrees(math.atan2(p_hip[1] - p_knee[1], p_hip[0] - p_knee[0]))
    ang_ank = math.degrees(math.atan2(p_ank[1] - p_knee[1], p_ank[0] - p_knee[0]))
    a_start = min(ang_ank, ang_hip)
    a_end = max(ang_ank, ang_hip)
    if a_end - a_start > 180.0:
        a_start, a_end = a_end, a_start + 360.0

    r_arc = 58 * S
    bbox = [p_knee[0] - r_arc, p_knee[1] - r_arc, p_knee[0] + r_arc, p_knee[1] + r_arc]
    # Silky 22% translucent volt-lime protractor wedge (CALI's warm-bone vinyl gleams right through!)
    hdraw.pieslice(bbox, start=a_start, end=a_end, fill=(212, 240, 76, 54))
    # Crisp glowing volt-lime outer arc
    hdraw.arc(bbox, start=a_start, end=a_end, fill=(*VOLT_HEX, 242), width=2 * S)

    # Radial precision protractor degree ticks around the 92-deg arc!
    n_ticks = 14
    for ti in range(n_ticks + 1):
        frac = ti / float(n_ticks)
        ang_rad = math.radians(a_start + frac * (a_end - a_start))
        is_major = (ti % 3 == 0) or (ti == n_ticks)
        r0 = r_arc + (0 if is_major else 5 * S)
        r1 = r_arc + (13 * S if is_major else 12 * S)
        tx0 = p_knee[0] + r0 * math.cos(ang_rad)
        ty0 = p_knee[1] + r0 * math.sin(ang_rad)
        tx1 = p_knee[0] + r1 * math.cos(ang_rad)
        ty1 = p_knee[1] + r1 * math.sin(ang_rad)
        hdraw.line([(tx0, ty0), (tx1, ty1)], fill=(*VOLT_HEX, 225 if is_major else 140), width=int(1.6 * S if is_major else 1.1 * S))

    # Crisp subtle biomechanical vector overlay lines (hip-knee-ankle + torso + arm) + glowing volt knee node!
    skel_col = (242, 240, 234, 185)
    for pa, pb in [(p_hip, p_knee), (p_knee, p_ank), (p_sh, p_hip), (p_sh, p_el), (p_el, p_wr)]:
        hdraw.line([pa, pb], fill=skel_col, width=int(1.6 * S))
    for pt in (p_hip, p_ank, p_sh, p_el, p_wr):
        r_j = 3.6 * S
        hdraw.ellipse([pt[0] - r_j, pt[1] - r_j, pt[0] + r_j, pt[1] + r_j], fill=(*BG_HEX, 230), outline=(*BONE_HEX, 235), width=int(1.5 * S))
    r_k = 5.4 * S
    hdraw.ellipse([p_knee[0] - r_k, p_knee[1] - r_k, p_knee[0] + r_k, p_knee[1] + r_k], fill=(*VOLT_HEX, 255), outline=(*BG_HEX, 255), width=int(1.5 * S))

    canvas.alpha_composite(hud, (0, 0))

    # --- 5. RIGHT COLUMN: 92° KNEE ANGLE + RANGE GAUGE + COACHING + MENU BAR COMPANION ---
    rx = 1150 * S
    draw.text((rx, 134 * S), "92°", font=f_cond(118 * S, heavy=True), fill=VOLT_HEX)
    draw_tracked_text(draw, (rx, 266 * S), "KNEE ANGLE · TARGET 85–100°", font=f_mono(10.5 * S), fill=DIM1_HEX, tracking=1.3 * S)

    # Precision range tick ruler (60° .. 120°)
    gy = 296 * S
    gw = 250 * S
    draw.line([(rx, gy + 16 * S), (rx + gw, gy + 16 * S)], fill=DIM3_HEX, width=1 * S)
    # Target band 85-100 deg -> [41.7%..66.7%]
    draw.rectangle([rx + gw * (25 / 60.0), gy + 15 * S, rx + gw * (40 / 60.0), gy + 20 * S], fill=DIM1_HEX)
    for ti in range(13):
        tx_t = rx + gw * (ti / 12.0)
        th_t = 12 * S if ti % 2 == 0 else 6 * S
        draw.line([(tx_t, gy + 16 * S - th_t), (tx_t, gy + 16 * S)], fill=DIM2_HEX, width=1 * S)
    # Volt pointer triangle at 92 deg -> 32/60
    mx = rx + gw * (32 / 60.0)
    draw.polygon([(mx, gy + 13 * S), (mx - 5 * S, gy + 3 * S), (mx + 5 * S, gy + 3 * S)], fill=VOLT_HEX)
    draw.text((rx, gy + 24 * S), "60°", font=f_mono(10 * S), fill=DIM2_HEX)
    draw.text((rx + gw, gy + 24 * S), "120°", font=f_mono(10 * S), fill=DIM2_HEX, anchor="ra")

    # Coaching cues
    draw.text((rx, 348 * S), "Sit back until you tap the seat.", font=f_sans(16.5 * S, "medium"), fill=BONE_HEX)
    draw.text((rx, 371 * S), "Don’t plop.", font=f_sans(16.5 * S, "medium"), fill=BONE_HEX)
    draw.text((rx, 402 * S), "Side-on to the camera · both feet in", font=f_sans(12.5 * S, "regular"), fill=DIM1_HEX)
    draw.text((rx, 420 * S), "frame", font=f_sans(12.5 * S, "regular"), fill=DIM1_HEX)

    # Menu Bar Companion Popover Card
    cy = 520 * S
    draw_tracked_text(draw, (rx, cy), "MENU BAR · COMPANION", font=f_mono(10.5 * S), fill=DIM1_HEX, tracking=1.4 * S)
    card_rect = [rx, cy + 20 * S, rx + 250 * S, cy + 190 * S]
    draw.rounded_rectangle(card_rect, radius=10 * S, fill=(20, 20, 19, 255), outline=(242, 240, 234, 34), width=1 * S)

    # Companion inner header
    px, py = rx + 16 * S, cy + 36 * S
    draw.ellipse([px, py + 2 * S, px + 11 * S, py + 13 * S], outline=BONE_HEX, width=int(1.4 * S))
    draw.pieslice([px, py + 2 * S, px + 11 * S, py + 13 * S], start=-90, end=20, fill=VOLT_HEX)
    draw.text((px + 18 * S, py), "CALILOCK", font=f_cond(14 * S, heavy=True), fill=BONE_HEX)
    draw.text((rx + 234 * S, py + 2 * S), "DAY 9", font=f_mono(10 * S), fill=DIM2_HEX, anchor="ra")

    draw.text((px, py + 26 * S), "42", font=f_cond(42 * S, heavy=True), fill=BONE_HEX)
    draw.text((px + 54 * S, py + 47 * S), "MIN", font=f_mono(11 * S), fill=DIM1_HEX)
    draw.text((px, py + 76 * S), "until your next Ignition reset", font=f_sans(12 * S, "regular"), fill=DIM1_HEX)

    # Mini progress bar inside companion
    pb_y = py + 100 * S
    draw.rectangle([px, pb_y, rx + 234 * S, pb_y + 3 * S], fill=DIM3_HEX)
    draw.rectangle([px, pb_y, px + 148 * S, pb_y + 3 * S], fill=VOLT_HEX)

    # Buttons: Start now / Pause 1h
    btn_y = py + 114 * S
    draw.rounded_rectangle([px, btn_y, px + 84 * S, btn_y + 28 * S], radius=5 * S, fill=BONE_HEX)
    draw.text((px + 42 * S, btn_y + 14 * S), "Start now", font=f_sans(11.5 * S, "bold"), fill=BG_HEX, anchor="mm")
    draw.rounded_rectangle([px + 92 * S, btn_y, px + 172 * S, btn_y + 28 * S], radius=5 * S, fill=(28, 28, 26, 255), outline=(242, 240, 234, 40), width=1 * S)
    draw.text((px + 132 * S, btn_y + 14 * S), "Pause 1h", font=f_sans(11.5 * S, "medium"), fill=BONE_HEX, anchor="mm")

    # --- 6. BOTTOM WORK/REST COUNTDOWN TIMELINE (0:17 + 60-tick strip) ---
    cl_y = 724 * S
    draw.text((40 * S, cl_y), "0:17", font=f_cond(74 * S, heavy=True), fill=BONE_HEX)
    draw_tracked_text(draw, (40 * S, cl_y + 76 * S), "WORK LEFT", font=f_mono(10.5 * S), fill=DIM1_HEX, tracking=1.6 * S)

    st_x = 250 * S
    st_w = 1150 * S
    draw_tracked_text(draw, (st_x, cl_y + 6 * S), "WORK · 30 S", font=f_mono(10.5 * S, bold=True), fill=VOLT_HEX, tracking=1.4 * S)
    draw_tracked_text(draw, (st_x + st_w * 0.50, cl_y + 6 * S), "REST · 30 S", font=f_mono(10.5 * S), fill=DIM1_HEX, tracking=1.4 * S)
    draw_tracked_text(draw, (st_x + st_w, cl_y + 6 * S), "THEN 03 WALL ANGELS →", font=f_mono(10.5 * S, bold=True), fill=BONE_HEX, tracking=1.4 * S, anchor="ra")

    bar_top = cl_y + 26 * S
    bar_h = 34 * S
    for bi in range(60):
        bx = st_x + bi * (st_w / 60.0)
        bw = 13.2 * S
        if bi < 13:
            draw.rectangle([bx, bar_top, bx + bw, bar_top + bar_h], fill=VOLT_HEX)
        elif bi == 13:
            draw.rectangle([bx, bar_top, bx + bw, bar_top + bar_h], fill=(212, 240, 76, 36), outline=VOLT_HEX, width=int(1.6 * S))
        elif bi < 30:
            draw.rectangle([bx, bar_top, bx + bw, bar_top + bar_h], fill=(64, 62, 57, 255))
        else:
            draw.rectangle([bx, bar_top, bx + bw, bar_top + bar_h], fill=(32, 31, 29, 255))

    # --- 7. AGENCY CONTROLS & SAFETY FOOTER DOCK ---
    dk_y = 824 * S
    # Segmented control: Floor | Standing Quiet
    draw.rounded_rectangle([250 * S, dk_y, 442 * S, dk_y + 38 * S], radius=4 * S, outline=(242, 240, 234, 42), width=1 * S)
    draw.rectangle([251 * S, dk_y + 1 * S, 316 * S, dk_y + 37 * S], fill=BONE_HEX)
    draw.text((283 * S, dk_y + 19 * S), "Floor", font=f_sans(13 * S, "bold"), fill=BG_HEX, anchor="mm")
    draw.text((379 * S, dk_y + 19 * S), "Standing Quiet", font=f_sans(13 * S, "medium"), fill=DIM1_HEX, anchor="mm")

    # Swap to Active Recovery
    draw.rounded_rectangle([456 * S, dk_y, 768 * S, dk_y + 38 * S], radius=4 * S, outline=(242, 240, 234, 38), width=1 * S)
    draw.text((472 * S, dk_y + 19 * S), "Sore / low energy?", font=f_sans(13 * S, "regular"), fill=DIM1_HEX, anchor="lm")
    draw.text((592 * S, dk_y + 19 * S), "Swap to Active Recovery", font=f_sans(13 * S, "bold"), fill=BONE_HEX, anchor="lm")

    # Snooze 15 min
    draw.text((786 * S, dk_y + 19 * S), "Snooze 15 min", font=f_sans(13 * S, "bold"), fill=BONE_HEX, anchor="lm")
    draw.text((886 * S, dk_y + 19 * S), "2 free left today", font=f_sans(12.5 * S, "regular"), fill=DIM1_HEX, anchor="lm")

    # Safety right: radial hold ring + Hold ⌃⌥⌘⎋ 15 s + Recovery phrase
    rx_safe = 1184 * S
    cx_r, cy_r = rx_safe, dk_y + 19 * S
    for ti in range(15):
        ang = math.radians(ti * 24 - 90)
        draw.line(
            [(cx_r + 7 * S * math.cos(ang), cy_r + 7 * S * math.sin(ang)),
             (cx_r + 11 * S * math.cos(ang), cy_r + 11 * S * math.sin(ang))],
            fill=DIM2_HEX, width=int(1.2 * S),
        )
    draw.text((rx_safe + 18 * S, cy_r), "Hold  ⌃⌥⌘⎋  15 s", font=f_sf(12 * S), fill=DIM2_HEX, anchor="lm")
    draw.text((1400 * S, cy_r), "Recovery phrase", font=f_sans(12 * S, "regular"), fill=DIM1_HEX, anchor="rm")
    draw.line([(1310 * S, cy_r + 9 * S), (1400 * S, cy_r + 9 * S)], fill=DIM2_HEX, width=1 * S)

    out_p = os.path.join(FINAL_DIR, "cali_in_direction_c.png")
    canvas.convert("RGB").save(out_p, "PNG", optimize=True)
    print(f"[COMPOSE] Saved {out_p} ({W}x{H}, {os.path.getsize(out_p)/1024:.1f} KB)")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--target",
        choices=["sheets", "animation", "direction_c", "all"],
        default="all",
    )
    args = parser.parse_args()
    if args.target in ("sheets", "all"):
        compose_hero_sheet()
        compose_turnaround_4view()
        compose_closeup_craft()
        compose_6patterns_grid()
    if args.target in ("animation", "all"):
        compose_squat_video_and_strip()
    if args.target in ("direction_c", "all"):
        compose_direction_c_retina()


if __name__ == "__main__":
    main()
