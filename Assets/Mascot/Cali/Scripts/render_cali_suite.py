#!/usr/bin/env python3
"""
render_cali_suite.py — Blender 5.3 Cycles + OIDN + AgX Rendering Suite for CALI

Renders diagnostic passes, final high-res showcase plates, 36-frame Box Squat animation frames,
and transparent-alpha Direction C composite plate from Assets/Mascot/Cali/CaliMascot.blend.

Usage:
  /Applications/Blender.app/Contents/MacOS/Blender --background \
      Assets/Mascot/Cali/CaliMascot.blend --python \
      Assets/Mascot/Cali/Scripts/render_cali_suite.py -- --mode diagnostic
"""

import argparse
import math
import os
import sys
import bpy
from mathutils import Vector

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
CALI_ROOT = os.path.dirname(SCRIPT_DIR)
RENDERS_ROOT = os.path.join(CALI_ROOT, "Renders")
DIAG_DIR = os.path.join(RENDERS_ROOT, "diagnostics")
PLATES_DIR = os.path.join(RENDERS_ROOT, "plates")
ANIM_FRAMES_DIR = os.path.join(RENDERS_ROOT, "squat_frames")
FINAL_DIR = os.path.join(RENDERS_ROOT, "final")

for d in (DIAG_DIR, PLATES_DIR, ANIM_FRAMES_DIR, FINAL_DIR):
    os.makedirs(d, exist_ok=True)


def parse_args():
    argv = sys.argv
    if "--" in argv:
        argv = argv[argv.index("--") + 1:]
    else:
        argv = []
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--mode",
        choices=["diagnostic", "final_plates", "animation", "direction_c", "all"],
        default="diagnostic",
    )
    parser.add_argument("--samples", type=int, default=0, help="Override Cycles samples")
    return parser.parse_args(argv)


def set_action(action_name, frame=1):
    arm = bpy.data.objects["CaliArmature"]
    act = bpy.data.actions[action_name]
    arm.animation_data.action = act
    if act.slots:
        arm.animation_data.action_slot = act.slots[0]
    bpy.context.scene.frame_set(frame)
    bpy.context.view_layer.update()


def set_props(visible_names=()):
    if "CaliProps" not in bpy.data.collections:
        return
    for obj in bpy.data.collections["CaliProps"].objects:
        vis = obj.name in visible_names
        obj.hide_viewport = not vis
        obj.hide_render = not vis


def set_camera(loc, target, lens=85.0, ortho=False, ortho_scale=1.6):
    cam_obj = bpy.data.objects["CaliHeroCam"]
    cam = cam_obj.data
    cam.type = "ORTHO" if ortho else "PERSP"
    cam.lens = lens
    cam.ortho_scale = ortho_scale
    cam_obj.location = Vector(loc)
    direction = (Vector(target) - Vector(loc)).normalized()
    cam_obj.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
    bpy.context.scene.camera = cam_obj
    bpy.context.view_layer.update()


def configure_render(res_x, res_y, samples, transparent=False, exposure=-0.22):
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.render.compositor_device = "CPU"
    scene.cycles.device = "CPU"
    scene.cycles.samples = samples
    scene.cycles.use_adaptive_sampling = True
    scene.cycles.adaptive_threshold = 0.015 if samples <= 80 else 0.01
    scene.cycles.use_denoising = True
    scene.cycles.denoiser = "OPENIMAGEDENOISE"
    scene.render.resolution_x = res_x
    scene.render.resolution_y = res_y
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGBA" if transparent else "RGB"
    scene.render.film_transparent = transparent
    scene.view_settings.view_transform = "AgX"
    scene.view_settings.look = "AgX - Medium High Contrast"
    scene.view_settings.exposure = exposure

    # Toggle studio floor visibility for transparent Direction C plate (shadow catcher optional!)
    floor = bpy.data.objects.get("Studio_Floor")
    if floor is not None:
        if transparent:
            floor.is_shadow_catcher = True
            floor.hide_render = False
        else:
            floor.is_shadow_catcher = False
            floor.hide_render = False


def render_to(filepath):
    bpy.context.scene.render.filepath = filepath
    bpy.ops.render.render(write_still=True)
    print(f"[RENDER] Saved {filepath}")


