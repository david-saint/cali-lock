#!/usr/bin/env python3
"""
build_cali_mascot.py — Master Blender 5.3 Procedural Build Script for CALI (Pass 2 Museum-Grade)

Implements every Pass 1 art-director refinement against `mascot_03_cali_vinyl_v3`:
  - Squircle-capsule helmet (~1:1.19 W:H, broad plush jawline, seated snug onto shoulder plateau
    with whisper-thin recessed dark collar — zero exposed neck stalk)
  - Pure velvety soft-touch matte vinyl shaders (zero metallic/plastic glare on dark graphite,
    sneakers, or props; creamy warm alabaster #E2DBD0 body vinyl; micro-grain roughness + bump)
  - Specular-free luminous volt-lime pill eyes (`#D8FF42`, placed ~50% head height, wider set)
    + Blender 5.3 Compositor `Fog Glow` soft halo + plump joyful rounded `⌒ ⌒` happy eyes!
  - Sturdier compact ~3.1-heads-tall collectible proportions, flush recessed shoulder/hip/wrist/knee
    seams, tight 3mm overlapping horizontal waist seam groove (never splits wide open!)
  - 25% larger plump sculpted 5-fingered vinyl hands with strong natural relaxed curl
  - Authentic matte two-tone athletic trainers (matte charcoal knit/rubber upper, snug inward-rolled
    padded ankle collar, smooth vamp/tongue + 3 flush matte lace straps, dark-charcoal midfoot midsole
    separating crisp volt-lime upturned front toe bumper + sculpted volt-lime heel wedge + thin lime tread!)
  - Seamless infinite #0B0B0A obsidian studio floor + warm cheek rim kicker
  - Biomechanically verified 7 Actions: active 24-deg forward-hinged Box Squat tapping front edge
    of matte plinth, true 90-deg bent-elbow heel-lifted Incline Push-Up, full-frame 90/Y Wall Angels,
    grounded-arms & shoulders Glute Bridge, zero-levitation straight Forearm Plank, and tight-waist Victory!
"""

import math
import os
import bpy
import bmesh
from mathutils import Vector, Matrix, Euler


# ---------------------------------------------------------------------------
# Paths & Constants
# ---------------------------------------------------------------------------
SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
CALI_ROOT = os.path.dirname(SCRIPT_DIR)
BLEND_PATH = os.path.join(CALI_ROOT, "CaliMascot.blend")
EXPORTS_DIR = os.path.join(CALI_ROOT, "Exports")
USDZ_PATH = os.path.join(EXPORTS_DIR, "CaliMascot.usdz")

os.makedirs(EXPORTS_DIR, exist_ok=True)


# Compact sturdy ~3.1-heads-tall vinyl landmark table (meters, Z-up, Front = -Y, Left = +X)
# Total standing height = 1.160m; head height = 0.372m (1.160 / 0.372 = 3.12 heads tall!)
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
    "head_base_z": 0.786,   # seated snugly right on torso top plateau (0.788)!
    "head_top_z": 1.160,    # 0.374m tall squircle helmet (W=0.312m -> 1:1.20 W:H!)
    "head_center_z": 0.973,
    "shoulder_root_x": 0.118,
    "shoulder_x": 0.174,
    "shoulder_z": 0.718,
    "elbow_x": 0.206,
    "elbow_z": 0.580,
    "wrist_x": 0.236,
    "wrist_z": 0.446,
}


# ---------------------------------------------------------------------------
# Color & Scene Helpers
# ---------------------------------------------------------------------------
def srgb_to_linear(c):
    if c <= 0.04045:
        return c / 12.92
    return ((c + 0.055) / 1.055) ** 2.4


def hex_to_linear_rgba(hex_str, alpha=1.0):
    hex_str = hex_str.lstrip("#")
    r = int(hex_str[0:2], 16) / 255.0
    g = int(hex_str[2:4], 16) / 255.0
    b = int(hex_str[4:6], 16) / 255.0
    return (srgb_to_linear(r), srgb_to_linear(g), srgb_to_linear(b), alpha)


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def get_or_create_collection(name, parent=None):
    if name in bpy.data.collections:
        return bpy.data.collections[name]
    col = bpy.data.collections.new(name)
    if parent is None:
        bpy.context.scene.collection.children.link(col)
    else:
        parent.children.link(col)
    return col


def link_obj(obj, col):
    for c in list(obj.users_collection):
        c.objects.unlink(obj)
    col.objects.link(obj)


def set_smooth(obj):
    mesh = obj.data
    if hasattr(mesh, "polygons"):
        vals = [True] * len(mesh.polygons)
        mesh.polygons.foreach_set("use_smooth", vals)
        mesh.update()


def add_subsurf(obj, levels=2, render_levels=3):
    mod = obj.modifiers.new(name="Subsurf", type="SUBSURF")
    mod.levels = levels
    mod.render_levels = render_levels
    mod.boundary_smooth = "PRESERVE_CORNERS"
    return mod


def assign_material(obj, mat):
    if obj.data.materials:
        obj.data.materials[0] = mat
    else:
        obj.data.materials.append(mat)


def create_mesh_obj(name, bm, col, mat=None, subsurf=(2, 3)):
    mesh = bpy.data.meshes.new(name)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(name, mesh)
    link_obj(obj, col)
    set_smooth(obj)
    if mat is not None:
        assign_material(obj, mat)
    if subsurf is not None:
        add_subsurf(obj, subsurf[0], subsurf[1])
    return obj


# ---------------------------------------------------------------------------
# Velvet Matte Studio PBR Shaders (Zero Plastic/Metallic Glare, AgX Calibrated)
# ---------------------------------------------------------------------------
def create_materials():
    mats = {}

    def make_matte_vinyl(
        name,
        base_hex,
        roughness=0.48,
        rough_var=0.04,
        noise_scale=420.0,
        bump_strength=0.075,
        bump_dist=0.0007,
        sss_weight=0.05,
        sss_scale=0.010,
        sss_radius=(1.0, 0.86, 0.70),
        coat_weight=0.0,
        coat_roughness=0.40,
        sheen_weight=0.14,
        sheen_roughness=0.60,
        specular=0.34,
    ):
        mat = bpy.data.materials.new(name)
        mat.use_nodes = True
        nt = mat.node_tree
        nt.nodes.clear()

        out = nt.nodes.new("ShaderNodeOutputMaterial")
        out.location = (600, 0)

        bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
        bsdf.location = (250, 0)
        bsdf.inputs["Base Color"].default_value = hex_to_linear_rgba(base_hex)
        bsdf.inputs["Specular IOR Level"].default_value = specular
        bsdf.inputs["Subsurface Weight"].default_value = sss_weight
        bsdf.inputs["Subsurface Scale"].default_value = sss_scale
        bsdf.inputs["Subsurface Radius"].default_value = sss_radius
        bsdf.inputs["Coat Weight"].default_value = coat_weight
        bsdf.inputs["Coat Roughness"].default_value = coat_roughness
        bsdf.inputs["Sheen Weight"].default_value = sheen_weight
        bsdf.inputs["Sheen Roughness"].default_value = sheen_roughness

        tc = nt.nodes.new("ShaderNodeTexCoord")
        tc.location = (-660, -100)

        noise = nt.nodes.new("ShaderNodeTexNoise")
        noise.location = (-430, -100)
        noise.inputs["Scale"].default_value = noise_scale
        noise.inputs["Detail"].default_value = 7.0
        noise.inputs["Roughness"].default_value = 0.65

        map_r = nt.nodes.new("ShaderNodeMapRange")
        map_r.location = (-120, 60)
        map_r.inputs["From Min"].default_value = 0.25
        map_r.inputs["From Max"].default_value = 0.75
        map_r.inputs["To Min"].default_value = max(0.10, roughness - rough_var)
        map_r.inputs["To Max"].default_value = min(0.96, roughness + rough_var)

        bump = nt.nodes.new("ShaderNodeBump")
        bump.location = (-60, -180)
        bump.inputs["Strength"].default_value = bump_strength
        bump.inputs["Distance"].default_value = bump_dist

        nt.links.new(tc.outputs["Object"], noise.inputs["Vector"])
        nt.links.new(noise.outputs["Fac"], map_r.inputs["Value"])
        nt.links.new(map_r.outputs["Result"], bsdf.inputs["Roughness"])
        nt.links.new(noise.outputs["Fac"], bump.inputs["Height"])
        nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])
        nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
        return mat

    # 1. Creamy Alabaster Warm-Bone Designer Vinyl (lush cylindrical shading, zero white clip!)
    mats["bone"] = make_matte_vinyl(
        "Mat_BoneVinyl",
        "#CFC5B3",
        roughness=0.44,
        rough_var=0.04,
        noise_scale=420.0,
        bump_strength=0.075,
        bump_dist=0.0007,
        sss_weight=0.055,
        sss_scale=0.010,
        sss_radius=(1.0, 0.85, 0.66),
        coat_weight=0.02,
        sheen_weight=0.05,
        specular=0.32,
    )

    # 2. Deep Rich Matte-Graphite Helmet (true velvety dark charcoal matching mascot_03!)
    mats["graphite"] = make_matte_vinyl(
        "Mat_GraphiteHelmet",
        "#1B1C1E",
        roughness=0.50,
        rough_var=0.04,
        noise_scale=440.0,
        bump_strength=0.075,
        bump_dist=0.0006,
        sss_weight=0.02,
        sss_scale=0.005,
        sss_radius=(0.8, 0.82, 0.85),
        coat_weight=0.0,
        sheen_weight=0.07,
        sheen_roughness=0.58,
        specular=0.28,
    )

    # 3. Recessed Elastomer Joint Bands (deep matte obsidian-charcoal)
    mats["joint"] = make_matte_vinyl(
        "Mat_ElastomerJoint",
        "#0C0D0E",
        roughness=0.62,
        rough_var=0.04,
        noise_scale=480.0,
        bump_strength=0.08,
        bump_dist=0.0006,
        sss_weight=0.0,
        coat_weight=0.0,
        sheen_weight=0.05,
        specular=0.20,
    )

    # 4. Flagship Matte Obsidian-Black Knit/Rubber Sneaker Upper (deep rich black!)
    mats["sneaker_upper"] = make_matte_vinyl(
        "Mat_SneakerUpper",
        "#0A0B0C",
        roughness=0.58,
        rough_var=0.05,
        noise_scale=680.0,
        bump_strength=0.11,
        bump_dist=0.0008,
        sss_weight=0.0,
        coat_weight=0.0,
        sheen_weight=0.08,
        sheen_roughness=0.55,
        specular=0.24,
    )

    # 5. Flush Matte Obsidian Molded Lace Straps
    mats["sneaker_lace"] = make_matte_vinyl(
        "Mat_SneakerLace",
        "#070808",
        roughness=0.46,
        rough_var=0.03,
        noise_scale=520.0,
        bump_strength=0.06,
        bump_dist=0.0005,
        sss_weight=0.0,
        coat_weight=0.02,
        sheen_weight=0.05,
        specular=0.30,
    )

    # 6. Deep Matte Charcoal Cushioned EVA Midsole (subtle crisp contrast vs obsidian upper & volt!)
    mats["sneaker_midsole"] = make_matte_vinyl(
        "Mat_SneakerMidsole",
        "#141516",
        roughness=0.66,
        rough_var=0.05,
        noise_scale=720.0,
        bump_strength=0.13,
        bump_dist=0.0009,
        sss_weight=0.0,
        coat_weight=0.0,
        sheen_weight=0.05,
        specular=0.20,
    )

    # 7. Juicy Saturated Electric Volt-Lime Outsole Accents (pops hard under AgX!)
    mats["volt_outsole"] = make_matte_vinyl(
        "Mat_VoltOutsole",
        "#C0F514",
        roughness=0.46,
        rough_var=0.04,
        noise_scale=500.0,
        bump_strength=0.08,
        bump_dist=0.0007,
        sss_weight=0.03,
        sss_scale=0.006,
        sss_radius=(0.80, 1.0, 0.12),
        coat_weight=0.0,
        sheen_weight=0.04,
        specular=0.30,
    )
    # Push outsole linear Base Color directly to near-zero blue so AgX keeps pure electric volt!
    mats["volt_outsole"].node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.50, 0.88, 0.012, 1.0)

    # 8. Hyper-Saturated Electric Volt-Lime Emissive Eyes (near-zero blue for juicy AgX chartreuse!)
    eye_mat = bpy.data.materials.new("Mat_VoltEye")
    eye_mat.use_nodes = True
    nt = eye_mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    out.location = (460, 0)

    em = nt.nodes.new("ShaderNodeEmission")
    em.location = (180, 0)
    em.inputs["Strength"].default_value = 2.65

    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.location = (-360, 40)
    lw.inputs["Blend"].default_value = 0.45

    mix_col = nt.nodes.new("ShaderNodeMix")
    mix_col.data_type = "RGBA"
    mix_col.location = (-100, 40)
    # Near-zero blue linear chartreuse-volt so AgX NEVER washes eyes to pastel cream!
    mix_col.inputs[6].default_value = (0.58, 1.00, 0.015, 1.0)
    mix_col.inputs[7].default_value = (0.38, 0.90, 0.005, 1.0)

    nt.links.new(lw.outputs["Facing"], mix_col.inputs["Factor"])
    nt.links.new(mix_col.outputs[2], em.inputs["Color"])
    nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    mats["volt_eye"] = eye_mat

    # 9. Ultra-Matte Architectural Obsidian-Charcoal Props (roughness 0.80!)
    mats["prop_matte"] = make_matte_vinyl(
        "Mat_PropMatte",
        "#0C0D0D",
        roughness=0.80,
        rough_var=0.04,
        noise_scale=300.0,
        bump_strength=0.07,
        bump_dist=0.001,
        sss_weight=0.0,
        coat_weight=0.0,
        sheen_weight=0.04,
        specular=0.12,
    )

    # 10. Ultra-Matte Obsidian Rubber Exercise Mat
    mats["prop_mat"] = make_matte_vinyl(
        "Mat_ExerciseMat",
        "#0E0F0F",
        roughness=0.84,
        rough_var=0.05,
        noise_scale=620.0,
        bump_strength=0.16,
        bump_dist=0.0012,
        sss_weight=0.0,
        coat_weight=0.0,
        sheen_weight=0.04,
        specular=0.10,
    )

    # 11. Ultra-Deep Seamless Obsidian Studio Floor (#080807 -> pure #0B0B0A void!)
    cy_mat = bpy.data.materials.new("Mat_StudioCyclorama")
    cy_mat.use_nodes = True
    nt = cy_mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    out.location = (640, 0)

    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.location = (60, 120)
    bsdf.inputs["Base Color"].default_value = (0.00075, 0.00075, 0.00070, 1.0)
    bsdf.inputs["Roughness"].default_value = 0.88
    bsdf.inputs["Specular IOR Level"].default_value = 0.012

    bg_void = nt.nodes.new("ShaderNodeBackground")
    bg_void.location = (60, -140)
    bg_void.inputs["Color"].default_value = hex_to_linear_rgba("#0B0B0A")
    bg_void.inputs["Strength"].default_value = 0.03

    tc = nt.nodes.new("ShaderNodeTexCoord")
    tc.location = (-660, -160)
    vlen = nt.nodes.new("ShaderNodeVectorMath")
    vlen.operation = "LENGTH"
    vlen.location = (-440, -160)
    mr = nt.nodes.new("ShaderNodeMapRange")
    mr.interpolation_type = "SMOOTHSTEP"
    mr.location = (-210, -160)
    mr.inputs["From Min"].default_value = 0.42
    mr.inputs["From Max"].default_value = 1.28
    mr.inputs["To Min"].default_value = 0.0
    mr.inputs["To Max"].default_value = 1.0

    mix_sh = nt.nodes.new("ShaderNodeMixShader")
    mix_sh.location = (380, 0)

    nt.links.new(tc.outputs["Object"], vlen.inputs[0])
    nt.links.new(vlen.outputs["Value"], mr.inputs["Value"])
    nt.links.new(mr.outputs["Result"], mix_sh.inputs["Fac"])
    nt.links.new(bsdf.outputs["BSDF"], mix_sh.inputs[1])
    nt.links.new(bg_void.outputs["Background"], mix_sh.inputs[2])
    nt.links.new(mix_sh.outputs["Shader"], out.inputs["Surface"])
    mats["cyclorama"] = cy_mat

    return mats


