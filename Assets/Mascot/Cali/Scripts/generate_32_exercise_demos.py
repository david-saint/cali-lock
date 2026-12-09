#!/usr/bin/env python3
"""
generate_32_exercise_demos.py — Blender 5.3 Cycles 3D CALI Demo Generator for ALL 32 Exercises + Victory

Loads `Assets/Mascot/Cali/CaliMascot.blend` READ-ONLY (never overwrites it), builds minimalist
matte-charcoal architectural props in-memory (wall push-up monolith, high dip parallettes,
low L-sit parallettes, doorway pull-up bar frame, dynamic doorway towel strap, Bulgarian box,
compact exercise mat), animates all 32 CalisthenicsCatalog.json exercises + `victory_celebrate`
with biomechanically accurate poses matching each exercise's `visionSpec`, and renders Cycles CPU +
OpenImageDenoise + AgX + eye Fog Glow on a transparent film with a shadow-catcher floor.

Output: raw straight-alpha RGBA frames only, kept (gitignored) in
`Assets/Mascot/Cali/Renders/frames/raw_rgba_demos/<id>/raw_NN.png`. This script no longer composites onto
`#0B0B0A` nor encodes anything into `Apps/CaliLockMac/Resources/Mascot/Demos/`: CALI is composited by
Core Animation on the app's own ground, so the shipped clips are HEVC-with-alpha `.mov` loops + frame-0 alpha
PNG posters produced from these raw frames by `encode_alpha_demos.swift` (never ffmpeg: its colour tags break
HEVC-alpha decode or shift colours). Each run prints the exact encode command.

Usage:
  # 1) Fast hero-stills pass (raw hero frame per exercise, for review) across 2 parallel Blender workers:
  /Applications/Blender.app/Contents/MacOS/Blender --background Assets/Mascot/Cali/CaliMascot.blend \
      --threads 4 --python Assets/Mascot/Cali/Scripts/generate_32_exercise_demos.py -- --mode stills --batch 1/2
  /Applications/Blender.app/Contents/MacOS/Blender --background Assets/Mascot/Cali/CaliMascot.blend \
      --threads 4 --python Assets/Mascot/Cali/Scripts/generate_32_exercise_demos.py -- --mode stills --batch 2/2

  # 2) Assemble 33-tile labeled contact sheet (pure Python + PIL, no Blender required):
  python3 Assets/Mascot/Cali/Scripts/generate_32_exercise_demos.py --mode contact_sheet

  # 3) Full 33-exercise raw RGBA frame render across 2 parallel Blender workers
  #    (--reuse-hero skips frames whose raw_NN.png already exists):
  /Applications/Blender.app/Contents/MacOS/Blender --background Assets/Mascot/Cali/CaliMascot.blend \
      --threads 4 --python Assets/Mascot/Cali/Scripts/generate_32_exercise_demos.py -- --mode videos --batch 1/2 --reuse-hero
  /Applications/Blender.app/Contents/MacOS/Blender --background Assets/Mascot/Cali/CaliMascot.blend \
      --threads 4 --python Assets/Mascot/Cali/Scripts/generate_32_exercise_demos.py -- --mode videos --batch 2/2 --reuse-hero

  # 4) Encode the shipped HEVC-with-alpha .mov clips + frame-0 alpha posters (about 10 s, no Blender); the encoder
  #    then recompresses the posters losslessly with `--mode optimize_posters`:
  mkdir -p "$TMPDIR/cali_encode" && \
  swiftc -O -parse-as-library -o "$TMPDIR/cali_encode/encode_alpha_demos" Assets/Mascot/Cali/Scripts/encode_alpha_demos.swift && \
  "$TMPDIR/cali_encode/encode_alpha_demos" Assets/Mascot/Cali/Renders/frames/raw_rgba_demos \
      Apps/CaliLockMac/Resources/Mascot/Demos 0.55 0.75

  # 5) Re-measure the stage metadata the app reads (Resources/Mascot/demo_metadata.json): see measure_demo_metadata.swift.
"""

import argparse
import importlib
import json
import math
import os
import sys
import time
from types import SimpleNamespace

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
if SCRIPT_DIR not in sys.path:
    sys.path.insert(0, SCRIPT_DIR)
CALI_ROOT = os.path.dirname(SCRIPT_DIR)
REPO_ROOT = os.path.abspath(os.path.join(CALI_ROOT, "..", "..", ".."))
CATALOG_PATH = os.path.join(
    REPO_ROOT, "Packages", "CaliLockCore", "Sources", "CaliLockCore", "Resources", "CalisthenicsCatalog.json"
)
DEMOS_DIR = os.path.join(REPO_ROOT, "Apps", "CaliLockMac", "Resources", "Mascot", "Demos")
STUDIO_CALI_DIR = os.path.join(
    REPO_ROOT, "Packages", "CaliLockStudio", "Sources", "CaliLockStudio", "Resources", "Cali"
)
RENDERS_DIR = os.path.join(CALI_ROOT, "Renders")
CONTACT_SHEET_PATH = os.path.join(RENDERS_DIR, "demos_contact_sheet.png")
# Preserved raw RGBA frames (gitignored): the only input of encode_alpha_demos.swift.
TEMP_ROOT = os.path.join(RENDERS_DIR, "frames", "raw_rgba_demos")
ENCODE_ALPHA_SCRIPT = os.path.join(SCRIPT_DIR, "encode_alpha_demos.swift")
# Clip list and playback loops, shared with encode_alpha_demos.swift and measure_demo_metadata.swift.
with open(os.path.join(SCRIPT_DIR, "demo_clips.json")) as _f:
    DEMO_CLIPS = json.load(_f)
RES_PX = 600
FPS = 16

# Exact landmark constants from build_cali_mascot.py (module-level so non-Blender modes & pose modules share them)
LANDMARKS = {
    "floor_z": 0.000,
    "foot_x": 0.104,
    "ankle_y": 0.014,
    "ankle_z": 0.112,
    "toe_y": -0.074,
    "toe_z": 0.020,
    "knee_x": 0.104,
    "knee_y": 0.004,
    "knee_z": 0.274,
    "hip_x": 0.090,
    "hip_y": 0.000,
    "hip_z": 0.452,
    "pelvis_z": 0.482,
    "waist_z": 0.612,
    "chest_z": 0.700,
    "neck_z": 0.782,
    "head_base_z": 0.786,
    "head_top_z": 1.160,
    "head_center_z": 0.973,
    "shoulder_root_x": 0.118,
    "shoulder_x": 0.174,
    "shoulder_z": 0.718,
    "elbow_x": 0.206,
    "elbow_z": 0.580,
    "wrist_x": 0.236,
    "wrist_z": 0.446,
}
MAT_Z = 0.016

# Hero frame index for each of the original 33 clips (used by non-Blender studio_stills & contact_sheet modes)
BASE_HERO_FRAMES = {
    "pushup_wall_t1": 9,
    "pushup_incline_t2": 9,
    "pushup_standard_t3": 9,
    "pushup_diamond_t4": 9,
    "pushup_pike_t4": 9,
    "dip_parallette_t4": 9,
    "wall_angels_t1": 9,
    "scapular_retractions_t2": 9,
    "prone_ytw_t3": 5,
    "doorway_towel_row_t4": 9,
    "pullup_negative_t4": 5,
    "pullup_strict_t4": 9,
    "squat_box_t1": 9,
    "squat_bodyweight_t2": 9,
    "squat_split_t3": 9,
    "lunge_reverse_t4": 4,
    "squat_bulgarian_t4": 9,
    "hinge_standing_t1": 9,
    "glute_bridge_t2": 9,
    "glute_bridge_march_t3": 4,
    "glute_bridge_single_leg_t4": 9,
    "dead_bug_t1": 4,
    "bird_dog_t2": 0,
    "forearm_plank_t3": 0,
    "hollow_body_hold_t4": 0,
    "side_plank_t4": 0,
    "lsit_parallette_t4": 0,
    "march_shoulder_rolls_t1": 4,
    "quiet_step_jacks_t2": 4,
    "high_knee_march_t3": 4,
    "squat_to_reach_t3": 9,
    "mountain_climbers_quiet_t4": 4,
    "victory_celebrate": 9,
}

EXPANSION_MODULES = ("expansion_poses_a", "expansion_poses_b")

os.makedirs(DEMOS_DIR, exist_ok=True)
os.makedirs(RENDERS_DIR, exist_ok=True)
os.makedirs(TEMP_ROOT, exist_ok=True)


# ---------------------------------------------------------------------------
# Standalone Helpers (encode command, poster optimizer, Contact Sheet)
# ---------------------------------------------------------------------------
def encode_alpha_demos_command():
    """Shell command that turns TEMP_ROOT's raw frames into the shipped HEVC-with-alpha .mov + alpha PNG posters."""
    binary = '"$TMPDIR/cali_encode/encode_alpha_demos"'
    return (
        f'mkdir -p "$TMPDIR/cali_encode" && '
        f'swiftc -O -parse-as-library -o {binary} "{ENCODE_ALPHA_SCRIPT}" && '
        f'{binary} "{TEMP_ROOT}" "{DEMOS_DIR}" 0.55 0.75'
    )


def optimize_posters(paths):
    """Losslessly recompresses poster PNGs (ImageIO's deflate is ~25 % larger). Keeps the sRGB chunk, drops the
    Exif block, and only replaces a file when the re-decoded pixels are byte-identical."""
    import io
    from PIL import Image, PngImagePlugin

    for path in paths:
        with Image.open(path) as im:
            im.load()
            info = PngImagePlugin.PngInfo()
            if "srgb" in im.info:
                info.add(b"sRGB", bytes([im.info["srgb"]]))
            out = io.BytesIO()
            im.save(out, "PNG", optimize=True, pnginfo=info)
            with Image.open(io.BytesIO(out.getvalue())) as check:
                if check.mode != im.mode or check.tobytes() != im.tobytes():
                    raise SystemExit(f"{path}: recompressed pixels differ")
        before = os.path.getsize(path)
        if len(out.getvalue()) < before:
            with open(path, "wb") as f:
                f.write(out.getvalue())
        print(f"{os.path.basename(path)}: {before // 1024} KB -> {os.path.getsize(path) // 1024} KB")


class _MetaStub:
    """No-op stub returned by _MetaNamespace for Blender-only attributes during pure-Python metadata inspection."""

    def __call__(self, *args, **kwargs):
        return self

    def __getattr__(self, name):
        return self

    def __getitem__(self, key):
        return self

    def __iter__(self):
        return iter(())


class _MetaNamespace(SimpleNamespace):
    def __getattr__(self, name):
        return _MetaStub()


def load_expansion_metadata():
    """Return (hero_map, extra_clips) covering the base 33 clips plus any installed expansion pose modules."""
    hero_map = dict(BASE_HERO_FRAMES)
    extra_clips = {}
    meta_ns = _MetaNamespace(
        LANDMARKS=LANDMARKS,
        MAT_Z=MAT_Z,
        DEMO_CLIPS=DEMO_CLIPS,
        RES_PX=RES_PX,
        FPS=FPS,
        math=math,
        os=os,
    )
    for mod_name in EXPANSION_MODULES:
        try:
            mod = importlib.import_module(mod_name)
        except ModuleNotFoundError as exc:
            if exc.name == mod_name:
                continue
            raise
        exercises, clips = mod.build_exercises(meta_ns)
        for ex in exercises:
            hero_map[ex["id"]] = ex["hero"]
        extra_clips.update(clips)
    return hero_map, extra_clips


def export_studio_stills(ids_arg=""):
    """Composite each selected exercise's raw_<hero>.png onto opaque #000000 600x600 RGB PNG in CaliLockStudio."""
    from PIL import Image

    hero_map, _ = load_expansion_metadata()
    if ids_arg:
        ordered_ids = [s.strip() for s in ids_arg.split(",") if s.strip()]
        missing = [cid for cid in ordered_ids if cid not in hero_map]
        if missing:
            raise SystemExit(f"Unknown --ids for studio_stills: {missing}")
    else:
        ordered_ids = list(hero_map.keys())

    os.makedirs(STUDIO_CALI_DIR, exist_ok=True)
    black_bg = Image.new("RGBA", (RES_PX, RES_PX), (0, 0, 0, 255))

    for idx, ex_id in enumerate(ordered_ids, start=1):
        hero_idx = hero_map[ex_id]
        raw_path = os.path.join(TEMP_ROOT, ex_id, f"raw_{hero_idx:02d}.png")
        if not os.path.exists(raw_path):
            raise SystemExit(f"Missing hero still for {ex_id}: {raw_path}")
        with Image.open(raw_path) as raw_im:
            if raw_im.size != (RES_PX, RES_PX):
                raise SystemExit(f"{raw_path}: expected {RES_PX}x{RES_PX}, got {raw_im.size}")
            rgba = raw_im.convert("RGBA")
            rgb = Image.alpha_composite(black_bg, rgba).convert("RGB")
        out_path = os.path.join(STUDIO_CALI_DIR, f"{ex_id}.png")
        rgb.save(out_path, "PNG", optimize=True)
        kb = os.path.getsize(out_path) / 1024.0
        print(f"[{idx:02d}/{len(ordered_ids):02d}] STUDIO {ex_id} (raw_{hero_idx:02d}.png) -> {out_path} ({kb:.1f} KB)")


