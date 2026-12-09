#!/usr/bin/env python3
"""
expansion_poses_b.py — Second 16 Procedural Blender Mascot Pose Functions (Exercises 17–32 of 32 -> 64 Expansion)

Loaded dynamically by `generate_32_exercise_demos.py` via `build_exercises(g)`.
Zero new prop geometry: reuses existing props from `CaliMascot.blend` and `generate_32_exercise_demos.py`.
Must remain importable in pure Python (outside Blender) when `generate_32_exercise_demos.py` inspects metadata.
"""

import math


def build_exercises(g):
    """Build the 16 expansion exercise specs and matching demo_clips metadata using helpers from `g`."""
    LANDMARKS = g.LANDMARKS
    MAT_Z = g.MAT_Z
    arm = g.arm
    obj = g.obj
    Vector = g.Vector
    SHOE_OUTSOLES = g.SHOE_OUTSOLES
    SHOE_L = g.SHOE_L
    SHOE_R = g.SHOE_R
    FOREARMS = g.FOREARMS

    reset_pose = g.reset_pose
    set_bone_world_delta_translation = g.set_bone_world_delta_translation
    add_bone_world_delta_translation = g.add_bone_world_delta_translation
    set_bone_world_rotation_delta = g.set_bone_world_rotation_delta
    orient_bone_with_world_frame = g.orient_bone_with_world_frame
    solve_2bone_leg = g.solve_2bone_leg
    orient_foot_relative_to_shin = g.orient_foot_relative_to_shin
    pose_arm_chain = g.pose_arm_chain
    solve_2bone_arm = g.solve_2bone_arm
    measure_min_z = g.measure_min_z
    ground_to_z = g.ground_to_z
    set_eyes = g.set_eyes
    ease_in_out = g.ease_in_out
    world_bone_head = g.world_bone_head

    # =========================================================================
    # EXERCISES 17–32: HINGE (5), CORE (6), CARDIO & MOBILITY (5)
    # =========================================================================

    # 17. Bodyweight Good Morning (side view, hands lightly by ears/temples, neutral flat-back hinge, soft knees)
    def pose_good_morning(s, blink=0.0):
        reset_pose()
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.155 * s, -0.036 * s)))
        hinge = 56.0 * s
        set_bone_world_rotation_delta("pelvis", (hinge * 0.88, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (hinge * 0.07, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (hinge * 0.05, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-hinge * 0.24, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            ank_w = Vector((sign * 0.114, 0.010, LANDMARKS["ankle_z"]))
            solve_2bone_leg(side, hip_w, ank_w, Vector((0, -1, 0)), foot_flat=True, toe_out_deg=6.0)

        ground_to_z(0.0, SHOE_OUTSOLES)

        # Position wrists lightly beside helmet temples using live world head axis (zero helmet clipping!)
        neck_w = world_bone_head("head")
        head_tail_w = arm.matrix_world @ arm.pose.bones["head"].tail
        head_up = (head_tail_w - neck_w).normalized()
        head_fwd = Vector((0.0, -head_up.z, head_up.y)).normalized()

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            wrist_tgt = neck_w + Vector((sign * 0.205, 0.0, 0.0)) + head_up * 0.115 + head_fwd * 0.015
            solve_2bone_arm(
                side,
                wrist_tgt,
                pole_hint=Vector((sign * 0.84, 0.36, -0.40)).normalized(),
                h_dir=(head_up * 0.86 - Vector((sign * 0.50, 0.0, 0.0))).normalized(),
                dorsal_world=Vector((sign * 0.72, 0.45, 0.52)).normalized(),
            )
        set_eyes(blink=blink, squint=0.14 * s)

    # 18. Kickstand Hip Hinge (side view, staggered kickstand stance, hinging deeply over near-side lead leg R)
    def pose_hinge_kickstand(s, blink=0.0):
        reset_pose()
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.020 + 0.095 * s, -0.015 - 0.032 * s)))
        hinge = 58.0 * s
        set_bone_world_rotation_delta("pelvis", (hinge * 0.88, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (hinge * 0.07, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (hinge * 0.05, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-hinge * 0.28, 0.0, 0.0))

        # Near-side lead leg (R): planted flat forward with crisp soft knee
        hip_R = world_bone_head("thigh_R")
        solve_2bone_leg("R", hip_R, Vector((-0.112, -0.045, LANDMARKS["ankle_z"])), Vector((0, -1, 0)), foot_flat=True, toe_out_deg=5.0)

        # Far-side kickstand leg (L): stepped lightly back on toes (heel lifted cleanly onto floor)
        hip_L = world_bone_head("thigh_L")
        solve_2bone_leg("L", hip_L, Vector((0.112, 0.145, LANDMARKS["ankle_z"] + 0.058)), Vector((0, -1, 0)), foot_flat=False)
        orient_bone_with_world_frame("foot_L", Vector((0.0, -0.46, -0.888)).normalized(), Vector((1, 0, 0)))

        # Arms hang naturally straight down alongside lead shin as torso hinges
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            u_dir = Vector((sign * 0.22, 0.02, -0.975)).lerp(Vector((sign * 0.06, -0.08, -0.995)), s).normalized()
            f_dir = Vector((sign * 0.16, -0.08, -0.984)).lerp(Vector((sign * 0.03, -0.06, -0.998)), s).normalized()
            h_dir = Vector((sign * 0.08, -0.10, -0.992)).lerp(Vector((0.0, -0.08, -0.997)), s).normalized()
            dorsal = Vector((sign * 0.96, -0.20, 0.0)).lerp(Vector((sign * 0.92, -0.35, 0.0)), s).normalized()
            pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal_world=dorsal)

        ground_to_z(0.0, SHOE_R)
        set_eyes(blink=blink, squint=0.16 * s)

    # 19. Quadruped Donkey Kick (side view on mat, hands & knees tabletop, driving near-side bent leg R smoothly back & up)
    def pose_quadruped_hip_ext(s, blink=0.0):
        reset_pose()
        pelvis_z = MAT_Z + 0.248
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.03, pelvis_z - LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (78.0, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (2.0, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (2.0, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-26.0, 0.0, 0.0))

        # Far-side supporting leg (L): kneeling solidly on mat with shin & toes resting cleanly at MAT_Z
        orient_bone_with_world_frame("thigh_L", Vector((0.0, 0.05, -0.999)).normalized(), Vector((1, 0, 0)))
        orient_bone_with_world_frame("shin_L", Vector((0.0, 0.992, 0.125)).normalized(), Vector((1, 0, 0)))
        orient_foot_relative_to_shin("L", Vector((0.0, 0.992, 0.125)).normalized(), Vector((1, 0, 0)), plantar_t=0.72)

        # Near-side working leg (R): sweeps cleanly in YZ maintaining crisp ~90-deg bent knee throughout!
        th_ang = math.radians(-86.0 + 98.0 * s)  # -86 deg tucked under hip -> +12 deg above hip height
        sh_ang = th_ang + math.radians(94.0)     # constant ~86 deg knee flexion (clears mat at s=0!)
        th_dir_R = Vector((0.0, math.cos(th_ang), math.sin(th_ang))).normalized()
        sh_dir_R = Vector((0.0, math.cos(sh_ang), math.sin(sh_ang))).normalized()
        orient_bone_with_world_frame("thigh_R", th_dir_R, Vector((1, 0, 0)))
        orient_bone_with_world_frame("shin_R", sh_dir_R, Vector((1, 0, 0)))
        orient_foot_relative_to_shin("R", sh_dir_R, Vector((1, 0, 0)), plantar_t=0.65 * (1.0 - s) - 0.30 * s)

        ground_to_z(MAT_Z, [obj("Cali_KneeJoint_L_Band"), obj("Cali_Shin_L")])

        # Both arms locked straight vertically under shoulders onto mat
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            sh_w = world_bone_head(f"upper_arm_{side}")
            wrist_tgt = Vector((sh_w.x, sh_w.y - 0.015, MAT_Z + 0.056))
            solve_2bone_arm(
                side,
                wrist_tgt,
                pole_hint=Vector((sign * 0.22, 0.96, 0.0)).normalized(),
                h_dir=Vector((0.0, -0.999, 0.02)).normalized(),
                dorsal_world=Vector((0.0, -0.02, 0.999)),
            )
        set_eyes(blink=blink, squint=0.18 * s)

    # 20. Supported Single-Leg RDL (side view, Prop_DeskEdge for light fingertip balance support, near-side stance leg R)
    def pose_hinge_single_leg_reach(s, blink=0.0):
        reset_pose()
        pelvis_y = -0.160 + 0.115 * s
        pelvis_z = LANDMARKS["pelvis_z"] - 0.012 - 0.014 * s
        set_bone_world_delta_translation("pelvis", Vector((0.0, pelvis_y, pelvis_z - LANDMARKS["pelvis_z"])))
        hinge = 10.0 + 56.0 * s  # 10 deg tall athletic readiness -> 66 deg crisp supported single-leg hinge
        set_bone_world_rotation_delta("pelvis", (hinge * 0.88, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (hinge * 0.07, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (hinge * 0.05, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-hinge * 0.42, 0.0, 0.0))

        # Camera-facing stance leg (R): planted flat with soft knee
        hip_R = world_bone_head("thigh_R")
        solve_2bone_leg("R", hip_R, Vector((-0.112, -0.155, LANDMARKS["ankle_z"])), Vector((0, -1, 0)), foot_flat=True, toe_out_deg=4.0)

        # Far-side reaching leg (L): soft hovering knee at s=0 straightening cleanly into full T-line at s=1!
        th_ang_L = math.radians(-68.0 + 80.0 * s)
        sh_ang_L = th_ang_L + math.radians(42.0 * (1.0 - s))
        th_dir_L = Vector((0.0, math.cos(th_ang_L), math.sin(th_ang_L))).normalized()
        sh_dir_L = Vector((0.0, math.cos(sh_ang_L), math.sin(sh_ang_L))).normalized()
        orient_bone_with_world_frame("thigh_L", th_dir_L, Vector((1, 0, 0)))
        orient_bone_with_world_frame("shin_L", sh_dir_L, Vector((1, 0, 0)))
        orient_foot_relative_to_shin("L", sh_dir_L, Vector((1, 0, 0)), plantar_t=0.20 + 0.60 * s)

        ground_to_z(0.0, SHOE_R)

        # Light fingertip support resting cleanly ON TOP of Prop_DeskEdge (top Z=0.450, front edge Y=-0.365)
        desk_top_z = 0.450
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            wrist_tgt = Vector((sign * 0.185, -0.375 - 0.030 * s, desk_top_z + 0.056))
            solve_2bone_arm(
                side,
                wrist_tgt,
                pole_hint=Vector((sign * 0.48, 0.72, -0.50)).normalized(),
                h_dir=Vector((0.0, -0.996, -0.04)).normalized(),
                dorsal_world=Vector((0.0, 0.04, 0.996)),
            )
        set_eyes(blink=blink, squint=0.18 * s)

    # 21. Single-Leg Romanian Deadlift (side view, freestanding T-hinge on camera-facing stance leg R, arms reaching down)
    def pose_rdl_single_leg(s, blink=0.0):
        reset_pose()
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.095 * s, -0.010 - 0.022 * s)))
        hinge = 72.0 * s
        set_bone_world_rotation_delta("pelvis", (hinge * 0.88, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (hinge * 0.07, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (hinge * 0.05, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-hinge * 0.30, 0.0, 0.0))

        # Camera-facing stance leg (R): planted flat with soft athletic knee
        hip_R = world_bone_head("thigh_R")
        solve_2bone_leg("R", hip_R, Vector((-0.112, -0.020, LANDMARKS["ankle_z"])), Vector((0, -1, 0)), foot_flat=True, toe_out_deg=4.0)

        # Far-side rear leg (L): soft hover at s=0 extending arrow-straight back into balanced single-leg T at s=1!
        th_ang_L = math.radians(-68.0 + 82.0 * s)
        sh_ang_L = th_ang_L + math.radians(42.0 * (1.0 - s))
        th_dir_L = Vector((0.0, math.cos(th_ang_L), math.sin(th_ang_L))).normalized()
        sh_dir_L = Vector((0.0, math.cos(sh_ang_L), math.sin(sh_ang_L))).normalized()
        orient_bone_with_world_frame("thigh_L", th_dir_L, Vector((1, 0, 0)))
        orient_bone_with_world_frame("shin_L", sh_dir_L, Vector((1, 0, 0)))
        orient_foot_relative_to_shin("L", sh_dir_L, Vector((1, 0, 0)), plantar_t=0.18 + 0.67 * s)

        # Arms reach straight down vertically toward the floor beneath shoulders
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            u_dir = Vector((sign * 0.24, 0.02, -0.970)).lerp(Vector((sign * 0.06, -0.05, -0.997)), s).normalized()
            f_dir = Vector((sign * 0.18, -0.06, -0.982)).lerp(Vector((sign * 0.03, -0.04, -0.999)), s).normalized()
            h_dir = Vector((sign * 0.10, -0.08, -0.992)).lerp(Vector((0.0, -0.05, -0.999)), s).normalized()
            dorsal = Vector((sign * 0.96, -0.20, 0.0)).lerp(Vector((sign * 0.94, -0.30, 0.0)), s).normalized()
            pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal_world=dorsal)

        ground_to_z(0.0, SHOE_R)
        set_eyes(blink=blink, squint=0.22 * s)

    # 22. Standing Overhead Knee Raise (side view, BOTH arms held tall overhead throughout, driving near-side knee R up)
    def pose_standing_overhead_knee_raise(s, blink=0.0):
        reset_pose()
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.0, -0.008)))
        set_bone_world_rotation_delta("pelvis", (3.0 * s, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (2.0 * s, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-4.0 * s, 0.0, 0.0))

        # Far-side stance leg (L): solidly planted flat on floor
        hip_L = world_bone_head("thigh_L")
        solve_2bone_leg("L", hip_L, Vector((0.112, 0.014, LANDMARKS["ankle_z"])), Vector((0, -1, 0)), foot_flat=True, toe_out_deg=6.0)

        # Near-side working leg (R): smoothly drives knee up to hip height with vertical hanging shin
        hip_R = world_bone_head("thigh_R")
        if s < 0.02:
            solve_2bone_leg("R", hip_R, Vector((-0.112, 0.014, LANDMARKS["ankle_z"])), Vector((0, -1, 0)), foot_flat=True, toe_out_deg=6.0)
        else:
            th_dir = Vector((0.0, -0.04, -0.999)).lerp(Vector((0.0, -0.975, 0.22)), s).normalized()
            sh_dir = Vector((0.0, 0.02, -0.999)).lerp(Vector((0.0, 0.08, -0.997)), s).normalized()
            orient_bone_with_world_frame("thigh_R", th_dir, Vector((1, 0, 0)))
            orient_bone_with_world_frame("shin_R", sh_dir, Vector((1, 0, 0)))
            orient_foot_relative_to_shin("R", sh_dir, Vector((1, 0, 0)), plantar_t=0.50 * s)

        # BOTH arms stay held tall straight overhead throughout (clean helmet clearance!)
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            u_dir = Vector((sign * 0.22, -0.10, 0.970)).normalized()
            f_dir = Vector((sign * 0.14, -0.08, 0.987)).normalized()
            h_dir = Vector((sign * 0.10, -0.06, 0.993)).normalized()
            pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal_world=Vector((0.0, 0.98, 0.18)).normalized())

        ground_to_z(0.0, SHOE_L)
        set_eyes(blink=blink, squint=0.14 * s)

    # 23. Knee Forearm Plank (side view on mat, forearms stacked under shoulders, knees grounded, straight shoulder-hip-knee line)
    def pose_plank_knee(breath, blink=0.0):
        reset_pose()
        pelvis_world = Vector((0.0, 0.04, MAT_Z + 0.140 + 0.004 * breath))
        set_bone_world_delta_translation("pelvis", pelvis_world - Vector((0, 0, LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (71.0, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (-1.5 + 0.8 * breath, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (-1.5 + 0.8 * breath, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-22.0, 0.0, 0.0))

        for _ in range(2):
            for side, sign in [("L", 1.0), ("R", -1.0)]:
                pose_arm_chain(
                    side,
                    u_dir=Vector((sign * -0.08, -0.05, -0.995)).normalized(),
                    f_dir=Vector((sign * -0.06, -0.998, -0.01)).normalized(),
                    h_dir=Vector((sign * -0.03, -0.999, 0.0)).normalized(),
                    dorsal_world=Vector((0.0, 0.0, 1.0)),
                )
                hip_w = world_bone_head(f"thigh_{side}")
                l_th = arm.pose.bones[f"thigh_{side}"].bone.length
                dz = max(-l_th + 0.008, min(-0.010, (MAT_Z + 0.060) - hip_w.z))
                dy = math.sqrt(max(0.004, l_th ** 2 - dz ** 2))
                th_dir = Vector((0.0, dy, dz)).normalized()
                sh_dir = Vector((0.0, 0.86, 0.51)).normalized()
                orient_bone_with_world_frame(f"thigh_{side}", th_dir, Vector((1, 0, 0)))
                orient_bone_with_world_frame(f"shin_{side}", sh_dir, Vector((1, 0, 0)))
                orient_foot_relative_to_shin(side, sh_dir, Vector((1, 0, 0)), plantar_t=0.80)

            min_front = measure_min_z(FOREARMS)
            if abs(min_front - MAT_Z) > 0.001:
                add_bone_world_delta_translation("root", Vector((0.0, 0.0, MAT_Z - min_front)))
        set_eyes(blink=blink, squint=0.24)

    # 24. Incline Desk Plank (side view, Prop_DeskEdge, straight locked arms on desk edge, straight shoulder-hip-ankle line)
    def pose_plank_incline(breath, blink=0.0):
        reset_pose()
        pitch = 38.0 - 0.6 * breath
        rad = math.radians(pitch)
        body_up = Vector((0.0, -math.sin(rad), math.cos(rad))).normalized()
        ank_anchor = Vector((0.0, 0.235, 0.148))
        pelvis_tgt = ank_anchor + body_up * 0.365
        set_bone_world_delta_translation("pelvis", pelvis_tgt - Vector((0, 0, LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (pitch, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (-1.0 + 0.8 * breath, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (-1.0 + 0.8 * breath, 0.0, 0.0))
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
            wrist_tgt = Vector((sign * 0.200, -0.395, desk_top_z + 0.044))
            solve_2bone_arm(
                side,
                wrist_tgt,
                pole_hint=Vector((sign * 0.32, 0.86, 0.40)).normalized(),
                h_dir=Vector((0.0, -0.99, -0.10)).normalized(),
                dorsal_world=Vector((0.0, 0.10, 0.99)),
            )
        set_eyes(blink=blink, squint=0.22)

    # 25. Knee Side Plank (front view matching side_plank_t4, Prop_DemoMat_Wide, forearm & stacked bent knees ~90 deg)
    def pose_side_plank_knee(breath, blink=0.0):
        reset_pose()
        # Exact roll ~62 deg aligns both bottom forearm L and bottom knee L flush on MAT_Z!
        roll_deg = 62.0 - 0.8 * breath
        rad = math.radians(roll_deg)
        body_up = Vector((math.sin(rad), 0.0, math.cos(rad))).normalized()
        lat_dir = Vector((math.cos(rad), 0.0, -math.sin(rad))).normalized()

        pelvis_z = MAT_Z + 0.255 + 0.005 * breath
        set_bone_world_delta_translation("pelvis", Vector((0.02, 0.0, pelvis_z - LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (0.0, roll_deg, 0.0))
        set_bone_world_rotation_delta("head", (0.0, -10.0, 0.0))

        # Stacked thighs straight inline with torso; shins bent ~90 deg neatly behind hips above mat
        leg_base = (-body_up + Vector((0.0, 0.0, -0.04))).normalized()
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            th_dir = (leg_base + lat_dir * (0.20 if side == "R" else -0.02)).normalized()
            sh_dir = Vector((-0.24, 0.950, 0.19 if side == "L" else 0.04)).normalized()
            orient_bone_with_world_frame(f"thigh_{side}", th_dir, lat_dir)
            orient_bone_with_world_frame(f"shin_{side}", sh_dir, lat_dir)
            orient_foot_relative_to_shin(side, sh_dir, lat_dir, plantar_t=0.45)

        # Bottom Left forearm grounded cleanly under shoulder, angled forward-right so whole forearm reads
        pose_arm_chain(
            "L",
            u_dir=Vector((0.04, 0.0, -0.998)).normalized(),
            f_dir=Vector((-0.56, -0.825, -0.02)).normalized(),
            h_dir=Vector((-0.56, -0.825, 0.0)).normalized(),
            dorsal_world=Vector((0.0, 0.0, 1.0)),
        )
        # Top Right arm reaching straight up to sky (+Z), open palm facing camera
        pose_arm_chain(
            "R",
            u_dir=Vector((0.0, 0.0, 1.0)),
            f_dir=Vector((0.0, 0.0, 1.0)),
            h_dir=Vector((0.0, 0.0, 1.0)),
            dorsal_world=Vector((0.0, 1.0, 0.0)),
        )
        ground_to_z(MAT_Z, [obj("Cali_Forearm_L"), obj("Cali_ElbowJoint_L_Band"), obj("Cali_KneeJoint_L_Band")])
        set_eyes(blink=blink, squint=0.20)

    # 26. Incline Plank Knee Drive (side view, Prop_DeskEdge, locked arms on desk, driving near-side knee R toward chest)
    def pose_incline_knee_drive(s, blink=0.0):
        reset_pose()
        pitch = 38.0
        rad = math.radians(pitch)
        body_up = Vector((0.0, -math.sin(rad), math.cos(rad))).normalized()
        ank_anchor = Vector((0.0, 0.235, 0.148))
        pelvis_tgt = ank_anchor + body_up * 0.365
        set_bone_world_delta_translation("pelvis", pelvis_tgt - Vector((0, 0, LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (pitch, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (1.5 * s, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-16.0, 0.0, 0.0))

        # Far-side supporting leg (L): stays straight & planted on floor throughout
        hip_L = world_bone_head("thigh_L")
        ank_L = hip_L - body_up * 0.340
        ank_L.x = 0.106
        solve_2bone_leg("L", hip_L, ank_L, Vector((0, -1, 0)), foot_flat=False)
        orient_bone_with_world_frame("foot_L", Vector((0.0, -0.28, -0.96)).normalized(), Vector((1, 0, 0)))

        # Near-side working leg (R): drives dramatically forward into open space under chest/desk with crisp vertical shin!
        if s < 0.02:
            hip_R = world_bone_head("thigh_R")
            ank_R = hip_R - body_up * 0.340
            ank_R.x = -0.106
            solve_2bone_leg("R", hip_R, ank_R, Vector((0, -1, 0)), foot_flat=False)
            orient_bone_with_world_frame("foot_R", Vector((0.0, -0.28, -0.96)).normalized(), Vector((1, 0, 0)))
        else:
            # Smooth YZ angular sweep: -52 deg (straight plank leg) -> -174 deg (thigh driven boldly forward toward chest!)
            th_ang = math.radians(-52.0 - 122.0 * (s ** 0.92))
            th_dir = Vector((0.0, math.cos(th_ang), math.sin(th_ang))).normalized()
            # Shin tucks back during mid-swing to clear floor, then hangs cleanly downward beneath the forward knee!
            mid_arc = math.sin(math.pi * s)
            sh_base = Vector((0.0, math.sin(rad), -math.cos(rad))).normalized()
            sh_peak = Vector((0.0, 0.16, -0.987)).normalized()
            sh_dir = (sh_base.lerp(sh_peak, s) + Vector((0.0, 0.85 * mid_arc, 0.42 * mid_arc))).normalized()
            orient_bone_with_world_frame("thigh_R", th_dir, Vector((1, 0, 0)))
            orient_bone_with_world_frame("shin_R", sh_dir, Vector((1, 0, 0)))
            orient_foot_relative_to_shin("R", sh_dir, Vector((1, 0, 0)), plantar_t=0.50 * s)

        ground_to_z(0.0, SHOE_L)

        desk_top_z = 0.450
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            wrist_tgt = Vector((sign * 0.200, -0.395, desk_top_z + 0.044))
            solve_2bone_arm(
                side,
                wrist_tgt,
                pole_hint=Vector((sign * 0.32, 0.86, 0.40)).normalized(),
                h_dir=Vector((0.0, -0.99, -0.10)).normalized(),
                dorsal_world=Vector((0.0, 0.10, 0.99)),
            )
        set_eyes(blink=blink, squint=0.22 * s)

    # 27. Lying Leg Raise (side view on mat, supine hands by sides, raising both straight legs from near mat to ~88 deg)
    def pose_leg_raise_supine(s, blink=0.0):
        reset_pose()
        pelvis_z = MAT_Z + 0.122
        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.06, pelvis_z - LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (-90.0, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (10.0, 0.0, 0.0))
        ground_to_z(MAT_Z, [obj("Cali_Torso_Lower"), obj("Cali_Torso_Upper"), obj("Cali_Head")])

        # Both legs move straight together from 14 deg hover above mat -> 88 deg crisp vertical
        leg_ang = math.radians(14.0 + 74.0 * s)
        leg_dir = Vector((0.0, -math.cos(leg_ang), math.sin(leg_ang))).normalized()
        for side in ("L", "R"):
            orient_bone_with_world_frame(f"thigh_{side}", leg_dir, Vector((1, 0, 0)))
            orient_bone_with_world_frame(f"shin_{side}", leg_dir, Vector((1, 0, 0)))
            orient_foot_relative_to_shin(side, leg_dir, Vector((1, 0, 0)), plantar_t=0.72)

        # Arms resting cleanly straight alongside torso on mat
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

    # 28. Overhead Arm Swings (side view, cycle16: rhythmic smooth straight-arm swings from hips high overhead)
    def pose_standing_arm_swings(u_cyc, blink=0.0):
        reset_pose()
        # s peaks at u=0.25 (frame 4 = hero, arms high overhead) and bottoms at u=0.75 (frame 12, behind hips)
        s = 0.5 + 0.5 * math.sin(2.0 * math.pi * u_cyc)
        mid_dip = 1.0 - abs(2.0 * s - 1.0)  # subtle elastic knee dip as arms pass through bottom/front

        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.012 * mid_dip, -0.016 * mid_dip)))
        set_bone_world_rotation_delta("pelvis", (3.0 * (1.0 - s) - 2.0 * s, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (-4.0 * s, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-4.0 * s, 0.0, 0.0))

        # Arm pitch angle in YZ: -108 deg (18 deg behind hips) -> 0 deg (straight forward) -> +88 deg (tall vertical overhead beside ears)
        arm_ang = math.radians(-108.0 + 196.0 * s)
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            solve_2bone_leg(side, hip_w, Vector((sign * 0.114, 0.014, LANDMARKS["ankle_z"])), Vector((0, -1, 0)), foot_flat=True, toe_out_deg=8.0)

            x_out = sign * (0.22 + 0.12 * s)
            u_dir = Vector((x_out, -math.cos(arm_ang), math.sin(arm_ang))).normalized()
            f_dir = Vector((x_out * 0.78, -math.cos(arm_ang + 0.05), math.sin(arm_ang + 0.05))).normalized()
            h_dir = f_dir
            dorsal = Vector((sign * 0.92, -0.20 * math.sin(arm_ang), 0.30)).normalized()
            pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal_world=dorsal)

        ground_to_z(0.0, SHOE_OUTSOLES)
        set_eyes(blink=blink)

    # 29. Quiet Hamstring Curls (side view, cycle16: alternating smooth heel-to-glute knee curls + athletic arm rhythm)
    def pose_standing_heel_kicks(u_cyc, blink=0.0):
        reset_pose()
        ang = 2.0 * math.pi * u_cyc
        # Near-side R heel curls cleanly at u=0.25 (frame 4 = hero); L curls at u=0.75 (frame 12)
        curl_R = max(0.0, math.sin(ang)) ** 1.05
        curl_L = max(0.0, -math.sin(ang)) ** 1.05

        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.0, -0.010)))
        set_bone_world_rotation_delta("pelvis", (4.0, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-4.0, 0.0, 0.0))

        for side, sign, curl, opp_curl in [("L", 1.0, curl_L, curl_R), ("R", -1.0, curl_R, curl_L)]:
            hip_w = world_bone_head(f"thigh_{side}")
            if curl < 0.02:
                solve_2bone_leg(side, hip_w, Vector((sign * 0.112, 0.014, LANDMARKS["ankle_z"])), Vector((0, -1, 0)), foot_flat=True, toe_out_deg=6.0)
            else:
                # Knee stays pointing down while shin curls crisply backward & upward toward glute (~78 deg knee bend)
                th_dir = Vector((0.0, 0.02 + 0.14 * curl, -0.99)).normalized()
                sh_ang = math.radians(-90.0 + 110.0 * curl)  # -90 deg down -> +20 deg curled toward glute
                sh_dir = Vector((0.0, math.cos(sh_ang), math.sin(sh_ang))).normalized()
                orient_bone_with_world_frame(f"thigh_{side}", th_dir, Vector((1, 0, 0)))
                orient_bone_with_world_frame(f"shin_{side}", sh_dir, Vector((1, 0, 0)))
                orient_foot_relative_to_shin(side, sh_dir, Vector((1, 0, 0)), plantar_t=0.35 * curl)

            # Athletic reciprocal arm pump
            swing = opp_curl - curl
            u_dir = Vector((sign * 0.16, -0.52 * swing, -0.84)).normalized()
            f_dir = Vector((sign * -0.06, -0.95, 0.22 + 0.30 * swing)).normalized()
            pose_arm_chain(side, u_dir, f_dir, f_dir, dorsal_world=Vector((sign * 0.96, 0.0, 0.20)))

        ground_to_z(0.0, SHOE_L if curl_R >= curl_L else SHOE_R)
        set_eyes(blink=blink, squint=0.12 * max(curl_R, curl_L))

    # 30. Shadow Boxing (side view, cycle16: athletic stance throwing crisp alternating straight punches from high guard)
    def pose_shadow_boxing(u_cyc, blink=0.0):
        reset_pose()
        ang = 2.0 * math.pi * u_cyc
        # Near-side R straight punch peaks at u=0.25 (frame 4 = hero); far-side L peaks at u=0.75 (frame 12)
        punch_R = max(0.0, math.sin(ang)) ** 1.15
        punch_L = max(0.0, -math.sin(ang)) ** 1.15
        twist = punch_R - punch_L

        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.0, -0.028)))
        set_bone_world_rotation_delta("pelvis", (6.0, 0.0, 3.0 * twist))
        set_bone_world_rotation_delta("spine", (0.0, 0.0, 4.0 * twist))
        set_bone_world_rotation_delta("chest", (0.0, 0.0, 6.0 * twist))
        set_bone_world_rotation_delta("head", (-6.0, 0.0, -11.0 * twist))

        # Athletic staggered boxer stance (R foot forward, L foot back)
        hip_R = world_bone_head("thigh_R")
        solve_2bone_leg("R", hip_R, Vector((-0.118, -0.095, LANDMARKS["ankle_z"])), Vector((0, -1, 0)), foot_flat=True, toe_out_deg=8.0)
        hip_L = world_bone_head("thigh_L")
        solve_2bone_leg("L", hip_L, Vector((0.118, 0.115, LANDMARKS["ankle_z"])), Vector((0, -1, 0)), foot_flat=True, toe_out_deg=16.0)

        ground_to_z(0.0, SHOE_OUTSOLES)

        for side, sign, p in [("L", 1.0, punch_L), ("R", -1.0, punch_R)]:
            sh_w = world_bone_head(f"upper_arm_{side}")
            guard_w = sh_w + Vector((-sign * 0.040, -0.135, 0.042))
            punch_w = sh_w + Vector((-sign * 0.055, -0.266, 0.012))
            wrist_tgt = guard_w.lerp(punch_w, p)
            pole = Vector((sign * 0.48, 0.18, -0.86)).lerp(Vector((sign * 0.52, 0.45, -0.72)), p).normalized()
            h_dir = Vector((-sign * 0.18, -0.68, 0.71)).lerp(Vector((0.0, -0.998, 0.05)), p).normalized()
            dorsal = Vector((sign * 0.85, -0.45, 0.25)).lerp(Vector((0.0, 0.05, 0.998)), p).normalized()
            solve_2bone_arm(side, wrist_tgt, pole_hint=pole, h_dir=h_dir, dorsal_world=dorsal)

        set_eyes(blink=blink, squint=0.26)

    # 31. Plank-to-Pike Flow (side view on mat, straight-arm high plank smoothly piking hips high into inverted V)
    def pose_plank_to_pike(s, blink=0.0):
        reset_pose()
        pelvis_y = 0.025 + 0.080 * s
        pelvis_z = MAT_Z + 0.242 + 0.160 * s
        pitch = 74.0 + 42.0 * s  # 74 deg high plank -> 116 deg crisp inverted-V pike
        set_bone_world_delta_translation("pelvis", Vector((0.0, pelvis_y, pelvis_z - LANDMARKS["pelvis_z"])))
        set_bone_world_rotation_delta("pelvis", (pitch, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (-1.5 - 1.5 * s, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (-1.5 - 1.5 * s, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-26.0, 0.0, 0.0))

        # Feet stay planted in place on the mat throughout while hips pike smoothly up!
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = world_bone_head(f"thigh_{side}")
            ank_w = Vector((sign * 0.112, 0.335, MAT_Z + 0.146))
            solve_2bone_leg(side, hip_w, ank_w, Vector((0, -1, 0)), foot_flat=False)
            orient_bone_with_world_frame(f"foot_{side}", Vector((0.0, -0.24, -0.970)).normalized(), Vector((1, 0, 0)))

        ground_to_z(MAT_Z, SHOE_OUTSOLES)

        # Hands stay planted in place with straight locked arms throughout!
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            wrist_tgt = Vector((sign * 0.195, -0.225, MAT_Z + 0.046))
            solve_2bone_arm(
                side,
                wrist_tgt,
                pole_hint=Vector((sign * 0.30, 0.88, 0.36)).normalized(),
                h_dir=Vector((0.0, -0.995, -0.06)).normalized(),
                dorsal_world=Vector((0.0, 0.06, 0.995)),
            )
        set_eyes(blink=blink, squint=0.22 + 0.08 * s)

    # 32. Speed Squat to Knee (side view, athletic bodyweight squat rising smoothly into brisk near-side high-knee drive + arm pump)
    def pose_squat_to_knee_drive(s, blink=0.0):
        reset_pose()
        # Smooth overlap: deep squat (s=0) rises to tall stand by s=0.55 while near-side R knee snaps up to peak at s=1.0
        sq = max(0.0, 1.0 - s / 0.55) ** 1.2
        kn = max(0.0, (s - 0.35) / 0.65) ** 1.15
        arm_t = ease_in_out(s)

        set_bone_world_delta_translation("pelvis", Vector((0.0, 0.160 * sq, -0.195 * sq + 0.008 * kn)))
        lean = 25.0 * sq + 4.0 * kn
        set_bone_world_rotation_delta("pelvis", (lean * 0.85, 0.0, 0.0))
        set_bone_world_rotation_delta("spine", (lean * 0.09, 0.0, 0.0))
        set_bone_world_rotation_delta("chest", (lean * 0.06, 0.0, 0.0))
        set_bone_world_rotation_delta("head", (-lean * 0.90, 0.0, 0.0))

        # Far-side stance leg (L): stays planted flat throughout squat and knee drive
        hip_L = world_bone_head("thigh_L")
        solve_2bone_leg("L", hip_L, Vector((0.120, 0.012, LANDMARKS["ankle_z"])), Vector((0.10, -1.0, 0.0)), foot_flat=True, toe_out_deg=10.0)

        # Near-side working leg (R): planted flat in squat, then blends continuously into crisp high-knee drive!
        hip_R = world_bone_head("thigh_R")
        ank_R_planted = Vector((-0.120, 0.012, LANDMARKS["ankle_z"]))
        knee_R_planted = solve_2bone_leg("R", hip_R, ank_R_planted, Vector((-0.10, -1.0, 0.0)), foot_flat=True, toe_out_deg=10.0)
        if kn >= 0.02:
            th_base = (knee_R_planted - hip_R).normalized()
            sh_base = (ank_R_planted - knee_R_planted).normalized()
            mid_lift = math.sin(math.pi * kn)
            th_dir = th_base.lerp(Vector((0.0, -0.975, 0.22)).normalized(), kn ** 0.72).normalized()
            sh_dir = (sh_base.lerp(Vector((0.0, 0.08, -0.997)).normalized(), kn) + Vector((0.0, 0.75 * mid_lift, 0.28 * mid_lift))).normalized()
            orient_bone_with_world_frame("thigh_R", th_dir, Vector((1, 0, 0)))
            orient_bone_with_world_frame("shin_R", sh_dir, Vector((1, 0, 0)))
            orient_foot_relative_to_shin("R", sh_dir, Vector((1, 0, 0)), plantar_t=0.45 * (kn ** 1.6))

        # Arms: athletic forward squat counterbalance -> explosive opposite-arm runner pump (L forward, R back)
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            u_sq = Vector((sign * 0.12, -0.78, -0.61)).normalized()
            f_sq = Vector((-sign * 0.12, -0.96, 0.25)).normalized()
            if side == "L":
                u_kn = Vector((0.14, -0.62, -0.77)).normalized()
                f_kn = Vector((-0.06, -0.82, 0.57)).normalized()
            else:
                u_kn = Vector((-0.18, 0.62, -0.76)).normalized()
                f_kn = Vector((0.06, -0.86, -0.50)).normalized()
            u_dir = u_sq.lerp(u_kn, arm_t).normalized()
            f_dir = f_sq.lerp(f_kn, arm_t).normalized()
            pose_arm_chain(side, u_dir, f_dir, f_dir, dorsal_world=Vector((sign * 0.94, -0.10, 0.24)).normalized())

        ground_to_z(0.0, SHOE_L)
        set_eyes(blink=blink, squint=0.22 * max(sq, kn))

    # =========================================================================
    # REGISTRY & CLIP METADATA FOR EXERCISES 17–32
    # =========================================================================
    exercises = [
        # --- HINGE (5) ---
        dict(id="good_morning_t1",                fn=pose_good_morning,                hero=9, props=(),                     cam=(-2.85, -0.68, 0.64), tgt=(0.0, 0.02, 0.56),  lens=76.0),
        dict(id="hinge_kickstand_t2",             fn=pose_hinge_kickstand,             hero=9, props=(),                     cam=(-2.90, -0.70, 0.62), tgt=(0.0, 0.02, 0.54),  lens=74.0),
        dict(id="quadruped_hip_ext_t2",           fn=pose_quadruped_hip_ext,           hero=9, props=("Prop_DemoMat",),      cam=(-2.75, -1.04, 0.62), tgt=(0.0, 0.02, 0.28),  lens=66.0),
        dict(id="hinge_single_leg_reach_t3",      fn=pose_hinge_single_leg_reach,      hero=9, props=("Prop_DeskEdge",),     cam=(-3.05, -0.82, 0.66), tgt=(0.0, -0.18, 0.52), lens=64.0),
        dict(id="rdl_single_leg_t4",              fn=pose_rdl_single_leg,              hero=9, props=(),                     cam=(-3.05, -0.72, 0.62), tgt=(0.0, 0.04, 0.54),  lens=68.0),

        # --- CORE (6) ---
        dict(id="standing_overhead_knee_raise_t1",fn=pose_standing_overhead_knee_raise,hero=9, props=(),                     cam=(-2.95, -0.72, 0.68), tgt=(0.0, 0.00, 0.60),  lens=70.0),
        dict(id="plank_knee_t1",                  fn=pose_plank_knee,                  hero=0, props=("Prop_DemoMat",),      cam=(-2.85, -0.76, 0.52), tgt=(0.0, 0.02, 0.22),  lens=66.0),
        dict(id="plank_incline_t2",               fn=pose_plank_incline,               hero=0, props=("Prop_DeskEdge",),     cam=(-2.95, -0.86, 0.68), tgt=(0.0, -0.22, 0.46), lens=64.0),
        dict(id="side_plank_knee_t2",             fn=pose_side_plank_knee,             hero=0, props=("Prop_DemoMat_Wide",), cam=(0.00, -2.95, 0.52),  tgt=(0.0, 0.00, 0.30),  lens=66.0),
        dict(id="incline_knee_drive_t3",          fn=pose_incline_knee_drive,          hero=9, props=("Prop_DeskEdge",),     cam=(-2.95, -0.86, 0.68), tgt=(0.0, -0.22, 0.46), lens=64.0),
        dict(id="leg_raise_supine_t3",            fn=pose_leg_raise_supine,            hero=9, props=("Prop_DemoMat",),      cam=(-2.95, -0.82, 0.56), tgt=(0.0, 0.02, 0.30),  lens=64.0),

        # --- CARDIO & MOBILITY (5) ---
        dict(id="standing_arm_swings_t1",         fn=pose_standing_arm_swings,         hero=4, props=(),                     cam=(-2.45, -1.55, 0.72), tgt=(0.0, 0.00, 0.64),  lens=66.0),
        dict(id="standing_heel_kicks_t1",         fn=pose_standing_heel_kicks,         hero=4, props=(),                     cam=(-2.90, -0.72, 0.64), tgt=(0.0, 0.00, 0.56),  lens=74.0),
        dict(id="shadow_boxing_t2",               fn=pose_shadow_boxing,               hero=4, props=(),                     cam=(-2.85, -0.88, 0.68), tgt=(0.0, -0.06, 0.58), lens=72.0),
        dict(id="plank_to_pike_t3",               fn=pose_plank_to_pike,               hero=9, props=("Prop_DemoMat",),      cam=(-2.85, -0.76, 0.60), tgt=(0.0, 0.02, 0.30),  lens=66.0),
        dict(id="squat_to_knee_drive_t4",         fn=pose_squat_to_knee_drive,         hero=9, props=(),                     cam=(-2.90, -0.82, 0.64), tgt=(0.0, 0.02, 0.56),  lens=72.0),
    ]

    clips = {
        "good_morning_t1":                 {"loop": "pingpong",  "mat": False},
        "hinge_kickstand_t2":              {"loop": "pingpong",  "mat": False},
        "quadruped_hip_ext_t2":            {"loop": "pingpong",  "mat": True},
        "hinge_single_leg_reach_t3":       {"loop": "pingpong",  "mat": False},
        "rdl_single_leg_t4":               {"loop": "pingpong",  "mat": False},
        "standing_overhead_knee_raise_t1": {"loop": "pingpong",  "mat": False},
        "plank_knee_t1":                   {"loop": "isometric", "mat": True},
        "plank_incline_t2":                {"loop": "isometric", "mat": False},
        "side_plank_knee_t2":              {"loop": "isometric", "mat": True},
        "incline_knee_drive_t3":           {"loop": "pingpong",  "mat": False},
        "leg_raise_supine_t3":             {"loop": "pingpong",  "mat": True},
        "standing_arm_swings_t1":          {"loop": "cycle16",   "mat": False},
        "standing_heel_kicks_t1":          {"loop": "cycle16",   "mat": False},
        "shadow_boxing_t2":                {"loop": "cycle16",   "mat": False},
        "plank_to_pike_t3":                {"loop": "pingpong",  "mat": True},
        "squat_to_knee_drive_t4":          {"loop": "pingpong",  "mat": False},
    }

    return exercises, clips