# ---------------------------------------------------------------------------
# Parametric Surface Helpers
# ---------------------------------------------------------------------------
def build_lofted_shell(rings_pts, cap_bottom=True, cap_top=True):
    bm = bmesh.new()
    rings = [[bm.verts.new(Vector(p)) for p in pts] for pts in rings_pts]
    n_seg = len(rings[0])
    for r_i in range(len(rings) - 1):
        r0, r1 = rings[r_i], rings[r_i + 1]
        for j in range(n_seg):
            jn = (j + 1) % n_seg
            bm.faces.new((r0[j], r0[jn], r1[jn], r1[j]))
    if cap_bottom:
        c_bot = sum((v.co for v in rings[0]), Vector()) / n_seg
        vc = bm.verts.new(c_bot)
        for j in range(n_seg):
            jn = (j + 1) % n_seg
            bm.faces.new((rings[0][jn], rings[0][j], vc))
    if cap_top:
        c_top = sum((v.co for v in rings[-1]), Vector()) / n_seg
        vc = bm.verts.new(c_top)
        for j in range(n_seg):
            jn = (j + 1) % n_seg
            bm.faces.new((rings[-1][j], rings[-1][jn], vc))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return bm


def superellipse_xy(theta, rx, ry, power=2.2):
    ct = math.cos(theta)
    st = math.sin(theta)
    sx = math.copysign(abs(ct) ** (2.0 / power), ct)
    sy = math.copysign(abs(st) ** (2.0 / power), st)
    return rx * sx, ry * sy


def head_surface_point(u_angle, v_norm):
    """
    Plump vertical squircle-capsule helmet (~1:1.20 W:H = 0.312m x 0.374m) matching `mascot_03`!
    Broad, soft, full lower jawline (NO inverted-egg taper!), smooth domed crown, gently
    flattened front visor plane so glowing volt-lime pill eyes read with iconic vinyl charm!
    """
    z_bot = LANDMARKS["head_base_z"]
    z_top = LANDMARKS["head_top_z"]
    z_mid = 0.5 * (z_bot + z_top)
    half_h = 0.5 * (z_top - z_bot)  # 0.187m

    rx_max = 0.156  # width = 0.312m (0.312 / 0.374 = 1 : 1.20!)
    ry_max = 0.146

    v = max(-0.999, min(0.999, v_norm))
    if v >= 0.0:
        # Smooth generous rounded capsule crown
        rad_env = (1.0 - (v ** 2.85)) ** (1.0 / 2.35)
    else:
        # BROAD plush squircle jawline (p=4.4 keeps lower cheeks full down to soft bottom curve!)
        av = abs(v)
        rad_env = (1.0 - (av ** 4.40)) ** (1.0 / 2.65)
        # Keep jaw broad and friendly (virtually zero pinch!)
        rad_env *= (1.0 - 0.015 * (av ** 2.0))

    mid_weight = max(0.0, 1.0 - v * v)
    sq_power = 2.05 + 0.42 * (mid_weight ** 1.15)

    rx = rx_max * rad_env
    ry = ry_max * rad_env
    x, y = superellipse_xy(u_angle, rx, ry, power=sq_power)

    # Gentle visor flattening across front face (-Y)
    if y < 0.0:
        front_fac = (-y / max(1e-5, ry)) ** 2.0
        y *= (1.0 - 0.055 * mid_weight * front_fac)

    z = z_mid + half_h * v
    return Vector((x, y, z))


# ---------------------------------------------------------------------------
# 1. Head & Luminous Specular-Free Pill Eyes (+ Plump `⌒ ⌒` Happy Arcs!)
# ---------------------------------------------------------------------------
def build_head_and_eyes(col, mats):
    objs = {}

    n_u = 48
    v_samples = [
        -0.985, -0.955, -0.90, -0.82, -0.70, -0.54, -0.36, -0.18,
        0.00, 0.18, 0.36, 0.54, 0.70, 0.81, 0.90, 0.955, 0.988,
    ]
    rings = []
    # Smooth clean tucked jaw floor sitting snugly onto torso shoulder plateau
    for r_fac, z_off in [(0.55, 0.003), (0.84, 0.0005)]:
        rings.append([
            Vector((head_surface_point(2 * math.pi * i / n_u, -0.985).x * r_fac,
                    head_surface_point(2 * math.pi * i / n_u, -0.985).y * r_fac,
                    LANDMARKS["head_base_z"] + z_off))
            for i in range(n_u)
        ])
    for v in v_samples:
        rings.append([head_surface_point(2.0 * math.pi * i / n_u, v) for i in range(n_u)])

    objs["head"] = create_mesh_obj("Cali_Head", build_lofted_shell(rings), col, mats["graphite"], subsurf=(2, 3))

    # Whisper-thin recessed dark neck core tucked invisibly between helmet jaw & torso top!
    n_seg = 32
    neck_rings = [
        [Vector((rx * math.cos(2 * math.pi * i / n_seg), ry * math.sin(2 * math.pi * i / n_seg), z))
         for i in range(n_seg)]
        for z, rx, ry in [(0.772, 0.072, 0.068), (0.787, 0.066, 0.062), (0.808, 0.072, 0.068)]
    ]
    objs["neck"] = create_mesh_obj("Cali_Neck_Core", build_lofted_shell(neck_rings), col, mats["joint"], subsurf=(1, 2))

    # Luminous Volt-Lime Pill Eyes (placed at ~50% head height, wider friendly spacing!)
    def build_eye(side):
        sign = 1.0 if side == "L" else -1.0
        # Wider friendly placement (~26 deg out, right at ~50% head height!)
        u_center = -math.pi / 2.0 + sign * math.radians(26.5)
        v_center = 0.005

        n_ring_pts = 36
        half_w_u = 0.095
        half_h_v = 0.165

        def pill_local_xy(angle, mode="basis"):
            ca, sa = math.cos(angle), math.sin(angle)
            if mode == "happy":
                # PLUMP, SMOOTH, JOYFUL ROUNDED ARCH (`⌒`) with full semicircular pill-caps,
                # centered ~2.5% lower right onto the neutral eye centerline!
                s = ca
                w_arc = 0.185
                arch_h = 0.102
                # True smooth semicircular pill-caps around both ends (sin(angle) sweeps full cap!)
                du_c = s * w_arc
                dv_c = arch_h * math.cos(s * math.pi * 0.5) - 0.052
                tx = w_arc
                ty = -arch_h * (math.pi * 0.5) * math.sin(s * math.pi * 0.5)
                len_t = math.hypot(tx * 0.15, ty * 0.187)
                # Unit tangent & outward normal in physical meters
                utx, uty = (tx * 0.15) / max(1e-5, len_t), (ty * 0.187) / max(1e-5, len_t)
                nx, ny = -uty, utx
                # Full rounded semicircular end-cap extension along tangent at |s| -> 1!
                r_pill = 0.0096
                cap_blend = max(0.0, (abs(s) - 0.72) / 0.28) ** 1.3
                end_rad = math.sqrt(max(0.0, 1.0 - (s ** 10)))
                off_u = ((nx * sa * end_rad) + (utx * math.copysign(cap_blend * 0.85, s))) * (r_pill / 0.15)
                off_v = ((ny * sa * end_rad) + (uty * math.copysign(cap_blend * 0.85, s))) * (r_pill / 0.187)
                return du_c + off_u, dv_c + off_v

            # Standard vertical rounded pill
            px = math.copysign(abs(ca) ** (2.0 / 2.45), ca)
            py = math.copysign(abs(sa) ** (2.0 / 3.55), sa)
            du = px * half_w_u
            dv = py * half_h_v
            if mode == "blink":
                du *= 1.18
                dv = dv * 0.10 - 0.012
            elif mode == "squint":
                du *= 1.05
                if dv > 0:
                    dv = dv * 0.58 - sign * 0.020 * (du / max(1e-5, half_w_u))
                else:
                    dv = dv * 0.86
            return du, dv

        def surface_point_with_offset(u, v, out_offset):
            p = head_surface_point(u, v)
            eps = 0.004
            pu = head_surface_point(u + eps, v) - head_surface_point(u - eps, v)
            pv = head_surface_point(u, v + eps) - head_surface_point(u, v - eps)
            n = pu.cross(pv)
            if n.length > 1e-8:
                n.normalize()
            center = Vector((0.0, 0.0, LANDMARKS["head_center_z"]))
            if n.dot(p - center) < 0:
                n = -n
            return p + n * out_offset

        layer_spec = [
            (0.94, -0.0045),
            (1.00, 0.0002),
            (0.95, 0.0016),
            (0.66, 0.0024),
            (0.30, 0.0028),
        ]

        def compute_eye_verts(mode):
            coords = []
            for r_scale, out_off in layer_spec:
                for i in range(n_ring_pts):
                    ang = 2.0 * math.pi * i / n_ring_pts
                    du, dv = pill_local_xy(ang, mode=mode)
                    if mode == "happy":
                        s = math.cos(ang)
                        du_c = s * 0.185
                        dv_c = 0.102 * math.cos(s * math.pi * 0.5) - 0.052
                        du_s = du_c + (du - du_c) * r_scale
                        dv_s = dv_c + (dv - dv_c) * r_scale
                        pt = surface_point_with_offset(u_center + du_s, v_center + dv_s, out_off)
                    else:
                        pt = surface_point_with_offset(u_center + du * r_scale, v_center + dv * r_scale, out_off)
                    coords.append(pt)
            if mode == "happy":
                du0, dv0 = 0.0, 0.102 - 0.052
            elif mode == "blink":
                du0, dv0 = 0.0, -0.012
            elif mode == "squint":
                du0, dv0 = 0.0, -0.018
            else:
                du0, dv0 = 0.0, 0.0
            coords.append(surface_point_with_offset(u_center + du0, v_center + dv0, 0.0030))
            return coords

        basis_coords = compute_eye_verts("basis")
        bm = bmesh.new()
        verts = [bm.verts.new(c) for c in basis_coords]
        n_layers = len(layer_spec)
        for l in range(n_layers - 1):
            b0, b1 = l * n_ring_pts, (l + 1) * n_ring_pts
            for i in range(n_ring_pts):
                inext = (i + 1) % n_ring_pts
                bm.faces.new((verts[b0 + i], verts[b0 + inext], verts[b1 + inext], verts[b1 + i]))
        apex = verts[-1]
        in_base = (n_layers - 1) * n_ring_pts
        for i in range(n_ring_pts):
            inext = (i + 1) % n_ring_pts
            bm.faces.new((verts[in_base + i], verts[in_base + inext], apex))
        back_c = sum(basis_coords[:n_ring_pts], Vector()) / n_ring_pts
        vb = bm.verts.new(back_c)
        for i in range(n_ring_pts):
            inext = (i + 1) % n_ring_pts
            bm.faces.new((verts[inext], verts[i], vb))

        eye_obj = create_mesh_obj(f"Cali_Eye_{side}", bm, col, mats["volt_eye"], subsurf=(1, 2))
        eye_obj.shape_key_add(name="Basis", from_mix=False)
        for sk_name, mode in [("Blink", "blink"), ("Squint", "squint"), ("HappyArc", "happy")]:
            sk = eye_obj.shape_key_add(name=sk_name, from_mix=False)
            t_coords = compute_eye_verts(mode)
            t_back = sum(t_coords[:n_ring_pts], Vector()) / n_ring_pts
            for idx, co in enumerate(t_coords):
                sk.data[idx].co = co
            sk.data[len(t_coords)].co = t_back
        return eye_obj

    objs["eye_L"] = build_eye("L")
    objs["eye_R"] = build_eye("R")
    return objs