def set_light_rig_yaw(yaw_deg=0.0):
    """Rotate key/fill/rim studio lights cleanly around Z so back/side/macro views stay lushly lit."""
    # Store original transforms once
    stage = bpy.data.collections["StudioStage"]
    if not hasattr(set_light_rig_yaw, "_orig"):
        set_light_rig_yaw._orig = {}
        for o in stage.objects:
            if o.type == "LIGHT":
                set_light_rig_yaw._orig[o.name] = (o.location.copy(), o.rotation_euler.copy())

    rot_m = Vector((0, 0, 1))
    from mathutils import Matrix
    m = Matrix.Rotation(math.radians(yaw_deg), 4, "Z")
    for name, (orig_loc, orig_rot) in set_light_rig_yaw._orig.items():
        o = bpy.data.objects[name]
        o.location = m @ orig_loc
        # Keep light aimed toward center
        rot_e = orig_rot.copy()
        rot_e.z += math.radians(yaw_deg)
        o.rotation_euler = rot_e


def render_diagnostics(samples_override=0):
    s = samples_override or 56
    print(f"=== Rendering Pass Diagnostics ({s} samples + OIDN) ===")

    # 1. Hero 3/4 Standing (matching left CALI of mascot_03_cali_vinyl_v3!)
    set_light_rig_yaw(0.0)
    set_action("Idle_Hero", frame=1)
    set_props(())
    configure_render(960, 1150, s, transparent=False)
    set_camera(loc=(-0.72, -3.28, 0.72), target=(0.00, 0.00, 0.61), lens=85.0)
    render_to(os.path.join(DIAG_DIR, "diag_01_hero_34.png"))

    # 2. Side-3/4 92-deg Box Squat (matching right CALI of reference!)
    set_light_rig_yaw(75.0)
    set_action("BoxSquat_Cycle", frame=18)
    set_props(("Prop_BoxSeat",))
    configure_render(960, 1150, s, transparent=False)
    set_camera(loc=(2.75, -1.55, 0.66), target=(0.02, 0.04, 0.52), lens=85.0)
    render_to(os.path.join(DIAG_DIR, "diag_02_side_squat.png"))

    # 3. Macro Detail: Head, Glowing Eyes, Torso Seams & Sculpted 5-Finger Hand
    set_light_rig_yaw(0.0)
    set_action("Idle_Hero", frame=1)
    set_props(())
    configure_render(1100, 900, s, transparent=False)
    set_camera(loc=(-0.58, -1.78, 0.88), target=(0.04, -0.02, 0.80), lens=95.0)
    render_to(os.path.join(DIAG_DIR, "diag_03_closeup_head.png"))

    # 4. Macro Detail: Hand & Athletic Trainers (Laces, Tongue, Volt Bumper & Heel Wedge)
    set_light_rig_yaw(-20.0)
    set_action("Idle_Hero", frame=1)
    set_props(())
    configure_render(1100, 860, s, transparent=False)
    set_camera(loc=(-0.62, -1.42, 0.30), target=(0.04, -0.03, 0.19), lens=85.0)
    render_to(os.path.join(DIAG_DIR, "diag_04_closeup_sneakers_hand.png"))

    # 5. Back 3/4 View (verify rear seams, waist groove, knee/elbow/hip rings, heel wedges)
    set_light_rig_yaw(180.0)
    set_action("Idle_Hero", frame=1)
    set_props(())
    configure_render(860, 1080, s, transparent=False)
    set_camera(loc=(0.95, 3.15, 0.74), target=(0.00, 0.00, 0.61), lens=85.0)
    render_to(os.path.join(DIAG_DIR, "diag_05_back_view.png"))

    # 6. Victory Celebration + Curved Happy Eyes Check!
    set_light_rig_yaw(0.0)
    set_action("Victory_Celebrate", frame=18)
    set_props(())
    configure_render(900, 1080, s, transparent=False)
    set_camera(loc=(-0.52, -3.55, 0.80), target=(0.00, 0.00, 0.68), lens=85.0)
    render_to(os.path.join(DIAG_DIR, "diag_06_victory.png"))

    # 7. Quick Pose Form Checks (PushUp, WallAngels, GluteBridge, ForearmPlank)
    s_pose = max(40, s - 10)
    # Incline Push-Up
    set_light_rig_yaw(75.0)
    set_action("InclinePushUp_Cycle", frame=18)
    set_props(("Prop_DeskEdge",))
    configure_render(800, 640, s_pose)
    set_camera(loc=(2.50, -1.25, 0.72), target=(-0.02, -0.15, 0.42), lens=72.0)
    render_to(os.path.join(DIAG_DIR, "diag_07_incline_pushup.png"))

    # Wall Angels (pulled back cleanly so sneakers + grounded contact shadows never crop!)
    set_light_rig_yaw(0.0)
    set_action("WallAngels_Cycle", frame=18)
    set_props(("Prop_WallPanel",))
    configure_render(800, 640, s_pose)
    set_camera(loc=(-0.62, -4.05, 0.72), target=(0.00, 0.00, 0.58), lens=72.0)
    render_to(os.path.join(DIAG_DIR, "diag_08_wall_angels.png"))

    # Glute Bridge
    set_light_rig_yaw(70.0)
    set_action("GluteBridge_Cycle", frame=18)
    set_props(("Prop_ExerciseMat",))
    configure_render(800, 640, s_pose)
    set_camera(loc=(2.45, -0.95, 0.65), target=(0.00, 0.06, 0.24), lens=72.0)
    render_to(os.path.join(DIAG_DIR, "diag_09_glute_bridge.png"))

    # Forearm Plank
    set_light_rig_yaw(70.0)
    set_action("ForearmPlank_Hold", frame=1)
    set_props(("Prop_ExerciseMat",))
    configure_render(800, 640, s_pose)
    set_camera(loc=(2.45, -0.95, 0.56), target=(0.00, -0.02, 0.22), lens=72.0)
    render_to(os.path.join(DIAG_DIR, "diag_10_forearm_plank.png"))


