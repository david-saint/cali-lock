#!/usr/bin/env python3
"""
expansion_poses_a.py — First 16 Procedural Blender CALI Pose Functions (32 -> 64 Expansion)

Module contract for `generate_32_exercise_demos.py`:
  Exposes `build_exercises(g)` where `g` is a `types.SimpleNamespace` providing the helper
  functions, Blender objects, and landmark constants from `run_in_blender`.
  Returns `(exercises, clips)` where:
    - `exercises`: list of 16 exercise registry dicts (`id`, `fn`, `hero`, `props`, `cam`, `tgt`, `lens`)
    - `clips`: dict mapping each of the 16 IDs to `{"loop": ..., "mat": ...}` matching `demo_clips.json`.

All 16 exercises reuse ONLY existing props from `CaliMascot.blend` and `generate_32_exercise_demos.py`.
"""

import math


def build_exercises(g):
    bpy = g.bpy
    Vector = g.Vector
    Euler = g.Euler

    arm = g.arm
    LANDMARKS = g.LANDMARKS
    MAT_Z = g.MAT_Z
    obj = g.obj

    SHOE_OUTSOLES = g.SHOE_OUTSOLES
    SHOE_L = g.SHOE_L
    SHOE_R = g.SHOE_R
    BACK_PARTS = g.BACK_PARTS

    reset_pose = g.reset_pose
    set_bone_world_delta_translation = g.set_bone_world_delta_translation
    add_bone_world_delta_translation = g.add_bone_world_delta_translation
    set_bone_world_rotation_delta = g.set_bone_world_rotation_delta
    orient_bone_with_world_frame = g.orient_bone_with_world_frame
    solve_2bone_ik_points = g.solve_2bone_ik_points
    solve_2bone_leg = g.solve_2bone_leg
    orient_foot_relative_to_shin = g.orient_foot_relative_to_shin
    pose_arm_chain = g.pose_arm_chain
    solve_2bone_arm = g.solve_2bone_arm
    measure_min_z = g.measure_min_z
    ground_to_z = g.ground_to_z
    set_eyes = g.set_eyes
    world_bone_head = g.world_bone_head

    # --- Local Helpers for 180-deg (+Y facing) Poses & Exact Wall Contact ---
    def measure_min_y(parts):
        bpy.context.view_layer.update()
        depsgraph = bpy.context.evaluated_depsgraph_get()
        min_y = 1e9
        for o in parts:
            ev = o.evaluated_get(depsgraph)
            me = ev.to_mesh()
            for v in me.vertices:
                wy = (ev.matrix_world @ v.co).y
                if wy < min_y:
                    min_y = wy
            ev.to_mesh_clear()
        return min_y

    def solve_2bone_leg_pos_y(side, hip_world, ankle_target_world, pole_world_dir, foot_flat=True, toe_out_deg=0.0):
        """2-bone leg IK when CALI's root is rotated 180 deg around Z (facing +Y, L at -X, R at +X)."""
        bpy.context.view_layer.update()
        sign = 1.0 if side == "L" else -1.0
        l_th = arm.pose.bones[f"thigh_{side}"].bone.length
        l_sh = arm.pose.bones[f"shin_{side}"].bone.length
        knee_world = solve_2bone_ik_points(hip_world, ankle_target_world, l_th, l_sh, pole_world_dir)
        rot_z = Euler((0.0, 0.0, sign * math.radians(toe_out_deg)), "XYZ").to_matrix()
        lat_dir = rot_z @ Vector((-1.0, 0.0, 0.0))
        orient_bone_with_world_frame(f"thigh_{side}", knee_world - Vector(hip_world), lat_dir)
        orient_bone_with_world_frame(f"shin_{side}", Vector(ankle_target_world) - knee_world, lat_dir)
        if foot_flat:
            rest_ft_pos_y = Vector((
                0.0,
                -(LANDMARKS["toe_y"] - LANDMARKS["ankle_y"]),
                LANDMARKS["toe_z"] - LANDMARKS["ankle_z"],
            )).normalized()
            orient_bone_with_world_frame(f"foot_{side}", rot_z @ rest_ft_pos_y, lat_dir)
            arm.pose.bones[f"toe_{side}"].rotation_euler = (0.0, 0.0, 0.0)
        return knee_world

    # =========================================================================
    # 1. tricep_wall_ext_t1 — Wall Triceps Press (side, Prop_WallPushup)
    # =========================================================================
    def pose_tricep_wall_ext(s, blink=0.0):
        reset_pose()
        # Closer stance + steeper triceps press angle with elbows folding straight DOWN close to torso!
        pitch = 15.0 + 13.0 * s  # 15 deg extended -> 28 deg bent elbows (visor keeps ~5cm wall clearance!)
        rad = math.radians(pitch)
        body_up = Vector((0.0, -math.sin(rad), math.cos(rad))).normalized()
        ank_anchor = Vector((0.0, 0.135, 0.125 + 0.012 * s))
        pelvis_tgt = ank_anchor + body_up * 0.360
        set_bone_world_delta_translation("pelvis", pelvis_tgt - Vector((0.0, 0.0, LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (pitch, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-pitch * 0.62, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            ank_w = hip_w - body_up * 0.340
            ank_w.x = sign * 0.108
            solve_2bone_leg(side, hip_w, ank_w, Vector((0.0, -1.0, 0.0)), foot_flat=False)
            ft_dir = Vector((0.0, -0.68 + 0.24 * s, -0.73 - 0.16 * s)).normalized()
            orient_bone_with_world_frame(f"foot_{side}", ft_dir, Vector((1.0, 0.0, 0.0)))

        ground_to_z(0.0, SHOE_OUTSOLES)
        # Narrower hands pressing off wall (Y=-0.40) with pole_hint straight DOWN so elbows stay tucked close to ribs!
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            wrist_tgt = Vector((sign * 0.146, -0.360, 0.720))
            solve_2bone_arm(
                side,
                wrist_tgt,
                pole_hint=Vector((sign * 0.08, 0.18, -0.98)).normalized(),
                h_dir=Vector((0.0, -0.14, 0.990)).normalized(),
                dorsal_world=Vector((0.0, 0.990, 0.14)),
            )
        set_eyes(blink=blink, squint=0.22 * s)

    # =========================================================================
    # 2. pushup_box_t1 — Quadruped Box Push-Up (side, Prop_DemoMat)
    # =========================================================================
    def pose_pushup_box(s, blink=0.0):
        reset_pose()
        # Knees stay directly under hips (tabletop); torso hinges smoothly down between planted hands!
        pelvis_z = MAT_Z + 0.246 - 0.008 * s
        pelvis_y = 0.105 - 0.010 * s
        pitch = 74.0 + 20.0 * s  # 74 deg locked-arm tabletop -> 94 deg lowered chest (~85 deg bent elbows!)
        set_bone_world_delta_translation("pelvis", Vector((0.0, pelvis_y, pelvis_z - LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (pitch, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (-1.5, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (-1.5, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-24.0 - 12.0 * s, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            th_dir = Vector((0.0, 0.05 - 0.08 * s, -0.998)).normalized()
            sh_dir = Vector((0.0, 0.996, -0.05)).normalized()
            orient_bone_with_world_frame(f"thigh_{side}", th_dir, Vector((1.0, 0.0, 0.0)))
            orient_bone_with_world_frame(f"shin_{side}", sh_dir, Vector((1.0, 0.0, 0.0)))
            orient_foot_relative_to_shin(side, sh_dir, Vector((1.0, 0.0, 0.0)), plantar_t=0.92)

        ground_to_z(MAT_Z, [obj("Cali_KneeJoint_L_Band"), obj("Cali_KneeJoint_R_Band"), obj("Cali_Shin_L"), obj("Cali_Shin_R")])
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            wrist_tgt = Vector((sign * 0.205, -0.165, MAT_Z + 0.044))
            solve_2bone_arm(
                side,
                wrist_tgt,
                pole_hint=Vector((sign * 0.52, 0.70, 0.48)).normalized(),
                h_dir=Vector((0.0, -0.995, -0.06)).normalized(),
                dorsal_world=Vector((0.0, 0.06, 0.995)),
            )
        set_eyes(blink=blink, squint=0.22 * s)

    # =========================================================================
    # 3. pushup_knee_t2 — Knee Push-Up (side, Prop_DemoMat)
    # =========================================================================
    def pose_pushup_knee(s, blink=0.0):
        reset_pose()
        # Straight shoulder-hip-knee plank line pivoting cleanly over grounded knees with lifted shins!
        pitch = 53.0 + 14.5 * s  # 53 deg locked top -> 67.5 deg deep ~80 deg elbow bend
        rad = math.radians(pitch)
        body_up = Vector((0.0, -math.sin(rad), math.cos(rad))).normalized()
        knee_anchor = Vector((0.0, 0.200, MAT_Z + 0.044))
        pelvis_tgt = knee_anchor + body_up * 0.205
        set_bone_world_delta_translation("pelvis", pelvis_tgt - Vector((0.0, 0.0, LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (pitch, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (-1.0, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (-1.0, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-20.0 - 8.0 * s, 0.0, 0.0))

        thigh_dir = (-body_up).normalized()
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            orient_bone_with_world_frame(f"thigh_{side}", thigh_dir, Vector((1.0, 0.0, 0.0)))
            sh_dir = Vector((sign * -0.05, 0.78, 0.62)).normalized()
            orient_bone_with_world_frame(f"shin_{side}", sh_dir, Vector((1.0, 0.0, 0.0)))
            orient_foot_relative_to_shin(side, sh_dir, Vector((1.0, 0.0, 0.0)), plantar_t=0.82)

        ground_to_z(MAT_Z, [obj("Cali_KneeJoint_L_Band"), obj("Cali_KneeJoint_R_Band"), obj("Cali_Shin_L"), obj("Cali_Shin_R")])
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            wrist_tgt = Vector((sign * 0.205, -0.215, MAT_Z + 0.046))
            solve_2bone_arm(
                side,
                wrist_tgt,
                pole_hint=Vector((sign * 0.54, 0.68, 0.48)).normalized(),
                h_dir=Vector((0.0, -0.995, -0.06)).normalized(),
                dorsal_world=Vector((0.0, 0.06, 0.995)),
            )
        set_eyes(blink=blink, squint=0.28 * s)

    # =========================================================================
    # 4. dip_bench_t2 — Chair Bench Dip (side, Prop_BoxSeat)
    # =========================================================================
    def pose_dip_bench(s, blink=0.0):
        reset_pose()
        # Prop_BoxSeat front edge at Y=+0.165, top Z=0.236, X in [-0.18, +0.18].
        # Shifted forward (-Y) so lower back/pelvis keeps a clean ~6cm visible gap off Prop_BoxSeat front face!
        pelvis_z = 0.270 - 0.102 * s
        pelvis_y = -0.012 - 0.012 * s
        lean = -6.0 + 4.0 * s
        set_bone_world_delta_translation("pelvis", Vector((0.0, pelvis_y, pelvis_z - LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (lean, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (1.5, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-lean * 0.80, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            ank_w = Vector((sign * 0.114, -0.275, LANDMARKS["ankle_z"]))
            solve_2bone_leg(side, hip_w, ank_w, Vector((0.0, -0.35, 0.94)).normalized(), foot_flat=True, toe_out_deg=6.0)

        # Hands planted squarely ON TOP of Prop_BoxSeat front bevel (X=±0.154 inside ±0.18), fingers curling over edge!
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            wrist_tgt = Vector((sign * 0.154, 0.168, 0.236 + 0.042))
            solve_2bone_arm(
                side,
                wrist_tgt,
                pole_hint=Vector((sign * 0.18, 0.92, 0.35)).normalized(),
                h_dir=Vector((0.0, -0.82, -0.57)).normalized(),
                dorsal_world=Vector((0.0, -0.57, 0.82)).normalized(),
            )
        set_eyes(blink=blink, squint=0.24 * s)

    # =========================================================================
    # 5. dip_bench_straight_t3 — Straight-Leg Bench Dip (side, Prop_BoxSeat)
    # =========================================================================
    def pose_dip_bench_straight(s, blink=0.0):
        reset_pose()
        pelvis_z = 0.270 - 0.104 * s
        pelvis_y = -0.012 - 0.014 * s
        lean = -6.0 + 4.0 * s
        set_bone_world_delta_translation("pelvis", Vector((0.0, pelvis_y, pelvis_z - LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (lean, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (1.5, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-lean * 0.80, 0.0, 0.0))

        # 2-pass exact heel-on-floor solver for straight extended legs while keeping hands locked on Prop_BoxSeat!
        target_ank_z = 0.092
        for _ in range(2):
            for side, sign in [("L", 1.0), ("R", -1.0)]:
                hip_w = world_bone_head(f"thigh_{side}")
                l_leg = arm.pose.bones[f"thigh_{side}"].bone.length + arm.pose.bones[f"shin_{side}"].bone.length
                dz = target_ank_z - hip_w.z
                dy = -math.sqrt(max(0.01, l_leg ** 2 - dz ** 2))
                leg_dir = Vector((sign * 0.02, dy, dz)).normalized()
                orient_bone_with_world_frame(f"thigh_{side}", leg_dir, Vector((1.0, 0.0, 0.0)))
                orient_bone_with_world_frame(f"shin_{side}", leg_dir, Vector((1.0, 0.0, 0.0)))
                orient_foot_relative_to_shin(side, leg_dir, Vector((1.0, 0.0, 0.0)), plantar_t=-0.35)
            mz = measure_min_z(SHOE_OUTSOLES)
            target_ank_z -= mz

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            wrist_tgt = Vector((sign * 0.154, 0.168, 0.236 + 0.042))
            solve_2bone_arm(
                side,
                wrist_tgt,
                pole_hint=Vector((sign * 0.18, 0.92, 0.35)).normalized(),
                h_dir=Vector((0.0, -0.82, -0.57)).normalized(),
                dorsal_world=Vector((0.0, -0.57, 0.82)).normalized(),
            )
        set_eyes(blink=blink, squint=0.28 * s)

    # =========================================================================
    # 6. standing_wy_reach_t1 — Standing Overhead W-Y Reach (front, no props)
    # =========================================================================
    def pose_standing_wy_reach(s, blink=0.0):
        reset_pose()
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.0, -0.010 + 0.008 * s)))
        set_bone_world_rotation_delta("spine", (-1.5 - 1.0 * s, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (-1.5 - 1.5 * s, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (2.0 - 2.0 * s, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            ank_w = Vector((sign * 0.118, 0.012, LANDMARKS["ankle_z"]))
            solve_2bone_leg(side, hip_w, ank_w, Vector((0.0, -1.0, 0.0)), foot_flat=True, toe_out_deg=10.0)

            # Tucked scapular W beside ribs (s=0) -> tall extended overhead Y (s=1)!
            u_w = Vector((sign * 0.72, 0.08, -0.68)).normalized()
            f_w = Vector((sign * -0.06, -0.10, 0.99)).normalized()
            u_y = Vector((sign * 0.56, -0.06, 0.83)).normalized()
            f_y = Vector((sign * 0.50, -0.08, 0.86)).normalized()
            u_dir = u_w.lerp(u_y, s).normalized()
            f_dir = f_w.lerp(f_y, s).normalized()
            pose_arm_chain(side, u_dir, f_dir, f_dir, dorsal_world=Vector((0.0, 1.0, 0.0)))

        ground_to_z(0.0, SHOE_OUTSOLES)
        set_eyes(blink=blink)

    # =========================================================================
    # 7. prone_snow_angels_t1 — Prone Floor Snow Angels (front, Prop_DemoMat)
    # =========================================================================
    def pose_prone_snow_angels(s, blink=0.0):
        reset_pose()
        pelvis_z = MAT_Z + 0.125
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.10, pelvis_z - LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (87.0, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (-5.0, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (-6.0, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-26.0, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            leg_dir = Vector((sign * 0.05, 0.996, -0.07)).normalized()
            orient_bone_with_world_frame(f"thigh_{side}", leg_dir, Vector((1.0, 0.0, 0.0)))
            orient_bone_with_world_frame(f"shin_{side}", leg_dir, Vector((1.0, 0.0, 0.0)))
            orient_foot_relative_to_shin(side, leg_dir, Vector((1.0, 0.0, 0.0)), plantar_t=0.90)

        ground_to_z(MAT_Z, [obj("Cali_Torso_Lower"), obj("Cali_Thigh_L"), obj("Cali_Thigh_R")])

        # Straight arms sweeping smoothly from hips (+Y, 152 deg) through wide T (90 deg) to overhead Y (-Y, 40 deg)!
        ang_xy = math.radians(152.0 - 112.0 * s)
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            u_dir = Vector((sign * math.sin(ang_xy), -math.cos(ang_xy), 0.28 + 0.04 * s)).normalized()
            f_dir = Vector((sign * math.sin(ang_xy), -math.cos(ang_xy), 0.32 + 0.04 * s)).normalized()
            pose_arm_chain(side, u_dir, f_dir, f_dir, dorsal_world=Vector((0.0, 0.0, 1.0)))
        set_eyes(blink=blink, squint=0.14)

    # =========================================================================
    # 8. hinged_y_raise_t2 — Bent-Over Y-Raise (side, no props)
    # =========================================================================
    def pose_hinged_y_raise(s, blink=0.0):
        reset_pose()
        # Standing ~42 deg flat-back hip hinge; straight arms hang vertical (s=0) -> overhead Y inline with torso (s=1)!
        hinge = 42.0
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.135, -0.028)))
        set_bone_world_rotation_delta("pelvis", (hinge * 0.86, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (hinge * 0.08, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (hinge * 0.06, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-hinge * 0.28, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            ank_w = Vector((sign * 0.116, 0.010, LANDMARKS["ankle_z"]))
            solve_2bone_leg(side, hip_w, ank_w, Vector((0.0, -1.0, 0.0)), foot_flat=True, toe_out_deg=8.0)

            # Rotate arm smoothly from hanging straight down (-88 deg) up to +56 deg in a wide overhead Y (clear of visor!)
            ang_sag = math.radians(-88.0 + 144.0 * s)
            lat_flare = 0.06 + 0.42 * s
            u_dir = Vector((sign * lat_flare, -math.cos(ang_sag), math.sin(ang_sag))).normalized()
            f_dir = Vector((sign * (lat_flare - 0.02), -math.cos(ang_sag), math.sin(ang_sag))).normalized()
            dorsal = Vector((sign * 0.90, 0.18 * s, 0.35 + 0.15 * s)).normalized()
            pose_arm_chain(side, u_dir, f_dir, f_dir, dorsal_world=dorsal)

        ground_to_z(0.0, SHOE_OUTSOLES)
        set_eyes(blink=blink, squint=0.14 * s)

    # =========================================================================
    # 9. prone_lat_pull_t2 — Prone Floor Lat Pull (front, Prop_DemoMat)
    # =========================================================================
    def pose_prone_lat_pull(s, blink=0.0):
        reset_pose()
        pelvis_z = MAT_Z + 0.125
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.10, pelvis_z - LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (87.0, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (-5.0 - 1.5 * s, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (-6.0 - 2.0 * s, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-26.0, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            leg_dir = Vector((sign * 0.05, 0.996, -0.07)).normalized()
            orient_bone_with_world_frame(f"thigh_{side}", leg_dir, Vector((1.0, 0.0, 0.0)))
            orient_bone_with_world_frame(f"shin_{side}", leg_dir, Vector((1.0, 0.0, 0.0)))
            orient_foot_relative_to_shin(side, leg_dir, Vector((1.0, 0.0, 0.0)), plantar_t=0.90)

        ground_to_z(MAT_Z, [obj("Cali_Torso_Lower"), obj("Cali_Thigh_L"), obj("Cali_Thigh_R")])

        # Reaching straight overhead (s=0) -> pulling elbows tightly back into W beside ribs (s=1)!
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            u_reach = Vector((sign * 0.26, -0.92, 0.28)).normalized()
            f_reach = Vector((sign * 0.22, -0.93, 0.30)).normalized()
            u_pull = Vector((sign * 0.70, 0.64, 0.30)).normalized()
            f_pull = Vector((sign * 0.18, -0.92, 0.34)).normalized()
            u_dir = u_reach.lerp(u_pull, s).normalized()
            f_dir = f_reach.lerp(f_pull, s).normalized()
            pose_arm_chain(side, u_dir, f_dir, f_dir, dorsal_world=Vector((0.0, 0.0, 1.0)))
        set_eyes(blink=blink, squint=0.18 * s)

    # =========================================================================
    # 10. doorway_row_incline_t3 — Incline Doorway Row (side, Prop_DoorwayPost only)
    # =========================================================================
    def pose_doorway_row_incline(s, blink=0.0):
        reset_pose()
        # Clear athletic incline lean-back (-26 -> -14 deg), upright vs towel row (-38 -> -23 deg), gripping post directly (NO strap)!
        pitch = -26.0 + 12.0 * s
        rad = math.radians(pitch)
        body_up = Vector((0.0, -math.sin(rad), math.cos(rad))).normalized()
        ank_anchor = Vector((0.0, -0.438, 0.115))
        pelvis_tgt = ank_anchor + body_up * 0.365
        set_bone_world_delta_translation("pelvis", pelvis_tgt - Vector((0.0, 0.0, LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (pitch, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-pitch * 0.55, 0.0, 0.0))

        # Feet straddle Prop_DoorwayPost base (X=±0.146 outside pillar ±0.09) with heels planted cleanly!
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            ank_w = hip_w - body_up * 0.340
            ank_w.x = sign * 0.146
            solve_2bone_leg(side, hip_w, ank_w, Vector((0.0, -1.0, 0.0)), foot_flat=False)
            orient_bone_with_world_frame(f"foot_{side}", Vector((0.0, -0.84, -0.54)).normalized(), Vector((1.0, 0.0, 0.0)))

        ground_to_z(0.0, SHOE_OUTSOLES)
        # Hands grip Prop_DoorwayPost directly at Y=-0.50, Z=0.66; elbows drive clearly behind ribs at s=1!
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            wrist_tgt = Vector((sign * 0.114, -0.445, 0.660))
            solve_2bone_arm(
                side,
                wrist_tgt,
                pole_hint=Vector((sign * 0.28, 0.94, -0.20)).normalized(),
                h_dir=Vector((-sign * 0.16, -0.985, 0.04)).normalized(),
                dorsal_world=Vector((sign * 0.96, 0.0, 0.25)),
            )
        set_eyes(blink=blink, squint=0.22 * s)

    # =========================================================================
    # 11. squat_sumo_t1 — Wide Sumo Squat (side 3/4 view, no props)
    # =========================================================================
    def pose_squat_sumo(s, blink=0.0):
        reset_pose()
        # Wide athletic stance (X=±0.215), 38-deg turned-out knees/toes, upright torso, comfortable T1 depth!
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.105 * s, -0.028 - 0.138 * s)))
        lean = 16.0 * s
        set_bone_world_rotation_delta("pelvis", (lean * 0.82, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (lean * 0.10, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (lean * 0.08, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-lean * 0.90, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            ank_w = Vector((sign * 0.215, 0.014, LANDMARKS["ankle_z"]))
            solve_2bone_leg(
                side,
                hip_w,
                ank_w,
                Vector((sign * 0.62, -0.78, 0.0)).normalized(),
                foot_flat=True,
                toe_out_deg=38.0,
            )

        ground_to_z(0.0, SHOE_OUTSOLES)
        chest_w = world_bone_head("chest")
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            # Athletic clasped hands at chest height (unobstructed knee/hip profile + distinct from standard squat!)
            wrist_tgt = chest_w + Vector((sign * 0.056, -0.185 - 0.020 * s, -0.055 + 0.020 * s))
            solve_2bone_arm(
                side,
                wrist_tgt,
                pole_hint=Vector((sign * 0.82, 0.30, -0.48)).normalized(),
                h_dir=Vector((-sign * 0.72, -0.68, 0.12)).normalized(),
                dorsal_world=Vector((sign * 0.45, -0.55, 0.70)).normalized(),
            )
        set_eyes(blink=blink, squint=0.14 * s)

    # =========================================================================
    # 12. squat_hold_t1 — Athletic Half-Squat Hold (side, isometric, no props)
    # =========================================================================
    def pose_squat_hold(breath, blink=0.0):
        reset_pose()
        # Freestanding ~115-122 deg athletic half-squat isometric hold with gentle breathing!
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.090, -0.074 + 0.005 * breath)))
        lean = 17.0 - 0.8 * breath
        set_bone_world_rotation_delta("pelvis", (lean * 0.84, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (lean * 0.10 + 0.8 * breath, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (lean * 0.06 + 0.8 * breath, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-lean * 0.90, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            ank_w = Vector((sign * 0.122, 0.012, LANDMARKS["ankle_z"]))
            solve_2bone_leg(side, hip_w, ank_w, Vector((sign * 0.12, -1.0, 0.0)), foot_flat=True, toe_out_deg=12.0)

            u_dir = Vector((sign * 0.04, -0.985, -0.15 + 0.02 * breath)).normalized()
            f_dir = Vector((sign * -0.02, -0.992, -0.10 + 0.02 * breath)).normalized()
            h_dir = Vector((0.0, -0.985, -0.16 + 0.02 * breath)).normalized()
            pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal_world=Vector((sign * 0.18, 0.0, 0.98)).normalized())

        ground_to_z(0.0, SHOE_OUTSOLES)
        set_eyes(blink=blink, squint=0.18)

    # =========================================================================
    # 13. wall_sit_t2 — Wall Sit (side, isometric, Prop_WallPushup, 180-deg +Y)
    # =========================================================================
    def pose_wall_sit(breath, blink=0.0):
        reset_pose()
        # Rotate CALI 180 deg so back rests flat against Prop_WallPushup (Y=-0.40) facing +Y!
        # Camera mirrors to +X side so CALI still faces RIGHT in 3/4 view with auto-aligned studio lighting.
        set_bone_world_rotation_delta("root", (0.0, 0.0, 180.0))
        pelvis_z = 0.304 + 0.003 * breath
        set_bone_world_delta_translation("pelvis", Vector((0.0, -0.255, pelvis_z - LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("spine", (0.6 * breath, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (0.6 * breath, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (0.0, 0.0, 0.0))

        # Snap back of torso & helmet flush to wall contact face Y = -0.400 (+2mm tangent clearance)
        min_y = measure_min_y(BACK_PARTS)
        if min_y < 1e8:
            add_bone_world_delta_translation("root", Vector((0.0, (-0.398) - min_y, 0.0)))

        # Solve 90-deg hips & 90-deg vertical shins directly under knees
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            ank_w = Vector((-sign * 0.114, hip_w.y + 0.174, LANDMARKS["ankle_z"]))
            solve_2bone_leg_pos_y(side, hip_w, ank_w, Vector((0.0, 1.0, 0.0)), foot_flat=True, toe_out_deg=8.0)

        ground_to_z(0.0, SHOE_OUTSOLES)

        # Hands resting cleanly on mid-thighs (elbows stay well forward of wall Y=-0.40!)
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            wrist_tgt = Vector((-sign * 0.126, hip_w.y + 0.120, hip_w.z + 0.068))
            solve_2bone_arm(
                side,
                wrist_tgt,
                pole_hint=Vector((-sign * 0.48, -0.62, -0.62)).normalized(),
                h_dir=Vector((0.0, 0.98, -0.20)).normalized(),
                dorsal_world=Vector((0.0, 0.20, 0.98)).normalized(),
            )
        set_eyes(blink=blink, squint=0.22)

    # =========================================================================
    # 14. step_up_chair_t3 — Chair Step-Up (side, Prop_BoxSeat, 180-deg +Y)
    # =========================================================================
    def pose_step_up_chair(s, blink=0.0):
        reset_pose()
        # Prop_BoxSeat is at Y in [+0.165, +0.445], top Z = 0.236, X in [-0.18, +0.18].
        # Rotate CALI 180 deg to face +Y so she steps FORWARD onto Prop_BoxSeat with zero clipping!
        # Camera mirrors to +X side: CALI faces RIGHT and her R leg (+X) is the camera-facing lead leg!
        set_bone_world_rotation_delta("root", (0.0, 0.0, 180.0))

        pelvis_y = 0.070 + 0.210 * s
        pelvis_z = 0.465 + 0.246 * s
        # Facing +Y: negative world rx leans FORWARD toward box (+Y)!
        lean = -14.0 * (1.0 - s)
        set_bone_world_delta_translation("pelvis", Vector((0.0, pelvis_y, pelvis_z - LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (lean * 0.85, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (lean * 0.15, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-lean * 0.85, 0.0, 0.0))

        # Lead leg R (near camera-facing side!) stays planted squarely ON TOP of Prop_BoxSeat (Z=0.236)!
        hip_R = world_bone_head("thigh_R")
        ank_R = Vector((0.095, 0.285, 0.236 + LANDMARKS["ankle_z"]))
        solve_2bone_leg_pos_y("R", hip_R, ank_R, Vector((0.0, 1.0, 0.0)), foot_flat=True, toe_out_deg=5.0)

        # Trailing leg L (far side) lifts UP cleanly over front box edge (Y=+0.165, Z=0.236) and steps onto box!
        hip_L = world_bone_head("thigh_L")
        y_L = -0.010 + 0.275 * (s ** 1.55)
        z_L = LANDMARKS["ankle_z"] + 0.236 * (s ** 0.72) + 0.098 * math.sin(math.pi * s)
        ank_L = Vector((-0.095, y_L, z_L))
        is_flat_L = (s < 0.05) or (s > 0.94)
        solve_2bone_leg_pos_y("L", hip_L, ank_L, Vector((0.0, 1.0, 0.20)).normalized(), foot_flat=is_flat_L, toe_out_deg=5.0)
        if not is_flat_L:
            sh_vec = (ank_L - (arm.matrix_world @ arm.pose.bones["shin_L"].head)).normalized()
            lat_L = Vector((-1.0, 0.0, 0.0))
            orient_foot_relative_to_shin("L", sh_vec, lat_L, plantar_t=0.35 * math.sin(math.pi * s))

        # Keep lead outsole flush on box top Z=0.236
        ground_to_z(0.236, SHOE_R)

        # Athletic reciprocal arm drive as CALI steps up onto the box (facing +Y: L is -X, R is +X!)
        drive = 1.0 - s
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            # Opposite arm (L) drives forward (+Y) at bottom, settles cleanly at top!
            fwd = 0.50 * drive if side == "L" else -0.35 * drive
            u_dir = Vector((-sign * 0.14, fwd, -0.90)).normalized()
            f_dir = Vector((-sign * 0.04, 0.88 + 0.08 * drive, -0.36 + 0.58 * (drive if side == "L" else 0.0))).normalized()
            pose_arm_chain(side, u_dir, f_dir, f_dir, dorsal_world=Vector((-sign * 0.95, 0.0, 0.22)).normalized())

        set_eyes(blink=blink, squint=0.18 * (1.0 - s))

    # =========================================================================
    # 15. squat_skater_t4 — Skater Squat (side, no props)
    # =========================================================================
    def pose_squat_skater(s, blink=0.0):
        reset_pose()
        # Single-leg squat on camera-facing near leg (R); rear knee (L) hovers behind heel; arms forward for balance!
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.105 * s, -0.158 * s)))
        lean = 26.0 * s
        set_bone_world_rotation_delta("pelvis", (lean * 0.84, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (lean * 0.10, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (lean * 0.06, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-lean * 0.88, 0.0, 0.0))

        # Camera-facing stance leg R planted flat on floor
        hip_R = world_bone_head("thigh_R")
        solve_2bone_leg("R", hip_R, Vector((-0.104, 0.005, LANDMARKS["ankle_z"])), Vector((0.0, -1.0, 0.0)), foot_flat=True, toe_out_deg=5.0)

        # Hovering rear leg L bent back so rear knee descends softly behind heel without touching floor!
        th_L = Vector((0.04, 0.14 + 0.28 * s, -0.99 + 0.08 * s)).normalized()
        sh_L = Vector((0.0, 0.72 + 0.22 * s, -0.69 + 1.03 * s)).normalized()
        orient_bone_with_world_frame("thigh_L", th_L, Vector((1.0, 0.0, 0.0)))
        orient_bone_with_world_frame("shin_L", sh_L, Vector((1.0, 0.0, 0.0)))
        orient_foot_relative_to_shin("L", sh_L, Vector((1.0, 0.0, 0.0)), plantar_t=0.82)

        # Counterbalance arms reaching forward as CALI lowers into the skater squat
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            u_dir = Vector((sign * 0.24, -0.10, -0.96)).normalized().lerp(Vector((sign * 0.04, -0.994, -0.06)).normalized(), s).normalized()
            f_dir = Vector((sign * 0.18, -0.22, -0.96)).normalized().lerp(Vector((sign * -0.02, -0.998, 0.02)).normalized(), s).normalized()
            h_dir = Vector((sign * 0.12, -0.24, -0.96)).normalized().lerp(Vector((0.0, -0.990, -0.10)).normalized(), s).normalized()
            dorsal = Vector((sign * 0.94, -0.24, 0.10)).lerp(Vector((sign * 0.18, 0.0, 0.98)), s).normalized()
            pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal)

        ground_to_z(0.0, SHOE_R)
        set_eyes(blink=blink, squint=0.24 * s)

    # =========================================================================
    # 16. glute_bridge_hold_t1 — Glute Bridge Hold (side, isometric, Prop_DemoMat)
    # =========================================================================
    def pose_glute_bridge_hold(breath, blink=0.0):
        reset_pose()
        bridge_deg = 25.0 + 1.2 * breath
        rad_b = math.radians(bridge_deg)
        shoulder_y = 0.26
        shoulder_z = MAT_Z + 0.122
        pelvis_world = Vector((
            0.0,
            shoulder_y - 0.225 * math.cos(rad_b),
            shoulder_z + 0.225 * math.sin(rad_b),
        ))
        set_bone_world_delta_translation("pelvis", pelvis_world - Vector((0.0, 0.0, LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (-90.0 - bridge_deg, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (2.0 + 0.6 * breath, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (3.0 + 0.6 * breath, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (bridge_deg * 0.88 + 6.0, 0.0, 0.0))
        ground_to_z(MAT_Z, BACK_PARTS)

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            ank_w = Vector((sign * 0.114, -0.205, MAT_Z + LANDMARKS["ankle_z"] - 0.002))
            solve_2bone_leg(side, hip_w, ank_w, Vector((0.0, 0.0, 1.0)), foot_flat=True, toe_out_deg=6.0)
            sh_w = world_bone_head(f"upper_arm_{side}")
            l_u = arm.pose.bones[f"upper_arm_{side}"].bone.length
            l_f = arm.pose.bones[f"forearm_{side}"].bone.length
            el_tgt = Vector((sign * 0.215, sh_w.y - 0.125, MAT_Z + 0.052))
            u_dir = (el_tgt - sh_w).normalized()
            el_act = sh_w + u_dir * l_u
            wr_tgt = Vector((sign * 0.205, el_act.y - l_f, MAT_Z + 0.044))
            pose_arm_chain(side, u_dir, (wr_tgt - el_act).normalized(), Vector((0.0, -0.996, -0.08)).normalized(), Vector((0.0, 0.0, 1.0)))
        set_eyes(blink=blink, squint=0.14)

    # =========================================================================
    # REGISTRY (16 Exercises + Matching demo_clips.json Metadata)
    # =========================================================================
    exercises = [
        # --- PUSH (5) ---
        dict(id="tricep_wall_ext_t1",     fn=pose_tricep_wall_ext,     hero=9, props=("Prop_WallPushup",),  cam=(-3.05, -0.82, 0.70), tgt=(0.0, -0.14, 0.58), lens=66.0),
        dict(id="pushup_box_t1",          fn=pose_pushup_box,          hero=9, props=("Prop_DemoMat",),     cam=(-2.80, -0.82, 0.58), tgt=(0.0, 0.02, 0.24),  lens=66.0),
        dict(id="pushup_knee_t2",         fn=pose_pushup_knee,         hero=9, props=("Prop_DemoMat",),     cam=(-2.85, -0.78, 0.58), tgt=(0.0, 0.00, 0.24),  lens=66.0),
        dict(id="dip_bench_t2",           fn=pose_dip_bench,           hero=9, props=("Prop_BoxSeat",),     cam=(-2.90, -0.78, 0.56), tgt=(0.0, -0.02, 0.36), lens=70.0),
        dict(id="dip_bench_straight_t3",  fn=pose_dip_bench_straight,  hero=9, props=("Prop_BoxSeat",),     cam=(-3.05, -0.82, 0.56), tgt=(0.0, -0.02, 0.34), lens=66.0),

        # --- PULL (5) ---
        dict(id="standing_wy_reach_t1",   fn=pose_standing_wy_reach,   hero=9, props=(),                    cam=(-0.25, -3.15, 0.70), tgt=(0.0, 0.00, 0.59),  lens=72.0),
        dict(id="prone_snow_angels_t1",   fn=pose_prone_snow_angels,   hero=9, props=("Prop_DemoMat",),     cam=(-0.92, -2.72, 1.42), tgt=(0.0, 0.04, 0.16),  lens=64.0),
        dict(id="hinged_y_raise_t2",      fn=pose_hinged_y_raise,      hero=9, props=(),                    cam=(-2.60, -1.28, 0.66), tgt=(0.0, -0.02, 0.58), lens=68.0),
        dict(id="prone_lat_pull_t2",      fn=pose_prone_lat_pull,      hero=9, props=("Prop_DemoMat",),     cam=(-0.92, -2.72, 1.42), tgt=(0.0, 0.04, 0.16),  lens=64.0),
        dict(id="doorway_row_incline_t3", fn=pose_doorway_row_incline, hero=9, props=("Prop_DoorwayPost",), cam=(-3.10, -0.92, 0.68), tgt=(0.0, -0.30, 0.58), lens=66.0),

        # --- SQUAT (5) ---
        dict(id="squat_sumo_t1",          fn=pose_squat_sumo,          hero=9, props=(),                    cam=(-2.65, -1.25, 0.60), tgt=(0.0, 0.02, 0.50),  lens=74.0),
        dict(id="squat_hold_t1",          fn=pose_squat_hold,          hero=0, props=(),                    cam=(-2.85, -0.68, 0.58), tgt=(0.0, 0.02, 0.50),  lens=76.0),
        dict(id="wall_sit_t2",            fn=pose_wall_sit,            hero=0, props=("Prop_WallPushup",),  cam=(3.05, 0.52, 0.56),   tgt=(0.0, -0.18, 0.44), lens=68.0),
        dict(id="step_up_chair_t3",       fn=pose_step_up_chair,       hero=5, props=("Prop_BoxSeat",),     cam=(3.25, 0.96, 0.76),   tgt=(0.0, 0.16, 0.68),  lens=62.0),
        dict(id="squat_skater_t4",        fn=pose_squat_skater,        hero=9, props=(),                    cam=(-2.90, -0.74, 0.56), tgt=(0.0, 0.02, 0.48),  lens=74.0),

        # --- HINGE (1) ---
        dict(id="glute_bridge_hold_t1",   fn=pose_glute_bridge_hold,   hero=0, props=("Prop_DemoMat",),     cam=(-2.85, -0.78, 0.54), tgt=(0.0, 0.03, 0.22),  lens=66.0),
    ]

    clips = {
        "tricep_wall_ext_t1":     {"loop": "pingpong",  "mat": False},
        "pushup_box_t1":          {"loop": "pingpong",  "mat": True},
        "pushup_knee_t2":         {"loop": "pingpong",  "mat": True},
        "dip_bench_t2":           {"loop": "pingpong",  "mat": False},
        "dip_bench_straight_t3":  {"loop": "pingpong",  "mat": False},
        "standing_wy_reach_t1":   {"loop": "pingpong",  "mat": False},
        "prone_snow_angels_t1":   {"loop": "pingpong",  "mat": True},
        "hinged_y_raise_t2":      {"loop": "pingpong",  "mat": False},
        "prone_lat_pull_t2":      {"loop": "pingpong",  "mat": True},
        "doorway_row_incline_t3": {"loop": "pingpong",  "mat": False},
        "squat_sumo_t1":          {"loop": "pingpong",  "mat": False},
        "squat_hold_t1":          {"loop": "isometric", "mat": False},
        "wall_sit_t2":            {"loop": "isometric", "mat": False},
        "step_up_chair_t3":       {"loop": "pingpong",  "mat": False},
        "squat_skater_t4":        {"loop": "pingpong",  "mat": False},
        "glute_bridge_hold_t1":   {"loop": "isometric", "mat": True},
    }

    return exercises, clips