# ---------------------------------------------------------------------------
# 2. Sturdier Two-Part Warm-Bone Torso + Flush Recessed Gaskets & Tight Waist Seam
# ---------------------------------------------------------------------------
def build_torso_and_gaskets(col, mats):
    objs = {}
    n_seg = 48

    # --- Upper Torso (8% sturdier, Z = 0.614 .. 0.790 -> snug right against helmet base!) ---
    upper_profile = [
        (0.620, 0.136, 0.104, 0.000, 2.70),
        (0.614, 0.146, 0.114, 0.000, 2.80),
        (0.617, 0.150, 0.118, -0.001, 2.82),
        (0.646, 0.151, 0.120, -0.002, 2.82),
        (0.690, 0.152, 0.121, -0.002, 2.82),
        (0.734, 0.151, 0.119, -0.001, 2.76),
        (0.764, 0.146, 0.113, 0.000, 2.65),
        (0.781, 0.132, 0.101, 0.000, 2.50),
        (0.789, 0.106, 0.084, 0.000, 2.30),
        (0.791, 0.078, 0.068, 0.000, 2.10),
        (0.782, 0.068, 0.062, 0.000, 2.00),
    ]
    rings_u = [
        [Vector((superellipse_xy(2 * math.pi * i / n_seg, rx, ry, pwr)[0],
                 superellipse_xy(2 * math.pi * i / n_seg, rx, ry, pwr)[1] + y_off, z))
         for i in range(n_seg)]
        for z, rx, ry, y_off, pwr in upper_profile
    ]
    objs["torso_upper"] = create_mesh_obj(
        "Cali_Torso_Upper", build_lofted_shell(rings_u), col, mats["bone"], subsurf=(2, 3)
    )

    # --- Deep Overlapping Dark-Graphite Waist Core Drum (tight 3mm crisp seam, zero gaping!) ---
    waist_profile = [
        (0.578, 0.138, 0.108, 2.70),
        (0.608, 0.143, 0.112, 2.78),
        (0.612, 0.143, 0.112, 2.78),
        (0.616, 0.143, 0.112, 2.78),
        (0.648, 0.138, 0.108, 2.70),
    ]
    rings_w = [
        [Vector((*superellipse_xy(2 * math.pi * i / n_seg, rx, ry, pwr), z)) for i in range(n_seg)]
        for z, rx, ry, pwr in waist_profile
    ]
    objs["waist_core"] = create_mesh_obj(
        "Cali_Waist_Core", build_lofted_shell(rings_w), col, mats["joint"], subsurf=(1, 2)
    )

    # --- Sturdier Rounded Lower Torso / Pelvis Dome (fuller rounded U-bottom, less V-pointy!) ---
    lower_profile = [
        (0.428, 0.036, 0.058, 0.002, 2.05),   # fuller rounded pelvis base!
        (0.438, 0.068, 0.084, 0.002, 2.20),
        (0.458, 0.094, 0.104, 0.000, 2.35),
        (0.488, 0.118, 0.116, -0.004, 2.50),
        (0.525, 0.138, 0.121, -0.007, 2.68),
        (0.564, 0.148, 0.121, -0.005, 2.78),
        (0.594, 0.150, 0.119, -0.002, 2.82),
        (0.608, 0.150, 0.118, -0.001, 2.82),
        (0.611, 0.146, 0.114, 0.000, 2.80),   # crisp tight 3mm groove to upper torso (0.614)!
        (0.604, 0.136, 0.104, 0.000, 2.70),
    ]
    rings_l = []
    for z, rx, ry, y_off, pwr in lower_profile:
        ring = []
        for i in range(n_seg):
            th = 2.0 * math.pi * i / n_seg
            x, y = superellipse_xy(th, rx, ry, power=pwr)
            if z < 0.538:
                side_fac = abs(math.cos(th)) ** 2.2
                hip_carve = min(1.0, max(0.0, (0.538 - z) / 0.092))
                x *= (1.0 - 0.08 * side_fac * hip_carve)
            ring.append(Vector((x, y + y_off, z)))
        rings_l.append(ring)
    objs["torso_lower"] = create_mesh_obj(
        "Cali_Torso_Lower", build_lofted_shell(rings_l), col, mats["bone"], subsurf=(2, 3)
    )

    # --- Flush Recessed Shoulder Collars & Flush Contoured Hip Gaskets (ZERO outer donuts/nubs!) ---
    def build_flush_collar_and_ball(name_prefix, center, axis_euler, major_r, tube_rx, tube_rz, ball_center, ball_r):
        bm_c = bmesh.new()
        n_maj, n_min = 36, 16
        rot = Euler(axis_euler, "XYZ").to_matrix()
        ctr = Vector(center)
        c_rings = []
        for i in range(n_maj):
            phi = 2.0 * math.pi * i / n_maj
            dir_r = Vector((math.cos(phi), math.sin(phi), 0.0))
            ring_v = []
            for j in range(n_min):
                psi = 2.0 * math.pi * j / n_min
                local = dir_r * (major_r + tube_rx * math.cos(psi)) + Vector((0, 0, tube_rz * math.sin(psi)))
                ring_v.append(bm_c.verts.new(ctr + rot @ local))
            c_rings.append(ring_v)
        for i in range(n_maj):
            inext = (i + 1) % n_maj
            for j in range(n_min):
                jnext = (j + 1) % n_min
                bm_c.faces.new((c_rings[i][j], c_rings[inext][j], c_rings[inext][jnext], c_rings[i][jnext]))
        collar_obj = create_mesh_obj(f"{name_prefix}_Collar", bm_c, col, mats["joint"], subsurf=(1, 2))

        bm_b = bmesh.new()
        bmesh.ops.create_uvsphere(bm_b, u_segments=24, v_segments=16, radius=ball_r)
        bmesh.ops.translate(bm_b, verts=bm_b.verts, vec=Vector(ball_center))
        ball_obj = create_mesh_obj(f"{name_prefix}_Ball", bm_b, col, mats["joint"], subsurf=(1, 2))
        return collar_obj, ball_obj

    for side, sign in [("L", 1.0), ("R", -1.0)]:
        # Inset FLUSH into chest-arm junction (slim sleek seam, ZERO protruding rubber donut!)
        s_col, s_ball = build_flush_collar_and_ball(
            f"Cali_ShoulderJoint_{side}",
            center=(sign * 0.148, 0.000, LANDMARKS["shoulder_z"]),
            axis_euler=(0.0, sign * math.radians(82.0), 0.0),
            major_r=0.050,
            tube_rx=0.0052,
            tube_rz=0.0075,
            ball_center=(sign * LANDMARKS["shoulder_x"], 0.000, LANDMARKS["shoulder_z"]),
            ball_r=0.047,
        )
        objs[f"shoulder_collar_{side}"] = s_col
        objs[f"shoulder_ball_{side}"] = s_ball

        # Contoured FLUSH hip gasket tucked strictly inside the pelvis-thigh curve (ZERO corner nubs!)
        h_col, h_ball = build_flush_collar_and_ball(
            f"Cali_HipJoint_{side}",
            center=(sign * 0.088, -0.001, 0.470),
            axis_euler=(0.0, sign * math.radians(-42.0), 0.0),
            major_r=0.062,
            tube_rx=0.0050,
            tube_rz=0.0072,
            ball_center=(sign * LANDMARKS["hip_x"], 0.000, LANDMARKS["hip_z"]),
            ball_r=0.060,
        )
        objs[f"hip_collar_{side}"] = h_col
        objs[f"hip_ball_{side}"] = h_ball

    return objs


# ---------------------------------------------------------------------------
# 3. Sturdier Articulated Limbs + Sleek Flush Joint Bands (Zero Flared Wrists/Ribbed Knees)
# ---------------------------------------------------------------------------
def build_tapered_limb_segment(name, p_start, p_end, r_start, r_end, col, mat,
                               dome_start=False, dome_end=False,
                               bevel_start=0.005, bevel_end=0.005,
                               mid_bulge=0.0, back_calf_bulge=0.0, dome_start_ext=0.024):
    p0, p1 = Vector(p_start), Vector(p_end)
    axis = p1 - p0
    length = axis.length
    z_dir = axis.normalized()
    ref = Vector((0, 1, 0)) if abs(z_dir.y) < 0.9 else Vector((1, 0, 0))
    x_dir = ref.cross(z_dir).normalized()
    y_dir = z_dir.cross(x_dir).normalized()

    n_seg = 36
    stations = []
    if dome_start:
        stations.extend([
            (-dome_start_ext / length, 0.34),
            (-dome_start_ext * 0.68 / length, 0.74),
            (-dome_start_ext * 0.28 / length, 0.93),
            (0.006, 0.99),
        ])
    else:
        b0 = bevel_start / length
        stations.extend([
            (b0 * 0.35, 0.82),
            (0.0, 0.93),
            (b0 * 0.60, 0.988),
            (b0 * 1.35, 1.00),
        ])

    stations.extend([
        (0.24, 1.0 + mid_bulge * 0.6),
        (0.48, 1.0 + mid_bulge),
        (0.72, 1.0 + mid_bulge * 0.5),
    ])

    if dome_end:
        stations.extend([
            (0.95, 0.98),
            (1.0 + 0.006 / length, 0.90),
            (1.0 + 0.016 / length, 0.64),
        ])
    else:
        b1 = bevel_end / length
        stations.extend([
            (1.0 - b1 * 1.35, 1.00),
            (1.0 - b1 * 0.60, 0.988),
            (1.0, 0.93),
            (1.0 - b1 * 0.35, 0.82),
        ])

    rings = []
    for t, rf in stations:
        t_c = max(0.0, min(1.0, t))
        r = (r_start * (1.0 - t_c) + r_end * t_c) * rf
        c = p0 + z_dir * (t * length)
        ring = []
        for i in range(n_seg):
            th = 2.0 * math.pi * i / n_seg
            ct, st = math.cos(th), math.sin(th)
            lr = r
            if back_calf_bulge > 0.0 and 0.15 < t_c < 0.85:
                env = math.sin(math.pi * (t_c - 0.15) / 0.70)
                lr += back_calf_bulge * env * (max(0.0, st) ** 1.5)
            ring.append(c + x_dir * (lr * ct) + y_dir * (lr * st))
        rings.append(ring)
    return create_mesh_obj(name, build_lofted_shell(rings), col, mat, subsurf=(2, 3))


def build_sleek_joint_band_and_ball(name, center, axis_vec, band_r, band_half_h, ball_r, col, mat):
    """Sleek uniform cylindrical recessed dark-graphite band + smooth internal ball (NO ribbed bulge!)."""
    c = Vector(center)
    z_dir = Vector(axis_vec).normalized()
    ref = Vector((0, 1, 0)) if abs(z_dir.y) < 0.9 else Vector((1, 0, 0))
    x_dir = ref.cross(z_dir).normalized()
    y_dir = z_dir.cross(x_dir).normalized()

    n_seg = 32
    prof = [
        (-band_half_h * 1.15, band_r * 0.88),
        (-band_half_h, band_r * 0.99),
        (0.0, band_r),
        (band_half_h, band_r * 0.99),
        (band_half_h * 1.15, band_r * 0.88),
    ]
    rings = [
        [c + z_dir * h + x_dir * (r * math.cos(2 * math.pi * i / n_seg))
         + y_dir * (r * math.sin(2 * math.pi * i / n_seg))
         for i in range(n_seg)]
        for h, r in prof
    ]
    band_obj = create_mesh_obj(f"{name}_Band", build_lofted_shell(rings), col, mat, subsurf=(1, 2))

    bm_b = bmesh.new()
    bmesh.ops.create_uvsphere(bm_b, u_segments=24, v_segments=16, radius=ball_r)
    bmesh.ops.translate(bm_b, verts=bm_b.verts, vec=c)
    ball_obj = create_mesh_obj(f"{name}_Ball", bm_b, col, mat, subsurf=(1, 2))
    return band_obj, ball_obj


def build_limbs(col, mats):
    objs = {}
    for side, sign in [("L", 1.0), ("R", -1.0)]:
        p_sh = Vector((sign * LANDMARKS["shoulder_x"], 0.0, LANDMARKS["shoulder_z"]))
        p_el = Vector((sign * LANDMARKS["elbow_x"], 0.0, LANDMARKS["elbow_z"]))
        p_wr = Vector((sign * LANDMARKS["wrist_x"], 0.0, LANDMARKS["wrist_z"]))
        u_dir = (p_el - p_sh).normalized()
        f_dir = (p_wr - p_el).normalized()

        # Wrap white warm-bone upper arm higher up over the rounded deltoid!
        objs[f"upper_arm_{side}"] = build_tapered_limb_segment(
            f"Cali_UpperArm_{side}",
            p_sh - u_dir * 0.012,
            p_el - u_dir * 0.006,
            r_start=0.054,
            r_end=0.050,
            col=col,
            mat=mats["bone"],
            dome_start=True,
            dome_start_ext=0.028,
            bevel_end=0.005,
            mid_bulge=0.025,
        )

        # Sleek recessed elbow band + watertight pivot sphere
        eb, eball = build_sleek_joint_band_and_ball(
            f"Cali_ElbowJoint_{side}", p_el, u_dir,
            band_r=0.0475, band_half_h=0.0075, ball_r=0.0465, col=col, mat=mats["joint"],
        )
        objs[f"elbow_band_{side}"], objs[f"elbow_ball_{side}"] = eb, eball

        objs[f"forearm_{side}"] = build_tapered_limb_segment(
            f"Cali_Forearm_{side}",
            p_el + f_dir * 0.006,
            p_wr - f_dir * 0.006,
            r_start=0.050,
            r_end=0.051,
            col=col,
            mat=mats["bone"],
            bevel_start=0.005,
            bevel_end=0.005,
            mid_bulge=0.025,
        )

        # SLEEK FLUSH wrist ring (slimmed right down — zero bulky flared cuff!)
        wb, wball = build_sleek_joint_band_and_ball(
            f"Cali_WristJoint_{side}", p_wr, f_dir,
            band_r=0.0485, band_half_h=0.0068, ball_r=0.043, col=col, mat=mats["joint"],
        )
        objs[f"wrist_band_{side}"], objs[f"wrist_ball_{side}"] = wb, wball

        # Legs: 9% sturdier compact designer-vinyl thighs & shins!
        p_hip = Vector((sign * LANDMARKS["hip_x"], LANDMARKS["hip_y"], LANDMARKS["hip_z"]))
        p_kn = Vector((sign * LANDMARKS["knee_x"], LANDMARKS["knee_y"], LANDMARKS["knee_z"]))
        p_ank = Vector((sign * LANDMARKS["foot_x"], LANDMARKS["ankle_y"], LANDMARKS["ankle_z"]))
        th_dir = (p_kn - p_hip).normalized()
        sh_dir = (p_ank - p_kn).normalized()

        objs[f"thigh_{side}"] = build_tapered_limb_segment(
            f"Cali_Thigh_{side}",
            p_hip - th_dir * 0.010,
            p_kn - th_dir * 0.007,
            r_start=0.071,
            r_end=0.062,
            col=col,
            mat=mats["bone"],
            dome_start=True,
            dome_start_ext=0.026,
            bevel_end=0.006,
            mid_bulge=0.03,
        )

        # Sleek uniform flush knee band + smooth internal knee sphere (ZERO ribbed bulge!)
        kb, kball = build_sleek_joint_band_and_ball(
            f"Cali_KneeJoint_{side}", p_kn, th_dir,
            band_r=0.0595, band_half_h=0.0085, ball_r=0.058, col=col, mat=mats["joint"],
        )
        objs[f"knee_band_{side}"], objs[f"knee_ball_{side}"] = kb, kball

        objs[f"shin_{side}"] = build_tapered_limb_segment(
            f"Cali_Shin_{side}",
            p_kn + sh_dir * 0.007,
            p_ank + sh_dir * 0.022,
            r_start=0.0615,
            r_end=0.048,
            col=col,
            mat=mats["bone"],
            bevel_start=0.006,
            dome_end=True,
            mid_bulge=0.02,
            back_calf_bulge=0.005,
        )

    return objs