def render_final_plates(samples_override=0):
    s = samples_override or 136
    print(f"=== Rendering Final Production Plates ({s} samples + OIDN) ===")

    # --- Hero Sheet Two-Pose Plates (1200x1350 each -> stitched to 2400x1350) ---
    set_light_rig_yaw(0.0)
    set_action("Idle_Hero", frame=1)
    set_props(())
    configure_render(1200, 1350, s)
    set_camera(loc=(-0.72, -3.30, 0.72), target=(0.00, 0.00, 0.59), lens=85.0)
    render_to(os.path.join(PLATES_DIR, "hero_left_standing.png"))

    set_light_rig_yaw(75.0)
    set_action("BoxSquat_Cycle", frame=18)
    set_props(())  # Clean sculptural silhouette matching reference!
    configure_render(1200, 1350, s)
    set_camera(loc=(2.75, -1.48, 0.66), target=(0.00, 0.02, 0.50), lens=85.0)
    render_to(os.path.join(PLATES_DIR, "hero_right_squat.png"))

    # --- 4-View Studio Turnaround (600x900 each -> stitched to 2400x900) ---
    set_action("Idle_Hero", frame=1)
    set_props(())
    configure_render(600, 900, s)
    turnaround_views = [
        ("turn_01_front.png", 0.0,   (0.00, -3.55, 0.66)),
        ("turn_02_34.png",    0.0,   (-1.45, -3.22, 0.66)),
        ("turn_03_side.png",  90.0,  (3.55, 0.00, 0.66)),
        ("turn_04_back.png",  180.0, (0.00, 3.55, 0.66)),
    ]
    for fname, yaw, loc in turnaround_views:
        set_light_rig_yaw(yaw)
        set_camera(loc=loc, target=(0.00, 0.00, 0.59), lens=90.0)
        render_to(os.path.join(PLATES_DIR, fname))

    # --- Close-Up Craft Diptych (960x1080 each -> stitched to 1920x1080) ---
    set_action("Idle_Hero", frame=1)
    set_props(())
    configure_render(960, 1080, s + 24)
    # Left macro: Head, eyes, neck & shoulder/waist vinyl craft
    set_light_rig_yaw(0.0)
    set_camera(loc=(-0.54, -1.72, 0.88), target=(0.03, -0.02, 0.78), lens=95.0)
    render_to(os.path.join(PLATES_DIR, "craft_left_head_seams.png"))

    # Right macro: Sculpted 5-finger hand + flagship laced volt-sole trainers
    set_light_rig_yaw(-18.0)
    set_camera(loc=(-0.62, -1.52, 0.30), target=(0.03, -0.02, 0.20), lens=85.0)
    render_to(os.path.join(PLATES_DIR, "craft_right_sneaker_hand.png"))

    # --- 6-Pattern Calisthenics Studio Grid (800x800 each -> 2400x1600 3x2 grid) ---
    configure_render(800, 800, s)
    grid_shots = [
        ("grid_01_box_squat.png",      "BoxSquat_Cycle",      18, ("Prop_BoxSeat",),    75.0, (2.65, -1.48, 0.64), (0.00, 0.04, 0.46), 78.0),
        ("grid_02_incline_pushup.png", "InclinePushUp_Cycle", 18, ("Prop_DeskEdge",),   75.0, (2.55, -1.25, 0.72), (-0.02, -0.14, 0.40), 70.0),
        ("grid_03_wall_angels.png",    "WallAngels_Cycle",    18, ("Prop_WallPanel",),  0.0,  (-0.58, -4.15, 0.72), (0.00, 0.00, 0.58), 72.0),
        ("grid_04_glute_bridge.png",   "GluteBridge_Cycle",   18, ("Prop_ExerciseMat",), 70.0, (2.45, -0.95, 0.64), (0.00, 0.05, 0.22), 70.0),
        ("grid_05_forearm_plank.png",  "ForearmPlank_Hold",   1,  ("Prop_ExerciseMat",), 70.0, (2.45, -0.95, 0.56), (0.00, -0.02, 0.20), 70.0),
        ("grid_06_victory.png",        "Victory_Celebrate",   18, (),                   0.0,  (-0.52, -3.70, 0.78), (0.00, 0.00, 0.62), 78.0),
    ]
    for fname, act_name, frm, prop_list, yaw, loc, tgt, lens in grid_shots:
        set_light_rig_yaw(yaw)
        set_action(act_name, frame=frm)
        set_props(prop_list)
        set_camera(loc=loc, target=tgt, lens=lens)
        render_to(os.path.join(PLATES_DIR, fname))