def build_contact_sheet(args=None):
    """Assemble clean labeled contact sheet (dynamic 8-column rows) from shipped posters or raw hero stills."""
    from PIL import Image, ImageDraw, ImageFont

    with open(CATALOG_PATH, "r") as f:
        catalog_exercises = json.load(f)["exercises"]
    catalog_by_id = {ex["id"]: ex for ex in catalog_exercises}

    ids_arg = getattr(args, "ids", "") if args is not None else ""
    source = getattr(args, "source", "demos") if args is not None else "demos"
    out_path = (getattr(args, "out", "") or CONTACT_SHEET_PATH) if args is not None else CONTACT_SHEET_PATH
    hero_map, _ = load_expansion_metadata()

    if ids_arg:
        want_ids = [s.strip() for s in ids_arg.split(",") if s.strip()]
        items = []
        for cid in want_ids:
            if cid in catalog_by_id:
                items.append(catalog_by_id[cid])
            else:
                tier_token = cid.rsplit("_t", 1)[-1] if "_t" in cid else "?"
                items.append({
                    "id": cid,
                    "name": cid.replace("_", " ").title(),
                    "pattern": "expansion",
                    "tier": tier_token,
                    "visionSpec": {"cameraView": "hero"},
                })
        show_victory = False
    else:
        items = list(catalog_exercises)
        show_victory = True

    cols = 8
    rows = max(1, math.ceil(len(items) / cols))
    tile_w = 340
    tile_h = 396
    img_sz = 320
    header_h = 152
    pad = 16

    W = cols * tile_w + pad * 2
    H = header_h + rows * tile_h + pad * 2

    BG = (11, 11, 10)
    SURF = (18, 18, 17)
    BONE = (242, 240, 234)
    VOLT = (212, 240, 76)
    DIM1 = (163, 160, 151)
    DIM2 = (103, 100, 93)
    LINE = (42, 41, 38)

    FONT_COND = "/System/Library/Fonts/Avenir Next Condensed.ttc"
    FONT_SANS = "/System/Library/Fonts/HelveticaNeue.ttc"
    FONT_MONO = "/System/Library/Fonts/Menlo.ttc"

    f_title = ImageFont.truetype(FONT_COND, 44, index=8)
    f_sub = ImageFont.truetype(FONT_MONO, 15, index=0)
    f_idx = ImageFont.truetype(FONT_COND, 20, index=8)
    f_name = ImageFont.truetype(FONT_SANS, 14, index=1)
    f_id = ImageFont.truetype(FONT_MONO, 10, index=0)
    f_meta = ImageFont.truetype(FONT_MONO, 10, index=1)

    canvas = Image.new("RGB", (W, H), BG)
    draw = ImageDraw.Draw(canvas)

    def poster_on_bg(path, size):
        """Alpha PNG flattened onto the sheet's ground for display."""
        im = Image.open(path).convert("RGBA")
        flat = Image.alpha_composite(Image.new("RGBA", im.size, BG + (255,)), im).convert("RGB")
        return flat.resize((size, size), Image.Resampling.LANCZOS)

    # Header
    title_suffix = " + VICTORY" if show_victory else " · HERO STILL QA" if source == "stills" else ""
    draw.text((pad + 8, 28), f"CALI 3D · {len(items)} CALISTHENICS EXERCISES{title_suffix}", font=f_title, fill=BONE)
    subtitle = (
        "BLENDER 5.3 CYCLES + OIDN + AgX  ·  600x600 RAW HERO STILLS"
        if source == "stills"
        else "BLENDER 5.3 CYCLES + OIDN + AgX  ·  600x600 ALPHA  ·  16 FPS HEVC-WITH-ALPHA LOOPS"
    )
    draw.text((pad + 8, 84), subtitle, font=f_sub, fill=DIM1)
    draw.line([(pad, header_h - 10), (W - pad, header_h - 10)], fill=LINE, width=1)

    # Top-right Victory mini hero inset (full catalog sheet only)
    if show_victory:
        vic_png = os.path.join(DEMOS_DIR, "victory_celebrate.png")
        vic_x = W - pad - 340
        draw.rounded_rectangle([vic_x, 16, W - pad, 130], radius=6, fill=SURF, outline=LINE, width=1)
        if os.path.exists(vic_png):
            vim = poster_on_bg(vic_png, 104)
            canvas.paste(vim, (vic_x + 6, 21))
        draw.text((vic_x + 120, 28), f"{len(items) + 1:02d}", font=f_idx, fill=VOLT)
        draw.text((vic_x + 146, 30), "Victory Celebrate", font=f_name, fill=BONE)
        draw.text((vic_x + 120, 56), "victory_celebrate", font=f_id, fill=DIM1)
        draw.text((vic_x + 120, 76), "FRONT · HAPPY EYES", font=f_meta, fill=VOLT)
        vic_mov = os.path.join(DEMOS_DIR, "victory_celebrate.mov")
        if os.path.exists(vic_mov):
            kb = os.path.getsize(vic_mov) / 1024.0
            draw.text((vic_x + 120, 96), f"MOV {kb:.0f} KB", font=f_id, fill=DIM2)

    pattern_colors = {
        "push": (212, 240, 76),
        "pull": (132, 224, 245),
        "squat": (246, 198, 86),
        "hinge": (244, 152, 118),
        "core": (188, 166, 252),
        "cardioMobility": (134, 242, 168),
    }

    for i, ex in enumerate(items):
        col = i % cols
        row = i // cols
        x0 = pad + col * tile_w
        y0 = header_h + row * tile_h

        # Subtle cell frame
        draw.rectangle([x0 + 4, y0 + 4, x0 + tile_w - 4, y0 + tile_h - 4], fill=BG, outline=LINE, width=1)

        if source == "stills":
            hero_idx = hero_map.get(ex["id"], 0)
            png_path = os.path.join(TEMP_ROOT, ex["id"], f"raw_{hero_idx:02d}.png")
        else:
            png_path = os.path.join(DEMOS_DIR, f"{ex['id']}.png")

        if os.path.exists(png_path):
            im = poster_on_bg(png_path, img_sz)
            canvas.paste(im, (x0 + 10, y0 + 8))
        else:
            draw.rectangle([x0 + 10, y0 + 8, x0 + 10 + img_sz, y0 + 8 + img_sz], fill=(35, 16, 16))
            draw.text((x0 + 90, y0 + 150), "MISSING PNG", font=f_name, fill=(255, 90, 54))

        # Caption block below image
        cy = y0 + 8 + img_sz + 6
        pcol = pattern_colors.get(ex["pattern"], VOLT)
        draw.text((x0 + 12, cy), f"{i+1:02d}", font=f_idx, fill=VOLT)

        title = ex["name"]
        if len(title) > 26:
            title = title[:25] + "…"
        draw.text((x0 + 38, cy + 2), title, font=f_name, fill=BONE)

        draw.text((x0 + 12, cy + 25), ex["id"], font=f_id, fill=DIM1)

        view_lbl = ex["visionSpec"]["cameraView"].upper()
        pat_lbl = ex["pattern"].upper()[:6]
        meta = f"{pat_lbl} · T{ex['tier']} · {view_lbl}"
        draw.text((x0 + 12, cy + 41), meta, font=f_meta, fill=pcol)

        if source == "stills":
            hero_idx = hero_map.get(ex["id"], 0)
            draw.text((x0 + tile_w - 14, cy + 41), f"f{hero_idx:02d}", font=f_id, fill=DIM2, anchor="ra")
        else:
            mov_path = os.path.join(DEMOS_DIR, f"{ex['id']}.mov")
            if os.path.exists(mov_path):
                kb = os.path.getsize(mov_path) / 1024.0
                draw.text((x0 + tile_w - 14, cy + 41), f"{kb:.0f}KB", font=f_id, fill=DIM2, anchor="ra")

    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    canvas.save(out_path, "PNG", optimize=True)
    print(f"[CONTACT SHEET] Saved {out_path} ({W}x{H}, {os.path.getsize(out_path)/1024:.1f} KB)")