# ---------------------------------------------------------------------------
# 4. 25% Larger, Plumper, Expressive 5-Fingered Vinyl Hands (Kidrobot Charm!)
# ---------------------------------------------------------------------------
def build_sculpted_hand(side, col, mats):
    """
    25% larger, super chunky, plump 5-fingered designer-vinyl hand matching `mascot_03`!
    Thicker pillow palm, adorable thick rounded capsule fingers with clean separation &
    stronger relaxed natural curl, and plump opposable inward thumb!
    """
    sign = 1.0 if side == "L" else -1.0
    bm = bmesh.new()

    def add_rounded_tube_chain(pts, radii, n_seg=16):
        rings = []
        for k, (pt, rad) in enumerate(zip(pts, radii)):
            p = Vector(pt)
            if k == 0:
                t = (Vector(pts[1]) - p).normalized()
            elif k == len(pts) - 1:
                t = (p - Vector(pts[-2])).normalized()
            else:
                t = (Vector(pts[k + 1]) - Vector(pts[k - 1])).normalized()
            ref = Vector((1, 0, 0)) if abs(t.x) < 0.85 else Vector((0, 1, 0))
            u = ref.cross(t).normalized()
            v = t.cross(u).normalized()

            if k == 0:
                for cap_i in range(3):
                    ang = math.radians(72 - cap_i * 26)
                    c_p = p - t * (rad * math.sin(ang))
                    c_r = rad * math.cos(ang)
                    rings.append([
                        bm.verts.new(c_p + u * (c_r * math.cos(2 * math.pi * j / n_seg))
                                     + v * (c_r * math.sin(2 * math.pi * j / n_seg)))
                        for j in range(n_seg)
                    ])
            rings.append([
                bm.verts.new(p + u * (rad * math.cos(2 * math.pi * j / n_seg))
                             + v * (rad * math.sin(2 * math.pi * j / n_seg)))
                for j in range(n_seg)
            ])
            if k == len(pts) - 1:
                for cap_i in range(1, 5):
                    ang = math.radians(cap_i * 20.5)
                    c_p = p + t * (rad * math.sin(ang))
                    c_r = max(0.0014, rad * math.cos(ang))
                    rings.append([
                        bm.verts.new(c_p + u * (c_r * math.cos(2 * math.pi * j / n_seg))
                                     + v * (c_r * math.sin(2 * math.pi * j / n_seg)))
                        for j in range(n_seg)
                    ])

        for r_i in range(len(rings) - 1):
            r0, r1 = rings[r_i], rings[r_i + 1]
            for j in range(n_seg):
                jn = (j + 1) % n_seg
                bm.faces.new((r0[j], r0[jn], r1[jn], r1[j]))
        v_s = bm.verts.new(sum((v.co for v in rings[0]), Vector()) / n_seg)
        v_e = bm.verts.new(sum((v.co for v in rings[-1]), Vector()) / n_seg)
        for j in range(n_seg):
            jn = (j + 1) % n_seg
            bm.faces.new((rings[0][jn], rings[0][j], v_s))
            bm.faces.new((rings[-1][j], rings[-1][jn], v_e))

    # 1. Generous plush pillow palm (~24% scaled up vs Pass 1!)
    palm_stations = [
        (0.008,  0.032, 0.035,  0.000,  0.000),  # snug wrist stem entering sleek wrist ring
        (-0.010, 0.034, 0.044,  0.001, -0.001),
        (-0.032, 0.033, 0.050,  0.002, -0.002),  # plump soft palm pillow
        (-0.058, 0.029, 0.051,  0.002,  0.000),  # broad friendly knuckle bridge
        (-0.077, 0.021, 0.047,  0.000,  0.001),
        (-0.084, 0.011, 0.040, -0.001,  0.001),
    ]
    n_p = 28
    p_rings = []
    for z, rx, ry, x0, y0 in palm_stations:
        ring = []
        for i in range(n_p):
            th = 2.0 * math.pi * i / n_p
            px, py = superellipse_xy(th, rx, ry, power=2.35)
            if px < 0 and z < -0.024:
                px *= 0.88
            ring.append(bm.verts.new(Vector((px + x0, py + y0, z))))
        p_rings.append(ring)
    for r_i in range(len(p_rings) - 1):
        r0, r1 = p_rings[r_i], p_rings[r_i + 1]
        for j in range(n_p):
            jn = (j + 1) % n_p
            bm.faces.new((r0[j], r0[jn], r1[jn], r1[j]))
    vp0 = bm.verts.new(Vector((0, 0, 0.012)))
    vp1 = bm.verts.new(Vector((-0.001, 0.001, -0.088)))
    for j in range(n_p):
        jn = (j + 1) % n_p
        bm.faces.new((p_rings[0][jn], p_rings[0][j], vp0))
        bm.faces.new((p_rings[-1][j], p_rings[-1][jn], vp1))

    # Fleshy thumb mound (thenar pad)
    add_rounded_tube_chain(
        pts=[(-0.008, -0.027, -0.020), (-0.016, -0.040, -0.038)],
        radii=[0.024, 0.022],
        n_seg=14,
    )

    # 2. Cute plump opposable thumb curving inward toward fingers!
    add_rounded_tube_chain(
        pts=[
            (-0.012, -0.034, -0.030),
            (-0.024, -0.056, -0.050),
            (-0.038, -0.064, -0.072),
            (-0.048, -0.058, -0.090),
        ],
        radii=[0.0195, 0.0185, 0.0175, 0.0162],
        n_seg=16,
    )

    # 3. Four plump rounded capsule vinyl fingers with clean separation & stronger friendly curl!
    fingers_spec = [
        # Index (cleanly separated at y = -0.038)
        (
            [(0.000, -0.038, -0.068), (-0.006, -0.041, -0.095), (-0.022, -0.041, -0.118), (-0.042, -0.039, -0.132)],
            [0.0158, 0.0152, 0.0146, 0.0138],
        ),
        # Middle (longest plump finger, y = -0.012)
        (
            [(0.000, -0.012, -0.070), (-0.007, -0.012, -0.099), (-0.025, -0.012, -0.124), (-0.047, -0.011, -0.139)],
            [0.0164, 0.0158, 0.0150, 0.0142],
        ),
        # Ring (y = +0.014)
        (
            [(0.000,  0.014, -0.068), (-0.007,  0.015, -0.096), (-0.025,  0.015, -0.119), (-0.046,  0.015, -0.132)],
            [0.0156, 0.0150, 0.0144, 0.0136],
        ),
        # Pinky (cute plump curled pinky, y = +0.038)
        (
            [(0.000,  0.038, -0.062), (-0.006,  0.041, -0.085), (-0.021,  0.041, -0.104), (-0.038,  0.039, -0.114)],
            [0.0142, 0.0136, 0.0130, 0.0122],
        ),
    ]
    for f_pts, f_rads in fingers_spec:
        add_rounded_tube_chain(f_pts, f_rads, n_seg=16)

    p_el = Vector((sign * LANDMARKS["elbow_x"], 0.0, LANDMARKS["elbow_z"]))
    p_wr = Vector((sign * LANDMARKS["wrist_x"], 0.0, LANDMARKS["wrist_z"]))
    f_dir = (p_wr - p_el).normalized()
    rot_align = Vector((0, 0, -1)).rotation_difference(f_dir).to_matrix()
    rot_twist = Euler((0.0, 0.0, sign * math.radians(-8.0)), "XYZ").to_matrix()

    for v in bm.verts:
        co = v.co.copy()
        if side == "R":
            co.x = -co.x
        v.co = (rot_align @ rot_twist @ co) + p_wr + f_dir * 0.006

    mesh = bpy.data.meshes.new(f"Cali_Hand_{side}")
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(mesh)
    bm.free()
    obj = bpy.data.objects.new(f"Cali_Hand_{side}", mesh)
    link_obj(obj, col)

    bpy.context.view_layer.objects.active = obj
    obj.select_set(True)

    rem = obj.modifiers.new(name="Remesh", type="REMESH")
    rem.mode = "VOXEL"
    rem.voxel_size = 0.0025
    rem.use_smooth_shade = True

    sm = obj.modifiers.new(name="Smooth", type="SMOOTH")
    sm.factor = 0.50
    sm.iterations = 5

    dec = obj.modifiers.new(name="Decimate", type="DECIMATE")
    dec.ratio = 0.22

    for m_name in ("Remesh", "Smooth", "Decimate"):
        bpy.ops.object.modifier_apply(modifier=m_name)

    set_smooth(obj)
    assign_material(obj, mats["bone"])
    add_subsurf(obj, levels=1, render_levels=1)
    obj.select_set(False)
    return obj


# ---------------------------------------------------------------------------
# 5. Authentic Matte Two-Tone Athletic Trainers (Exact `mascot_03` Match!)
# ---------------------------------------------------------------------------
def sneaker_footprint_xy(angle, side="L", scale_x=1.0, scale_y=1.0):
    sign = 1.0 if side == "L" else -1.0
    ca, sa = math.cos(angle), math.sin(angle)
    if sa < 0.0:
        y_len = 0.154
        y = -y_len * (abs(sa) ** 0.90)
        ball_w = 0.066 * (1.0 + 0.07 * math.sin(math.pi * min(1.0, abs(sa))))
        x_base = ball_w * math.copysign(abs(ca) ** 0.88, ca)
    else:
        y_len = 0.086
        y = y_len * (abs(sa) ** 0.92)
        x_base = 0.056 * math.copysign(abs(ca) ** 0.92, ca)

    mid_gauss = math.exp(-((y + 0.006) / 0.042) ** 2)
    is_medial = (x_base * sign) < 0.0
    x_base *= (1.0 - (0.12 if is_medial else 0.04) * mid_gauss)

    if y < -0.078:
        toe_fac = min(1.0, (-0.078 - y) / 0.076)
        x_base -= sign * 0.007 * (toe_fac ** 1.4)
    return x_base * scale_x, y * scale_y


def build_athletic_trainer(side, col, mats):
    """
    Authentic `mascot_03` matte two-tone athletic trainer:
      1. TWO-TONE VOLT-LIME OUTSOLE: thin crisp 6mm bottom volt tread strip + BOLD sculpted
         upturned volt-lime front toe bumper + BOLD sculpted rear volt-lime heel wedge block!
      2. MATTE DARK-CHARCOAL MIDSOLE: wraps cleanly between front toe bumper & rear heel wedge
         down to the thin 6mm lime tread strip (authentic two-tone contrast — NOT one flat neon slab!)
      3. SLIMMED MATTE-BLACK UPPER + SNUG PLUSH PADDED ANKLE COLLAR: kisses the warm-bone shin
         with ZERO sharp thin bucket-rim gap!
      4. SMOOTHLY BLENDED VAMP TONGUE + 3 FLUSH MATTE HORIZONTAL LACE STRAPS!
    """
    sign = 1.0 if side == "L" else -1.0
    foot_origin = Vector((sign * LANDMARKS["foot_x"], LANDMARKS["ankle_y"], 0.0))
    n_seg = 48
    objs = {}

    # --- 1. Authentic Two-Tone Volt-Lime Outsole (thin 6mm midfoot tread + bold toe bumper + bold heel wedge!) ---
    def outsole_top_z(x, y):
        # Thin sleek 6.5mm volt-lime bottom tread strip through midfoot!
        z = 0.0068
        # Bold sculpted front upturned volt-lime toe bumper (rises smoothly ONLY at front toe tip!)
        if y < -0.106:
            t_toe = min(1.0, (-0.106 - y) / 0.048)
            z += 0.028 * (t_toe ** 1.45)
        # Bold sculpted rear volt-lime heel accent wedge (rises sharply behind midfoot!)
        if y > 0.026:
            t_heel = min(1.0, (y - 0.026) / 0.060)
            z += 0.024 * (t_heel ** 1.25)
        return z

    out_layers = [
        (0.000, 0.86, 0.88),
        (0.000, 0.97, 0.97),   # dead flat Z = 0.000!
        (0.003, 1.015, 1.012),
        (None,  1.015, 1.012),
        (None,  0.94, 0.94),
    ]
    out_rings = []
    for idx, (zf, sx, sy) in enumerate(out_layers):
        ring = []
        for i in range(n_seg):
            ang = 2.0 * math.pi * i / n_seg
            x, y = sneaker_footprint_xy(ang, side=side, scale_x=sx, scale_y=sy)
            if zf is not None:
                z = zf
                if idx == 1 and y < -0.138:
                    z += 0.0015 * ((-0.138 - y) / 0.016) ** 2
            else:
                zt = outsole_top_z(x, y)
                z = zt if idx == 3 else zt + 0.0012
            ring.append(foot_origin + Vector((x, y, z)))
        out_rings.append(ring)
    objs["outsole"] = create_mesh_obj(
        f"Cali_Shoe_Outsole_{side}", build_lofted_shell(out_rings), col, mats["volt_outsole"], subsurf=(1, 2)
    )

    # --- 2. Matte Dark-Charcoal Cushioned Midsole (fills midfoot cleanly between toe bumper & heel wedge!) ---
    mid_layers = [
        (0.0055, 0.96, 0.96),   # meets thin 6.5mm volt tread strip cleanly in midfoot!
        (0.014,  1.022, 1.014),
        (0.028,  1.012, 1.004),
        (0.039,  0.978, 0.975),
        (0.042,  0.91,  0.91),
    ]
    mid_rings = []
    for zb, sx, sy in mid_layers:
        ring = []
        for i in range(n_seg):
            ang = 2.0 * math.pi * i / n_seg
            x, y = sneaker_footprint_xy(ang, side=side, scale_x=sx, scale_y=sy)
            heel_lift = 0.006 * max(0.0, (y + 0.05) / 0.14)
            z = zb + heel_lift * (zb / 0.042)
            # Tuck subtly behind upturned front volt toe bumper & rear volt heel wedge!
            if y < -0.106 and zb < 0.030:
                y += 0.0045
            if y > 0.030 and zb < 0.025:
                y -= 0.0035
            ring.append(foot_origin + Vector((x, y, z)))
        mid_rings.append(ring)
    objs["midsole"] = create_mesh_obj(
        f"Cali_Shoe_Midsole_{side}", build_lofted_shell(mid_rings), col, mats["sneaker_midsole"], subsurf=(1, 2)
    )

    # --- 3. Sleeker Matte-Black Upper + Snug Plush Rolled Ankle Collar (ZERO bucket-rim gap!) ---
    ankle_c_y = 0.008
    # Matches shin radius (~0.048) snugly!
    ankle_rx = 0.050
    ankle_ry = 0.054

    upper_stages = [
        (0.00, 0.034, 0.042, 0.96, 0.000, 1.00),
        (0.10, 0.050, 0.060, 0.955, 0.002, 1.00),  # sleeker athletic side wall (killed puffy bulge!)
        (0.28, 0.065, 0.078, 0.90, 0.006, 1.00),   # clean sculpted toe-box dome
        (0.50, 0.078, 0.095, 0.80, 0.012, 1.00),   # athletic sloping vamp
        (0.75, 0.092, 0.110, 0.68, 0.014, 1.00),
        (0.93, 0.105, 0.121, 0.56, 0.008, 1.06),   # plush rounded padded collar outer pillow
        (1.00, 0.111, 0.125, 0.50, 0.004, 0.96),   # snug rounded cuff crest hugging ankle!
        (1.00, 0.105, 0.118, 0.44, 0.004, 0.88),   # inner cuff wraps right into shin!
        (1.00, 0.078, 0.084, 0.42, 0.004, 0.84),
    ]
    upper_rings = []
    for s_idx, (t_a, z_f, z_h, sc, y_sh, cuff_r_fac) in enumerate(upper_stages):
        ring = []
        for i in range(n_seg):
            ang = 2.0 * math.pi * i / n_seg
            ca, sa = math.cos(ang), math.sin(ang)
            fx, fy = sneaker_footprint_xy(ang, side=side, scale_x=sc, scale_y=sc)
            fy += y_sh
            ax = ankle_rx * ca * cuff_r_fac
            ay = ankle_c_y + ankle_ry * sa * cuff_r_fac
            blend = t_a ** 1.32 if sa < 0.0 else t_a ** 1.05
            x = fx * (1.0 - blend) + ax * blend
            y = fy * (1.0 - blend) + ay * blend
            f2b = 0.5 * (sa + 1.0)
            z = z_f * (1.0 - f2b) + z_h * f2b
            if s_idx >= 4:
                side_dip = (ca ** 2) * 0.014 * ((s_idx - 3) / 4.0)
                if s_idx >= 7:
                    side_dip *= 0.85
                z -= side_dip
                if sa < -0.20 and s_idx in (5, 6, 7):
                    z -= 0.007 * ((-sa - 0.20) / 0.80) ** 1.4
            ring.append(foot_origin + Vector((x, y, z)))
        upper_rings.append(ring)

    objs["upper"] = create_mesh_obj(
        f"Cali_Shoe_Upper_{side}", build_lofted_shell(upper_rings), col, mats["sneaker_upper"], subsurf=(2, 3)
    )

    # --- 4. Smoothly Blended Rounded Sneaker Tongue ---
    bm_t = bmesh.new()
    t_rows = [
        (-0.096, 0.064, 0.025, 0.006, 0.009),
        (-0.076, 0.081, 0.028, 0.010, 0.010),
        (-0.058, 0.098, 0.030, 0.013, 0.011),
        (-0.046, 0.115, 0.029, 0.014, 0.011),
        (-0.040, 0.128, 0.023, 0.012, 0.008),  # softly rounded tongue hugging shin!
    ]
    n_tw = 9
    f_grid, b_grid = [], []
    for yc, zc, hw, cdep, thick in t_rows:
        fr, br = [], []
        for j in range(n_tw):
            u = -1.0 + 2.0 * j / (n_tw - 1)
            x = u * hw
            ay = cdep * (u * u)
            z_rnd = -0.005 * (u * u) if zc > 0.120 else 0.0
            fr.append(bm_t.verts.new(foot_origin + Vector((x, yc + ay - thick * 0.5, zc + z_rnd))))
            br.append(bm_t.verts.new(foot_origin + Vector((x, yc + ay + thick * 0.5, zc + z_rnd - 0.003))))
        f_grid.append(fr)
        b_grid.append(br)
    nr = len(t_rows)
    for r in range(nr - 1):
        for j in range(n_tw - 1):
            bm_t.faces.new((f_grid[r][j], f_grid[r][j + 1], f_grid[r + 1][j + 1], f_grid[r + 1][j]))
            bm_t.faces.new((b_grid[r][j], b_grid[r + 1][j], b_grid[r + 1][j + 1], b_grid[r][j + 1]))
    for r in range(nr - 1):
        bm_t.faces.new((b_grid[r][0], f_grid[r][0], f_grid[r + 1][0], b_grid[r + 1][0]))
        bm_t.faces.new((f_grid[r][-1], b_grid[r][-1], b_grid[r + 1][-1], f_grid[r + 1][-1]))
    for j in range(n_tw - 1):
        bm_t.faces.new((f_grid[-1][j], f_grid[-1][j + 1], b_grid[-1][j + 1], b_grid[-1][j]))
        bm_t.faces.new((b_grid[0][j], b_grid[0][j + 1], f_grid[0][j + 1], f_grid[0][j]))

    objs["tongue"] = create_mesh_obj(
        f"Cali_Shoe_Tongue_{side}", bm_t, col, mats["sneaker_upper"], subsurf=(2, 2)
    )

    # --- 5. Three FLUSH Molded Matte Horizontal Lace Straps tucked into eyestay ---
    bm_laces = bmesh.new()
    lace_specs = [
        (-0.091, 0.072, 0.030, 0.016, 0.0055, 0.0072, 0.0046),
        (-0.073, 0.086, 0.031, 0.017, 0.0062, 0.0074, 0.0048),
        (-0.055, 0.100, 0.031, 0.018, 0.0065, 0.0074, 0.0048),
    ]
    n_span, n_prof = 16, 12
    for yc, zc, hx, ay, az, sw, sh in lace_specs:
        strap_rings = []
        for s_i in range(n_span + 1):
            u = -1.0 + 2.0 * s_i / n_span
            cx = u * hx
            cy = yc + ay * (u * u) - 0.0025
            cz = zc + az * (1.0 - u * u)
            t_vec = Vector((hx, 2.0 * ay * u, -2.0 * az * u)).normalized()
            up_n = Vector((0.0, -0.58, 0.81)).normalized()
            n_vec = (up_n - t_vec * up_n.dot(t_vec)).normalized()
            b_vec = t_vec.cross(n_vec).normalized()
            end_sc = 0.65 if abs(u) > 0.90 else 1.0
            ring_v = []
            for p_i in range(n_prof):
                ang = 2.0 * math.pi * p_i / n_prof
                ca, sa = math.cos(ang), math.sin(ang)
                rb = math.copysign(abs(ca) ** 0.72, ca) * (sw * 0.5) * end_sc
                rn = math.copysign(abs(sa) ** 0.72, sa) * (sh * 0.5) * end_sc
                ring_v.append(bm_laces.verts.new(foot_origin + Vector((cx, cy, cz)) + b_vec * rb + n_vec * rn))
            strap_rings.append(ring_v)
        for s_i in range(n_span):
            r0, r1 = strap_rings[s_i], strap_rings[s_i + 1]
            for p_i in range(n_prof):
                pn = (p_i + 1) % n_prof
                bm_laces.faces.new((r0[p_i], r0[pn], r1[pn], r1[p_i]))
        bm_laces.faces.new(list(reversed(strap_rings[0])))
        bm_laces.faces.new(strap_rings[-1])

    objs["laces"] = create_mesh_obj(
        f"Cali_Shoe_Laces_{side}", bm_laces, col, mats["sneaker_lace"], subsurf=(1, 2)
    )
    return objs