def render_box_squat_animation(samples_override=0):
    s = samples_override or 96
    print(f"=== Rendering 36-Frame Box Squat Loop (1080x1080 @ {s} samples + OIDN) ===")
    set_light_rig_yaw(75.0)
    set_props(("Prop_BoxSeat",))
    configure_render(1080, 1080, s, transparent=False)
    set_camera(loc=(2.75, -1.55, 0.70), target=(0.00, 0.04, 0.56), lens=82.0)

    arm = bpy.data.objects["CaliArmature"]
    act = bpy.data.actions["BoxSquat_Cycle"]
    arm.animation_data.action = act
    if act.slots:
        arm.animation_data.action_slot = act.slots[0]

    for f in range(1, 37):
        bpy.context.scene.frame_set(f)
        bpy.context.view_layer.update()
        out_path = os.path.join(ANIM_FRAMES_DIR, f"frame_{f:03d}.png")
        render_to(out_path)


def render_direction_c_plate(samples_override=0):
    s = samples_override or 144
    print(f"=== Rendering Transparent-Alpha 92-deg Box Squat Plate for Direction C ({s} samples) ===")
    # In Direction C (preview_c.png), CALI faces RIGHT (camera on -X looking +X, slight 12-deg 3/4 charm!)
    set_light_rig_yaw(-82.0)
    set_action("BoxSquat_Cycle", frame=18)
    set_props(("Prop_BoxSeat",))
    configure_render(1400, 1400, s, transparent=True, exposure=-0.12)
    set_camera(loc=(-2.95, -0.52, 0.56), target=(0.00, 0.02, 0.48), lens=88.0)

    # Also compute exact 2D projected screen coordinates of Hip, Knee, Ankle, Shoulder, Elbow, Wrist, Head!
    # So our Direction C compositor places the geometric volt-lime 92-degree protractor with 100% anatomical precision!
    from bpy_extras.object_utils import world_to_camera_view
    scene = bpy.context.scene
    cam = bpy.data.objects["CaliHeroCam"]
    arm = bpy.data.objects["CaliArmature"]
    pts_2d = {}
    for bname in ("head", "upper_arm_R", "forearm_R", "hand_R", "thigh_R", "shin_R", "foot_R", "toe_R"):
        pb = arm.pose.bones[bname]
        w_pos = arm.matrix_world @ pb.head
        co_ndc = world_to_camera_view(scene, cam, w_pos)
        # Convert to pixel coords (x right, y down)
        pts_2d[bname] = [round(co_ndc.x * 1400, 2), round((1.0 - co_ndc.y) * 1400, 2)]

    import json
    with open(os.path.join(PLATES_DIR, "direction_c_joints.json"), "w") as jf:
        json.dump(pts_2d, jf, indent=2)
    print(f"[DIRECTION C] Joint projections saved: {pts_2d}")

    render_to(os.path.join(PLATES_DIR, "direction_c_cali_alpha.png"))


def main():
    args = parse_args()
    if args.mode in ("diagnostic",):
        render_diagnostics(args.samples)
    elif args.mode == "final_plates":
        render_final_plates(args.samples)
    elif args.mode == "animation":
        render_box_squat_animation(args.samples)
    elif args.mode == "direction_c":
        render_direction_c_plate(args.samples)
    elif args.mode == "all":
        render_final_plates(args.samples)
        render_box_squat_animation(args.samples)
        render_direction_c_plate(args.samples)


if __name__ == "__main__":
    main()
