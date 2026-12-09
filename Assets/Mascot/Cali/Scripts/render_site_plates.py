#!/usr/bin/env python3
"""
render_site_plates.py - transparent CALI plates for the GitHub Pages landing site (site/).

Renders CALI with the Studio Black light rig on a transparent film. The studio floor is a shadow
catcher, so each PNG carries CALI's contact shadow in its alpha and sits on any dark set.

Usage:
  /Applications/Blender.app/Contents/MacOS/Blender --background \
      Assets/Mascot/Cali/CaliMascot.blend --python \
      Assets/Mascot/Cali/Scripts/render_site_plates.py -- --out <dir> [--only s1,s3] [--samples 128] [--scale 1.0]
"""

import argparse
import math
import os
import sys

import bpy
from mathutils import Matrix, Vector

# name: (action, frame, props, light yaw, camera loc, camera target, lens, res_x, res_y)
SHOTS = {
    # Cover: front three-quarter hero stance, matching the README hero sheet.
    "s1_stand_front": ("Idle_Hero", 1, (), 0.0, (-0.72, -3.30, 0.70), (0.00, 0.00, 0.60), 85.0, 1700, 2200),
    # The lock: over-the-shoulder, CALI faces away from camera toward a glowing display.
    "s2_stand_back": ("Idle_Hero", 1, (), 165.0, (1.25, 3.05, 0.78), (0.00, 0.00, 0.60), 85.0, 1500, 1950),
    # Move: side three-quarter chair-assisted box squat at 92 degrees, facing camera-left.
    "s3_box_squat": ("BoxSquat_Cycle", 18, ("Prop_BoxSeat",), 75.0, (2.75, -1.48, 0.66), (0.00, 0.02, 0.50), 85.0, 2000, 2000),
    # Verify: low floor-level forearm plank on the exercise mat.
    "s4_plank": ("ForearmPlank_Hold", 1, ("Prop_ExerciseMat",), 70.0, (2.45, -0.95, 0.46), (0.05, -0.02, 0.18), 40.0, 2800, 1500),
    # Progress: incline push-up on a black bench.
    "s5_incline_pushup": ("InclinePushUp_Cycle", 18, ("Prop_DeskEdge",), 75.0, (2.55, -1.25, 0.72), (-0.10, -0.14, 0.42), 46.0, 2400, 1800),
    # Finale: victory with happy eyes.
    "s6_victory": ("Victory_Celebrate", 18, (), 0.0, (-0.52, -3.70, 0.78), (0.00, 0.00, 0.64), 78.0, 1700, 2200),
}


def parse_args():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    p = argparse.ArgumentParser()
    p.add_argument("--out", required=True)
    p.add_argument("--only", default="")
    p.add_argument("--samples", type=int, default=128)
    p.add_argument("--scale", type=float, default=1.0)
    return p.parse_args(argv)


def use_metal_gpu():
    prefs = bpy.context.preferences.addons["cycles"].preferences
    try:
        prefs.compute_device_type = "METAL"
        prefs.get_devices()
        for d in prefs.devices:
            d.use = True
        bpy.context.scene.cycles.device = "GPU"
        print("[RENDER] Metal GPU:", [d.name for d in prefs.devices if d.use])
    except Exception as exc:  # noqa: BLE001
        print("[RENDER] Metal unavailable, using CPU:", exc)
        bpy.context.scene.cycles.device = "CPU"


def set_action(name, frame):
    arm = bpy.data.objects["CaliArmature"]
    act = bpy.data.actions[name]
    arm.animation_data.action = act
    if act.slots:
        arm.animation_data.action_slot = act.slots[0]
    bpy.context.scene.frame_set(frame)
    bpy.context.view_layer.update()


def set_props(visible):
    for obj in bpy.data.collections["CaliProps"].objects:
        on = obj.name in visible
        obj.hide_viewport = not on
        obj.hide_render = not on


_ORIG = {}


def set_light_yaw(yaw_deg):
    stage = bpy.data.collections["StudioStage"]
    if not _ORIG:
        for o in stage.objects:
            if o.type == "LIGHT":
                _ORIG[o.name] = (o.location.copy(), o.rotation_euler.copy())
    m = Matrix.Rotation(math.radians(yaw_deg), 4, "Z")
    for name, (loc, rot) in _ORIG.items():
        o = bpy.data.objects[name]
        o.location = m @ loc
        r = rot.copy()
        r.z += math.radians(yaw_deg)
        o.rotation_euler = r


def set_camera(loc, target, lens):
    cam_obj = bpy.data.objects["CaliHeroCam"]
    cam_obj.data.type = "PERSP"
    cam_obj.data.lens = lens
    cam_obj.location = Vector(loc)
    cam_obj.rotation_euler = (Vector(target) - Vector(loc)).normalized().to_track_quat("-Z", "Y").to_euler()
    bpy.context.scene.camera = cam_obj
    bpy.context.view_layer.update()


def configure(res_x, res_y, samples):
    s = bpy.context.scene
    s.render.engine = "CYCLES"
    s.cycles.samples = samples
    s.cycles.use_adaptive_sampling = True
    s.cycles.adaptive_threshold = 0.01
    s.cycles.use_denoising = True
    s.cycles.denoiser = "OPENIMAGEDENOISE"
    s.render.resolution_x = res_x
    s.render.resolution_y = res_y
    s.render.resolution_percentage = 100
    s.render.image_settings.file_format = "PNG"
    s.render.image_settings.color_mode = "RGBA"
    s.render.image_settings.color_depth = "8"
    s.render.film_transparent = True
    s.view_settings.view_transform = "AgX"
    s.view_settings.look = "AgX - Medium High Contrast"
    s.view_settings.exposure = -0.12
    floor = bpy.data.objects.get("Studio_Floor")
    if floor is not None:
        floor.is_shadow_catcher = True
        floor.hide_render = False


def main():
    args = parse_args()
    os.makedirs(args.out, exist_ok=True)
    only = {x.strip() for x in args.only.split(",") if x.strip()}
    use_metal_gpu()
    for name, (action, frame, props, yaw, loc, target, lens, rx, ry) in SHOTS.items():
        if only and not any(name.startswith(o) for o in only):
            continue
        set_light_yaw(yaw)
        set_action(action, frame)
        set_props(props)
        configure(int(rx * args.scale), int(ry * args.scale), args.samples)
        set_camera(loc, target, lens)
        path = os.path.join(args.out, f"{name}.png")
        bpy.context.scene.render.filepath = path
        bpy.ops.render.render(write_still=True)
        print(f"[RENDER] Saved {path}")


if __name__ == "__main__":
    main()