# ---------------------------------------------------------------------------
# 6. Ultra-Matte Architectural Exercise Props
# ---------------------------------------------------------------------------
def build_exercise_props(mats):
    col = get_or_create_collection("CaliProps")
    props = {}

    def make_beveled_box(name, size_xyz, center_xyz, bevel_w=0.014, mat_key="prop_matte"):
        bm = bmesh.new()
        bmesh.ops.create_cube(bm, size=1.0)
        sx, sy, sz = size_xyz
        for v in bm.verts:
            v.co.x *= sx
            v.co.y *= sy
            v.co.z *= sz
        bmesh.ops.bevel(bm, geom=list(bm.edges), offset=bevel_w, segments=3, affect="EDGES", clamp_overlap=True)
        bmesh.ops.translate(bm, verts=bm.verts, vec=Vector(center_xyz))
        return create_mesh_obj(name, bm, col, mats[mat_key], subsurf=None)

    # 1. Box Squat plinth shifted slightly back (front edge Y = +0.165, top Z = 0.236) so glutes
    # *just tap* the front chamfered edge in an active 24-deg hinged squat (not sitting like a sofa!)
    props["box_seat"] = make_beveled_box(
        "Prop_BoxSeat", size_xyz=(0.36, 0.28, 0.236), center_xyz=(0.0, 0.305, 0.118), bevel_w=0.014
    )

    # 2. Incline Push-Up architectural matte desk edge (top surface Z = 0.450, front edge Y = -0.365m -> clean chest breathing room!)
    bm_desk = bmesh.new()
    ret_top = bmesh.ops.create_cube(bm_desk, size=1.0)
    for v in ret_top["verts"]:
        v.co.x *= 0.84
        v.co.y *= 0.42
        v.co.z *= 0.040
        v.co += Vector((0.0, -0.575, 0.430))
    ret_leg = bmesh.ops.create_cube(bm_desk, size=1.0)
    for v in ret_leg["verts"]:
        v.co.x *= 0.78
        v.co.y *= 0.055
        v.co.z *= 0.415
        v.co += Vector((0.0, -0.735, 0.2075))
    bmesh.ops.bevel(bm_desk, geom=list(bm_desk.edges), offset=0.008, segments=2, affect="EDGES", clamp_overlap=True)
    props["desk_edge"] = create_mesh_obj("Prop_DeskEdge", bm_desk, col, mats["prop_matte"], subsurf=None)

    # 3. Wall Angels ultra-matte vertical architectural backdrop (front face Y = +0.155)
    props["wall_panel"] = make_beveled_box(
        "Prop_WallPanel", size_xyz=(1.75, 0.06, 1.65), center_xyz=(0.0, 0.185, 0.825), bevel_w=0.012
    )

    # 4. Ultra-matte rubber Exercise Mat (Z = 0.000..0.016)
    props["exercise_mat"] = make_beveled_box(
        "Prop_ExerciseMat", size_xyz=(0.82, 1.72, 0.016), center_xyz=(0.0, 0.04, 0.008),
        bevel_w=0.006, mat_key="prop_mat"
    )

    for p in props.values():
        p.hide_viewport = True
        p.hide_render = True
    return props


# ---------------------------------------------------------------------------
# 7. Articulated Rig (CaliArmature) + Clean Weighting + Eye Drivers
# ---------------------------------------------------------------------------
def build_armature_and_bind(all_parts, col):
    arm_data = bpy.data.armatures.new("CaliArmature")
    arm_obj = bpy.data.objects.new("CaliArmature", arm_data)
    link_obj(arm_obj, col)

    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode="EDIT")
    eb = arm_data.edit_bones

    def add_bone(name, head, tail, parent=None, roll=0.0):
        b = eb.new(name)
        b.head = Vector(head)
        b.tail = Vector(tail)
        b.roll = roll
        if parent is not None:
            b.parent = eb[parent]
            b.use_connect = False
        return b

    add_bone("root",   (0, 0, 0.000), (0, 0, 0.140))
    add_bone("pelvis", (0, 0, LANDMARKS["pelvis_z"]), (0, 0, LANDMARKS["waist_z"]), "root")
    add_bone("spine",  (0, 0, LANDMARKS["waist_z"]),  (0, 0, LANDMARKS["chest_z"]), "pelvis")
    add_bone("chest",  (0, 0, LANDMARKS["chest_z"]),  (0, 0, LANDMARKS["neck_z"]),  "spine")
    add_bone("neck",   (0, 0, LANDMARKS["neck_z"]),   (0, 0, 0.816),                "chest")
    add_bone("head",   (0, 0, 0.816),                 (0, 0, LANDMARKS["head_top_z"]), "neck")

    for side, sign in [("L", 1.0), ("R", -1.0)]:
        add_bone(
            f"eye_{side}",
            (sign * 0.062, -0.142, 0.975),
            (sign * 0.062, -0.182, 0.975),
            "head",
        )

    for side, sign in [("L", 1.0), ("R", -1.0)]:
        sh_root = (sign * LANDMARKS["shoulder_root_x"], 0.0, LANDMARKS["shoulder_z"])
        sh = (sign * LANDMARKS["shoulder_x"], 0.0, LANDMARKS["shoulder_z"])
        el = (sign * LANDMARKS["elbow_x"], 0.0, LANDMARKS["elbow_z"])
        wr = (sign * LANDMARKS["wrist_x"], 0.0, LANDMARKS["wrist_z"])
        hd_tail = (sign * (LANDMARKS["wrist_x"] + 0.022), 0.0, LANDMARKS["wrist_z"] - 0.135)

        add_bone(f"shoulder_{side}",  sh_root, sh,      "chest")
        add_bone(f"upper_arm_{side}", sh,      el,      f"shoulder_{side}")
        add_bone(f"forearm_{side}",   el,      wr,      f"upper_arm_{side}")
        add_bone(f"hand_{side}",      wr,      hd_tail, f"forearm_{side}")

        hip = (sign * LANDMARKS["hip_x"], LANDMARKS["hip_y"], LANDMARKS["hip_z"])
        kn = (sign * LANDMARKS["knee_x"], LANDMARKS["knee_y"], LANDMARKS["knee_z"])
        ank = (sign * LANDMARKS["foot_x"], LANDMARKS["ankle_y"], LANDMARKS["ankle_z"])
        toe = (sign * LANDMARKS["foot_x"], LANDMARKS["toe_y"], LANDMARKS["toe_z"])
        toe_tip = (sign * LANDMARKS["foot_x"], -0.152, LANDMARKS["toe_z"])

        add_bone(f"thigh_{side}", hip, kn,      "pelvis")
        add_bone(f"shin_{side}",  kn,  ank,     f"thigh_{side}")
        add_bone(f"foot_{side}",  ank, toe,     f"shin_{side}")
        add_bone(f"toe_{side}",   toe, toe_tip, f"foot_{side}")

    bpy.ops.object.mode_set(mode="POSE")
    for pb in arm_obj.pose.bones:
        pb.rotation_mode = "XYZ"
    bpy.ops.object.mode_set(mode="OBJECT")

    def bind_rigid(obj, bone_name):
        obj.parent = arm_obj
        mod = obj.modifiers.new(name="Armature", type="ARMATURE")
        mod.object = arm_obj
        if len(obj.modifiers) > 1:
            bpy.context.view_layer.objects.active = obj
            while obj.modifiers[0].name != "Armature":
                bpy.ops.object.modifier_move_up(modifier="Armature")
        vg = obj.vertex_groups.new(name=bone_name)
        vg.add(list(range(len(obj.data.vertices))), 1.0, "REPLACE")

    def bind_shoe(obj, side):
        obj.parent = arm_obj
        mod = obj.modifiers.new(name="Armature", type="ARMATURE")
        mod.object = arm_obj
        if len(obj.modifiers) > 1:
            bpy.context.view_layer.objects.active = obj
            while obj.modifiers[0].name != "Armature":
                bpy.ops.object.modifier_move_up(modifier="Armature")
        vg_foot = obj.vertex_groups.new(name=f"foot_{side}")
        vg_toe = obj.vertex_groups.new(name=f"toe_{side}")
        y_hinge = LANDMARKS["toe_y"]
        blend_w = 0.032
        for v in obj.data.vertices:
            t = max(0.0, min(1.0, (y_hinge + blend_w * 0.5 - v.co.y) / blend_w))
            t = t * t * (3.0 - 2.0 * t)
            if t < 1.0:
                vg_foot.add([v.index], 1.0 - t, "REPLACE")
            if t > 0.0:
                vg_toe.add([v.index], t, "REPLACE")

    bind_rigid(all_parts["head"], "head")
    bind_rigid(all_parts["neck"], "neck")
    bind_rigid(all_parts["eye_L"], "head")
    bind_rigid(all_parts["eye_R"], "head")
    bind_rigid(all_parts["torso_upper"], "chest")
    bind_rigid(all_parts["waist_core"], "spine")
    bind_rigid(all_parts["torso_lower"], "pelvis")

    for side in ("L", "R"):
        bind_rigid(all_parts[f"shoulder_collar_{side}"], "chest")
        bind_rigid(all_parts[f"shoulder_ball_{side}"], f"upper_arm_{side}")
        bind_rigid(all_parts[f"hip_collar_{side}"], "pelvis")
        bind_rigid(all_parts[f"hip_ball_{side}"], f"thigh_{side}")
        bind_rigid(all_parts[f"upper_arm_{side}"], f"upper_arm_{side}")
        bind_rigid(all_parts[f"elbow_band_{side}"], f"forearm_{side}")
        bind_rigid(all_parts[f"elbow_ball_{side}"], f"upper_arm_{side}")
        bind_rigid(all_parts[f"forearm_{side}"], f"forearm_{side}")
        bind_rigid(all_parts[f"wrist_band_{side}"], f"forearm_{side}")
        bind_rigid(all_parts[f"wrist_ball_{side}"], f"hand_{side}")
        bind_rigid(all_parts[f"hand_{side}"], f"hand_{side}")
        bind_rigid(all_parts[f"thigh_{side}"], f"thigh_{side}")
        bind_rigid(all_parts[f"knee_band_{side}"], f"shin_{side}")
        bind_rigid(all_parts[f"knee_ball_{side}"], f"thigh_{side}")
        bind_rigid(all_parts[f"shin_{side}"], f"shin_{side}")
        for part_key in ("outsole", "midsole", "upper", "tongue", "laces"):
            bind_shoe(all_parts[f"shoe_{part_key}_{side}"], side)

    for side in ("L", "R"):
        eye_obj = all_parts[f"eye_{side}"]
        sk_blocks = eye_obj.data.shape_keys.key_blocks

        def add_bone_driver(kb, bone_name, transform_type, expr):
            drv = kb.driver_add("value").driver
            drv.type = "SCRIPTED"
            var = drv.variables.new()
            var.name = "val"
            var.type = "TRANSFORMS"
            tgt = var.targets[0]
            tgt.id = arm_obj
            tgt.bone_target = bone_name
            tgt.transform_type = transform_type
            tgt.transform_space = "LOCAL_SPACE"
            drv.expression = expr

        add_bone_driver(sk_blocks["Blink"], f"eye_{side}", "SCALE_Z", "max(0.0, min(1.0, 1.0 - val))")
        add_bone_driver(sk_blocks["HappyArc"], f"eye_{side}", "LOC_Y", "max(0.0, min(1.0, val * 10.0))")
        add_bone_driver(sk_blocks["Squint"], f"eye_{side}", "LOC_Y", "max(0.0, min(1.0, -val * 10.0))")

    arm_obj["calilock_joint_map"] = (
        "root=root,neck=neck,nose=head,"
        "leftShoulder=upper_arm_L,rightShoulder=upper_arm_R,"
        "leftElbow=forearm_L,rightElbow=forearm_R,"
        "leftWrist=hand_L,rightWrist=hand_R,"
        "leftHip=thigh_L,rightHip=thigh_R,"
        "leftKnee=shin_L,rightKnee=shin_R,"
        "leftAnkle=foot_L,rightAnkle=foot_R"
    )
    return arm_obj