# ---------------------------------------------------------------------------
# Blender Rigging, Custom Props & All 33 Biomechanical Exercise Generators
# ---------------------------------------------------------------------------
def run_in_blender(args):
    import bpy
    import bmesh
    from mathutils import Vector, Matrix, Euler

    # Exact landmark constants from build_cali_mascot.py
    LANDMARKS = {
        "floor_z": 0.000,
        "foot_x": 0.104,
        "ankle_y": 0.014,
        "ankle_z": 0.112,
        "toe_y": -0.074,
        "toe_z": 0.020,
        "knee_x": 0.104,
        "knee_y": 0.004,
        "knee_z": 0.274,
        "hip_x": 0.090,
        "hip_y": 0.000,
        "hip_z": 0.452,
        "pelvis_z": 0.482,
        "waist_z": 0.612,
        "chest_z": 0.700,
        "neck_z": 0.782,
        "head_base_z": 0.786,
        "head_top_z": 1.160,
        "head_center_z": 0.973,
        "shoulder_root_x": 0.118,
        "shoulder_x": 0.174,
        "shoulder_z": 0.718,
        "elbow_x": 0.206,
        "elbow_z": 0.580,
        "wrist_x": 0.236,
        "wrist_z": 0.446,
    }
    MAT_Z = 0.016

    arm = bpy.data.objects["CaliArmature"]
    # Clear any active action so our procedural solver drives pose bones directly
    if arm.animation_data:
        arm.animation_data.action = None

    # Shortcut map to mascot meshes for exact physical grounding
    def obj(name):
        return bpy.data.objects[name]

    SHOE_OUTSOLES = [obj("Cali_Shoe_Outsole_L"), obj("Cali_Shoe_Outsole_R")]
    SHOE_L = [obj("Cali_Shoe_Outsole_L"), obj("Cali_Shoe_Upper_L")]
    SHOE_R = [obj("Cali_Shoe_Outsole_R"), obj("Cali_Shoe_Upper_R")]
    HANDS = [obj("Cali_Hand_L"), obj("Cali_Hand_R")]
    FOREARMS = [obj("Cali_Forearm_L"), obj("Cali_Forearm_R"), obj("Cali_ElbowJoint_L_Band"), obj("Cali_ElbowJoint_R_Band")]
    BACK_PARTS = [obj("Cali_Torso_Upper"), obj("Cali_Head")]

    # --- Helper: Custom Minimalist Matte Architectural Props (in-memory only!) ---
    props_col = bpy.data.collections["CaliProps"]
    mat_prop = bpy.data.materials["Mat_PropMatte"]
    mat_mat = bpy.data.materials["Mat_ExerciseMat"]
    mat_joint = bpy.data.materials["Mat_ElastomerJoint"]

    # Create soft matte cloth material for doorway towel strap
    mat_towel = bpy.data.materials.new("Mat_DemoTowel")
    mat_towel.use_nodes = True
    bsdf_t = mat_towel.node_tree.nodes.get("Principled BSDF")
    if bsdf_t:
        bsdf_t.inputs["Base Color"].default_value = (0.28, 0.28, 0.26, 1.0)  # Crisp light warm-slate cloth
        bsdf_t.inputs["Roughness"].default_value = 0.90
        bsdf_t.inputs["Specular IOR Level"].default_value = 0.08
        if "Sheen Weight" in bsdf_t.inputs:
            bsdf_t.inputs["Sheen Weight"].default_value = 0.35

    def add_prop_mesh(name, bm, mat):
        mesh = bpy.data.meshes.new(name)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        bm.to_mesh(mesh)
        bm.free()
        o = bpy.data.objects.new(name, mesh)
        props_col.objects.link(o)
        vals = [True] * len(mesh.polygons)
        mesh.polygons.foreach_set("use_smooth", vals)
        mesh.update()
        o.data.materials.append(mat)
        o.hide_viewport = True
        o.hide_render = True
        return o

    def make_box_bm(bm, size_xyz, center_xyz, bevel_w=0.010, segs=3):
        ret = bmesh.ops.create_cube(bm, size=1.0)
        sx, sy, sz = size_xyz
        cx, cy, cz = center_xyz
        for v in ret["verts"]:
            v.co.x = v.co.x * sx + cx
            v.co.y = v.co.y * sy + cy
            v.co.z = v.co.z * sz + cz
        edges = list({e for v in ret["verts"] for e in v.link_edges})
        if bevel_w > 0:
            bmesh.ops.bevel(bm, geom=edges, offset=bevel_w, segments=segs, affect="EDGES", clamp_overlap=True)
        return ret["verts"]

    def make_cyl_bm(bm, p0, p1, radius, segs=24):
        v0, v1 = Vector(p0), Vector(p1)
        dv = v1 - v0
        length = dv.length
        if length < 1e-5:
            return
        mid = 0.5 * (v0 + v1)
        rot = dv.normalized().to_track_quat("Z", "X").to_matrix().to_4x4()
        mat = Matrix.Translation(mid) @ rot
        bmesh.ops.create_cone(
            bm, cap_ends=True, cap_tris=False, segments=segs,
            radius1=radius, radius2=radius, depth=length, matrix=mat
        )

    def build_custom_props():
        # 1. Compact beveled rubber Exercise Mat (fits completely inside 600x600 with generous #0B0B0A margin!)
        bm = bmesh.new()
        make_box_bm(bm, (0.72, 1.16, MAT_Z), (0.0, 0.03, MAT_Z * 0.5), bevel_w=0.005, segs=2)
        add_prop_mesh("Prop_DemoMat", bm, mat_mat)

        # 2. Compact wide Exercise Mat rotated for Side Plank (front view: long axis along X!)
        bm = bmesh.new()
        make_box_bm(bm, (1.18, 0.66, MAT_Z), (0.0, 0.0, MAT_Z * 0.5), bevel_w=0.005, segs=2)
        add_prop_mesh("Prop_DemoMat_Wide", bm, mat_mat)

        # 3. Wall Push-Up Monolith in front of CALI (contact face at Y = -0.40m, compact height inside frame!)
        bm = bmesh.new()
        make_box_bm(bm, (0.76, 0.10, 1.14), (0.0, -0.45, 0.57), bevel_w=0.012, segs=3)
        add_prop_mesh("Prop_WallPushup", bm, mat_prop)

        # 4. Bulgarian Split Squat Box behind CALI (front edge at Y = +0.21, top Z = 0.24)
        bm = bmesh.new()
        make_box_bm(bm, (0.38, 0.30, 0.24), (0.0, 0.36, 0.12), bevel_w=0.014, segs=3)
        add_prop_mesh("Prop_BulgarianBox", bm, mat_prop)

        # 5. High Dip Parallettes (bars at Z = 0.56, X = ±0.238, length 0.46)
        bm = bmesh.new()
        for sign in (-1.0, 1.0):
            x = sign * 0.238
            make_cyl_bm(bm, (x, -0.23, 0.56), (x, 0.23, 0.56), 0.020, segs=24)
            make_cyl_bm(bm, (x, -0.19, 0.02), (x, -0.19, 0.56), 0.018, segs=20)
            make_cyl_bm(bm, (x, 0.19, 0.02), (x, 0.19, 0.56), 0.018, segs=20)
            make_box_bm(bm, (0.14, 0.042, 0.024), (x, -0.19, 0.012), bevel_w=0.006, segs=2)
            make_box_bm(bm, (0.14, 0.042, 0.024), (x, 0.19, 0.012), bevel_w=0.006, segs=2)
            make_cyl_bm(bm, (x, -0.19, 0.10), (x, 0.19, 0.10), 0.012, segs=16)
        add_prop_mesh("Prop_Parallettes_Dip", bm, mat_prop)

        # 6. Low L-Sit Parallettes (bars at Z = 0.25, X = ±0.242, length 0.42)
        bm = bmesh.new()
        for sign in (-1.0, 1.0):
            x = sign * 0.242
            make_cyl_bm(bm, (x, -0.20, 0.25), (x, 0.20, 0.25), 0.019, segs=24)
            make_cyl_bm(bm, (x, -0.16, 0.02), (x, -0.16, 0.25), 0.017, segs=20)
            make_cyl_bm(bm, (x, 0.16, 0.02), (x, 0.16, 0.25), 0.017, segs=20)
            make_box_bm(bm, (0.13, 0.042, 0.022), (x, -0.16, 0.011), bevel_w=0.005, segs=2)
            make_box_bm(bm, (0.13, 0.042, 0.022), (x, 0.16, 0.011), bevel_w=0.005, segs=2)
        add_prop_mesh("Prop_Parallettes_LSit", bm, mat_prop)

        # 7. Minimalist Architectural Pull-Up Frame (compact width X = ±0.38, bar at Y = -0.06, Z = 1.36)
        bm = bmesh.new()
        y_bar = -0.06
        z_bar = 1.36
        make_cyl_bm(bm, (-0.40, y_bar, z_bar), (0.40, y_bar, z_bar), 0.019, segs=24)
        for sign in (-1.0, 1.0):
            x = sign * 0.38
            make_box_bm(bm, (0.042, 0.042, 1.40), (x, y_bar, 0.70), bevel_w=0.007, segs=2)
            make_box_bm(bm, (0.064, 0.36, 0.026), (x, y_bar + 0.04, 0.013), bevel_w=0.006, segs=2)
        add_prop_mesh("Prop_PullUpBar", bm, mat_prop)

        # 8. Doorway Jamb Pillar for Towel Row (compact height 1.12 inside frame, anchor at Y = -0.49, Z = 0.66)
        bm = bmesh.new()
        make_box_bm(bm, (0.18, 0.13, 1.12), (0.0, -0.56, 0.56), bevel_w=0.012, segs=3)
        make_cyl_bm(bm, (-0.11, -0.50, 0.66), (0.11, -0.50, 0.66), 0.018, segs=20)
        add_prop_mesh("Prop_DoorwayPost", bm, mat_prop)

        # Dynamic Towel Strap (rebuilt per frame to connect anchor -> CALI's hands!)
        bm = bmesh.new()
        make_cyl_bm(bm, (0.0, -0.50, 0.66), (0.0, -0.20, 0.66), 0.015, segs=12)
        add_prop_mesh("Prop_TowelStrap", bm, mat_towel)

        # Slightly resize WallPanel width for clean 600x600 floating monolith framing on Wall Angels
        if "Prop_WallPanel" in bpy.data.objects:
            wp = bpy.data.objects["Prop_WallPanel"]
            wp.scale = (0.76, 1.0, 0.88)

    build_custom_props()

    def update_towel_strap(p_anchor_L, p_hand_L, p_anchor_R, p_hand_R):
        o = bpy.data.objects["Prop_TowelStrap"]
        bm = bmesh.new()
        # Wrap around post + dual taut straps straight into CALI's hands
        make_cyl_bm(bm, p_anchor_L, p_anchor_R, 0.020, segs=16)
        make_cyl_bm(bm, p_anchor_L, p_hand_L, 0.016, segs=16)
        make_cyl_bm(bm, p_anchor_R, p_hand_R, 0.016, segs=16)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        bm.to_mesh(o.data)
        bm.free()
        vals = [True] * len(o.data.polygons)
        o.data.polygons.foreach_set("use_smooth", vals)
        o.data.update()

    # --- Analytical Rig & Grounding Helpers (from build_cali_mascot.py) ---
    def reset_pose():
        for pb in arm.pose.bones:
            pb.location = (0.0, 0.0, 0.0)
            pb.rotation_euler = (0.0, 0.0, 0.0)
            pb.scale = (1.0, 1.0, 1.0)
        bpy.context.view_layer.update()

    def set_bone_world_delta_translation(bone_name, world_delta):
        bpy.context.view_layer.update()
        pb = arm.pose.bones[bone_name]
        bone = pb.bone
        if pb.parent is not None:
            parent_space = arm.matrix_world @ pb.parent.matrix @ pb.parent.bone.matrix_local.inverted() @ bone.matrix_local
        else:
            parent_space = arm.matrix_world @ bone.matrix_local
        pb.location = parent_space.to_3x3().inverted() @ Vector(world_delta)
        bpy.context.view_layer.update()

    def add_bone_world_delta_translation(bone_name, world_delta):
        bpy.context.view_layer.update()
        pb = arm.pose.bones[bone_name]
        bone = pb.bone
        if pb.parent is not None:
            parent_space = arm.matrix_world @ pb.parent.matrix @ pb.parent.bone.matrix_local.inverted() @ bone.matrix_local
        else:
            parent_space = arm.matrix_world @ bone.matrix_local
        pb.location = pb.location + (parent_space.to_3x3().inverted() @ Vector(world_delta))
        bpy.context.view_layer.update()

    def set_bone_world_rotation_delta(bone_name, world_euler_deg):
        bpy.context.view_layer.update()
        pb = arm.pose.bones[bone_name]
        bone = pb.bone
        if pb.parent is not None:
            rest_world_rot = (arm.matrix_world @ pb.parent.matrix @ pb.parent.bone.matrix_local.inverted() @ bone.matrix_local).to_3x3()
        else:
            rest_world_rot = (arm.matrix_world @ bone.matrix_local).to_3x3()
        rx, ry, rz = [math.radians(a) for a in world_euler_deg]
        R_world = Euler((rx, ry, rz), "XYZ").to_matrix()
        pb.rotation_euler = (rest_world_rot.inverted() @ R_world @ rest_world_rot).to_euler("XYZ")
        bpy.context.view_layer.update()

    def orient_bone_with_world_frame(bone_name, target_y_world, target_x_hint_world):
        bpy.context.view_layer.update()
        pb = arm.pose.bones[bone_name]
        bone = pb.bone
        if pb.parent is not None:
            base_rot = (arm.matrix_world @ pb.parent.matrix @ pb.parent.bone.matrix_local.inverted() @ bone.matrix_local).to_3x3()
        else:
            base_rot = (arm.matrix_world @ bone.matrix_local).to_3x3()
        y_hat = Vector(target_y_world).normalized()
        xh = Vector(target_x_hint_world)
        x_hat = xh - y_hat * xh.dot(y_hat)
        if x_hat.length < 1e-5:
            x_hat = Vector((1, 0, 0)) if abs(y_hat.x) < 0.8 else Vector((0, 0, 1))
            x_hat = x_hat - y_hat * x_hat.dot(y_hat)
        x_hat.normalize()
        z_hat = x_hat.cross(y_hat).normalized()
        M_target = Matrix((
            (x_hat.x, y_hat.x, z_hat.x),
            (x_hat.y, y_hat.y, z_hat.y),
            (x_hat.z, y_hat.z, z_hat.z),
        ))
        pb.rotation_euler = (base_rot.inverted() @ M_target).to_euler("XYZ")
        bpy.context.view_layer.update()

    def solve_2bone_ik_points(p_start, p_end, l1, l2, pole_hint):
        H = Vector(p_start)
        A = Vector(p_end)
        D = A - H
        dist = min(l1 + l2 - 0.001, max(abs(l1 - l2) + 0.001, D.length))
        cos_a = max(-1.0, min(1.0, (l1 ** 2 + dist ** 2 - l2 ** 2) / (2.0 * l1 * dist)))
        ang_a = math.acos(cos_a)
        d_hat = D.normalized()
        pole = Vector(pole_hint) - d_hat * Vector(pole_hint).dot(d_hat)
        if pole.length < 1e-5:
            pole = Vector((0.0, 0.0, 1.0))
        pole.normalize()
        return H + d_hat * (l1 * math.cos(ang_a)) + pole * (l1 * math.sin(ang_a))

    def solve_2bone_leg(side, hip_world, ankle_target_world, pole_world_dir, foot_flat=True, toe_out_deg=0.0):
        bpy.context.view_layer.update()
        sign = 1.0 if side == "L" else -1.0
        l_th = arm.pose.bones[f"thigh_{side}"].bone.length
        l_sh = arm.pose.bones[f"shin_{side}"].bone.length
        knee_world = solve_2bone_ik_points(hip_world, ankle_target_world, l_th, l_sh, pole_world_dir)
        lat_dir = Euler((0.0, 0.0, sign * math.radians(toe_out_deg)), "XYZ").to_matrix() @ Vector((1.0, 0.0, 0.0))
        orient_bone_with_world_frame(f"thigh_{side}", knee_world - Vector(hip_world), lat_dir)
        orient_bone_with_world_frame(f"shin_{side}", Vector(ankle_target_world) - knee_world, lat_dir)
        if foot_flat:
            rest_ft_dir = (
                Vector((sign * LANDMARKS["foot_x"], LANDMARKS["toe_y"], LANDMARKS["toe_z"]))
                - Vector((sign * LANDMARKS["foot_x"], LANDMARKS["ankle_y"], LANDMARKS["ankle_z"]))
            ).normalized()
            rot_z = Euler((0.0, 0.0, sign * math.radians(toe_out_deg)), "XYZ").to_matrix()
            orient_bone_with_world_frame(f"foot_{side}", rot_z @ rest_ft_dir, lat_dir)
            arm.pose.bones[f"toe_{side}"].rotation_euler = (0.0, 0.0, 0.0)
        return knee_world

    def orient_foot_relative_to_shin(side, shin_dir, lat_dir, plantar_t=0.0):
        """
        Orient foot smoothly relative to shin_dir & lat_dir:
          plantar_t =  0.0 -> neutral 90-deg ankle
          plantar_t = +1.0 -> sleek pointed toes (L-sit, hollow body, bird-dog)
          plantar_t = -0.5 -> dorsiflexed ankle (heels pressing)
        """
        s = Vector(shin_dir).normalized()
        lat = Vector(lat_dir).normalized()
        front = s.cross(lat).normalized()
        # Neutral rest ankle: 0.723 * s + 0.691 * front
        a = 0.723 + 0.255 * plantar_t
        b = max(0.05, 0.691 - 0.50 * plantar_t)
        f_dir = (s * a + front * b).normalized()
        orient_bone_with_world_frame(f"foot_{side}", f_dir, lat)
        arm.pose.bones[f"toe_{side}"].rotation_euler = (0.0, 0.0, 0.0)

    def pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal_world):
        x_hint = Vector(dorsal_world) if side == "L" else -Vector(dorsal_world)
        orient_bone_with_world_frame(f"upper_arm_{side}", u_dir, x_hint)
        orient_bone_with_world_frame(f"forearm_{side}", f_dir, x_hint)
        orient_bone_with_world_frame(f"hand_{side}", h_dir, x_hint)

    def solve_2bone_arm(side, wrist_target_world, pole_hint, h_dir, dorsal_world):
        bpy.context.view_layer.update()
        sh_w = arm.matrix_world @ arm.pose.bones[f"upper_arm_{side}"].head
        l_u = arm.pose.bones[f"upper_arm_{side}"].bone.length
        l_f = arm.pose.bones[f"forearm_{side}"].bone.length
        el_w = solve_2bone_ik_points(sh_w, wrist_target_world, l_u, l_f, pole_hint)
        pose_arm_chain(
            side,
            u_dir=(el_w - sh_w).normalized(),
            f_dir=(Vector(wrist_target_world) - el_w).normalized(),
            h_dir=h_dir,
            dorsal_world=dorsal_world,
        )
        return el_w

    def measure_min_z(parts):
        bpy.context.view_layer.update()
        depsgraph = bpy.context.evaluated_depsgraph_get()
        min_z = 1e9
        for o in parts:
            ev = o.evaluated_get(depsgraph)
            me = ev.to_mesh()
            for v in me.vertices:
                wz = (ev.matrix_world @ v.co).z
                if wz < min_z:
                    min_z = wz
            ev.to_mesh_clear()
        return min_z

    def ground_to_z(target_z=0.0, parts=()):
        mz = measure_min_z(parts)
        if mz < 1e8:
            add_bone_world_delta_translation("root", Vector((0.0, 0.0, target_z - mz)))

    def set_eyes(blink=0.0, happy=0.0, squint=0.0):
        for side in ("L", "R"):
            pb = arm.pose.bones[f"eye_{side}"]
            pb.scale = (1.0, 1.0, max(0.02, 1.0 - blink))
            if happy > 0.0:
                pb.location = (0.0, happy * 0.10, 0.0)
            elif squint > 0.0:
                pb.location = (0.0, -squint * 0.10, 0.0)
            else:
                pb.location = (0.0, 0.0, 0.0)

    def ease_in_out(t):
        t = max(0.0, min(1.0, t))
        return 0.5 - 0.5 * math.cos(math.pi * t)

    def world_bone_head(bname):
        bpy.context.view_layer.update()
        return arm.matrix_world @ arm.pose.bones[bname].head

    # =========================================================================
    # ALL 33 BIOMECHANICAL POSE FUNCTIONS (phase t in [0.0 .. 1.0], blink opt)
    # =========================================================================

    # 1. Wall Push-Up (side, straight diagonal line, hands on wall at Y=-0.40, generous visor clearance!)
    def pose_pushup_wall(s, blink=0.0):
        reset_pose()
        pitch = 15.0 + 10.0 * s  # 15 deg top -> 25 deg bottom (visor stays cleanly ~7cm off wall!)
        rad = math.radians(pitch)
        body_up = Vector((0.0, -math.sin(rad), math.cos(rad))).normalized()
        ank_anchor = Vector((0.0, 0.195, 0.125 + 0.012 * s))
        pelvis_tgt = ank_anchor + body_up * 0.360
        set_bone_world_delta_translation("pelvis", pelvis_tgt - Vector((0, 0, LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (pitch, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-pitch * 0.50, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            ank_w = hip_w - body_up * 0.340
            ank_w.x = sign * 0.108
            solve_2bone_leg(side, hip_w, ank_w, Vector((0, -1, 0)), foot_flat=False)
            ft_dir = Vector((0.0, -0.68 + 0.24 * s, -0.73 - 0.16 * s)).normalized()
            orient_bone_with_world_frame(f"foot_{side}", ft_dir, Vector((1, 0, 0)))

        ground_to_z(0.0, SHOE_OUTSOLES)
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            wrist_tgt = Vector((sign * 0.184, -0.362, 0.705))
            solve_2bone_arm(
                side, wrist_tgt,
                pole_hint=Vector((sign * 0.55, 0.68, -0.48)).normalized(),
                h_dir=Vector((0.0, -0.14, 0.990)).normalized(),
                dorsal_world=Vector((0.0, 0.990, 0.14)),
            )
        set_eyes(blink=blink, squint=0.18 * s)

    # 2. Incline Desk Push-Up (proven build_cali_mascot.py kinematics!)
    def pose_pushup_incline(s, blink=0.0):
        reset_pose()
        pitch = 38.0 + 11.0 * s
        rad = math.radians(pitch)
        body_up = Vector((0.0, -math.sin(rad), math.cos(rad))).normalized()
        ank_anchor = Vector((0.0, 0.275, 0.148))
        pelvis_tgt = ank_anchor + body_up * 0.365
        set_bone_world_delta_translation("pelvis", pelvis_tgt - Vector((0, 0, LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (pitch, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-16.0, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            ank_w = hip_w - body_up * 0.340
            ank_w.x = sign * 0.106
            solve_2bone_leg(side, hip_w, ank_w, Vector((0, -1, 0)), foot_flat=False)
            orient_bone_with_world_frame(f"foot_{side}", Vector((0.0, -0.28, -0.96)).normalized(), Vector((1, 0, 0)))

        ground_to_z(0.0, SHOE_OUTSOLES)
        desk_top_z = 0.450
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            wrist_tgt = Vector((sign * 0.205, -0.395, desk_top_z + 0.044))
            solve_2bone_arm(
                side, wrist_tgt,
                pole_hint=Vector((sign * 0.54, 0.68, 0.50)).normalized(),
                h_dir=Vector((0.0, -0.99, -0.10)).normalized(),
                dorsal_world=Vector((0.0, 0.10, 0.99)),
            )
        set_eyes(blink=blink, squint=0.25 * s)

    # 3. Standard Push-Up (full floor high plank -> 90-deg bent elbows on mat)
    def pose_pushup_standard(s, blink=0.0):
        reset_pose()
        pitch = 74.0 + 13.0 * s  # 74 deg top high plank -> 87 deg bottom (parallel to mat!)
        pelvis_z = MAT_Z + 0.240 - 0.088 * s
        pelvis_y = 0.045 - 0.015 * s
        set_bone_world_delta_translation("pelvis", Vector((0.0, pelvis_y, pelvis_z - LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (pitch, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (-1.5, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (-1.5, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-26.0 - 8.0 * s, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            l_leg = arm.pose.bones[f"thigh_{side}"].bone.length + arm.pose.bones[f"shin_{side}"].bone.length
            target_ank_z = MAT_Z + 0.146
            dz = target_ank_z - hip_w.z
            dy = math.sqrt(max(0.01, l_leg ** 2 - dz ** 2))
            leg_dir = Vector((0.0, dy, dz)).normalized()
            orient_bone_with_world_frame(f"thigh_{side}", leg_dir, Vector((1, 0, 0)))
            orient_bone_with_world_frame(f"shin_{side}", leg_dir, Vector((1, 0, 0)))
            orient_bone_with_world_frame(f"foot_{side}", Vector((0.0, -0.22, -0.975)).normalized(), Vector((1, 0, 0)))

        ground_to_z(MAT_Z, SHOE_OUTSOLES)
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            wrist_tgt = Vector((sign * 0.210, -0.225, MAT_Z + 0.046))
            solve_2bone_arm(
                side, wrist_tgt,
                pole_hint=Vector((sign * 0.56, 0.68, 0.48)).normalized(),
                h_dir=Vector((0.0, -0.995, -0.06)).normalized(),
                dorsal_world=Vector((0.0, 0.06, 0.995)),
            )
        set_eyes(blink=blink, squint=0.30 * s)

    # 4. Diamond Push-Up (close diamond hands under sternum, tight elbows to ribs!)
    def pose_pushup_diamond(s, blink=0.0):
        reset_pose()
        pitch = 74.0 + 12.0 * s
        pelvis_z = MAT_Z + 0.242 - 0.082 * s
        pelvis_y = 0.050 - 0.015 * s
        set_bone_world_delta_translation("pelvis", Vector((0.0, pelvis_y, pelvis_z - LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (pitch, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (-1.5, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (-1.5, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-26.0 - 8.0 * s, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            l_leg = arm.pose.bones[f"thigh_{side}"].bone.length + arm.pose.bones[f"shin_{side}"].bone.length
            target_ank_z = MAT_Z + 0.146
            dz = target_ank_z - hip_w.z
            dy = math.sqrt(max(0.01, l_leg ** 2 - dz ** 2))
            leg_dir = Vector((0.0, dy, dz)).normalized()
            orient_bone_with_world_frame(f"thigh_{side}", leg_dir, Vector((1, 0, 0)))
            orient_bone_with_world_frame(f"shin_{side}", leg_dir, Vector((1, 0, 0)))
            orient_bone_with_world_frame(f"foot_{side}", Vector((0.0, -0.22, -0.975)).normalized(), Vector((1, 0, 0)))

        ground_to_z(MAT_Z, SHOE_OUTSOLES)
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            # Close diamond wrists right under sternum! Hands angle inward forming a diamond!
            wrist_tgt = Vector((sign * 0.072, -0.220, MAT_Z + 0.048))
            solve_2bone_arm(
                side, wrist_tgt,
                pole_hint=Vector((sign * 0.34, 0.78, 0.52)).normalized(),
                h_dir=Vector((-sign * 0.58, -0.81, -0.04)).normalized(),
                dorsal_world=Vector((0.0, 0.06, 0.995)),
            )
        set_eyes(blink=blink, squint=0.32 * s)

    # 5. Pike Push-Up (iconic inverted-V pike, hips high ~90 deg, helmet cleanly hovering above mat!)
    def pose_pushup_pike(s, blink=0.0):
        reset_pose()
        # Hips stacked high in inverted V; helmet stays cleanly ~7cm above mat with crisp 90-deg elbows!
        pelvis_y = 0.095 - 0.040 * s
        pelvis_z = MAT_Z + 0.470 - 0.022 * s
        pitch = 118.0 + 9.0 * s
        set_bone_world_delta_translation("pelvis", Vector((0.0, pelvis_y, pelvis_z - LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (pitch, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (-3.0, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (-3.0, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-34.0, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            ank_w = Vector((sign * 0.112, 0.255, MAT_Z + 0.146))
            solve_2bone_leg(side, hip_w, ank_w, Vector((0, -1, 0)), foot_flat=False)
            orient_bone_with_world_frame(f"foot_{side}", Vector((0.0, -0.26, -0.965)).normalized(), Vector((1, 0, 0)))

        ground_to_z(MAT_Z, SHOE_OUTSOLES)
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            wrist_tgt = Vector((sign * 0.194, -0.215, MAT_Z + 0.046))
            solve_2bone_arm(
                side, wrist_tgt,
                pole_hint=Vector((sign * 0.48, 0.72, 0.50)).normalized(),
                h_dir=Vector((0.0, -0.99, -0.08)).normalized(),
                dorsal_world=Vector((0.0, 0.08, 0.995)),
            )
        set_eyes(blink=blink, squint=0.28 * s)

    # 6. Parallette Dip (bars at Z=0.56, X=±0.238, palm heels resting cleanly ON TOP of rails, zero clipping!)
    def pose_dip_parallette(s, blink=0.0):
        reset_pose()
        z_bar = 0.56
        pelvis_z = 0.635 - 0.130 * s
        pelvis_y = 0.010 + 0.015 * s
        lean = 8.0 + 10.0 * s
        set_bone_world_delta_translation("pelvis", Vector((0.0, pelvis_y, pelvis_z - LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (lean, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (1.5, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-lean * 0.75, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            knee_dir = Vector((sign * 0.04, -0.18, -0.98)).normalized()
            shin_dir = Vector((sign * -0.05, 0.92, -0.39)).normalized()
            lat = Vector((1, 0, 0))
            orient_bone_with_world_frame(f"thigh_{side}", knee_dir, lat)
            orient_bone_with_world_frame(f"shin_{side}", shin_dir, lat)
            orient_foot_relative_to_shin(side, shin_dir, lat, plantar_t=0.85)

        # Wrist sits cleanly ABOVE bar top (z_bar + 0.058), curled fingers wrap around OUTSIDE of rail!
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            wrist_tgt = Vector((sign * 0.252, -0.015, z_bar + 0.058))
            solve_2bone_arm(
                side, wrist_tgt,
                pole_hint=Vector((sign * 0.24, 0.95, 0.22)).normalized(),
                h_dir=Vector((sign * 0.12, -0.25, -0.960)).normalized(),
                dorsal_world=Vector((sign * 0.96, 0.0, 0.28)),
            )
        set_eyes(blink=blink, squint=0.26 * s)

    # 7. Standing Wall Angels (proven WallAngels_Cycle kinematics!)
    def pose_wall_angels(s, blink=0.0):
        reset_pose()
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.024, -0.022)))
        set_bone_world_rotation_delta("spine", (-1.5, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (-1.5, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (2.5, 0.0, 0.0))
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            ank_w = Vector((sign * 0.114, -0.026, LANDMARKS["ankle_z"]))
            solve_2bone_leg(side, hip_w, ank_w, Vector((0, -1, 0)), foot_flat=True, toe_out_deg=9.0)
            ua_ang = math.radians(-26.0 + 50.0 * s)  # W (-26 deg) -> tall Y (+24 deg)
            u_dir = Vector((sign * math.cos(ua_ang), 0.16, math.sin(ua_ang))).normalized()
            fa_out = math.radians(-2.0 + 18.0 * s)
            f_dir = Vector((sign * math.sin(fa_out), 0.10, math.cos(fa_out))).normalized()
            h_dir = Vector((sign * math.sin(fa_out), 0.04, math.cos(fa_out))).normalized()
            pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal_world=Vector((0.0, 1.0, 0.0)))
        ground_to_z(0.0, SHOE_OUTSOLES)
        set_eyes(blink=blink)

    # 8. Standing Scapular Retractions (reach straight forward -> dramatic elbow squeeze past back of torso!)
    def pose_scapular_retractions(s, blink=0.0):
        reset_pose()
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.0, -0.008)))
        set_bone_world_rotation_delta("spine", (-2.5 * s, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (-3.5 * s, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (4.0 * s, 0.0, 0.0))
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            ank_w = Vector((sign * 0.114, 0.012, LANDMARKS["ankle_z"]))
            solve_2bone_leg(side, hip_w, ank_w, Vector((0, -1, 0)), foot_flat=True, toe_out_deg=10.0)
            # Bold unmistakable retraction silhouette: elbows drive WAY back past torso!
            u_dir = Vector((sign * 0.06, -0.996, -0.04)).lerp(Vector((sign * 0.34, 0.88, -0.34)), s).normalized()
            f_dir = Vector((sign * -0.02, -0.999, 0.02)).lerp(Vector((sign * -0.08, -0.97, 0.22)), s).normalized()
            h_dir = Vector((0.0, -0.998, -0.05)).lerp(Vector((0.0, -0.96, 0.26)), s).normalized()
            dorsal = Vector((sign * 0.96, 0.0, 0.25)).normalized()
            pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal_world=dorsal)
        ground_to_z(0.0, SHOE_OUTSOLES)
        set_eyes(blink=blink, squint=0.14 * s)

    # 9. Prone Floor Y-T-W Raises (prone on mat, chest slightly hovering, arms sweep Y -> T -> W!)
    def pose_prone_ytw(s, blink=0.0):
        reset_pose()
        # Prone face-down on mat (pelvis rotated +88 deg around X so front faces -Z mat, head at -Y!)
        # Wait: check R_x(+88 deg): (0,0,1) -> (0, -sin(88), cos(88)) = (0, -1, 0) -> head at -Y (toward front camera!)
        # and (0,-1,0) -> (0, -cos(88), -sin(88)) = (0, 0, -1) -> visor/chest face DOWN toward mat!
        pelvis_z = MAT_Z + 0.125
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.10, pelvis_z - LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (87.0, 0.0, 0.0))
        # Subtle upper-back prone hover (keep spine/chest deltas gentle so waist stays sealed!)
        set_bone_world_rotation_delta("spine", (-5.0, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (-6.0, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-26.0, 0.0, 0.0))  # gaze forward-down over mat so eyes glow!

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            leg_dir = Vector((sign * 0.05, 0.996, -0.07)).normalized()
            orient_bone_with_world_frame(f"thigh_{side}", leg_dir, Vector((1, 0, 0)))
            orient_bone_with_world_frame(f"shin_{side}", leg_dir, Vector((1, 0, 0)))
            orient_foot_relative_to_shin(side, leg_dir, Vector((1, 0, 0)), plantar_t=0.90)

        ground_to_z(MAT_Z, [obj("Cali_Torso_Lower"), obj("Cali_Thigh_L"), obj("Cali_Thigh_R")])

        # Sweep Y (s=0) -> T (s=0.5) -> W (s=1.0), hovering cleanly off the mat (+Z lift!)
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            if s <= 0.5:
                u = s / 0.5
                # Y (45 deg overhead-forward) -> T (90 deg wide wings)
                ang_xy = math.radians(48.0 + 44.0 * u)  # from -Y toward +X
                u_dir = Vector((sign * math.sin(ang_xy), -math.cos(ang_xy), 0.30)).normalized()
                f_dir = Vector((sign * math.sin(ang_xy), -math.cos(ang_xy), 0.34)).normalized()
                h_dir = f_dir
            else:
                u = (s - 0.5) / 0.5
                # T (90 deg wings) -> W (elbows bent back beside ribs, hands forward-up!)
                u_t = Vector((sign * 0.96, 0.0, 0.28)).normalized()
                u_w = Vector((sign * 0.72, 0.62, 0.32)).normalized()
                f_t = Vector((sign * 0.95, 0.0, 0.32)).normalized()
                f_w = Vector((sign * 0.25, -0.91, 0.34)).normalized()
                u_dir = u_t.lerp(u_w, u).normalized()
                f_dir = f_t.lerp(f_w, u).normalized()
                h_dir = f_dir
            pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal_world=Vector((0.0, 0.0, 1.0)))
        set_eyes(blink=blink, squint=0.15)

    # 10. Towel Doorway Row (athletic -38 -> -23 deg lean back on heels, taut light-slate towel strap, strong elbow pull!)
    def pose_doorway_towel_row(s, blink=0.0):
        reset_pose()
        pitch = -38.0 + 15.0 * s
        rad = math.radians(pitch)
        body_up = Vector((0.0, -math.sin(rad), math.cos(rad))).normalized()
        ank_anchor = Vector((0.0, -0.22, 0.115))
        pelvis_tgt = ank_anchor + body_up * 0.365
        set_bone_world_delta_translation("pelvis", pelvis_tgt - Vector((0, 0, LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (pitch, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-pitch * 0.55, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            ank_w = hip_w - body_up * 0.340
            ank_w.x = sign * 0.110
            solve_2bone_leg(side, hip_w, ank_w, Vector((0, -1, 0)), foot_flat=False)
            orient_bone_with_world_frame(f"foot_{side}", Vector((0.0, -0.84, -0.54)).normalized(), Vector((1, 0, 0)))

        ground_to_z(0.0, SHOE_OUTSOLES)
        anchor_L = Vector((0.09, -0.49, 0.66))
        anchor_R = Vector((-0.09, -0.49, 0.66))
        hand_pts = {}
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            sh_w = world_bone_head(f"upper_arm_{side}")
            anchor = anchor_L if side == "L" else anchor_R
            to_anc = (anchor - sh_w).normalized()
            dist = 0.270 - 0.135 * s
            wrist_tgt = sh_w + to_anc * dist + Vector((sign * (-0.03 + 0.02 * s), 0.0, -0.055 * s))
            solve_2bone_arm(
                side, wrist_tgt,
                pole_hint=Vector((sign * 0.38, 0.88, -0.28)).normalized(),
                h_dir=to_anc,
                dorsal_world=Vector((sign * 0.96, 0.0, 0.25)),
            )
            hand_pts[side] = wrist_tgt + to_anc * 0.055

        update_towel_strap(anchor_L, hand_pts["L"], anchor_R, hand_pts["R"])
        set_eyes(blink=blink, squint=0.22 * s)

    # 11 & 12. Pull-Up Core Helper (Negative Pull-Up & Strict Pull-Up, compact Z_bar=1.36 frame!)
    def pose_pullup_common(pull, wide_grip=False, blink=0.0):
        reset_pose()
        z_bar = 1.36
        y_bar = -0.06
        grip_x = 0.260 if wide_grip else 0.225
        # Shoulder travels from Z=1.08 (dead hang) -> Z=1.34 (chin clearly above bar!)
        sh_z = 1.08 + 0.26 * pull
        pelvis_z = sh_z - 0.236
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.145, pelvis_z - LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (-5.0 * pull, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (-3.0 * pull, 0.0, 0.0))
        # Look slightly up toward bar during hang/lowering, level proud gaze at top!
        set_bone_world_rotation_delta("head", (-10.0 * (1.0 - pull) - 2.0 * pull, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            th_dir = Vector((sign * 0.03, -0.18, -0.98)).normalized()
            sh_dir = Vector((sign * -0.06, 0.58, -0.81)).normalized()
            lat = Vector((1, 0, 0))
            orient_bone_with_world_frame(f"thigh_{side}", th_dir, lat)
            orient_bone_with_world_frame(f"shin_{side}", sh_dir, lat)
            orient_foot_relative_to_shin(side, sh_dir, lat, plantar_t=0.80)

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            wrist_tgt = Vector((sign * grip_x, y_bar + 0.026, z_bar - 0.042))
            solve_2bone_arm(
                side, wrist_tgt,
                pole_hint=Vector((sign * 0.65, -0.45, -0.60)).normalized(),
                h_dir=Vector((0.0, -0.25, 0.968)).normalized(),
                dorsal_world=Vector((0.0, 0.96, 0.26)),
            )
        set_eyes(blink=blink, squint=0.28 * pull)

    def pose_pullup_negative(u_cyc, blink=0.0):
        # 12 frames: 0..8 slow controlled eccentric descent (pull: 1.0 -> 0.0), 9..11 smooth reset up
        if u_cyc <= 0.72:
            pull = 1.0 - ease_in_out(u_cyc / 0.72)
        else:
            pull = ease_in_out((u_cyc - 0.72) / 0.28)
        pose_pullup_common(pull, wide_grip=False, blink=blink)

    def pose_pullup_strict(s, blink=0.0):
        pose_pullup_common(s, wide_grip=True, blink=blink)

    # 13. Chair-Assisted Box Squat (exact approved kinematics)
    def pose_squat_box(s, blink=0.0):
        reset_pose()
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.174 * s, -0.164 * s)))
        lean = 24.0 * s
        set_bone_world_rotation_delta("pelvis", (lean * 0.84, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (lean * 0.10, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (lean * 0.06, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-lean * 0.90, 0.0, 0.0))
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            ank_w = Vector((sign * 0.114, 0.014, LANDMARKS["ankle_z"]))
            solve_2bone_leg(side, hip_w, ank_w, Vector((0, -1, 0)), foot_flat=True, toe_out_deg=8.0)
            u_dir = Vector((sign * 0.30, 0.02, -0.95)).normalized().lerp(Vector((sign * 0.02, -0.996, -0.04)).normalized(), s).normalized()
            f_dir = Vector((sign * 0.24, -0.14, -0.96)).normalized().lerp(Vector((sign * -0.03, -0.998, 0.02)).normalized(), s).normalized()
            h_dir = Vector((sign * 0.14, -0.17, -0.975)).normalized().lerp(Vector((0.0, -0.985, -0.16)).normalized(), s).normalized()
            dorsal = Vector((sign * 0.96, -0.24, 0.0)).lerp(Vector((sign * 0.15, 0.0, 0.99)), s).normalized()
            pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal)
        ground_to_z(0.0, SHOE_OUTSOLES)
        set_eyes(blink=blink, squint=0.16 * s)

    # 14. Full Bodyweight Squat (freestanding deeper parallel squat, NO box, wide athletic stance!)
    def pose_squat_bodyweight(s, blink=0.0):
        reset_pose()
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.160 * s, -0.205 * s)))
        lean = 26.0 * s
        set_bone_world_rotation_delta("pelvis", (lean * 0.85, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (lean * 0.09, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (lean * 0.06, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-lean * 0.92, 0.0, 0.0))
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            ank_w = Vector((sign * 0.128, 0.010, LANDMARKS["ankle_z"]))
            solve_2bone_leg(side, hip_w, ank_w, Vector((sign * 0.15, -1.0, 0.0)), foot_flat=True, toe_out_deg=14.0)
            # Counter-balance arms rising forward-upward slightly!
            u_dir = Vector((sign * 0.30, 0.02, -0.95)).normalized().lerp(Vector((sign * 0.04, -0.97, 0.24)).normalized(), s).normalized()
            f_dir = Vector((sign * 0.24, -0.14, -0.96)).normalized().lerp(Vector((sign * -0.02, -0.96, 0.28)).normalized(), s).normalized()
            h_dir = Vector((sign * 0.14, -0.17, -0.975)).normalized().lerp(Vector((0.0, -0.97, 0.20)).normalized(), s).normalized()
            dorsal = Vector((sign * 0.96, -0.24, 0.0)).lerp(Vector((sign * 0.20, 0.0, 0.98)), s).normalized()
            pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal)
        ground_to_z(0.0, SHOE_OUTSOLES)
        set_eyes(blink=blink, squint=0.20 * s)

    # 15. Split Squat (Static) — staggered stance, upright torso, hands on hips, deep 90/90 split!
    def pose_squat_split(s, blink=0.0):
        reset_pose()
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.015 * s, -0.172 * s)))
        lean = 6.0 * s
        set_bone_world_rotation_delta("pelvis", (lean, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-lean, 0.0, 0.0))

        hip_R = world_bone_head("thigh_R")
        solve_2bone_leg("R", hip_R, Vector((-0.114, -0.195, LANDMARKS["ankle_z"])), Vector((0, -1, 0)), foot_flat=True, toe_out_deg=4.0)
        hip_L = world_bone_head("thigh_L")
        solve_2bone_leg("L", hip_L, Vector((0.114, 0.240, LANDMARKS["ankle_z"] + 0.028)), Vector((0, -1, 0)), foot_flat=False)
        orient_bone_with_world_frame("foot_L", Vector((0.0, -0.24, -0.97)).normalized(), Vector((1, 0, 0)))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            wrist_tgt = world_bone_head("pelvis") + Vector((sign * 0.145, -0.04, 0.035))
            solve_2bone_arm(
                side, wrist_tgt,
                pole_hint=Vector((sign * 0.85, 0.50, 0.0)).normalized(),
                h_dir=Vector((-sign * 0.50, -0.70, -0.50)).normalized(),
                dorsal_world=Vector((sign * 0.85, -0.35, 0.35)),
            )
        ground_to_z(0.0, SHOE_R)
        set_eyes(blink=blink, squint=0.18 * s)

    # 16. Reverse Lunge (16f alternating: deep 90/90 reverse lunge with athletic reciprocal arm swing!)
    def pose_lunge_reverse(u_cyc, blink=0.0):
        reset_pose()
        if u_cyc < 0.5:
            s = math.sin(math.pi * (u_cyc / 0.5)) ** 1.15
            front_side, back_side = "R", "L"
        else:
            s = math.sin(math.pi * ((u_cyc - 0.5) / 0.5)) ** 1.15
            front_side, back_side = "L", "R"

        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.060 * s, -0.170 * s)))
        lean = 10.0 * s
        set_bone_world_rotation_delta("pelvis", (lean, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-lean * 0.85, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            if side == front_side:
                ank_w = Vector((sign * 0.114, -0.155 * s, LANDMARKS["ankle_z"]))
                solve_2bone_leg(side, hip_w, ank_w, Vector((0, -1, 0)), foot_flat=True, toe_out_deg=5.0)
            else:
                ank_w = Vector((sign * 0.114, 0.280 * s, LANDMARKS["ankle_z"] + 0.030 * s))
                solve_2bone_leg(side, hip_w, ank_w, Vector((0, -1, 0)), foot_flat=(s < 0.12))
                if s >= 0.12:
                    ft_dir = Vector((0.0, -0.69 + 0.44 * s, -0.72 - 0.25 * s)).normalized()
                    orient_bone_with_world_frame(f"foot_{side}", ft_dir, Vector((1, 0, 0)))

            is_fwd_arm = (side != front_side)
            if is_fwd_arm:
                u_dir = Vector((sign * 0.26, 0.02, -0.96)).lerp(Vector((sign * 0.14, -0.62, -0.77)), s).normalized()
                f_dir = Vector((sign * 0.20, -0.12, -0.97)).lerp(Vector((sign * -0.18, -0.92, 0.34)), s).normalized()
                h_dir = f_dir
            else:
                u_dir = Vector((sign * 0.26, 0.02, -0.96)).lerp(Vector((sign * 0.22, 0.56, -0.80)), s).normalized()
                f_dir = Vector((sign * 0.20, -0.12, -0.97)).lerp(Vector((sign * 0.14, -0.58, -0.80)), s).normalized()
                h_dir = f_dir
            pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal_world=Vector((sign * 0.95, -0.15, 0.20)))

        ground_to_z(0.0, SHOE_R if front_side == "R" else SHOE_L)
        set_eyes(blink=blink, squint=0.18 * s)

    # 17. Bulgarian Split Squat (rear sneaker instep cleanly ON TOP of Prop_BulgarianBox Z=0.24, zero clip!)
    def pose_squat_bulgarian(s, blink=0.0):
        reset_pose()
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.025 * s, -0.158 * s)))
        lean = 14.0 * s
        set_bone_world_rotation_delta("pelvis", (lean * 0.85, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (lean * 0.15, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-lean * 0.85, 0.0, 0.0))

        hip_R = world_bone_head("thigh_R")
        solve_2bone_leg("R", hip_R, Vector((-0.114, -0.215, LANDMARKS["ankle_z"])), Vector((0, -1, 0)), foot_flat=True, toe_out_deg=5.0)
        # Rear ankle sits cleanly ABOVE Z=0.24 box top (Z=0.296) with pointed instep resting ON top surface!
        hip_L = world_bone_head("thigh_L")
        ank_L = Vector((0.114, 0.262, 0.296))
        solve_2bone_leg("L", hip_L, ank_L, Vector((0, -1, -0.55)), foot_flat=False)
        orient_bone_with_world_frame("foot_L", Vector((0.0, 0.97, -0.22)).normalized(), Vector((1, 0, 0)))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            u_dir = Vector((sign * 0.26, -0.12, -0.95)).lerp(Vector((sign * 0.12, -0.72, -0.68)), s).normalized()
            f_dir = Vector((sign * 0.14, -0.30, -0.94)).lerp(Vector((-sign * 0.45, -0.82, 0.35)), s).normalized()
            h_dir = f_dir
            pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal_world=Vector((sign * 0.85, -0.30, 0.40)))

        ground_to_z(0.0, SHOE_R)
        set_eyes(blink=blink, squint=0.22 * s)

    # 18. Standing Hip Hinge (Hands on Hips, soft knees ~160 deg, flat back hinge ~52 deg!)
    def pose_hinge_standing(s, blink=0.0):
        reset_pose()
        # Hips push straight BACK (+0.155m) with only gentle -0.032m vertical drop (NOT a squat!)
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.155 * s, -0.032 * s)))
        hinge = 54.0 * s
        set_bone_world_rotation_delta("pelvis", (hinge * 0.88, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (hinge * 0.07, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (hinge * 0.05, 0.0, 0.0))
        # Neutral spine head (only slight forward look!)
        set_bone_world_rotation_delta("head", (-hinge * 0.22, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            ank_w = Vector((sign * 0.114, 0.010, LANDMARKS["ankle_z"]))
            solve_2bone_leg(side, hip_w, ank_w, Vector((0, -1, 0)), foot_flat=True, toe_out_deg=6.0)
            # Hands planted right on hip creases!
            wrist_tgt = world_bone_head("pelvis") + Vector((sign * 0.148, -0.045, 0.025))
            solve_2bone_arm(
                side, wrist_tgt,
                pole_hint=Vector((sign * 0.72, 0.55, 0.42)).normalized(),
                h_dir=Vector((-sign * 0.45, -0.78, -0.42)).normalized(),
                dorsal_world=Vector((sign * 0.75, 0.0, 0.65)),
            )
        ground_to_z(0.0, SHOE_OUTSOLES)
        set_eyes(blink=blink, squint=0.12 * s)

    # 19. Floor Glute Bridge (proven GluteBridge_Cycle kinematics!)
    def pose_glute_bridge(s, blink=0.0):
        reset_pose()
        bridge_deg = 25.0 * s
        rad_b = math.radians(bridge_deg)
        shoulder_y = 0.26
        shoulder_z = MAT_Z + 0.122
        pelvis_world = Vector((
            0.0,
            shoulder_y - 0.225 * math.cos(rad_b),
            shoulder_z + 0.225 * math.sin(rad_b),
        ))
        set_bone_world_delta_translation("pelvis", pelvis_world - Vector((0, 0, LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (-90.0 - bridge_deg, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (2.0 * s, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (3.0 * s, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (bridge_deg * 0.88 + 6.0 * s, 0.0, 0.0))
        ground_to_z(MAT_Z, BACK_PARTS)

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            ank_w = Vector((sign * 0.114, -0.205, MAT_Z + LANDMARKS["ankle_z"] - 0.002))
            solve_2bone_leg(side, hip_w, ank_w, Vector((0, 0, 1)), foot_flat=True, toe_out_deg=6.0)
            sh_w = world_bone_head(f"upper_arm_{side}")
            l_u = arm.pose.bones[f"upper_arm_{side}"].bone.length
            l_f = arm.pose.bones[f"forearm_{side}"].bone.length
            el_tgt = Vector((sign * 0.215, sh_w.y - 0.125, MAT_Z + 0.052))
            u_dir = (el_tgt - sh_w).normalized()
            el_act = sh_w + u_dir * l_u
            wr_tgt = Vector((sign * 0.205, el_act.y - l_f, MAT_Z + 0.044))
            pose_arm_chain(side, u_dir, (wr_tgt - el_act).normalized(), Vector((0.0, -0.996, -0.08)).normalized(), Vector((0, 0, 1)))
        set_eyes(blink=blink, squint=0.14 * s)

    # 20. March Glute Bridge (hips stay locked HIGH in bridge while alternating knees march up to 90 deg!)
    def pose_glute_bridge_march(u_cyc, blink=0.0):
        reset_pose()
        bridge_deg = 25.0
        rad_b = math.radians(bridge_deg)
        shoulder_y = 0.26
        shoulder_z = MAT_Z + 0.122
        pelvis_world = Vector((0.0, shoulder_y - 0.225 * math.cos(rad_b), shoulder_z + 0.225 * math.sin(rad_b)))
        set_bone_world_delta_translation("pelvis", pelvis_world - Vector((0, 0, LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (-90.0 - bridge_deg, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (2.0, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (3.0, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (bridge_deg * 0.88 + 6.0, 0.0, 0.0))
        ground_to_z(MAT_Z, BACK_PARTS)

        # First half: R (camera-side) knee marches up! Second half: L knee marches up!
        if u_cyc < 0.5:
            lift_R = math.sin(math.pi * (u_cyc / 0.5)) ** 1.1
            lift_L = 0.0
        else:
            lift_R = 0.0
            lift_L = math.sin(math.pi * ((u_cyc - 0.5) / 0.5)) ** 1.1

        for side, sign, lift in [("L", 1.0, lift_L), ("R", -1.0, lift_R)]:
            hip_w = world_bone_head(f"thigh_{side}")
            if lift < 0.02:
                ank_w = Vector((sign * 0.114, -0.205, MAT_Z + LANDMARKS["ankle_z"] - 0.002))
                solve_2bone_leg(side, hip_w, ank_w, Vector((0, 0, 1)), foot_flat=True, toe_out_deg=5.0)
            else:
                # Interpolate smoothly from planted bridge foot to 90-deg tabletop march!
                ank_planted = Vector((sign * 0.114, -0.205, MAT_Z + LANDMARKS["ankle_z"] - 0.002))
                ank_march = Vector((sign * 0.114, hip_w.y - 0.155, hip_w.z + 0.165))
                ank_cur = ank_planted.lerp(ank_march, lift)
                solve_2bone_leg(side, hip_w, ank_cur, Vector((0, 0.45 * lift, 1.0)), foot_flat=False)
                # Blend ankle smoothly toward neutral horizontal shin
                sh_vec = (ank_cur - (arm.matrix_world @ arm.pose.bones[f"shin_{side}"].head)).normalized()
                orient_foot_relative_to_shin(side, sh_vec, Vector((1, 0, 0)), plantar_t=0.25 * lift)

            # Grounded arms on mat
            sh_w = world_bone_head(f"upper_arm_{side}")
            l_u = arm.pose.bones[f"upper_arm_{side}"].bone.length
            l_f = arm.pose.bones[f"forearm_{side}"].bone.length
            el_tgt = Vector((sign * 0.215, sh_w.y - 0.125, MAT_Z + 0.052))
            u_dir = (el_tgt - sh_w).normalized()
            el_act = sh_w + u_dir * l_u
            wr_tgt = Vector((sign * 0.205, el_act.y - l_f, MAT_Z + 0.044))
            pose_arm_chain(side, u_dir, (wr_tgt - el_act).normalized(), Vector((0.0, -0.996, -0.08)).normalized(), Vector((0, 0, 1)))
        set_eyes(blink=blink, squint=0.16)

    # 21. Single-Leg Glute Bridge (L planted, R camera-side leg extended ARROW-STRAIGHT aligned with bridge!)
    def pose_glute_bridge_single_leg(s, blink=0.0):
        reset_pose()
        bridge_deg = 25.0 * s
        rad_b = math.radians(bridge_deg)
        shoulder_y = 0.26
        shoulder_z = MAT_Z + 0.122
        pelvis_world = Vector((0.0, shoulder_y - 0.225 * math.cos(rad_b), shoulder_z + 0.225 * math.sin(rad_b)))
        set_bone_world_delta_translation("pelvis", pelvis_world - Vector((0, 0, LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (-90.0 - bridge_deg, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (2.0 * s, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (3.0 * s, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (bridge_deg * 0.88 + 6.0 * s, 0.0, 0.0))
        ground_to_z(MAT_Z, BACK_PARTS)

        # Left leg planted flat driving the bridge
        hip_L = world_bone_head("thigh_L")
        solve_2bone_leg("L", hip_L, Vector((0.114, -0.205, MAT_Z + LANDMARKS["ankle_z"] - 0.002)), Vector((0, 0, 1)), foot_flat=True, toe_out_deg=5.0)

        # Right leg (camera-side!) extended ARROW-STRAIGHT diagonally up-forward matching bridge ramp!
        ext_ang = math.radians(24.0 + 18.0 * s)
        ext_dir = Vector((0.0, -math.cos(ext_ang), math.sin(ext_ang))).normalized()
        orient_bone_with_world_frame("thigh_R", ext_dir, Vector((1, 0, 0)))
        orient_bone_with_world_frame("shin_R", ext_dir, Vector((1, 0, 0)))
        orient_foot_relative_to_shin("R", ext_dir, Vector((1, 0, 0)), plantar_t=0.85)

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            sh_w = world_bone_head(f"upper_arm_{side}")
            l_u = arm.pose.bones[f"upper_arm_{side}"].bone.length
            l_f = arm.pose.bones[f"forearm_{side}"].bone.length
            el_tgt = Vector((sign * 0.215, sh_w.y - 0.125, MAT_Z + 0.052))
            u_dir = (el_tgt - sh_w).normalized()
            el_act = sh_w + u_dir * l_u
            wr_tgt = Vector((sign * 0.205, el_act.y - l_f, MAT_Z + 0.044))
            pose_arm_chain(side, u_dir, (wr_tgt - el_act).normalized(), Vector((0.0, -0.996, -0.08)).normalized(), Vector((0, 0, 1)))
        set_eyes(blink=blink, squint=0.20 * s)

    # 22. Dead Bug (Slow) — Supine flat on mat, hero=4 extends NEAR arm R overhead + FAR leg L straight (zero occlusion!)
    def pose_dead_bug(u_cyc, blink=0.0):
        reset_pose()
        pelvis_z = MAT_Z + 0.122
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.04, pelvis_z - LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (-90.0, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (8.0, 0.0, 0.0))
        ground_to_z(MAT_Z, [obj("Cali_Torso_Lower"), obj("Cali_Torso_Upper"), obj("Cali_Head")])

        # First half (0..0.5): L leg extends straight forward-low + NEAR R arm extends back overhead!
        # Second half (0.5..1.0): R leg extends straight forward-low + L arm extends back overhead!
        if u_cyc < 0.5:
            ext_L = math.sin(math.pi * (u_cyc / 0.5)) ** 1.1
            ext_R = 0.0
        else:
            ext_L = 0.0
            ext_R = math.sin(math.pi * ((u_cyc - 0.5) / 0.5)) ** 1.1

        for side, sign, leg_ext, arm_ext in [("L", 1.0, ext_L, ext_R), ("R", -1.0, ext_R, ext_L)]:
            th_dir = Vector((0.0, -0.05, 0.998)).lerp(Vector((0.0, -0.96, 0.28)), leg_ext).normalized()
            sh_dir = Vector((0.0, -0.99, 0.05)).lerp(Vector((0.0, -0.97, 0.24)), leg_ext).normalized()
            orient_bone_with_world_frame(f"thigh_{side}", th_dir, Vector((1, 0, 0)))
            orient_bone_with_world_frame(f"shin_{side}", sh_dir, Vector((1, 0, 0)))
            orient_foot_relative_to_shin(side, sh_dir, Vector((1, 0, 0)), plantar_t=0.45 * leg_ext)

            a_dir = Vector((0.0, 0.0, 1.0)).lerp(Vector((sign * 0.10, 0.92, 0.36)), arm_ext).normalized()
            dorsal = Vector((0.0, 1.0, 0.0)).lerp(Vector((0.0, 0.25, -0.96)), arm_ext).normalized()
            pose_arm_chain(side, a_dir, a_dir, a_dir, dorsal_world=dorsal)
        set_eyes(blink=blink, squint=0.14 * max(ext_R, ext_L))

    # 23. Bird-Dog Hold (isometric quadruped: NEAR arm R straight forward + FAR leg L straight back, supporting L arm STRAIGHT vertical!)
    def pose_bird_dog(breath, blink=0.0):
        reset_pose()
        # Slightly pitched up toward shoulders (78 deg) so supporting L arm is TALL & LOCKED STRAIGHT over wrist!
        pelvis_z = MAT_Z + 0.245 + 0.005 * breath
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.06, pelvis_z - LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (78.0, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (2.0 + 1.0 * breath, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (2.0 + 1.0 * breath, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-26.0, 0.0, 0.0))

        # Supporting Right leg (near side kneeling solidly on mat!)
        orient_bone_with_world_frame("thigh_R", Vector((0.0, 0.04, -0.999)).normalized(), Vector((1, 0, 0)))
        orient_bone_with_world_frame("shin_R", Vector((0.0, 0.995, -0.05)).normalized(), Vector((1, 0, 0)))
        orient_foot_relative_to_shin("R", Vector((0.0, 0.995, -0.05)).normalized(), Vector((1, 0, 0)), plantar_t=0.92)

        # Extended Left leg (far side extending ARROW-STRAIGHT back inline with torso!)
        ext_leg = Vector((0.0, 0.995, 0.09 + 0.02 * breath)).normalized()
        orient_bone_with_world_frame("thigh_L", ext_leg, Vector((1, 0, 0)))
        orient_bone_with_world_frame("shin_L", ext_leg, Vector((1, 0, 0)))
        orient_foot_relative_to_shin("L", ext_leg, Vector((1, 0, 0)), plantar_t=0.72)

        ground_to_z(MAT_Z, [obj("Cali_KneeJoint_R_Band"), obj("Cali_Shin_R")])

        # Supporting Left arm planted LOCKED STRAIGHT vertically under left shoulder onto mat!
        sh_L = world_bone_head("upper_arm_L")
        wrist_L = Vector((sh_L.x, sh_L.y - 0.015, MAT_Z + 0.044))
        solve_2bone_arm(
            "L", wrist_L,
            pole_hint=Vector((0.20, 0.96, 0.0)).normalized(),
            h_dir=Vector((0.0, -0.995, -0.06)).normalized(),
            dorsal_world=Vector((0.0, 0.06, 0.995)),
        )

        # Extended Right arm (NEAR camera-side!) reaching ARROW-STRAIGHT forward past helmet — 100% UNOBSTRUCTED!
        ext_arm = Vector((-0.06, -0.992, 0.11 + 0.02 * breath)).normalized()
        pose_arm_chain("R", ext_arm, ext_arm, ext_arm, dorsal_world=Vector((-0.85, 0.0, 0.52)))
        set_eyes(blink=blink, squint=0.22)

    # 24. Forearm Plank (proven ForearmPlank_Hold kinematics + gentle breath & eye blink!)
    def pose_forearm_plank(breath, blink=0.0):
        reset_pose()
        pelvis_world = Vector((0.0, 0.04, MAT_Z + 0.228 + 0.005 * breath))
        set_bone_world_delta_translation("pelvis", pelvis_world - Vector((0, 0, LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (83.0, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (-2.0 + 1.0 * breath, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (-2.0 + 1.0 * breath, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-24.0, 0.0, 0.0))

        for _ in range(2):
            for side, sign in [("L", 1.0), ("R", -1.0)]:
                pose_arm_chain(
                    side,
                    u_dir=Vector((sign * -0.08, -0.06, -0.995)).normalized(),
                    f_dir=Vector((sign * -0.06, -0.998, -0.01)).normalized(),
                    h_dir=Vector((sign * -0.03, -0.999, 0.0)).normalized(),
                    dorsal_world=Vector((0.0, 0.0, 1.0)),
                )
                hip_w = world_bone_head(f"thigh_{side}")
                l_leg = arm.pose.bones[f"thigh_{side}"].bone.length + arm.pose.bones[f"shin_{side}"].bone.length
                dz = (MAT_Z + 0.146) - hip_w.z
                dy = math.sqrt(max(0.01, l_leg ** 2 - dz ** 2))
                leg_dir = Vector((0.0, dy, dz)).normalized()
                orient_bone_with_world_frame(f"thigh_{side}", leg_dir, Vector((1, 0, 0)))
                orient_bone_with_world_frame(f"shin_{side}", leg_dir, Vector((1, 0, 0)))
                orient_bone_with_world_frame(f"foot_{side}", Vector((0.0, -0.22, -0.975)).normalized(), Vector((1, 0, 0)))

            min_front = measure_min_z(FOREARMS)
            if abs(min_front - MAT_Z) > 0.001:
                add_bone_world_delta_translation("root", Vector((0.0, 0.0, MAT_Z - min_front)))
        set_eyes(blink=blink, squint=0.30)

    # 25. Hollow Body Hold (supine banana dish: lower back glued to mat, shoulders & straight legs hovering!)
    def pose_hollow_body(breath, blink=0.0):
        reset_pose()
        pelvis_z = MAT_Z + 0.120
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.02, pelvis_z - LANDMARKS["pelvis_z"])))
        # Slight upward curve lifting upper torso/shoulders cleanly off mat (~150-deg dish!)
        set_bone_world_rotation_delta("pelvis", (-76.0, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (5.0 + 1.0 * breath, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (6.0 + 1.0 * breath, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (12.0, 0.0, 0.0))

        # Straight legs hovering ~22 deg above mat with pointed toes!
        leg_dir = Vector((0.0, -0.925, 0.380 + 0.015 * breath)).normalized()
        for side in ("L", "R"):
            orient_bone_with_world_frame(f"thigh_{side}", leg_dir, Vector((1, 0, 0)))
            orient_bone_with_world_frame(f"shin_{side}", leg_dir, Vector((1, 0, 0)))
            orient_foot_relative_to_shin(side, leg_dir, Vector((1, 0, 0)), plantar_t=0.90)

        # Both arms extended straight overhead past ears, hovering cleanly above mat!
        arm_dir = Vector((0.0, 0.895, 0.445 + 0.015 * breath)).normalized()
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            a_d = Vector((sign * 0.06, arm_dir.y, arm_dir.z)).normalized()
            pose_arm_chain(side, a_d, a_d, a_d, dorsal_world=Vector((0.0, 0.38, -0.92)))

        ground_to_z(MAT_Z, [obj("Cali_Torso_Lower")])
        set_eyes(blink=blink, squint=0.30)

    # 26. Side Plank (FRONT view! Tightly stacked ankles, diagonally angled grounded forearm clearly readable!)
    def pose_side_plank(breath, blink=0.0):
        reset_pose()
        roll_deg = 74.0 - 0.8 * breath
        rad = math.radians(roll_deg)
        body_up = Vector((math.sin(rad), 0.0, math.cos(rad))).normalized()
        lat_dir = Vector((math.cos(rad), 0.0, -math.sin(rad))).normalized()  # points down toward mat (+0.276, 0, -0.961)

        pelvis_z = MAT_Z + 0.255 + 0.005 * breath
        set_bone_world_delta_translation("pelvis", Vector((0.06, 0.0, pelvis_z - LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (0.0, roll_deg, 0.0))
        set_bone_world_rotation_delta("head", (0.0, -8.0, 0.0))

        # Tightly stacked ankles (top leg R adducts smoothly downward onto bottom leg L!)
        leg_base = (-body_up + Vector((0.0, 0.0, -0.04))).normalized()
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            ld = (leg_base + lat_dir * (0.20 if side == "R" else -0.02)).normalized()
            orient_bone_with_world_frame(f"thigh_{side}", ld, lat_dir)
            orient_bone_with_world_frame(f"shin_{side}", ld, lat_dir)
            orient_foot_relative_to_shin(side, ld, lat_dir, plantar_t=0.08)

        # Bottom Left arm: elbow directly under shoulder on mat, forearm angled cleanly forward-right so whole forearm reads!
        pose_arm_chain(
            "L",
            u_dir=Vector((0.04, 0.0, -0.998)).normalized(),
            f_dir=Vector((-0.56, -0.825, -0.02)).normalized(),
            h_dir=Vector((-0.56, -0.825, 0.0)).normalized(),
            dorsal_world=Vector((0.0, 0.0, 1.0)),
        )
        # Top Right arm: reaching straight UP to sky (+Z), open palm facing camera!
        pose_arm_chain(
            "R",
            u_dir=Vector((0.0, 0.0, 1.0)),
            f_dir=Vector((0.0, 0.0, 1.0)),
            h_dir=Vector((0.0, 0.0, 1.0)),
            dorsal_world=Vector((0.0, 1.0, 0.0)),
        )
        ground_to_z(MAT_Z, [obj("Cali_Forearm_L"), obj("Cali_ElbowJoint_L_Band"), obj("Cali_Shoe_Outsole_L")])
        set_eyes(blink=blink, squint=0.22)

    # 27. Parallette L-Sit (bars Z=0.25, X=±0.242, palms ON TOP of rails, hips clearly hovering above rails!)
    def pose_lsit_parallette(breath, blink=0.0):
        reset_pose()
        z_bar = 0.25
        # Wrist sits cleanly ABOVE bar (Z=0.312), locked vertical arms (0.274m) -> shoulders Z=0.586 -> pelvis Z=0.352!
        pelvis_z = 0.352 + 0.004 * breath
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.035, pelvis_z - LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (-3.0, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (2.0, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (2.0, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (2.0, 0.0, 0.0))

        leg_dir = Vector((0.0, -0.996, 0.07 + 0.015 * breath)).normalized()
        for side in ("L", "R"):
            orient_bone_with_world_frame(f"thigh_{side}", leg_dir, Vector((1, 0, 0)))
            orient_bone_with_world_frame(f"shin_{side}", leg_dir, Vector((1, 0, 0)))
            orient_foot_relative_to_shin(side, leg_dir, Vector((1, 0, 0)), plantar_t=0.90)

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            wrist_tgt = Vector((sign * 0.256, -0.005, z_bar + 0.062))
            solve_2bone_arm(
                side, wrist_tgt,
                pole_hint=Vector((sign * 0.18, 0.98, 0.0)).normalized(),
                h_dir=Vector((sign * 0.12, -0.20, -0.972)).normalized(),
                dorsal_world=Vector((sign * 0.96, 0.0, 0.26)),
            )
        set_eyes(blink=blink, squint=0.28)

    # 28. March-in-Place + Shoulder Rolls (16f soft knee march + relaxed LOW backward shoulder rolls — hands stay down!)
    def pose_march_shoulder_rolls(u_cyc, blink=0.0):
        reset_pose()
        ang = 2.0 * math.pi * u_cyc
        lift_R = max(0.0, math.sin(ang)) ** 1.1
        lift_L = max(0.0, -math.sin(ang)) ** 1.1
        bounce = 0.008 * abs(math.sin(ang))

        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.0, -0.008 + bounce)))
        set_bone_world_rotation_delta("spine", (0.0, 0.0, 3.5 * math.sin(ang)))
        set_bone_world_rotation_delta("chest", (-3.5 * math.sin(ang), 0.0, 4.5 * math.sin(ang)))
        set_bone_world_rotation_delta("head", (-2.0, 0.0, -4.0 * math.sin(ang)))

        for side, sign, lift in [("L", 1.0, lift_L), ("R", -1.0, lift_R)]:
            hip_w = world_bone_head(f"thigh_{side}")
            if lift < 0.02:
                solve_2bone_leg(side, hip_w, Vector((sign * 0.114, 0.014, LANDMARKS["ankle_z"])), Vector((0, -1, 0)), True, 9.0)
            else:
                ank_tgt = Vector((sign * 0.114, 0.014 - 0.075 * lift, LANDMARKS["ankle_z"] + 0.125 * lift))
                solve_2bone_leg(side, hip_w, ank_tgt, Vector((0, -1, 0.25)), foot_flat=False)
                sh_vec = (ank_tgt - (arm.matrix_world @ arm.pose.bones[f"shin_{side}"].head)).normalized()
                orient_foot_relative_to_shin(side, sh_vec, Vector((1, 0, 0)), plantar_t=0.45 * lift)

            # Relaxed athletic shoulder-roll circles: shoulders shrug/roll backward, elbows out-down, hands stay down at waist/ribs!
            cy = -math.cos(ang)
            cz = math.sin(ang)
            set_bone_world_delta_translation(f"shoulder_{side}", Vector((0.0, 0.018 * cy, 0.022 * cz)))
            u_dir = Vector((sign * 0.52, 0.34 * cy, -0.78 + 0.22 * cz)).normalized()
            f_dir = Vector((sign * 0.26, -0.35 + 0.22 * cy, -0.90 + 0.14 * cz)).normalized()
            h_dir = Vector((sign * 0.14, -0.38, -0.91)).normalized()
            pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal_world=Vector((sign * 0.94, -0.22, 0.15)))

        ground_to_z(0.0, SHOE_L if lift_R >= lift_L else SHOE_R)
        set_eyes(blink=blink)

    # 29. Quiet Step-Jacks (FRONT view, wide joyful step-out + graceful wide overhead V star arms!)
    def pose_quiet_step_jacks(u_cyc, blink=0.0):
        reset_pose()
        if u_cyc < 0.5:
            s = math.sin(math.pi * (u_cyc / 0.5)) ** 1.05
            step_side = "L"
            step_sign = 1.0
        else:
            s = math.sin(math.pi * ((u_cyc - 0.5) / 0.5)) ** 1.05
            step_side = "R"
            step_sign = -1.0

        set_bone_world_delta_translation("pelvis", Vector((step_sign * 0.065 * s, 0.0, -0.024 * s)))
        set_bone_world_rotation_delta("head", (-2.0 * s, -step_sign * 3.0 * s, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            x_foot = sign * 0.112 + (step_sign * 0.220 * s if side == step_side else 0.0)
            solve_2bone_leg(side, hip_w, Vector((x_foot, 0.014, LANDMARKS["ankle_z"])), Vector((0, -1, 0)), True, 14.0)

            ang_arm = math.radians(-74.0 + 136.0 * s)  # -74 deg down -> +62 deg bold wide overhead V!
            u_dir = Vector((sign * math.cos(ang_arm), -0.08, math.sin(ang_arm))).normalized()
            f_dir = Vector((sign * math.cos(ang_arm + math.radians(4.0 * s)), -0.10, math.sin(ang_arm + math.radians(4.0 * s)))).normalized()
            h_dir = f_dir
            pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal_world=Vector((0.0, 0.96, 0.24)))

        ground_to_z(0.0, SHOE_OUTSOLES)
        set_eyes(blink=blink)

    # 30. High-Knee March (SIDE view, 16f: dynamic alternating 90-deg high knee + opposite runner arm pump!)
    def pose_high_knee_march(u_cyc, blink=0.0):
        reset_pose()
        ang = 2.0 * math.pi * u_cyc
        # R (camera-side) knee peaks high at u=0.25; L knee peaks high at u=0.75!
        lift_R = max(0.0, math.sin(ang)) ** 1.05
        lift_L = max(0.0, -math.sin(ang)) ** 1.05

        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.0, -0.006)))
        set_bone_world_rotation_delta("pelvis", (3.0, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-3.0, 0.0, 0.0))

        for side, sign, lift, opp_lift in [("L", 1.0, lift_L, lift_R), ("R", -1.0, lift_R, lift_L)]:
            hip_w = world_bone_head(f"thigh_{side}")
            if lift < 0.02:
                solve_2bone_leg(side, hip_w, Vector((sign * 0.112, 0.014, LANDMARKS["ankle_z"])), Vector((0, -1, 0)), True, 6.0)
            else:
                # Drive thigh cleanly horizontal (90 deg hip flexion!) with vertical hanging shin!
                th_dir = Vector((0.0, -0.05, -0.998)).lerp(Vector((0.0, -0.985, 0.16)), lift).normalized()
                sh_dir = Vector((0.0, 0.02, -0.999)).lerp(Vector((0.0, 0.10, -0.995)), lift).normalized()
                orient_bone_with_world_frame(f"thigh_{side}", th_dir, Vector((1, 0, 0)))
                orient_bone_with_world_frame(f"shin_{side}", sh_dir, Vector((1, 0, 0)))
                orient_foot_relative_to_shin(side, sh_dir, Vector((1, 0, 0)), plantar_t=0.55 * lift)

            # Crisp 90-deg bent-elbow athletic runner arm pump (opposite arm drives forward!)
            swing = opp_lift - lift  # +1 when opposite knee is high -> drive forward!
            u_dir = Vector((sign * 0.14, -0.58 * swing, -0.82)).normalized()
            f_dir = Vector((sign * -0.06, -0.96, 0.25 + 0.35 * swing)).normalized()
            h_dir = f_dir
            pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal_world=Vector((sign * 0.96, 0.0, 0.20)))

        ground_to_z(0.0, SHOE_L if lift_R >= lift_L else SHOE_R)
        set_eyes(blink=blink, squint=0.14 * max(lift_R, lift_L))

    # 31. Squat-to-Reach (SIDE view, 10f ping-pong: deep squat reaching hands down -> tall skyward overhead reach!)
    def pose_squat_to_reach(s, blink=0.0):
        reset_pose()
        # s=0: deep squat reaching fingertips toward floor/shins; s=1: tall upright chest-open overhead reach!
        sq = 1.0 - s
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.165 * sq, -0.190 * sq)))
        lean = 26.0 * sq - 5.0 * s
        set_bone_world_rotation_delta("pelvis", (lean * 0.82, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (lean * 0.10, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (lean * 0.08, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-lean * 0.85 - 6.0 * s, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            ank_w = Vector((sign * 0.122, 0.012, LANDMARKS["ankle_z"]))
            solve_2bone_leg(side, hip_w, ank_w, Vector((0, -1, 0)), True, 10.0)
            # Arms sweep cleanly from reaching down toward shins (sq=1) -> bold energizing skyward V-reach (s=1)!
            ang_arm = math.radians(-68.0 + 144.0 * s)  # -68 deg down-forward -> +76 deg high energizing sky reach!
            u_dir = Vector((sign * (0.08 + 0.24 * s), -math.cos(ang_arm), math.sin(ang_arm))).normalized()
            f_dir = Vector((sign * (0.04 + 0.20 * s), -math.cos(ang_arm), math.sin(ang_arm))).normalized()
            h_dir = f_dir
            dorsal = Vector((sign * 0.85, 0.35, 0.30)).normalized()
            pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal_world=dorsal)

        ground_to_z(0.0, SHOE_OUTSOLES)
        set_eyes(blink=blink)

    # 32. Quiet Mountain Climbers (SIDE view, 16f: high plank locked arms, alternating knee drive to chest!)
    def pose_mountain_climbers(u_cyc, blink=0.0):
        reset_pose()
        ang = 2.0 * math.pi * u_cyc
        drive_R = max(0.0, math.sin(ang)) ** 1.1   # R (camera-side) knee drives sharply under chest at u=0.25!
        drive_L = max(0.0, -math.sin(ang)) ** 1.1  # L knee drives under chest at u=0.75!

        pelvis_z = MAT_Z + 0.246
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.045, pelvis_z - LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (74.0, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (-1.5, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (-1.5, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-24.0, 0.0, 0.0))

        for side, sign, drv in [("L", 1.0, drive_L), ("R", -1.0, drive_R)]:
            hip_w = world_bone_head(f"thigh_{side}")
            l_leg = arm.pose.bones[f"thigh_{side}"].bone.length + arm.pose.bones[f"shin_{side}"].bone.length
            dz = (MAT_Z + 0.146) - hip_w.z
            dy = math.sqrt(max(0.01, l_leg ** 2 - dz ** 2))
            ext_dir = Vector((0.0, dy, dz)).normalized()

            if drv < 0.02:
                orient_bone_with_world_frame(f"thigh_{side}", ext_dir, Vector((1, 0, 0)))
                orient_bone_with_world_frame(f"shin_{side}", ext_dir, Vector((1, 0, 0)))
                orient_bone_with_world_frame(f"foot_{side}", Vector((0.0, -0.22, -0.975)).normalized(), Vector((1, 0, 0)))
            else:
                # Knee drives forward-down under chest; shin tucks cleanly above mat!
                th_dir = ext_dir.lerp(Vector((0.0, -0.78, -0.62)).normalized(), drv).normalized()
                sh_dir = ext_dir.lerp(Vector((0.0, 0.94, -0.32)).normalized(), drv).normalized()
                orient_bone_with_world_frame(f"thigh_{side}", th_dir, Vector((1, 0, 0)))
                orient_bone_with_world_frame(f"shin_{side}", sh_dir, Vector((1, 0, 0)))
                orient_foot_relative_to_shin(side, sh_dir, Vector((1, 0, 0)), plantar_t=0.75 * drv)

        # Ground via the extended planted foot!
        ground_to_z(MAT_Z, SHOE_L if drive_R >= drive_L else SHOE_R)

        # Arms stay strong and locked straight stacked directly over wrists!
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            wrist_tgt = Vector((sign * 0.195, -0.220, MAT_Z + 0.046))
            solve_2bone_arm(
                side, wrist_tgt,
                pole_hint=Vector((sign * 0.30, 0.90, 0.30)).normalized(),
                h_dir=Vector((0.0, -0.995, -0.06)).normalized(),
                dorsal_world=Vector((0.0, 0.06, 0.995)),
            )
        set_eyes(blink=blink, squint=0.26)

    # 33. Victory Celebrate (joyful high-V cheer with plump glowing `⌒ ⌒` happy eyes!)
    def pose_victory(s, blink=0.0):
        reset_pose()
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.0, -0.018 + 0.022 * s)))
        set_bone_world_rotation_delta("pelvis", (-1.0, 0.0, -3.5 * s))
        set_bone_world_rotation_delta("spine", (-1.0, 0.0, 2.0 * s))
        set_bone_world_rotation_delta("chest", (-1.5, 0.0, 2.5 * s))
        set_bone_world_rotation_delta("head", (-5.5 * s, -5.5 * s, -3.0 * s))

        hip_L = world_bone_head("thigh_L")
        hip_R = world_bone_head("thigh_R")
        solve_2bone_leg("L", hip_L, Vector((0.122, -0.028, LANDMARKS["ankle_z"])), Vector((0, -1, 0)), True, 14.0)
        solve_2bone_leg("R", hip_R, Vector((-0.120, 0.032, LANDMARKS["ankle_z"])), Vector((0, -1, 0)), True, 14.0)

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            u_dir = Vector((sign * 0.68, -0.14, 0.68 + 0.12 * s)).normalized()
            f_dir = Vector((sign * 0.48, -0.18, 0.84 + 0.06 * s)).normalized()
            h_dir = Vector((sign * 0.38, -0.20, 0.89 + 0.04 * s)).normalized()
            pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal_world=Vector((0.0, 0.96, 0.25)))

        ground_to_z(0.0, SHOE_OUTSOLES)
        set_eyes(blink=0.0, happy=1.0, squint=0.0)

    # =========================================================================
    # COMPLETE 33-EXERCISE REGISTRY (Exact catalog order + victory_celebrate)
    # =========================================================================
    # Each clip's loop type and playback order live in demo_clips.json:
    #   "pingpong" : 10 unique frames (0..9, cosine eased s=0..1), playback 20f @ 16fps (1.25s)
    #   "cycle16"  : 16 unique frames (0..15, periodic u=i/16), playback 20f @ 16fps (1.25s) w/ peak beats
    #   "negative" : 12 unique frames (0..11, slow eccentric + reset), playback 18f @ 16fps (1.125s)
    #   "isometric": 8 unique frames (0..5 breath + 6..7 blink), playback 24f @ 16fps (1.50s)
    EXERCISES = [
        # --- PUSH (6) ---
        dict(id="pushup_wall_t1",            fn=pose_pushup_wall,              hero=9, props=("Prop_WallPushup",),       cam=(-3.05, -0.82, 0.72), tgt=(0.0, -0.14, 0.60), lens=66.0),
        dict(id="pushup_incline_t2",         fn=pose_pushup_incline,           hero=9, props=("Prop_DeskEdge",),         cam=(-2.95, -0.86, 0.68), tgt=(0.0, -0.22, 0.46), lens=64.0),
        dict(id="pushup_standard_t3",        fn=pose_pushup_standard,          hero=9, props=("Prop_DemoMat",),          cam=(-2.85, -0.78, 0.58), tgt=(0.0, 0.03, 0.24),  lens=66.0),
        dict(id="pushup_diamond_t4",         fn=pose_pushup_diamond,           hero=9, props=("Prop_DemoMat",),          cam=(-2.25, -1.75, 0.72), tgt=(0.0, -0.02, 0.24), lens=66.0),
        dict(id="pushup_pike_t4",            fn=pose_pushup_pike,              hero=9, props=("Prop_DemoMat",),          cam=(-2.85, -0.74, 0.62), tgt=(0.0, 0.02, 0.34),  lens=66.0),
        dict(id="dip_parallette_t4",         fn=pose_dip_parallette,           hero=9, props=("Prop_Parallettes_Dip",),  cam=(-2.75, -1.15, 0.78), tgt=(0.0, 0.00, 0.58),  lens=70.0),

        # --- PULL (6) ---
        dict(id="wall_angels_t1",            fn=pose_wall_angels,              hero=9, props=("Prop_WallPanel",),        cam=(-0.50, -3.95, 0.72), tgt=(0.0, 0.00, 0.60),  lens=68.0),
        dict(id="scapular_retractions_t2",   fn=pose_scapular_retractions,     hero=9, props=(),                         cam=(-2.78, -0.88, 0.72), tgt=(0.0, -0.02, 0.60), lens=74.0),
        dict(id="prone_ytw_t3",              fn=pose_prone_ytw,                hero=5, props=("Prop_DemoMat",),          cam=(-0.95, -2.65, 1.38), tgt=(0.0, 0.06, 0.16),  lens=66.0),
        dict(id="doorway_towel_row_t4",      fn=pose_doorway_towel_row,        hero=9, props=("Prop_DoorwayPost", "Prop_TowelStrap"), cam=(-3.15, -0.88, 0.68), tgt=(0.0, -0.18, 0.58), lens=64.0),
        dict(id="pullup_negative_t4",        fn=pose_pullup_negative,          hero=5, props=("Prop_PullUpBar",),        cam=(-1.30, -3.72, 0.92), tgt=(0.0, 0.00, 0.83),  lens=65.0),
        dict(id="pullup_strict_t4",          fn=pose_pullup_strict,            hero=9, props=("Prop_PullUpBar",),        cam=(-1.30, -3.72, 0.92), tgt=(0.0, 0.00, 0.83),  lens=65.0),

        # --- SQUAT (5) ---
        dict(id="squat_box_t1",              fn=pose_squat_box,                hero=9, props=("Prop_BoxSeat",),          cam=(-2.90, -0.58, 0.58), tgt=(0.0, 0.04, 0.50),  lens=78.0),
        dict(id="squat_bodyweight_t2",       fn=pose_squat_bodyweight,         hero=9, props=(),                         cam=(-2.85, -0.68, 0.58), tgt=(0.0, 0.02, 0.48),  lens=78.0),
        dict(id="squat_split_t3",            fn=pose_squat_split,              hero=9, props=(),                         cam=(-2.90, -0.72, 0.56), tgt=(0.0, 0.02, 0.48),  lens=74.0),
        dict(id="lunge_reverse_t4",          fn=pose_lunge_reverse,             hero=4, props=(),                         cam=(-2.95, -0.76, 0.58), tgt=(0.0, 0.04, 0.50),  lens=74.0),
        dict(id="squat_bulgarian_t4",        fn=pose_squat_bulgarian,          hero=9, props=("Prop_BulgarianBox",),     cam=(-3.05, -0.72, 0.58), tgt=(0.0, 0.06, 0.50),  lens=72.0),

        # --- HINGE (4) ---
        dict(id="hinge_standing_t1",         fn=pose_hinge_standing,           hero=9, props=(),                         cam=(-2.85, -0.68, 0.64), tgt=(0.0, 0.02, 0.56),  lens=76.0),
        dict(id="glute_bridge_t2",           fn=pose_glute_bridge,             hero=9, props=("Prop_DemoMat",),          cam=(-2.85, -0.78, 0.54), tgt=(0.0, 0.03, 0.22),  lens=66.0),
        dict(id="glute_bridge_march_t3",     fn=pose_glute_bridge_march,        hero=4, props=("Prop_DemoMat",),          cam=(-2.85, -0.84, 0.58), tgt=(0.0, 0.03, 0.26),  lens=66.0),
        dict(id="glute_bridge_single_leg_t4",fn=pose_glute_bridge_single_leg,  hero=9, props=("Prop_DemoMat",),          cam=(-2.90, -0.84, 0.58), tgt=(0.0, -0.02, 0.28), lens=66.0),

        # --- CORE (6) ---
        dict(id="dead_bug_t1",               fn=pose_dead_bug,                  hero=4, props=("Prop_DemoMat",),          cam=(-2.75, -1.04, 0.68), tgt=(0.0, 0.02, 0.26),  lens=66.0),
        dict(id="bird_dog_t2",               fn=pose_bird_dog,                hero=0, props=("Prop_DemoMat",),          cam=(-2.75, -1.10, 0.64), tgt=(0.0, 0.00, 0.28),  lens=66.0),
        dict(id="forearm_plank_t3",          fn=pose_forearm_plank,           hero=0, props=("Prop_DemoMat",),          cam=(-2.85, -0.76, 0.52), tgt=(0.0, 0.02, 0.20),  lens=66.0),
        dict(id="hollow_body_hold_t4",       fn=pose_hollow_body,             hero=0, props=("Prop_DemoMat",),          cam=(-2.95, -0.76, 0.54), tgt=(0.0, 0.02, 0.24),  lens=64.0),
        dict(id="side_plank_t4",             fn=pose_side_plank,              hero=0, props=("Prop_DemoMat_Wide",),     cam=(0.00, -2.95, 0.52),  tgt=(0.0, 0.00, 0.30),  lens=66.0),
        dict(id="lsit_parallette_t4",        fn=pose_lsit_parallette,         hero=0, props=("Prop_Parallettes_LSit",), cam=(-2.65, -0.98, 0.58), tgt=(0.0, -0.06, 0.38), lens=70.0),

        # --- CARDIO & MOBILITY (5) ---
        dict(id="march_shoulder_rolls_t1",   fn=pose_march_shoulder_rolls,      hero=4, props=(),                         cam=(-1.35, -3.20, 0.72), tgt=(0.0, 0.00, 0.58),  lens=74.0),
        dict(id="quiet_step_jacks_t2",       fn=pose_quiet_step_jacks,          hero=4, props=(),                         cam=(-0.25, -3.75, 0.78), tgt=(0.0, 0.00, 0.68),  lens=70.0),
        dict(id="high_knee_march_t3",        fn=pose_high_knee_march,           hero=4, props=(),                         cam=(-2.90, -0.72, 0.66), tgt=(0.0, 0.00, 0.58),  lens=74.0),
        dict(id="squat_to_reach_t3",         fn=pose_squat_to_reach,           hero=9, props=(),                         cam=(-2.80, -1.35, 0.78), tgt=(0.0, 0.00, 0.70),  lens=68.0),
        dict(id="mountain_climbers_quiet_t4",fn=pose_mountain_climbers,         hero=4, props=("Prop_DemoMat",),          cam=(-2.85, -0.78, 0.56), tgt=(0.0, 0.03, 0.24),  lens=66.0),

        # --- BONUS CELEBRATION (1) ---
        dict(id="victory_celebrate",         fn=pose_victory,                  hero=9, props=(),                         cam=(-0.55, -3.65, 0.78), tgt=(0.0, 0.00, 0.66),  lens=74.0),
    ]

    # Dynamically load optional expansion pose modules (expansion_poses_a, expansion_poses_b)
    helper_ns = SimpleNamespace(**{**globals(), **locals()})
    for mod_name in EXPANSION_MODULES:
        try:
            mod = importlib.import_module(mod_name)
        except ModuleNotFoundError as exc:
            if exc.name == mod_name:
                continue
            raise
        extra_exercises, extra_clips = mod.build_exercises(helper_ns)
        existing_ids = {e["id"] for e in EXERCISES}
        for ex in extra_exercises:
            if ex["id"] in existing_ids:
                raise ValueError(f"{mod_name}: duplicate exercise id {ex['id']!r}")
            existing_ids.add(ex["id"])
        EXERCISES.extend(extra_exercises)
        for cid, cmeta in extra_clips.items():
            if cid not in DEMO_CLIPS["clips"]:
                DEMO_CLIPS["clips"][cid] = cmeta
            elif DEMO_CLIPS["clips"][cid] != cmeta:
                raise ValueError(
                    f"{mod_name}: clip metadata for {cid!r} ({cmeta}) disagrees with demo_clips.json ({DEMO_CLIPS['clips'][cid]})"
                )

    # --- Scene, Cycles & Auto-Aligned Museum Lighting Setup ---
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.render.compositor_device = "CPU"
    scene.cycles.device = "CPU"
    scene.cycles.samples = args.samples
    scene.cycles.use_adaptive_sampling = True
    scene.cycles.adaptive_threshold = 0.028
    scene.cycles.adaptive_min_samples = 8
    scene.cycles.use_denoising = True
    scene.cycles.denoiser = "OPENIMAGEDENOISE"
    scene.cycles.denoising_input_passes = "RGB_ALBEDO_NORMAL"
    scene.cycles.max_bounces = 4
    scene.cycles.diffuse_bounces = 2
    scene.cycles.glossy_bounces = 1
    scene.cycles.transmission_bounces = 0
    scene.cycles.transparent_max_bounces = 2
    scene.render.use_persistent_data = True
    scene.render.resolution_x = RES_PX
    scene.render.resolution_y = RES_PX
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGBA"
    scene.render.film_transparent = True
    scene.view_settings.view_transform = "AgX"
    scene.view_settings.look = "AgX - Medium High Contrast"
    scene.view_settings.exposure = -0.14

    floor = bpy.data.objects["Studio_Floor"]
    floor.is_shadow_catcher = True
    floor.hide_render = False

    # Cap Subsurf render_levels at 2 (indistinguishable at 600x600, cleaner & faster!)
    for o in bpy.data.objects:
        for m in o.modifiers:
            if m.type == "SUBSURF" and m.render_levels > 2:
                m.render_levels = 2

    # Save original studio light transforms for automatic camera-aligned yaw rotation
    stage_col = bpy.data.collections["StudioStage"]
    orig_lights = {
        o.name: (o.location.copy(), o.rotation_euler.copy())
        for o in stage_col.objects if o.type == "LIGHT"
    }

    def set_light_rig_yaw(yaw_deg):
        m = Matrix.Rotation(math.radians(yaw_deg), 4, "Z")
        for lname, (oloc, orot) in orig_lights.items():
            o = bpy.data.objects[lname]
            o.location = m @ oloc
            re = orot.copy()
            re.z += math.radians(yaw_deg)
            o.rotation_euler = re

    def set_props(visible_names):
        for o in props_col.objects:
            vis = o.name in visible_names
            o.hide_viewport = not vis
            o.hide_render = not vis

    def set_camera_and_lights(loc, tgt, lens):
        cam_obj = bpy.data.objects["CaliHeroCam"]
        cam_obj.data.type = "PERSP"
        cam_obj.data.lens = lens
        cam_obj.location = Vector(loc)
        direction = (Vector(tgt) - Vector(loc)).normalized()
        cam_obj.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
        scene.camera = cam_obj
        # Auto-align 6-light gallery rig to match camera azimuth around CALI!
        cam_az = math.degrees(math.atan2(loc[0] - tgt[0], -(loc[1] - tgt[1])))
        set_light_rig_yaw(cam_az)
        bpy.context.view_layer.update()

    def build_frame_plan(ex):
        """Return (unique_params_list, playback_indices) for the clip's loop in demo_clips.json."""
        lt = DEMO_CLIPS["clips"][ex["id"]]["loop"]
        if lt == "pingpong":
            params = [(ease_in_out(i / 9.0), 0.0) for i in range(10)]
        elif lt == "negative":
            # 0..8 slow controlled eccentric lowering + 9..11 smooth reset
            params = [(i / 12.0, 0.0) for i in range(12)]
        elif lt == "isometric":
            # 0..5 calm breath + 6 half-blink + 7 full-blink
            params = [(ease_in_out(i / 5.0), 0.0) for i in range(6)] + [(0.0, 0.55), (0.0, 1.0)]
        elif lt == "cycle16":
            params = [(i / 16.0, 0.0) for i in range(16)]
        else:
            raise ValueError(f"Unknown loop type: {lt}")
        seq = DEMO_CLIPS["loops"][lt]
        assert len(params) == max(seq) + 1, f"{lt}: {len(params)} unique frames, playback uses {max(seq) + 1}"
        return params, seq

    assert {e["id"] for e in EXERCISES} == set(DEMO_CLIPS["clips"]), "EXERCISES and demo_clips.json disagree"
    # Filter selection by --ids and/or --batch (keeps all other renders 100% untouched)
    selected = list(EXERCISES)
    if args.ids:
        want = {s.strip() for s in args.ids.split(",") if s.strip()}
        selected = [e for e in selected if e["id"] in want]
        missing = want - {e["id"] for e in selected}
        if missing:
            raise SystemExit(f"Unknown --ids requested: {sorted(missing)}")
    if args.batch:
        b_idx, b_tot = [int(x) for x in args.batch.split("/")]
        selected = [e for idx, e in enumerate(selected) if (idx % b_tot) == (b_idx - 1)]

    print(f"=== CALI Demo Generator | mode={args.mode} | count={len(selected)}/{len(EXERCISES)} | samples={args.samples} ===")
    t_start = time.time()

    for ex_i, ex in enumerate(selected, start=1):
        ex_id = ex["id"]
        ex_tmp = os.path.join(TEMP_ROOT, ex_id)
        os.makedirs(ex_tmp, exist_ok=True)

        on_mat = any(p.startswith("Prop_DemoMat") for p in ex["props"])
        assert DEMO_CLIPS["clips"][ex_id]["mat"] == on_mat, f"{ex_id}: demo_clips.json mat flag disagrees with props"
        set_props(ex["props"])
        set_camera_and_lights(ex["cam"], ex["tgt"], ex["lens"])
        params, playback_seq = build_frame_plan(ex)
        hero_idx = ex["hero"]

        if args.mode == "stills":
            # Review pass only: renders the raw RGBA hero frame. Posters are written by encode_alpha_demos.swift
            # (playback frame 0), never copied into DEMOS_DIR from here.
            p_val, blink = params[hero_idx]
            raw_p = os.path.join(ex_tmp, f"raw_{hero_idx:02d}.png")
            if args.reuse_hero and os.path.exists(raw_p) and os.path.getsize(raw_p) > 2000:
                print(f"[{ex_i:02d}/{len(selected):02d}] STILL {ex_id} kept existing {raw_p}")
                continue
            ex["fn"](p_val, blink=blink)
            bpy.context.view_layer.update()
            t0 = time.time()
            scene.render.filepath = raw_p
            bpy.ops.render.render(write_still=True)
            print(f"[{ex_i:02d}/{len(selected):02d}] STILL {ex_id} -> {raw_p} ({time.time()-t0:.1f}s)")

        elif args.mode == "videos":
            # Renders the unique raw RGBA frames only; encode_alpha_demos.swift plays them in the clip's
            # demo_clips.json loop and writes the .mov + frame-0 poster.
            t_ex = time.time()
            rendered = 0
            for fi, (p_val, blink) in enumerate(params):
                raw_p = os.path.join(ex_tmp, f"raw_{fi:02d}.png")
                if args.reuse_hero and os.path.exists(raw_p) and os.path.getsize(raw_p) > 2000:
                    continue
                ex["fn"](p_val, blink=blink)
                bpy.context.view_layer.update()
                scene.render.filepath = raw_p
                bpy.ops.render.render(write_still=True)
                rendered += 1
            print(
                f"[{ex_i:02d}/{len(selected):02d}] FRAMES {ex_id} ({len(params)} unique raw RGBA, {rendered} rendered, "
                f"plays as {len(playback_seq)}f @ {FPS}fps) -> {ex_tmp} ({time.time()-t_ex:.1f}s)"
            )

    print(f"=== Batch finished in {time.time()-t_start:.1f}s ===")
    print("Nothing was written to the app's Demos folder. Encode the shipped clips + posters (once all batches finish):")
    print(f"  {encode_alpha_demos_command()}")


def parse_args():
    argv = sys.argv
    if "--" in argv:
        argv = argv[argv.index("--") + 1:]
    else:
        argv = argv[1:]
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--mode",
        choices=["stills", "videos", "contact_sheet", "optimize_posters", "studio_stills"],
        default="stills",
    )
    parser.add_argument("paths", nargs="*", help="optimize_posters: the poster PNGs to recompress")
    parser.add_argument("--ids", default="", help="Comma-separated exercise IDs to process")
    parser.add_argument("--batch", default="", help="Split workload e.g. 1/2 or 2/2")
    parser.add_argument("--samples", type=int, default=32, help="Cycles samples per frame")
    parser.add_argument(
        "--source",
        choices=["demos", "stills"],
        default="demos",
        help="contact_sheet: read shipped Demos posters or raw_rgba_demos hero stills",
    )
    parser.add_argument("--out", default="", help="contact_sheet: optional custom output PNG path")
    parser.add_argument(
        "--reuse-hero", action="store_true",
        help="Skip frames whose raw_NN.png already exists in Renders/frames/raw_rgba_demos/<id>/",
    )
    return parser.parse_args(argv)


def main():
    args = parse_args()
    if args.mode == "contact_sheet":
        build_contact_sheet(args)
    elif args.mode == "optimize_posters":
        optimize_posters(args.paths)
    elif args.mode == "studio_stills":
        export_studio_stills(args.ids)
    else:
        run_in_blender(args)


if __name__ == "__main__":
    main()