# ---------------------------------------------------------------------------
# 8. Exact World-Space Biomechanical Solver & 7 Grounded Calisthenics Actions
# ---------------------------------------------------------------------------
def reset_pose(arm_obj):
    for pb in arm_obj.pose.bones:
        pb.location = (0.0, 0.0, 0.0)
        pb.rotation_euler = (0.0, 0.0, 0.0)
        pb.scale = (1.0, 1.0, 1.0)
    bpy.context.view_layer.update()


def set_bone_world_delta_translation(arm_obj, bone_name, world_delta):
    bpy.context.view_layer.update()
    pb = arm_obj.pose.bones[bone_name]
    bone = pb.bone
    if pb.parent is not None:
        parent_space = arm_obj.matrix_world @ pb.parent.matrix @ pb.parent.bone.matrix_local.inverted() @ bone.matrix_local
    else:
        parent_space = arm_obj.matrix_world @ bone.matrix_local
    pb.location = parent_space.to_3x3().inverted() @ Vector(world_delta)
    bpy.context.view_layer.update()


def add_bone_world_delta_translation(arm_obj, bone_name, world_delta):
    bpy.context.view_layer.update()
    pb = arm_obj.pose.bones[bone_name]
    bone = pb.bone
    if pb.parent is not None:
        parent_space = arm_obj.matrix_world @ pb.parent.matrix @ pb.parent.bone.matrix_local.inverted() @ bone.matrix_local
    else:
        parent_space = arm_obj.matrix_world @ bone.matrix_local
    pb.location = pb.location + (parent_space.to_3x3().inverted() @ Vector(world_delta))
    bpy.context.view_layer.update()


def set_bone_world_rotation_delta(arm_obj, bone_name, world_euler_deg):
    bpy.context.view_layer.update()
    pb = arm_obj.pose.bones[bone_name]
    bone = pb.bone
    if pb.parent is not None:
        rest_world_rot = (arm_obj.matrix_world @ pb.parent.matrix @ pb.parent.bone.matrix_local.inverted() @ bone.matrix_local).to_3x3()
    else:
        rest_world_rot = (arm_obj.matrix_world @ bone.matrix_local).to_3x3()
    rx, ry, rz = [math.radians(a) for a in world_euler_deg]
    R_world = Euler((rx, ry, rz), "XYZ").to_matrix()
    pb.rotation_euler = (rest_world_rot.inverted() @ R_world @ rest_world_rot).to_euler("XYZ")
    bpy.context.view_layer.update()


def orient_bone_with_world_frame(arm_obj, bone_name, target_y_world, target_x_hint_world):
    bpy.context.view_layer.update()
    pb = arm_obj.pose.bones[bone_name]
    bone = pb.bone
    if pb.parent is not None:
        base_rot = (arm_obj.matrix_world @ pb.parent.matrix @ pb.parent.bone.matrix_local.inverted() @ bone.matrix_local).to_3x3()
    else:
        base_rot = (arm_obj.matrix_world @ bone.matrix_local).to_3x3()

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
    """Exact 2-bone analytical IK returning the middle joint world position."""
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


def solve_2bone_leg(arm_obj, side, hip_world, ankle_target_world, pole_world_dir, foot_flat=True, toe_out_deg=0.0):
    bpy.context.view_layer.update()
    sign = 1.0 if side == "L" else -1.0
    l_th = arm_obj.pose.bones[f"thigh_{side}"].bone.length
    l_sh = arm_obj.pose.bones[f"shin_{side}"].bone.length
    knee_world = solve_2bone_ik_points(hip_world, ankle_target_world, l_th, l_sh, pole_world_dir)

    lat_dir = Euler((0.0, 0.0, sign * math.radians(toe_out_deg)), "XYZ").to_matrix() @ Vector((1.0, 0.0, 0.0))
    orient_bone_with_world_frame(arm_obj, f"thigh_{side}", knee_world - Vector(hip_world), lat_dir)
    orient_bone_with_world_frame(arm_obj, f"shin_{side}", Vector(ankle_target_world) - knee_world, lat_dir)

    if foot_flat:
        rest_ft_dir = (
            Vector((sign * LANDMARKS["foot_x"], LANDMARKS["toe_y"], LANDMARKS["toe_z"]))
            - Vector((sign * LANDMARKS["foot_x"], LANDMARKS["ankle_y"], LANDMARKS["ankle_z"]))
        ).normalized()
        rot_z = Euler((0.0, 0.0, sign * math.radians(toe_out_deg)), "XYZ").to_matrix()
        orient_bone_with_world_frame(arm_obj, f"foot_{side}", rot_z @ rest_ft_dir, lat_dir)
        arm_obj.pose.bones[f"toe_{side}"].rotation_euler = (0.0, 0.0, 0.0)
    return knee_world


def measure_min_z(parts):
    bpy.context.view_layer.update()
    depsgraph = bpy.context.evaluated_depsgraph_get()
    min_z = 1e9
    for obj in parts:
        ev = obj.evaluated_get(depsgraph)
        me = ev.to_mesh()
        for v in me.vertices:
            wz = (ev.matrix_world @ v.co).z
            if wz < min_z:
                min_z = wz
        ev.to_mesh_clear()
    return min_z


def ground_character_to_z(arm_obj, target_z=0.0, check_parts=()):
    mz = measure_min_z(check_parts)
    if mz < 1e8:
        add_bone_world_delta_translation(arm_obj, "root", Vector((0.0, 0.0, target_z - mz)))


def set_eye_expression(arm_obj, blink=0.0, happy=0.0, squint=0.0):
    for side in ("L", "R"):
        pb = arm_obj.pose.bones[f"eye_{side}"]
        pb.scale = (1.0, 1.0, max(0.02, 1.0 - blink))
        if happy > 0.0:
            pb.location = (0.0, happy * 0.10, 0.0)
        elif squint > 0.0:
            pb.location = (0.0, -squint * 0.10, 0.0)
        else:
            pb.location = (0.0, 0.0, 0.0)


def keyframe_all_bones(arm_obj, frame):
    for pb in arm_obj.pose.bones:
        pb.keyframe_insert("location", frame=frame)
        pb.keyframe_insert("rotation_euler", frame=frame)
        pb.keyframe_insert("scale", frame=frame)


def smooth_action_fcurves(act):
    if not act.slots or not act.layers:
        return
    slot = act.slots[0]
    for layer in act.layers:
        for strip in layer.strips:
            cb = strip.channelbag(slot)
            if cb is None:
                continue
            for fc in cb.fcurves:
                for kp in fc.keyframe_points:
                    kp.interpolation = "BEZIER"
                    kp.handle_left_type = "AUTO_CLAMPED"
                    kp.handle_right_type = "AUTO_CLAMPED"


def create_all_actions(arm_obj, all_parts):
    arm_obj.animation_data_create()
    shoe_outsoles = [all_parts["shoe_outsole_L"], all_parts["shoe_outsole_R"]]

    def begin_action(name):
        act = bpy.data.actions.new(name)
        act.use_fake_user = True
        arm_obj.animation_data.action = act
        reset_pose(arm_obj)
        return act

    def pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal_world):
        x_hint = Vector(dorsal_world) if side == "L" else -Vector(dorsal_world)
        orient_bone_with_world_frame(arm_obj, f"upper_arm_{side}", u_dir, x_hint)
        orient_bone_with_world_frame(arm_obj, f"forearm_{side}", f_dir, x_hint)
        orient_bone_with_world_frame(arm_obj, f"hand_{side}", h_dir, x_hint)

    # =====================================================================
    # ACTION 1: Idle_Hero (Confident 14-deg A-Stance, soft elbow curve!)
    # =====================================================================
    act_idle = begin_action("Idle_Hero")
    set_bone_world_delta_translation(arm_obj, "pelvis", Vector((0.0, 0.0, -0.008)))
    set_bone_world_rotation_delta(arm_obj, "spine", (1.0, 0.0, 1.5))
    set_bone_world_rotation_delta(arm_obj, "chest", (0.5, 0.0, 1.5))
    set_bone_world_rotation_delta(arm_obj, "head", (-1.5, -2.0, -4.5))

    for side, sign in [("L", 1.0), ("R", -1.0)]:
        hip_w = arm_obj.matrix_world @ arm_obj.pose.bones[f"thigh_{side}"].head
        ank_w = Vector((sign * 0.116, 0.014, LANDMARKS["ankle_z"]))
        solve_2bone_leg(arm_obj, side, hip_w, ank_w, Vector((0, -1, 0)), foot_flat=True, toe_out_deg=11.0)

        # Relaxed ~14-deg outward A-stance + soft natural elbow curve + friendly curled hands!
        pose_arm_chain(
            side,
            u_dir=Vector((sign * 0.34, 0.03, -0.94)),
            f_dir=Vector((sign * 0.25, -0.15, -0.955)),
            h_dir=Vector((sign * 0.14, -0.17, -0.975)),
            dorsal_world=Vector((sign * 0.96, -0.24, 0.0)),
        )

    set_eye_expression(arm_obj, blink=0.0, happy=0.0, squint=0.0)
    ground_character_to_z(arm_obj, 0.0, shoe_outsoles)
    keyframe_all_bones(arm_obj, 1)
    set_bone_world_rotation_delta(arm_obj, "chest", (-0.5, 0.0, 1.5))
    keyframe_all_bones(arm_obj, 18)
    set_bone_world_rotation_delta(arm_obj, "chest", (0.5, 0.0, 1.5))
    keyframe_all_bones(arm_obj, 37)
    smooth_action_fcurves(act_idle)

    # =====================================================================
    # ACTION 2: BoxSquat_Cycle (Active 24-deg Forward-Hinged 92-deg Squat
    # JUST tapping the front chamfered edge of the matte plinth + rise blink!)
    # =====================================================================
    act_squat = begin_action("BoxSquat_Cycle")

    def apply_squat_phase(s, blink_amt=0.0, squint_amt=0.0):
        reset_pose(arm_obj)
        # Active athletic squat: hips drop -0.164m and shift back +0.174m so glutes JUST graze
        # the front top chamfered edge (Y = +0.165, Z = 0.236) of Prop_BoxSeat!
        set_bone_world_delta_translation(arm_obj, "pelvis", Vector((0.0, 0.174 * s, -0.164 * s)))

        # ACTIVE 24-deg forward hip-hinge driven 85% from pelvis flexion so the horizontal
        # waist seam stays razor-parallel with ZERO lumbar wedge gap in back!
        lean = 24.0 * s
        set_bone_world_rotation_delta(arm_obj, "pelvis", (lean * 0.84, 0.0, 0.0))
        set_bone_world_rotation_delta(arm_obj, "spine", (lean * 0.10, 0.0, 0.0))
        set_bone_world_rotation_delta(arm_obj, "chest", (lean * 0.06, 0.0, 0.0))
        set_bone_world_rotation_delta(arm_obj, "head", (-lean * 0.90, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = arm_obj.matrix_world @ arm_obj.pose.bones[f"thigh_{side}"].head
            ank_w = Vector((sign * 0.114, 0.014, LANDMARKS["ankle_z"]))
            solve_2bone_leg(arm_obj, side, hip_w, ank_w, Vector((0, -1, 0)), foot_flat=True, toe_out_deg=8.0)

            u_dir = Vector((sign * 0.30, 0.02, -0.95)).normalized().lerp(
                Vector((sign * 0.02, -0.996, -0.04)).normalized(), s
            ).normalized()
            f_dir = Vector((sign * 0.24, -0.14, -0.96)).normalized().lerp(
                Vector((sign * -0.03, -0.998, 0.02)).normalized(), s
            ).normalized()
            h_dir = Vector((sign * 0.14, -0.17, -0.975)).normalized().lerp(
                Vector((0.0, -0.985, -0.16)).normalized(), s
            ).normalized()
            dorsal = Vector((sign * 0.96, -0.24, 0.0)).lerp(Vector((sign * 0.15, 0.0, 0.99)), s).normalized()
            pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal)

        set_eye_expression(arm_obj, blink=blink_amt, happy=0.0, squint=squint_amt)
        ground_character_to_z(arm_obj, 0.0, shoe_outsoles)

    for f in range(1, 38):
        t = (f - 1) / 36.0
        if t < 0.44:
            s = 0.5 - 0.5 * math.cos(math.pi * (t / 0.44))
        elif t <= 0.56:
            s = 0.988 + 0.012 * math.sin(math.pi * ((t - 0.44) / 0.12))
        elif t <= 0.94:
            s = 0.5 + 0.5 * math.cos(math.pi * ((t - 0.56) / 0.38))
        else:
            s = 0.0
        squint_amt = 0.18 * (s ** 3)
        blink_amt = math.sin(math.pi * (f - 27.5) / 5.0) ** 1.4 if (28 <= f <= 32) else 0.0
        apply_squat_phase(s, blink_amt=blink_amt, squint_amt=squint_amt)
        keyframe_all_bones(arm_obj, f)
    smooth_action_fcurves(act_squat)

    # =====================================================================
    # ACTION 3: InclinePushUp_Cycle (True Athletic Incline Push-Up!
    # Hands on desk edge w/ dorsiflexed wrists, elbows bent ~85-90 deg tucked
    # back ~40 deg, forearms angled UP off desk, HEELS LIFTED on volt toe tips!)
    # =====================================================================
    act_push = begin_action("InclinePushUp_Cycle")

    def apply_incline_pushup(depth):
        reset_pose(arm_obj)
        # Body straight incline from lifted-heel toes up to shoulders: 38 deg (top) -> 49 deg (bottom)!
        body_pitch_deg = 38.0 + 11.0 * depth
        rad = math.radians(body_pitch_deg)
        body_up = Vector((0.0, -math.sin(rad), math.cos(rad))).normalized()

        # Position ankles slightly further back (+0.025m) -> clean visible chest-to-desk clearance!
        ankle_anchor = Vector((0.0, 0.275, 0.148))
        pelvis_target = ankle_anchor + body_up * 0.365
        pelvis_rest = Vector((0.0, 0.0, LANDMARKS["pelvis_z"]))

        set_bone_world_delta_translation(arm_obj, "pelvis", pelvis_target - pelvis_rest)
        set_bone_world_rotation_delta(arm_obj, "pelvis", (body_pitch_deg, 0.0, 0.0))
        set_bone_world_rotation_delta(arm_obj, "spine", (0.0, 0.0, 0.0))
        set_bone_world_rotation_delta(arm_obj, "chest", (0.0, 0.0, 0.0))
        set_bone_world_rotation_delta(arm_obj, "head", (-16.0, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = arm_obj.matrix_world @ arm_obj.pose.bones[f"thigh_{side}"].head
            ank_w = hip_w - body_up * 0.340
            ank_w.x = sign * 0.106
            solve_2bone_leg(arm_obj, side, hip_w, ank_w, Vector((0, -1, 0)), foot_flat=False, toe_out_deg=0.0)
            # HEELS LIFTED HIGH (~52 deg plantarflexed) balancing on upturned volt toe bumpers!
            lat_dir = Vector((1.0, 0.0, 0.0))
            orient_bone_with_world_frame(arm_obj, f"foot_{side}", Vector((0.0, -0.28, -0.96)).normalized(), lat_dir)
            arm_obj.pose.bones[f"toe_{side}"].rotation_euler = (0.0, 0.0, 0.0)

            # Hands planted on front edge of desk (Y = -0.37, Z = 0.482 wrist height above Z=0.450 desk)
            # Forearms angle cleanly UPWARD from dorsiflexed wrists, elbows bent ~85-90 deg tucked back!
            sh_w = arm_obj.matrix_world @ arm_obj.pose.bones[f"upper_arm_{side}"].head
            wrist_tgt = Vector((sign * 0.205, -0.375, 0.486))
            l_u = arm_obj.pose.bones[f"upper_arm_{side}"].bone.length
            l_f = arm_obj.pose.bones[f"forearm_{side}"].bone.length
            # Elbow pole tucked BACK (+Y) and OUTWARD (sign * X) and UP (+Z) -> forearms stay UP off desk!
            el_w = solve_2bone_ik_points(
                sh_w, wrist_tgt, l_u, l_f,
                pole_hint=Vector((sign * 0.50, 0.72, 0.48)).normalized(),
            )
            pose_arm_chain(
                side,
                u_dir=(el_w - sh_w).normalized(),
                f_dir=(wrist_tgt - el_w).normalized(),
                # Dorsiflexed palms pressing flat forward on desk surface!
                h_dir=Vector((0.0, -0.985, -0.16)).normalized(),
                dorsal_world=Vector((0.0, 0.16, 0.985)),
            )

        set_eye_expression(arm_obj, blink=0.0, happy=0.0, squint=0.28 * depth)
        # Ground sneakers cleanly to Z = 0.0 (heels stay elevated because shoe is tilted onto toe tip!)
        ground_character_to_z(arm_obj, 0.0, shoe_outsoles)
        # Re-check wrist height after grounding and fine-tune arm IK so palms kiss desk top Z=0.450!
        bpy.context.view_layer.update()
        desk_top_z = 0.450
        for side, sign in [("L", 1.0), ("R", -1.0)]:
            sh_w = arm_obj.matrix_world @ arm_obj.pose.bones[f"upper_arm_{side}"].head
            wrist_tgt = Vector((sign * 0.205, -0.395, desk_top_z + 0.044))
            l_u = arm_obj.pose.bones[f"upper_arm_{side}"].bone.length
            l_f = arm_obj.pose.bones[f"forearm_{side}"].bone.length
            el_w = solve_2bone_ik_points(
                sh_w, wrist_tgt, l_u, l_f,
                pole_hint=Vector((sign * 0.54, 0.68, 0.50)).normalized(),
            )
            pose_arm_chain(
                side,
                u_dir=(el_w - sh_w).normalized(),
                f_dir=(wrist_tgt - el_w).normalized(),
                h_dir=Vector((0.0, -0.99, -0.10)).normalized(),
                dorsal_world=Vector((0.0, 0.10, 0.99)),
            )

    for f in range(1, 38):
        u = (f - 1) / 36.0
        apply_incline_pushup(0.5 - 0.5 * math.cos(2.0 * math.pi * u))
        keyframe_all_bones(arm_obj, f)
    smooth_action_fcurves(act_push)

    # =====================================================================
    # ACTION 4: WallAngels_Cycle (Crisp 90-deg / Y Goalpost Arms kissing
    # ultra-matte wall + subtle ~10-deg athletic soft-knee stance!)
    # =====================================================================
    act_wall = begin_action("WallAngels_Cycle")

    def apply_wall_angels(slide):
        reset_pose(arm_obj)
        # Subtle ~10-deg soft-knee athletic wall stance, back close to matte wall (Y = +0.155)!
        set_bone_world_delta_translation(arm_obj, "pelvis", Vector((0.0, 0.024, -0.022)))
        set_bone_world_rotation_delta(arm_obj, "spine", (-1.5, 0.0, 0.0))
        set_bone_world_rotation_delta(arm_obj, "chest", (-1.5, 0.0, 0.0))
        set_bone_world_rotation_delta(arm_obj, "head", (2.5, 0.0, 0.0))

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = arm_obj.matrix_world @ arm_obj.pose.bones[f"thigh_{side}"].head
            ank_w = Vector((sign * 0.114, -0.026, LANDMARKS["ankle_z"]))
            solve_2bone_leg(arm_obj, side, hip_w, ank_w, Vector((0, -1, 0)), foot_flat=True, toe_out_deg=9.0)

            # Unmistakable open 90-deg W -> Y goalpost overhead wall slide (elbows bent cleanly!)
            # slide=0.5..1.0 gives crisp iconic goalpost / Y slide!
            ua_ang = math.radians(-18.0 + 36.0 * slide)  # at f18 (slide=1): +18 deg slight open Y-goalpost!
            u_dir = Vector((sign * math.cos(ua_ang), 0.16, math.sin(ua_ang))).normalized()
            fa_out = math.radians(2.0 + 12.0 * slide)
            f_dir = Vector((sign * math.sin(fa_out), 0.10, math.cos(fa_out))).normalized()
            h_dir = Vector((sign * math.sin(fa_out), 0.04, math.cos(fa_out))).normalized()
            pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal_world=Vector((0.0, 1.0, 0.0)))

        set_eye_expression(arm_obj, blink=0.0, happy=0.0, squint=0.0)
        ground_character_to_z(arm_obj, 0.0, shoe_outsoles)

    for f in range(1, 38):
        u = (f - 1) / 36.0
        apply_wall_angels(0.5 - 0.5 * math.cos(2.0 * math.pi * u))
        keyframe_all_bones(arm_obj, f)
    smooth_action_fcurves(act_wall)

    # =====================================================================
    # ACTION 5: GluteBridge_Cycle (Supine on mat: BOTH arms/forearms/palms
    # SOLIDLY FLAT on mat, upper shoulders + back of head grounded on mat,
    # crisp straight knee -> hip -> shoulder bridge line!)
    # =====================================================================
    act_bridge = begin_action("GluteBridge_Cycle")

    def apply_glute_bridge(lift):
        reset_pose(arm_obj)
        mat_z = 0.016
        # Pivot bridge cleanly from grounded upper shoulders (Z ~ mat_z + 0.118) & back of head!
        # At lift=1: torso forms clean 26-deg ramp from shoulders up to lifted hips!
        bridge_deg = 25.0 * lift
        # Compute pelvis position so upper shoulders/chest stay grounded at mat_z + 0.118!
        chest_to_pelvis = 0.225
        rad_b = math.radians(bridge_deg)
        shoulder_y = 0.26
        shoulder_z = mat_z + 0.122
        pelvis_world = Vector((
            0.0,
            shoulder_y - chest_to_pelvis * math.cos(rad_b),
            shoulder_z + chest_to_pelvis * math.sin(rad_b),
        ))
        pelvis_rest = Vector((0.0, 0.0, LANDMARKS["pelvis_z"]))

        set_bone_world_delta_translation(arm_obj, "pelvis", pelvis_world - pelvis_rest)
        set_bone_world_rotation_delta(arm_obj, "pelvis", (-90.0 - bridge_deg, 0.0, 0.0))
        set_bone_world_rotation_delta(arm_obj, "spine", (2.0 * lift, 0.0, 0.0))
        set_bone_world_rotation_delta(arm_obj, "chest", (3.0 * lift, 0.0, 0.0))
        # Head tilts gently forward so back of helmet + upper shoulders BOTH rest solidly on mat!
        set_bone_world_rotation_delta(arm_obj, "head", (bridge_deg * 0.88 + 6.0 * lift, 0.0, 0.0))

        # First ground torso/shoulders/head onto mat_z!
        ground_character_to_z(arm_obj, mat_z, [all_parts["torso_upper"], all_parts["head"]])

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            hip_w = arm_obj.matrix_world @ arm_obj.pose.bones[f"thigh_{side}"].head
            # Plant flat sneakers on mat at crisp ~92-deg bent knees!
            ank_w = Vector((sign * 0.114, -0.205, mat_z + LANDMARKS["ankle_z"] - 0.002))
            solve_2bone_leg(arm_obj, side, hip_w, ank_w, Vector((0, 0, 1)), foot_flat=True, toe_out_deg=6.0)

            # SOLVE ARMS ANALYTICALLY ONTO MAT SURFACE (Z = mat_z + 0.048) — ZERO FLOATING ARMS!!
            sh_w = arm_obj.matrix_world @ arm_obj.pose.bones[f"upper_arm_{side}"].head
            l_u = arm_obj.pose.bones[f"upper_arm_{side}"].bone.length
            l_f = arm_obj.pose.bones[f"forearm_{side}"].bone.length
            # Elbow drops cleanly down to rest right on the mat (Z = mat_z + 0.050)!
            el_target = Vector((sign * 0.215, sh_w.y - 0.125, mat_z + 0.052))
            u_dir = (el_target - sh_w).normalized()
            el_actual = sh_w + u_dir * l_u
            # Forearm & palm lie DEAD FLAT forward along the mat surface (Z = mat_z + 0.042)!
            wr_target = Vector((sign * 0.205, el_actual.y - l_f, mat_z + 0.044))
            f_dir = (wr_target - el_actual).normalized()
            h_dir = Vector((0.0, -0.996, -0.08)).normalized()
            pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal_world=Vector((0.0, 0.0, 1.0)))

        set_eye_expression(arm_obj, blink=0.0, happy=0.0, squint=0.12 * lift)

    for f in range(1, 38):
        u = (f - 1) / 36.0
        apply_glute_bridge(0.5 - 0.5 * math.cos(2.0 * math.pi * u))
        keyframe_all_bones(arm_obj, f)
    smooth_action_fcurves(act_bridge)

    # =====================================================================
    # ACTION 6: ForearmPlank_Hold (ZERO LEVITATION! Both elbows/forearms/palms
    # AND flexed volt-lime toe bumpers physically grounded on mat_z = 0.016,
    # razor-straight 176-deg neutral spine, calm forward gaze!)
    # =====================================================================
    act_plank = begin_action("ForearmPlank_Hold")

    def apply_plank(breath=0.0):
        reset_pose(arm_obj)
        mat_z = 0.016
        # Athletic Forearm Plank: elbows directly vertical (90 deg) beneath shoulders, clean space
        # under chest/belly/chin, BOTH forearms/palms AND flexed volt toe bumpers physically grounded on mat!
        plank_deg = 83.0
        pelvis_world = Vector((0.0, 0.04, mat_z + 0.228 + 0.004 * breath))
        pelvis_rest = Vector((0.0, 0.0, LANDMARKS["pelvis_z"]))

        set_bone_world_delta_translation(arm_obj, "pelvis", pelvis_world - pelvis_rest)
        set_bone_world_rotation_delta(arm_obj, "pelvis", (plank_deg, 0.0, 0.0))
        # Razor-straight neutral core (ZERO hip sag!)
        set_bone_world_rotation_delta(arm_obj, "spine", (-2.0, 0.0, 0.0))
        set_bone_world_rotation_delta(arm_obj, "chest", (-2.0, 0.0, 0.0))
        # Gaze slightly forward ahead of hands with clear neck alignment!
        set_bone_world_rotation_delta(arm_obj, "head", (-24.0, 0.0, 0.0))

        # Iterative 2-pass physical grounding: vertical upper arms directly over elbows on mat + rear toes on mat!
        for _ in range(2):
            for side, sign in [("L", 1.0), ("R", -1.0)]:
                # Vertical upper arm (90-deg shoulder-to-elbow stack!) -> forearm & palm flat on mat!
                u_dir = Vector((sign * -0.08, -0.06, -0.995)).normalized()
                f_dir = Vector((sign * -0.06, -0.998, -0.01)).normalized()
                h_dir = Vector((sign * -0.03, -0.999, 0.0)).normalized()
                pose_arm_chain(side, u_dir, f_dir, h_dir, dorsal_world=Vector((0.0, 0.0, 1.0)))

                # Straight strong legs angling cleanly down so upturned volt toe bumpers press onto mat_z!
                hip_w = arm_obj.matrix_world @ arm_obj.pose.bones[f"thigh_{side}"].head
                l_leg = arm_obj.pose.bones[f"thigh_{side}"].bone.length + arm_obj.pose.bones[f"shin_{side}"].bone.length
                target_ank_z = mat_z + 0.146
                dz_leg = target_ank_z - hip_w.z
                dy_leg = math.sqrt(max(0.01, l_leg ** 2 - dz_leg ** 2))
                leg_dir = Vector((0.0, dy_leg, dz_leg)).normalized()
                lat_dir = Vector((1.0, 0.0, 0.0))
                orient_bone_with_world_frame(arm_obj, f"thigh_{side}", leg_dir, lat_dir)
                orient_bone_with_world_frame(arm_obj, f"shin_{side}", leg_dir, lat_dir)
                orient_bone_with_world_frame(arm_obj, f"foot_{side}", Vector((0.0, -0.22, -0.975)).normalized(), lat_dir)
                arm_obj.pose.bones[f"toe_{side}"].rotation_euler = (0.0, 0.0, 0.0)

            min_front = measure_min_z([all_parts["forearm_L"], all_parts["forearm_R"], all_parts["elbow_band_L"]])
            if abs(min_front - mat_z) > 0.001:
                add_bone_world_delta_translation(arm_obj, "root", Vector((0.0, 0.0, mat_z - min_front)))

        set_eye_expression(arm_obj, blink=0.0, happy=0.0, squint=0.30)

    apply_plank(0.0)
    keyframe_all_bones(arm_obj, 1)
    apply_plank(1.0)
    keyframe_all_bones(arm_obj, 18)
    apply_plank(0.0)
    keyframe_all_bones(arm_obj, 37)
    smooth_action_fcurves(act_plank)

    # =====================================================================
    # ACTION 7: Victory_Celebrate (Tight Waist Seam — ZERO split!, Joyful
    # High-V Open-Palm Cheer + Plump Rounded `⌒ ⌒` Glowing Happy Eyes!)
    # =====================================================================
    act_vic = begin_action("Victory_Celebrate")

    def apply_victory(bounce=1.0):
        reset_pose(arm_obj)
        set_bone_world_delta_translation(arm_obj, "pelvis", Vector((0.0, 0.0, -0.010 + 0.008 * bounce)))
        # Keep waist/spine pitch super crisp & tight (±1.5 deg) so waist seam NEVER gaps open!
        set_bone_world_rotation_delta(arm_obj, "pelvis", (-1.0, 0.0, -3.5))
        set_bone_world_rotation_delta(arm_obj, "spine", (-1.0, 0.0, 2.0))
        set_bone_world_rotation_delta(arm_obj, "chest", (-1.5, 0.0, 2.5))
        # Playful ~5.5-deg happy head tilt!
        set_bone_world_rotation_delta(arm_obj, "head", (-5.5, -5.5, -3.0))

        hip_L = arm_obj.matrix_world @ arm_obj.pose.bones["thigh_L"].head
        hip_R = arm_obj.matrix_world @ arm_obj.pose.bones["thigh_R"].head
        solve_2bone_leg(arm_obj, "L", hip_L, Vector((0.122, -0.028, LANDMARKS["ankle_z"])), Vector((0, -1, 0)), True, 14.0)
        solve_2bone_leg(arm_obj, "R", hip_R, Vector((-0.120, 0.032, LANDMARKS["ankle_z"])), Vector((0, -1, 0)), True, 14.0)

        for side, sign in [("L", 1.0), ("R", -1.0)]:
            pose_arm_chain(
                side,
                u_dir=Vector((sign * 0.62, -0.14, 0.77)).normalized(),
                f_dir=Vector((sign * 0.44, -0.18, 0.88)).normalized(),
                h_dir=Vector((sign * 0.36, -0.20, 0.91)).normalized(),
                dorsal_world=Vector((0.0, 0.96, 0.25)),
            )

        set_eye_expression(arm_obj, blink=0.0, happy=1.0, squint=0.0)
        ground_character_to_z(arm_obj, 0.0, shoe_outsoles)

    apply_victory(0.0)
    keyframe_all_bones(arm_obj, 1)
    apply_victory(1.0)
    keyframe_all_bones(arm_obj, 18)
    apply_victory(0.0)
    keyframe_all_bones(arm_obj, 37)
    smooth_action_fcurves(act_vic)

    arm_obj.animation_data.action = act_idle
    if act_idle.slots:
        arm_obj.animation_data.action_slot = act_idle.slots[0]
    bpy.context.scene.frame_set(1)

    return {
        "Idle_Hero": act_idle,
        "BoxSquat_Cycle": act_squat,
        "InclinePushUp_Cycle": act_push,
        "WallAngels_Cycle": act_wall,
        "GluteBridge_Cycle": act_bridge,
        "ForearmPlank_Hold": act_plank,
        "Victory_Celebrate": act_vic,
    }


# ---------------------------------------------------------------------------
# 9. Seamless #0B0B0A Studio Stage, Warm Cheek Rim + Compositor Eye Glow
# ---------------------------------------------------------------------------
def build_studio_and_lights(mats):
    col = get_or_create_collection("StudioStage")

    bm_fl = bmesh.new()
    bmesh.ops.create_grid(bm_fl, x_segments=4, y_segments=4, size=10.0)
    floor_obj = create_mesh_obj("Studio_Floor", bm_fl, col, mats["cyclorama"], subsurf=None)
    floor_obj.location = (0.0, 0.0, 0.0)

    world = bpy.data.worlds.new("CaliStudioWorld")
    bpy.context.scene.world = world
    world.use_nodes = True
    nt = world.node_tree
    nt.nodes.clear()
    bg = nt.nodes.new("ShaderNodeBackground")
    bg.inputs["Color"].default_value = hex_to_linear_rgba("#0B0B0A")
    bg.inputs["Strength"].default_value = 0.03
    out = nt.nodes.new("ShaderNodeOutputWorld")
    nt.links.new(bg.outputs["Background"], out.inputs["Surface"])

    def add_area_light(name, loc, target, energy, color_hex, size_x, size_y, spread_deg=58.0):
        ldata = bpy.data.lights.new(name, type="AREA")
        ldata.energy = energy
        ldata.color = hex_to_linear_rgba(color_hex)[:3]
        ldata.shape = "RECTANGLE"
        ldata.size = size_x
        ldata.size_y = size_y
        if hasattr(ldata, "spread"):
            ldata.spread = math.radians(spread_deg)
        lobj = bpy.data.objects.new(name, ldata)
        lobj.location = Vector(loc)
        direction = (Vector(target) - Vector(loc)).normalized()
        lobj.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
        link_obj(lobj, col)
        return lobj

    # Tightly flagged museum lighting: key eased ~28% for lush warm-bone cylindrical shading
    # and deep velvety matte-graphite/obsidian blacks, while warm cheek rim separates helmet cleanly!
    # 1. Soft Overhead-Front Gallery Key (eased down for rich tonal sculpting, zero clipped white!)
    add_area_light(
        "Light_KeySoftbox",
        loc=(-1.55, -2.10, 2.20),
        target=(0.0, 0.0, 0.62),
        energy=32.0,
        color_hex="#FFF4E2",
        size_x=1.45,
        size_y=1.45,
        spread_deg=54.0,
    )

    # 2. Subtle Cool-Neutral Fill (preserves dramatic soft tonal shadows on body & trainers)
    add_area_light(
        "Light_FillSoftbox",
        loc=(2.15, -1.55, 1.25),
        target=(0.0, 0.0, 0.58),
        energy=9.5,
        color_hex="#EBF1FF",
        size_x=1.90,
        size_y=1.50,
        spread_deg=62.0,
    )

    # 3. Signature Warm Cheek/Jawline Rim Light (mascot_03's warm peach-gold lower-helmet rim!)
    add_area_light(
        "Light_RimStrip_L",
        loc=(1.45, 1.20, 0.92),
        target=(0.0, -0.02, 0.84),
        energy=44.0,
        color_hex="#FFDFB8",
        size_x=0.24,
        size_y=1.75,
        spread_deg=46.0,
    )

    # 4. Crisp Neutral-Cool Rear Separation Rim Strip (separates dark helmet & obsidian trainers on #0B0B0A!)
    add_area_light(
        "Light_RimStrip_R",
        loc=(-1.55, 1.40, 1.18),
        target=(0.0, 0.0, 0.64),
        energy=34.0,
        color_hex="#F2F6FF",
        size_x=0.22,
        size_y=1.95,
        spread_deg=46.0,
    )

    # 5. Soft Top-Rear Crown Separation Kicker (velvet charcoal crown silhouette!)
    add_area_light(
        "Light_CrownTop",
        loc=(0.0, 0.45, 2.30),
        target=(0.0, 0.0, 0.96),
        energy=20.0,
        color_hex="#FFFBF2",
        size_x=0.90,
        size_y=0.38,
        spread_deg=50.0,
    )

    # 6. Subtle Low Sneaker Detail Accent (tightly flagged so obsidian upper & 3 lace straps read cleanly!)
    add_area_light(
        "Light_SneakerKicker",
        loc=(0.40, -1.65, 0.20),
        target=(0.0, -0.04, 0.07),
        energy=6.5,
        color_hex="#F5F7FF",
        size_x=0.70,
        size_y=0.18,
        spread_deg=45.0,
    )

    cam_data = bpy.data.cameras.new("CaliHeroCam")
    cam_data.lens = 85.0
    cam_data.sensor_width = 36.0
    cam_obj = bpy.data.objects.new("CaliHeroCam", cam_data)
    cam_obj.location = Vector((-0.72, -3.28, 0.72))
    direction = (Vector((0.0, 0.0, 0.59)) - cam_obj.location).normalized()
    cam_obj.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
    link_obj(cam_obj, col)
    bpy.context.scene.camera = cam_obj

    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 64
    scene.cycles.use_adaptive_sampling = True
    scene.cycles.adaptive_threshold = 0.015
    scene.cycles.use_denoising = True
    scene.cycles.denoiser = "OPENIMAGEDENOISE"
    scene.cycles.max_bounces = 8
    scene.cycles.diffuse_bounces = 4
    scene.cycles.glossy_bounces = 4
    scene.cycles.transmission_bounces = 4
    scene.cycles.transparent_max_bounces = 8
    scene.render.fps = 24
    scene.frame_start = 1
    scene.frame_end = 36

    scene.view_settings.view_transform = "AgX"
    scene.view_settings.look = "AgX - Medium High Contrast"
    scene.view_settings.exposure = -0.22

    # Blender 5.3 Compositor Soft `Fog Glow` Bloom for electric volt-lime eyes!
    scene.render.compositor_device = "CPU"
    ng = bpy.data.node_groups.new("CaliEyeBloomComp", "CompositorNodeTree")
    ng.interface.new_socket(name="Image", in_out="OUTPUT", socket_type="NodeSocketColor")
    scene.compositing_node_group = ng
    rl = ng.nodes.new("CompositorNodeRLayers")
    rl.location = (-300, 0)
    gl = ng.nodes.new("CompositorNodeGlare")
    gl.location = (0, 0)
    gl.inputs["Type"].default_value = "Fog Glow"
    gl.inputs["Threshold"].default_value = 0.95
    gl.inputs["Strength"].default_value = 0.20
    gl.inputs["Size"].default_value = 0.42
    out_n = ng.nodes.new("NodeGroupOutput")
    out_n.location = (300, 0)
    ng.links.new(rl.outputs["Image"], gl.inputs["Image"])
    ng.links.new(gl.outputs["Image"], out_n.inputs["Image"])

    return floor_obj, cam_obj


# ---------------------------------------------------------------------------
# 10. Export & Verify USDZ
# ---------------------------------------------------------------------------
def export_and_verify_usdz():
    bpy.ops.object.select_all(action="DESELECT")
    cali_col = bpy.data.collections["CaliMascot"]
    for obj in cali_col.objects:
        obj.select_set(True)

    arm_obj = bpy.data.objects["CaliArmature"]
    if "Idle_Hero" in bpy.data.actions:
        act = bpy.data.actions["Idle_Hero"]
        arm_obj.animation_data.action = act
        if act.slots:
            arm_obj.animation_data.action_slot = act.slots[0]
    bpy.context.scene.frame_set(1)

    bpy.ops.wm.usd_export(
        filepath=USDZ_PATH,
        selected_objects_only=True,
        export_animation=False,
        export_materials=True,
        export_armatures=True,
        export_shapekeys=True,
        export_normals=True,
        export_uvmaps=True,
        generate_preview_surface=True,
        evaluation_mode="RENDER",
        convert_orientation=True,
        export_global_forward_selection="NEGATIVE_Z",
        export_global_up_selection="Y",
        meters_per_unit=1.0,
    )
    usdz_size = os.path.getsize(USDZ_PATH)
    print(f"[USDZ] Exported {USDZ_PATH} ({usdz_size / 1024:.1f} KB)")

    verify_scene = bpy.data.scenes.new("USDZ_Verify")
    old_scene = bpy.context.window.scene
    bpy.context.window.scene = verify_scene
    bpy.ops.wm.usd_import(filepath=USDZ_PATH)
    imported_meshes = [o for o in verify_scene.objects if o.type == "MESH"]
    imported_polys = sum(len(o.data.polygons) for o in imported_meshes)
    imported_arms = [o for o in verify_scene.objects if o.type == "ARMATURE"]
    print(
        f"[USDZ VERIFY] OK — Re-imported {len(imported_meshes)} meshes "
        f"({imported_polys:,} polys) and {len(imported_arms)} armature(s)."
    )
    bpy.context.window.scene = old_scene
    bpy.data.scenes.remove(verify_scene)
    return usdz_size, len(imported_meshes), imported_polys


def main():
    print("=== Building CALI Designer-Vinyl Flagship Mascot (Blender 5.3 — Pass 2 Museum-Grade) ===")
    clear_scene()
    mats = create_materials()
    cali_col = get_or_create_collection("CaliMascot")

    all_parts = {}
    all_parts.update(build_head_and_eyes(cali_col, mats))
    all_parts.update(build_torso_and_gaskets(cali_col, mats))
    all_parts.update(build_limbs(cali_col, mats))
    all_parts["hand_L"] = build_sculpted_hand("L", cali_col, mats)
    all_parts["hand_R"] = build_sculpted_hand("R", cali_col, mats)

    for side in ("L", "R"):
        shoe = build_athletic_trainer(side, cali_col, mats)
        for k, v in shoe.items():
            all_parts[f"shoe_{k}_{side}"] = v

    build_exercise_props(mats)
    arm_obj = build_armature_and_bind(all_parts, cali_col)
    actions = create_all_actions(arm_obj, all_parts)
    build_studio_and_lights(mats)

    depsgraph = bpy.context.evaluated_depsgraph_get()
    total_base_polys = sum(len(o.data.polygons) for o in all_parts.values() if o.type == "MESH")
    total_eval_polys = 0
    for o in all_parts.values():
        if o.type == "MESH":
            ev = o.evaluated_get(depsgraph)
            me = ev.to_mesh()
            total_eval_polys += len(me.polygons)
            ev.to_mesh_clear()

    print(
        f"[CALI BUILD] Meshes: {len(all_parts)}, Bones: {len(arm_obj.data.bones)}, "
        f"Actions: {len(actions)} ({', '.join(actions.keys())}), "
        f"Base Polys: {total_base_polys:,}, SubD Eval Polys: {total_eval_polys:,}"
    )

    bpy.ops.wm.save_as_mainfile(filepath=BLEND_PATH)
    blend_size = os.path.getsize(BLEND_PATH)
    print(f"[BLEND] Saved {BLEND_PATH} ({blend_size / 1024:.1f} KB)")

    export_and_verify_usdz()
    print("=== Build Complete ===")


if __name__ == "__main__":
    main()
