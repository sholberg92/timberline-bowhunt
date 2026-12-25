"""
Timberline: Bowhunt - Deer 3D Asset Generator (Blender 5.2 LTS Headless)
Generates:
  - assets/models/deer/stag_deer.glb (~1.05m shoulder height, ~1.48m body length, 8-point antlers)
  - assets/models/deer/doe_deer.glb  (~0.92m shoulder height, sleeker build, no antlers)

Orientation convention (Blender -> Godot 4.8 glTF with export_yup=True):
  - Blender +Y -> Godot -Z (Forward)
  - Blender +Z -> Godot +Y (Up)
  - Blender +X -> Godot +X (Right)
  - Deer faces +Y, Left is -X, Right is +X, hooves cleanly grounded at Z=0.
"""

import os
import math
import bpy
import bmesh
from mathutils import Vector, Matrix, Euler
import numpy as np

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
PROJECT_ROOT = os.path.abspath(os.path.join(SCRIPT_DIR, ".."))
OUT_DIR = os.path.join(PROJECT_ROOT, "assets", "models", "deer")
os.makedirs(OUT_DIR, exist_ok=True)


# ---------------------------------------------------------------------------
# Procedural Texture & Material Helpers
# ---------------------------------------------------------------------------

def reset_scene():
    for obj in list(bpy.data.objects):
        bpy.data.objects.remove(obj, do_unlink=True)
    for mesh in list(bpy.data.meshes):
        bpy.data.meshes.remove(mesh, do_unlink=True)
    for arm in list(bpy.data.armatures):
        bpy.data.armatures.remove(arm, do_unlink=True)
    for mat in list(bpy.data.materials):
        bpy.data.materials.remove(mat, do_unlink=True)
    for img in list(bpy.data.images):
        bpy.data.images.remove(img, do_unlink=True)


def _value_noise_2d(h, w, scale_y, scale_x, seed=0):
    rng = np.random.default_rng(seed)
    gh = max(2, int(scale_y))
    gw = max(2, int(scale_x))
    grid = rng.random((gh, gw), dtype=np.float32)

    ys = np.linspace(0, gh, h, endpoint=False)
    xs = np.linspace(0, gw, w, endpoint=False)
    yi = np.floor(ys).astype(np.int32)
    xi = np.floor(xs).astype(np.int32)
    yf = (ys - yi)[:, None]
    xf = (xs - xi)[None, :]
    yf = yf * yf * (3.0 - 2.0 * yf)
    xf = xf * xf * (3.0 - 2.0 * xf)

    y0 = yi % gh
    y1 = (yi + 1) % gh
    x0 = xi % gw
    x1 = (xi + 1) % gw

    v00 = grid[y0[:, None], x0[None, :]]
    v10 = grid[y0[:, None], x1[None, :]]
    v01 = grid[y1[:, None], x0[None, :]]
    v11 = grid[y1[:, None], x1[None, :]]

    top = v00 * (1.0 - xf) + v10 * xf
    bot = v01 * (1.0 - xf) + v11 * xf
    return top * (1.0 - yf) + bot * yf


def _fbm_2d(h, w, base_y, base_x, octaves=4, seed=0):
    acc = np.zeros((h, w), dtype=np.float32)
    amp = 0.5
    tot = 0.0
    for o in range(octaves):
        acc += amp * _value_noise_2d(h, w, base_y * (2 ** o), base_x * (2 ** o), seed + o * 29)
        tot += amp
        amp *= 0.5
    return acc / max(tot, 1e-6)


def _height_to_normal_rgba(height, strength=2.0):
    gy = np.roll(height, -1, axis=0) - np.roll(height, 1, axis=0)
    gx = np.roll(height, -1, axis=1) - np.roll(height, 1, axis=1)
    nx = -gx * strength
    ny = -gy * strength
    nz = np.ones_like(height)
    inv_len = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz + 1e-8)
    nx *= inv_len
    ny *= inv_len
    nz *= inv_len
    rgba = np.empty((height.shape[0], height.shape[1], 4), dtype=np.float32)
    rgba[..., 0] = nx * 0.5 + 0.5
    rgba[..., 1] = ny * 0.5 + 0.5
    rgba[..., 2] = nz * 0.5 + 0.5
    rgba[..., 3] = 1.0
    return rgba


def _make_blender_image(name, rgba, is_non_color=False):
    h, w, _ = rgba.shape
    img = bpy.data.images.new(name=name, width=w, height=h, alpha=True, float_buffer=False)
    img.pixels.foreach_set(np.clip(rgba, 0.0, 1.0).ravel())
    if is_non_color:
        img.colorspace_settings.name = 'Non-Color'
    img.pack()
    return img


def make_fur_vertex_color_material(name, roughness=0.78, bump_strength=0.16, seed=100, use_vcol=True, base_tint=(1.0, 1.0, 1.0)):
    """
    Creates a PBR fur/bone material whose albedo is a procedural directional fur texture
    optionally multiplied by vertex color 'Color' (exported cleanly to glTF COLOR_0).
    """
    mat = bpy.data.materials.new(name=name)
    nt = mat.node_tree
    nodes = nt.nodes
    links = nt.links
    bsdf = nodes.get("Principled BSDF")
    bsdf.inputs["Roughness"].default_value = roughness

    h = w = 256
    streaks = _fbm_2d(h, w, 10, 44, octaves=4, seed=seed)
    macro = _fbm_2d(h, w, 4, 6, octaves=3, seed=seed + 17)
    val = 0.84 + 0.24 * (streaks * 0.65 + macro * 0.35)
    col_rgba = np.ones((h, w, 4), dtype=np.float32)
    col_rgba[..., 0] = val * base_tint[0]
    col_rgba[..., 1] = val * base_tint[1]
    col_rgba[..., 2] = val * base_tint[2]
    col_img = _make_blender_image(f"{name}_albedo", col_rgba, is_non_color=False)

    tex_col = nodes.new("ShaderNodeTexImage")
    tex_col.image = col_img

    if use_vcol:
        vcol = nodes.new("ShaderNodeVertexColor")
        vcol.layer_name = "Color"
        mix = nodes.new("ShaderNodeMix")
        mix.data_type = 'RGBA'
        mix.blend_type = 'MULTIPLY'
        mix.inputs[0].default_value = 1.0  # Factor (VALUE)
        links.new(tex_col.outputs["Color"], mix.inputs[6])  # A (RGBA)
        links.new(vcol.outputs["Color"], mix.inputs[7])     # B (RGBA)
        links.new(mix.outputs[2], bsdf.inputs["Base Color"])  # Result (RGBA)
    else:
        links.new(tex_col.outputs["Color"], bsdf.inputs["Base Color"])

    if bump_strength > 0.0:
        norm_rgba = _height_to_normal_rgba(streaks, strength=bump_strength * 5.0)
        norm_img = _make_blender_image(f"{name}_normal", norm_rgba, is_non_color=True)
        tex_norm = nodes.new("ShaderNodeTexImage")
        tex_norm.image = norm_img
        norm_map = nodes.new("ShaderNodeNormalMap")
        norm_map.inputs["Strength"].default_value = min(1.0, bump_strength * 2.2)
        links.new(tex_norm.outputs["Color"], norm_map.inputs["Color"])
        links.new(norm_map.outputs["Normal"], bsdf.inputs["Normal"])

    return mat


def make_simple_pbr(name, color, roughness=0.4, metallic=0.0, coat_weight=0.0):
    mat = bpy.data.materials.new(name=name)
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = (*color, 1.0)
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = metallic
    if "Coat Weight" in bsdf.inputs and coat_weight > 0.0:
        bsdf.inputs["Coat Weight"].default_value = coat_weight
    return mat


# ---------------------------------------------------------------------------
# BMesh Lofting & Sculpting Utilities
# ---------------------------------------------------------------------------

def assign_box_uvs(bm, scale=2.5):
    uv_layer = bm.loops.layers.uv.verify()
    for face in bm.faces:
        n = face.normal
        ax, ay, az = abs(n.x), abs(n.y), abs(n.z)
        for loop in face.loops:
            co = loop.vert.co
            if az >= ax and az >= ay:
                u, v = co.x * scale, co.y * scale
            elif ax >= ay and ax >= az:
                u, v = co.y * scale, co.z * scale
            else:
                u, v = co.x * scale, co.z * scale
            loop[uv_layer].uv = (u, v)


def add_lofted_tube(bm, rings, segs=18, cap_start=True, cap_end=True, mat_idx=0, profile_fn=None):
    n_rings = len(rings)
    tangents = []
    for i in range(n_rings):
        if "dir" in rings[i] and rings[i]["dir"] is not None:
            t = rings[i]["dir"].normalized()
        elif i == 0:
            t = (rings[1]["pos"] - rings[0]["pos"]).normalized()
        elif i == n_rings - 1:
            t = (rings[-1]["pos"] - rings[-2]["pos"]).normalized()
        else:
            t = (rings[i + 1]["pos"] - rings[i - 1]["pos"]).normalized()
        if t.length < 1e-6:
            t = Vector((0, 1, 0))
        tangents.append(t)

    vert_rings = []
    prev_right = None
    for i, ring in enumerate(rings):
        t = tangents[i]
        hint = ring.get("up_hint", Vector((1, 0, 0)))
        if prev_right is None:
            if abs(t.dot(hint)) > 0.95:
                hint = Vector((0, 0, 1))
            right = (hint - t * hint.dot(t)).normalized()
        else:
            right = prev_right - t * prev_right.dot(t)
            if right.length < 1e-5:
                right = Vector((1, 0, 0)) if abs(t.x) < 0.9 else Vector((0, 0, 1))
                right = (right - t * right.dot(t)).normalized()
            else:
                right.normalize()
        prev_right = right
        up = t.cross(right).normalized()
        # Keep 'up' pointing generally +Z when lofting horizontally along Y
        if abs(t.y) > 0.5 and up.z < 0:
            up = -up
            right = -right
            prev_right = right

        rx = ring["rx"]
        ry = ring["ry"]
        pos = ring["pos"]
        vring = []
        for s in range(segs):
            theta = (2.0 * math.pi * s) / segs
            cx = math.cos(theta) * rx
            cy = math.sin(theta) * ry
            if profile_fn is not None:
                cx, cy = profile_fn(theta, cx, cy, i, ring)
            co = pos + right * cx + up * cy
            vring.append(bm.verts.new(co))
        vert_rings.append(vring)

    for i in range(n_rings - 1):
        r0 = vert_rings[i]
        r1 = vert_rings[i + 1]
        rmat = rings[i].get("mat_idx", mat_idx)
        for s in range(segs):
            sn = (s + 1) % segs
            f = bm.faces.new((r0[s], r0[sn], r1[sn], r1[s]))
            f.material_index = rmat
            f.smooth = True

    if cap_start:
        center = bm.verts.new(rings[0]["pos"])
        r0 = vert_rings[0]
        rmat = rings[0].get("mat_idx", mat_idx)
        for s in range(segs):
            sn = (s + 1) % segs
            f = bm.faces.new((center, r0[sn], r0[s]))
            f.material_index = rmat
            f.smooth = True

    if cap_end:
        center = bm.verts.new(rings[-1]["pos"])
        r1 = vert_rings[-1]
        rmat = rings[-1].get("mat_idx", mat_idx)
        for s in range(segs):
            sn = (s + 1) % segs
            f = bm.faces.new((center, r1[s], r1[sn]))
            f.material_index = rmat
            f.smooth = True

    return vert_rings


def add_ellipsoid(bm, center, radii, rot_euler=(0, 0, 0), segs=14, rings=10, mat_idx=0):
    res = bmesh.ops.create_uvsphere(bm, u_segments=segs, v_segments=rings, radius=1.0)
    verts = res["verts"]
    xf = Matrix.Translation(center) @ Euler(rot_euler, 'XYZ').to_matrix().to_4x4() @ Matrix.Diagonal((radii[0], radii[1], radii[2], 1.0))
    for v in verts:
        v.co = xf @ v.co
    vset = set(verts)
    for f in bm.faces:
        if all(v in vset for v in f.verts):
            f.material_index = mat_idx
            f.smooth = True
    return verts


def point_to_segment_dist(p, a, b):
    ab = b - a
    ab_len2 = ab.length_squared
    if ab_len2 < 1e-9:
        return (p - a).length, 0.0
    t = max(0.0, min(1.0, (p - a).dot(ab) / ab_len2))
    return (p - (a + ab * t)).length, t


def create_armature(name, bone_specs):
    arm_data = bpy.data.armatures.new(name)
    arm_obj = bpy.data.objects.new(name, arm_data)
    bpy.context.collection.objects.link(arm_obj)

    bpy.context.view_layer.objects.active = arm_obj
    arm_obj.select_set(True)
    bpy.ops.object.mode_set(mode='EDIT')

    edit_bones = arm_data.edit_bones
    created = {}
    for bname, parent_name, head, tail, roll in bone_specs:
        eb = edit_bones.new(bname)
        eb.head = Vector(head)
        eb.tail = Vector(tail)
        eb.roll = roll
        if parent_name is not None:
            eb.parent = created[parent_name]
            eb.use_connect = False
        created[bname] = eb

    bpy.ops.object.mode_set(mode='OBJECT')
    arm_obj.select_set(False)
    return arm_obj


def attach_mesh_to_armature(mesh_obj, arm_obj, weight_fn):
    mesh_obj.parent = arm_obj
    mod = mesh_obj.modifiers.new(name="Armature", type='ARMATURE')
    mod.object = arm_obj

    bone_names = [b.name for b in arm_obj.data.bones]
    vgroups = {bname: mesh_obj.vertex_groups.new(name=bname) for bname in bone_names}

    for v in mesh_obj.data.vertices:
        wdict = weight_fn(v.co)
        items = [(k, val) for k, val in wdict.items() if val > 1e-5 and k in vgroups]
        if not items:
            items = [(bone_names[0], 1.0)]
        items.sort(key=lambda x: x[1], reverse=True)
        items = items[:4]
        total = sum(val for _, val in items)
        for bname, val in items:
            vgroups[bname].add([v.index], val / total, 'REPLACE')


def paint_deer_coat_vertex_colors(mesh_obj, scale=1.0, is_stag=True):
    """
    Smoothly paints anatomical white-tailed deer coat colors into vertex color layer 'Color':
      - Warm chestnut/tawny upper back, flanks, neck, and outer thighs
      - Darker dorsal spine stripe & muzzle bridge
      - Soft pale cream belly, throat patch, inner legs, eye rings, lower jaw
      - Crisp bright white rump patch & tail underside
      - Rich weathered-tan to polished cream-ivory gradient on antlers
    """
    mesh = mesh_obj.data
    if "Color" in mesh.color_attributes:
        col_attr = mesh.color_attributes["Color"]
    else:
        col_attr = mesh.color_attributes.new(name="Color", type='BYTE_COLOR', domain='CORNER')

    # Base palette (slightly warmer/richer tawny for stag, lighter golden-russet for doe)
    c_chestnut = Vector((0.46, 0.25, 0.12)) if is_stag else Vector((0.52, 0.30, 0.15))
    c_dorsal = Vector((0.26, 0.14, 0.07))
    c_tawny = Vector((0.58, 0.36, 0.19)) if is_stag else Vector((0.64, 0.42, 0.23))
    c_cream = Vector((0.88, 0.82, 0.70))
    c_white = Vector((0.97, 0.96, 0.93))
    c_dark_leg = Vector((0.28, 0.17, 0.10))
    c_antler_base = Vector((0.36, 0.29, 0.21))
    c_antler_tip = Vector((0.88, 0.83, 0.72))

    verts = mesh.vertices
    # Material indices: 0=CoatFur, 1=HoofDark, 2=WetNose, 3=EyeGloss, 4=AntlerBone
    for poly in mesh.polygons:
        mi = poly.material_index
        for li in poly.loop_indices:
            v = verts[mesh.loops[li].vertex_index]
            co = v.co / scale  # normalized stag space for consistent anatomical painting
            x, y, z = co.x, co.y, co.z

            if mi == 4:
                # Antler bone gradient from dark gnarled burr (z~1.44) to ivory tip (z~1.86)
                t = max(0.0, min(1.0, (z - 1.44) / 0.40))
                col = c_antler_base.lerp(c_antler_tip, t ** 0.8)
            elif mi in (1, 2, 3):
                col = Vector((1.0, 1.0, 1.0))
            else:
                # Coat fur gradient!
                # Start with warm chestnut/tawny blend based on height
                t_up = max(0.0, min(1.0, (z - 0.56) / 0.48))
                col = c_tawny.lerp(c_chestnut, t_up)

                # Darker dorsal ridge along top of back and upper neck
                if z > 0.92 and abs(x) < 0.11 and -0.68 < y < 0.85:
                    d_amt = max(0.0, 1.0 - abs(x) / 0.11) * max(0.0, min(1.0, (z - 0.92) / 0.14))
                    col = col.lerp(c_dorsal, d_amt * 0.65)

                # Pale cream belly along underside of torso
                if -0.58 < y < 0.56 and z < 0.74 and z > 0.46 and abs(x) < 0.19:
                    b_amt = max(0.0, min(1.0, (0.74 - z) / 0.16)) * max(0.0, 1.0 - abs(x) / 0.19)
                    col = col.lerp(c_cream, b_amt * 0.92)

                # White throat patch & underside of neck
                if 0.48 < y < 0.96 and 0.82 < z < 1.38 and abs(x) < 0.11:
                    # Front-facing / downward throat
                    th_amt = max(0.0, min(1.0, (y - 0.52) / 0.25)) * max(0.0, 1.0 - abs(x) / 0.10)
                    if z < 1.24 + (y - 0.65) * 0.6:
                        col = col.lerp(c_white, th_amt * 0.85)

                # Crisp white rump patch & white tail underside!
                if y < -0.58 and 0.66 < z < 1.02 and abs(x) < 0.16:
                    r_amt = max(0.0, min(1.0, (-0.58 - y) / 0.14)) * max(0.0, 1.0 - abs(x) / 0.16)
                    if z < 0.93:
                        col = col.lerp(c_white, min(1.0, r_amt * 1.15))

                # Inner legs lighter cream, front shins slightly darker stockings
                if z < 0.56 and abs(x) < 0.115:
                    col = col.lerp(c_cream, 0.45)
                elif z < 0.44 and z > 0.06:
                    col = col.lerp(c_dark_leg, 0.32)

                # Head markings: pale muzzle band, cream chin, pale inner ear
                if y > 0.88 and z > 1.22:
                    if y > 1.01 and z < 1.34:
                        col = col.lerp(c_cream, 0.65)
                    elif y > 0.96 and z > 1.33 and abs(x) < 0.04:
                        col = col.lerp(c_dorsal, 0.45)
                # Inner ear cream-pinkish tint (ears sit around y=0.66..0.82, z=1.42..1.66, |x|>0.07)
                if 0.62 < y < 0.85 and z > 1.42 and abs(x) > 0.08:
                    if y > 0.72:
                        col = col.lerp(c_cream, 0.60)

            col_attr.data[li].color = (col.x, col.y, col.z, 1.0)


# ---------------------------------------------------------------------------
# Deer Builder (Stag & Doe)
# ---------------------------------------------------------------------------

def build_deer(is_stag=True):
    reset_scene()

    # Stag: ~1.05m shoulder height, ~1.48m body length (rump -0.74 to chest +0.74)
    # Doe: ~0.92m shoulder height (scale=0.88, slightly sleeker width)
    S = 1.0 if is_stag else 0.88
    W = 1.0 if is_stag else 0.90  # sleeker torso/neck width for doe

    def pt(x, y, z):
        return Vector((x * S * W, y * S, z * S))

    def leg_pt(x, y, z):
        return Vector((x * S * (0.94 if not is_stag else 1.0), y * S, z * S))

    # Materials
    m_coat = make_fur_vertex_color_material("DeerCoatFur", roughness=0.78, bump_strength=0.16, seed=101 if is_stag else 102, use_vcol=True)
    m_hoof = make_simple_pbr("DeerHoof", (0.08, 0.07, 0.06), roughness=0.35, coat_weight=0.35)
    m_nose = make_simple_pbr("DeerWetNose", (0.05, 0.045, 0.045), roughness=0.14, coat_weight=0.85)
    m_eye = make_simple_pbr("DeerEye", (0.04, 0.025, 0.015), roughness=0.08, coat_weight=0.95)
    m_antler = make_fur_vertex_color_material("DeerAntlerBone", roughness=0.52, bump_strength=0.22, seed=105, use_vcol=True)

    mats = [m_coat, m_hoof, m_nose, m_eye, m_antler]
    M_COAT, M_HOOF, M_NOSE, M_EYE, M_ANTLER = range(5)

    # ------------------------------------------------------------------
    # EXACT ARMATURE: DeerRig (20 exact bones)
    # ------------------------------------------------------------------
    # Spine path: Hips -> Spine -> Chest -> Neck -> Head
    hips_h = pt(0.0, -0.44, 0.86)
    spine_h = pt(0.0, -0.18, 0.85)
    chest_h = pt(0.0, 0.24, 0.86)
    neck_h = pt(0.0, 0.56, 0.92)
    head_h = pt(0.0, 0.78, 1.36)
    nose_t = pt(0.0, 1.11, 1.30)

    ear_l_h = pt(-0.075, 0.74, 1.44)
    ear_l_t = pt(-0.205, 0.69, 1.60)
    ear_r_h = pt(0.075, 0.74, 1.44)
    ear_r_t = pt(0.205, 0.69, 1.60)

    tail_h = pt(0.0, -0.71, 0.90)
    tail_t = pt(0.0, -0.84, 0.72)

    # Front legs (L = -X, R = +X)
    fl_sh_l = leg_pt(-0.145, 0.42, 0.82)
    fl_kn_l = leg_pt(-0.135, 0.41, 0.42)
    fl_ft_l = leg_pt(-0.132, 0.41, 0.11)
    fl_hf_l = leg_pt(-0.132, 0.44, 0.00)

    fl_sh_r = leg_pt(0.145, 0.42, 0.82)
    fl_kn_r = leg_pt(0.135, 0.41, 0.42)
    fl_ft_r = leg_pt(0.132, 0.41, 0.11)
    fl_hf_r = leg_pt(0.132, 0.44, 0.00)

    # Back legs with prominent natural deer hock angle!
    bl_hp_l = leg_pt(-0.150, -0.46, 0.84)
    bl_hk_l = leg_pt(-0.145, -0.60, 0.44)
    bl_ft_l = leg_pt(-0.138, -0.52, 0.11)
    bl_hf_l = leg_pt(-0.138, -0.49, 0.00)

    bl_hp_r = leg_pt(0.150, -0.46, 0.84)
    bl_hk_r = leg_pt(0.145, -0.60, 0.44)
    bl_ft_r = leg_pt(0.138, -0.52, 0.11)
    bl_hf_r = leg_pt(0.138, -0.49, 0.00)

    bone_specs = [
        ("Hips", None, hips_h, spine_h, 0.0),
        ("Spine", "Hips", spine_h, chest_h, 0.0),
        ("Chest", "Spine", chest_h, neck_h, 0.0),
        ("Neck", "Chest", neck_h, head_h, 0.0),
        ("Head", "Neck", head_h, nose_t, 0.0),
        ("Ear.L", "Head", ear_l_h, ear_l_t, 0.0),
        ("Ear.R", "Head", ear_r_h, ear_r_t, 0.0),
        ("Tail", "Hips", tail_h, tail_t, 0.0),
        ("FrontLegUpper.L", "Chest", fl_sh_l, fl_kn_l, 0.0),
        ("FrontLegLower.L", "FrontLegUpper.L", fl_kn_l, fl_ft_l, 0.0),
        ("FrontHoof.L", "FrontLegLower.L", fl_ft_l, fl_hf_l, 0.0),
        ("FrontLegUpper.R", "Chest", fl_sh_r, fl_kn_r, 0.0),
        ("FrontLegLower.R", "FrontLegUpper.R", fl_kn_r, fl_ft_r, 0.0),
        ("FrontHoof.R", "FrontLegLower.R", fl_ft_r, fl_hf_r, 0.0),
        ("BackLegUpper.L", "Hips", bl_hp_l, bl_hk_l, 0.0),
        ("BackLegLower.L", "BackLegUpper.L", bl_hk_l, bl_ft_l, 0.0),
        ("BackHoof.L", "BackLegLower.L", bl_ft_l, bl_hf_l, 0.0),
        ("BackLegUpper.R", "Hips", bl_hp_r, bl_hk_r, 0.0),
        ("BackLegLower.R", "BackLegUpper.R", bl_hk_r, bl_ft_r, 0.0),
        ("BackHoof.R", "BackLegLower.R", bl_ft_r, bl_hf_r, 0.0),
    ]
    arm_obj = create_armature("DeerRig", bone_specs)

    # ------------------------------------------------------------------
    # SCULPTED ORGANIC DEER GEOMETRY
    # ------------------------------------------------------------------
    bm = bmesh.new()

    def torso_profile(theta, cx, cy, i, ring):
        # Deeper V-tapered sternum/keel on underside (sin(theta) < 0), rounded back ridge on top
        st = math.sin(theta)
        ct = math.cos(theta)
        if st < 0:
            # Slightly narrower keel at belly/brisket
            cx *= (1.0 - 0.14 * (-st))
        else:
            # Slight withers ridge on top of shoulders
            wither = ring.get("wither", 0.0)
            cy += wither * (st ** 3)
        return cx, cy

    # 1. Contoured Barrel Torso (rump Y=-0.74 to brisket Y=+0.74 -> 1.48m body length!)
    # Shoulder withers reach Z ~ 1.05m on stag!
    torso_rings = [
        {"pos": pt(0.0, -0.74, 0.84), "rx": 0.08 * S * W, "ry": 0.09 * S, "mat_idx": M_COAT},
        {"pos": pt(0.0, -0.66, 0.85), "rx": 0.155 * S * W, "ry": 0.155 * S, "mat_idx": M_COAT},
        {"pos": pt(0.0, -0.50, 0.86), "rx": 0.195 * S * W, "ry": 0.195 * S, "mat_idx": M_COAT},  # muscular haunches
        {"pos": pt(0.0, -0.28, 0.85), "rx": 0.172 * S * W, "ry": 0.180 * S, "mat_idx": M_COAT},  # tapered waist/flank
        {"pos": pt(0.0, -0.04, 0.83), "rx": 0.192 * S * W, "ry": 0.212 * S, "mat_idx": M_COAT},  # mid ribcage
        {"pos": pt(0.0, 0.22, 0.82),  "rx": 0.210 * S * W, "ry": 0.228 * S, "mat_idx": M_COAT, "wither": 0.025 * S},  # deep barrel chest
        {"pos": pt(0.0, 0.44, 0.84),  "rx": 0.198 * S * W, "ry": 0.215 * S, "mat_idx": M_COAT, "wither": 0.032 * S},  # shoulders/withers (~1.05m top)
        {"pos": pt(0.0, 0.62, 0.85),  "rx": 0.158 * S * W, "ry": 0.172 * S, "mat_idx": M_COAT},  # front chest/brisket
        {"pos": pt(0.0, 0.74, 0.86),  "rx": 0.085 * S * W, "ry": 0.095 * S, "mat_idx": M_COAT},  # breast tip
    ]
    add_lofted_tube(bm, torso_rings, segs=22, cap_start=True, cap_end=True, profile_fn=torso_profile)

    # 2. Graceful Arched Neck (broad muscular base on stag, slender on doe)
    nk_w = 1.08 if is_stag else 0.82
    neck_rings = [
        {"pos": pt(0.0, 0.46, 0.86), "rx": 0.145 * S * W * nk_w, "ry": 0.175 * S * nk_w, "mat_idx": M_COAT},
        {"pos": pt(0.0, 0.58, 0.98), "rx": 0.120 * S * W * nk_w, "ry": 0.148 * S * nk_w, "mat_idx": M_COAT},
        {"pos": pt(0.0, 0.67, 1.12), "rx": 0.096 * S * W * nk_w, "ry": 0.122 * S * nk_w, "mat_idx": M_COAT},
        {"pos": pt(0.0, 0.74, 1.26), "rx": 0.078 * S * W * nk_w, "ry": 0.098 * S * nk_w, "mat_idx": M_COAT},
        {"pos": pt(0.0, 0.78, 1.37), "rx": 0.068 * S * W,        "ry": 0.082 * S,        "mat_idx": M_COAT},
    ]
    add_lofted_tube(bm, neck_rings, segs=18, cap_start=True, cap_end=True)

    # 3. Sculpted Deer Head (cranium -> brow -> slender muzzle -> wet black nose)
    head_rings = [
        {"pos": pt(0.0, 0.69, 1.40), "rx": 0.062 * S, "ry": 0.068 * S, "mat_idx": M_COAT},  # back of poll
        {"pos": pt(0.0, 0.78, 1.41), "rx": 0.078 * S, "ry": 0.082 * S, "mat_idx": M_COAT},  # cranium/cheeks
        {"pos": pt(0.0, 0.88, 1.38), "rx": 0.074 * S, "ry": 0.074 * S, "mat_idx": M_COAT},  # brow/eyes
        {"pos": pt(0.0, 0.97, 1.34), "rx": 0.048 * S, "ry": 0.052 * S, "mat_idx": M_COAT},  # upper muzzle bridge
        {"pos": pt(0.0, 1.05, 1.31), "rx": 0.036 * S, "ry": 0.040 * S, "mat_idx": M_COAT},  # tapering muzzle
        {"pos": pt(0.0, 1.10, 1.30), "rx": 0.030 * S, "ry": 0.031 * S, "mat_idx": M_NOSE},  # wet black rhinarium
        {"pos": pt(0.0, 1.125, 1.298), "rx": 0.018 * S, "ry": 0.018 * S, "mat_idx": M_NOSE},
    ]
    add_lofted_tube(bm, head_rings, segs=18, cap_start=True, cap_end=True)

    # Lower jaw contour
    add_ellipsoid(bm, pt(0.0, 0.90, 1.315), (0.042 * S, 0.115 * S, 0.034 * S), rot_euler=(-0.18, 0, 0), mat_idx=M_COAT, segs=12, rings=8)

    # Glossy dark expressive deer eyes + brow ridges
    for side in (-1, 1):
        add_ellipsoid(
            bm,
            pt(side * 0.066, 0.885, 1.392),
            (0.014 * S, 0.018 * S, 0.016 * S),
            rot_euler=(0, 0, side * 0.22),
            mat_idx=M_EYE,
            segs=12,
            rings=8,
        )
        # Subtle supraorbital brow ridge over eye
        add_ellipsoid(
            bm,
            pt(side * 0.060, 0.880, 1.414),
            (0.018 * S, 0.026 * S, 0.012 * S),
            mat_idx=M_COAT,
            segs=10,
            rings=6,
        )

    # 4. Large Cupped Almond-Shaped Deer Ears (Ear.L, Ear.R)
    ear_scale = 1.0 if is_stag else 1.12  # Does have proportionally larger expressive ears
    for side in (-1, 1):
        ebase = pt(side * 0.068, 0.745, 1.435)
        edir = Vector((side * 0.62, -0.22, 0.75)).normalized()
        ear_len = 0.215 * S * ear_scale

        def ear_cup_profile(theta, cx, cy, i, ring):
            # Flatten front-to-back and cup gently forward (+Y)
            st = math.sin(theta)
            if st > 0 and 1 <= i <= 3:
                cy *= 0.45  # concave inner ear!
            return cx, cy

        ear_rings = [
            {"pos": ebase, "rx": 0.024 * S, "ry": 0.020 * S, "mat_idx": M_COAT, "up_hint": Vector((0, 1, 0))},
            {"pos": ebase + edir * (ear_len * 0.28), "rx": 0.044 * S * ear_scale, "ry": 0.016 * S, "mat_idx": M_COAT},
            {"pos": ebase + edir * (ear_len * 0.60), "rx": 0.048 * S * ear_scale, "ry": 0.013 * S, "mat_idx": M_COAT},
            {"pos": ebase + edir * (ear_len * 0.85), "rx": 0.028 * S * ear_scale, "ry": 0.009 * S, "mat_idx": M_COAT},
            {"pos": ebase + edir * ear_len,          "rx": 0.008 * S,             "ry": 0.005 * S, "mat_idx": M_COAT},
        ]
        add_lofted_tube(bm, ear_rings, segs=12, cap_start=True, cap_end=True, profile_fn=ear_cup_profile)

    # 5. Fluffy Teardrop White-Tailed Deer Tail (Tail)
    tail_rings = [
        {"pos": pt(0.0, -0.69, 0.90), "rx": 0.046 * S, "ry": 0.036 * S, "mat_idx": M_COAT},
        {"pos": pt(0.0, -0.76, 0.85), "rx": 0.062 * S, "ry": 0.038 * S, "mat_idx": M_COAT},
        {"pos": pt(0.0, -0.81, 0.78), "rx": 0.056 * S, "ry": 0.032 * S, "mat_idx": M_COAT},
        {"pos": pt(0.0, -0.84, 0.71), "rx": 0.026 * S, "ry": 0.018 * S, "mat_idx": M_COAT},
        {"pos": pt(0.0, -0.85, 0.67), "rx": 0.008 * S, "ry": 0.008 * S, "mat_idx": M_COAT},
    ]
    add_lofted_tube(bm, tail_rings, segs=12, cap_start=True, cap_end=True)

    # 6. Slender Articulated Front Legs + Cloven Hooves (grounded at Z = 0.0)
    for side in (-1, 1):
        p_sh = fl_sh_l if side == -1 else fl_sh_r
        p_kn = fl_kn_l if side == -1 else fl_kn_r
        p_ft = fl_ft_l if side == -1 else fl_ft_r
        p_hf = fl_hf_l if side == -1 else fl_hf_r

        # Muscular shoulder blend
        add_ellipsoid(
            bm,
            p_sh + Vector((-side * 0.02 * S, -0.02 * S, 0.03 * S)),
            (0.078 * S * W, 0.115 * S, 0.145 * S),
            rot_euler=(0.15, 0, 0),
            mat_idx=M_COAT,
            segs=14,
            rings=10,
        )

        fleg_rings = [
            {"pos": p_sh + Vector((0, 0, 0.04 * S)), "rx": 0.064 * S, "ry": 0.078 * S, "mat_idx": M_COAT},
            {"pos": p_sh.lerp(p_kn, 0.35) + Vector((0, -0.018 * S, 0)), "rx": 0.048 * S, "ry": 0.058 * S, "mat_idx": M_COAT},
            {"pos": p_sh.lerp(p_kn, 0.72), "rx": 0.034 * S, "ry": 0.038 * S, "mat_idx": M_COAT},
            {"pos": p_kn, "rx": 0.031 * S, "ry": 0.035 * S, "mat_idx": M_COAT},  # carpus (knee)
            {"pos": p_kn.lerp(p_ft, 0.45), "rx": 0.022 * S, "ry": 0.024 * S, "mat_idx": M_COAT},  # slender cannon bone
            {"pos": p_ft + Vector((0, -0.008 * S, 0)), "rx": 0.024 * S, "ry": 0.026 * S, "mat_idx": M_COAT},  # fetlock
            {"pos": p_ft.lerp(p_hf, 0.55), "rx": 0.020 * S, "ry": 0.023 * S, "mat_idx": M_COAT},  # pastern
            {"pos": Vector((p_hf.x, p_hf.y - 0.005 * S, 0.045 * S)), "rx": 0.024 * S, "ry": 0.030 * S, "mat_idx": M_HOOF},
            {"pos": Vector((p_hf.x, p_hf.y + 0.006 * S, 0.002)),     "rx": 0.026 * S, "ry": 0.036 * S, "mat_idx": M_HOOF},
        ]
        add_lofted_tube(bm, fleg_rings, segs=14, cap_start=True, cap_end=True)

    # 7. Muscular Back Legs with Authentic Angled Hock + Cloven Hooves (Z = 0.0)
    for side in (-1, 1):
        p_hp = bl_hp_l if side == -1 else bl_hp_r
        p_hk = bl_hk_l if side == -1 else bl_hk_r
        p_ft = bl_ft_l if side == -1 else bl_ft_r
        p_hf = bl_hf_l if side == -1 else bl_hf_r

        # Muscular haunch/thigh contour
        add_ellipsoid(
            bm,
            p_hp + Vector((-side * 0.015 * S, -0.04 * S, -0.02 * S)),
            (0.088 * S * W, 0.145 * S, 0.165 * S),
            rot_euler=(-0.18, 0, 0),
            mat_idx=M_COAT,
            segs=14,
            rings=10,
        )

        # Stifle/gaskin curve from hip -> forward stifle -> backward angled hock -> cannon -> hoof
        p_stifle = p_hp.lerp(p_hk, 0.42) + Vector((0, 0.068 * S, 0.02 * S))
        bleg_rings = [
            {"pos": p_hp + Vector((0, 0, 0.04 * S)), "rx": 0.074 * S, "ry": 0.105 * S, "mat_idx": M_COAT},
            {"pos": p_stifle, "rx": 0.056 * S, "ry": 0.078 * S, "mat_idx": M_COAT},
            {"pos": p_stifle.lerp(p_hk, 0.55), "rx": 0.038 * S, "ry": 0.050 * S, "mat_idx": M_COAT},
            {"pos": p_hk, "rx": 0.030 * S, "ry": 0.042 * S, "mat_idx": M_COAT},  # prominent angled hock
            {"pos": p_hk.lerp(p_ft, 0.50), "rx": 0.022 * S, "ry": 0.026 * S, "mat_idx": M_COAT},  # rear cannon bone
            {"pos": p_ft + Vector((0, -0.008 * S, 0)), "rx": 0.024 * S, "ry": 0.026 * S, "mat_idx": M_COAT},  # fetlock
            {"pos": p_ft.lerp(p_hf, 0.55), "rx": 0.020 * S, "ry": 0.023 * S, "mat_idx": M_COAT},
            {"pos": Vector((p_hf.x, p_hf.y - 0.005 * S, 0.045 * S)), "rx": 0.024 * S, "ry": 0.030 * S, "mat_idx": M_HOOF},
            {"pos": Vector((p_hf.x, p_hf.y + 0.006 * S, 0.002)),     "rx": 0.026 * S, "ry": 0.036 * S, "mat_idx": M_HOOF},
        ]
        add_lofted_tube(bm, bleg_rings, segs=14, cap_start=True, cap_end=True)

    # 8. Impressive Branching 8-Point Antlers (Stag Only!) - 4 points per side
    if is_stag:
        for side in (-1, 1):
            ped = pt(side * 0.044, 0.805, 1.462)
            # Pearled bony burr ring at base of antler
            add_ellipsoid(bm, ped + Vector((side * 0.006, 0, 0.008)), (0.020, 0.020, 0.012), mat_idx=M_ANTLER, segs=10, rings=6)

            # Main beam: rises slightly back/outward, sweeps wide in a classic whitetail basket, curves forward & up to tip (#1)
            beam_pts = [
                (ped, 0.0165),
                (ped + Vector((side * 0.055, -0.035, 0.075)), 0.0145),  # p1: brow tine fork
                (ped + Vector((side * 0.145, -0.045, 0.155)), 0.0135),  # p2: G2 tine fork
                (ped + Vector((side * 0.235, 0.015, 0.225)),  0.0120),  # p3: G3 tine fork
                (ped + Vector((side * 0.265, 0.115, 0.275)),  0.0095),
                (ped + Vector((side * 0.230, 0.225, 0.305)),  0.0065),
                (ped + Vector((side * 0.165, 0.285, 0.320)),  0.0028),  # main beam point
            ]
            beam_rings = [{"pos": p, "rx": r, "ry": r, "mat_idx": M_ANTLER} for p, r in beam_pts]
            add_lofted_tube(bm, beam_rings, segs=10, cap_start=True, cap_end=True)

            # Tine 1: Brow tine (G1) springing upward & inward near base
            b1 = beam_pts[1][0]
            add_lofted_tube(
                bm,
                [
                    {"pos": b1, "rx": 0.010, "ry": 0.010, "mat_idx": M_ANTLER},
                    {"pos": b1 + Vector((side * -0.008, 0.025, 0.055)), "rx": 0.0075, "ry": 0.0075, "mat_idx": M_ANTLER},
                    {"pos": b1 + Vector((side * -0.016, 0.045, 0.110)), "rx": 0.0025, "ry": 0.0025, "mat_idx": M_ANTLER},
                ],
                segs=8,
                cap_start=True,
                cap_end=True,
            )

            # Tine 2: Tall graceful G2 tine rising high
            b2 = beam_pts[2][0]
            add_lofted_tube(
                bm,
                [
                    {"pos": b2, "rx": 0.0115, "ry": 0.0115, "mat_idx": M_ANTLER},
                    {"pos": b2 + Vector((side * 0.025, 0.018, 0.095)), "rx": 0.0090, "ry": 0.0090, "mat_idx": M_ANTLER},
                    {"pos": b2 + Vector((side * 0.020, 0.048, 0.185)), "rx": 0.0062, "ry": 0.0062, "mat_idx": M_ANTLER},
                    {"pos": b2 + Vector((side * 0.005, 0.068, 0.245)), "rx": 0.0025, "ry": 0.0025, "mat_idx": M_ANTLER},
                ],
                segs=8,
                cap_start=True,
                cap_end=True,
            )

            # Tine 3: G3 tine rising from outer sweep
            b3 = beam_pts[3][0]
            add_lofted_tube(
                bm,
                [
                    {"pos": b3, "rx": 0.0105, "ry": 0.0105, "mat_idx": M_ANTLER},
                    {"pos": b3 + Vector((side * 0.012, 0.025, 0.085)), "rx": 0.0078, "ry": 0.0078, "mat_idx": M_ANTLER},
                    {"pos": b3 + Vector((side * -0.008, 0.055, 0.165)), "rx": 0.0024, "ry": 0.0024, "mat_idx": M_ANTLER},
                ],
                segs=8,
                cap_start=True,
                cap_end=True,
            )

    # Finalize mesh with smooth subsurf
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    assign_box_uvs(bm, scale=2.2)
    mesh_name = "StagDeerMesh" if is_stag else "DoeDeerMesh"
    mesh = bpy.data.meshes.new(mesh_name)
    bm.to_mesh(mesh)
    bm.free()

    deer_obj = bpy.data.objects.new(mesh_name, mesh)
    bpy.context.collection.objects.link(deer_obj)
    for m in mats:
        deer_obj.data.materials.append(m)

    mod = deer_obj.modifiers.new(name="Subsurf", type='SUBSURF')
    mod.levels = 1
    mod.render_levels = 1
    bpy.context.view_layer.objects.active = deer_obj
    deer_obj.select_set(True)
    bpy.ops.object.modifier_apply(modifier=mod.name)
    deer_obj.select_set(False)

    deer_obj.data.polygons.foreach_set("use_smooth", [True] * len(deer_obj.data.polygons))
    # Snap hooves cleanly to Z = 0.0
    min_z = min(v.co.z for v in deer_obj.data.vertices)
    if abs(min_z) > 1e-4:
        for v in deer_obj.data.vertices:
            v.co.z -= min_z
    deer_obj.data.update()

    # Paint organic coat gradients AFTER subsurf so gradients are silky smooth!
    paint_deer_coat_vertex_colors(deer_obj, scale=S, is_stag=is_stag)

    # ------------------------------------------------------------------
    # SMOOTH ANATOMICAL VERTEX WEIGHTING TO DeerRig
    # ------------------------------------------------------------------
    bone_segs = {b.name: (b.head_local.copy(), b.tail_local.copy()) for b in arm_obj.data.bones}

    def deer_weight_fn(co):
        # Normalized coordinates for clean region routing
        nco = co / S
        x, y, z = nco.x, nco.y, nco.z
        w = {}

        # Antlers & upper crown -> 100% Head!
        if z > 1.46 and (y > 0.72 or (is_stag and z > 1.50 and y > 0.50)):
            # Check ears first!
            if 0.56 < y < 0.84 and abs(x) > 0.075 and z < 1.66:
                eb = "Ear.L" if x < 0 else "Ear.R"
                d_ear, t_ear = point_to_segment_dist(co, *bone_segs[eb])
                d_hd, _ = point_to_segment_dist(co, *bone_segs["Head"])
                if d_ear < 0.08 * S:
                    t_blend = max(0.0, min(1.0, (abs(x) - 0.072) / 0.045))
                    return {eb: t_blend, "Head": 1.0 - t_blend}
            return {"Head": 1.0}

        # Ears (below 1.46 edge)
        if 0.60 < y < 0.82 and z > 1.40 and abs(x) > 0.085:
            eb = "Ear.L" if x < 0 else "Ear.R"
            d_ear, _ = point_to_segment_dist(co, *bone_segs[eb])
            if d_ear < 0.075 * S:
                t_blend = max(0.0, min(1.0, (abs(x) - 0.080) / 0.040))
                return {eb: t_blend, "Head": 1.0 - t_blend}

        # Tail domain
        if y < -0.68 and 0.62 < z < 0.96 and abs(x) < 0.085:
            t_blend = max(0.0, min(1.0, (-0.68 - y) / 0.07))
            return {"Tail": t_blend, "Hips": 1.0 - t_blend}

        # Legs domain (below belly line Z < 0.72)
        if z < 0.73:
            side_sfx = ".L" if x < 0 else ".R"
            if y > -0.05:
                # Front leg
                leg_bones = [f"FrontLegUpper{side_sfx}", f"FrontLegLower{side_sfx}", f"FrontHoof{side_sfx}"]
                if z > 0.58:
                    leg_bones.append("Chest")
            else:
                # Back leg
                leg_bones = [f"BackLegUpper{side_sfx}", f"BackLegLower{side_sfx}", f"BackHoof{side_sfx}"]
                if z > 0.58:
                    leg_bones.append("Hips")
            for bn in leg_bones:
                d, _ = point_to_segment_dist(co, *bone_segs[bn])
                sigma = 0.085 * S if "Hoof" not in bn else 0.055 * S
                w[bn] = math.exp(-(d * d) / (2.0 * sigma * sigma))
            return w

        # Neck & Head domain
        if z > 1.02 or y > 0.64:
            nh_bones = ["Chest", "Neck", "Head"]
            for bn in nh_bones:
                d, _ = point_to_segment_dist(co, *bone_segs[bn])
                sigma = 0.11 * S if bn != "Head" else 0.12 * S
                w[bn] = math.exp(-(d * d) / (2.0 * sigma * sigma))
            return w

        # Core Spine & Shoulder/Haunch blending
        core_bones = ["Hips", "Spine", "Chest", "Neck"]
        if y > 0.20:
            core_bones.append("FrontLegUpper.L" if x < 0 else "FrontLegUpper.R")
        elif y < -0.25:
            core_bones.append("BackLegUpper.L" if x < 0 else "BackLegUpper.R")
        for bn in core_bones:
            d, _ = point_to_segment_dist(co, *bone_segs[bn])
            sigma = 0.145 * S
            w[bn] = math.exp(-(d * d) / (2.0 * sigma * sigma))
        return w

    attach_mesh_to_armature(deer_obj, arm_obj, deer_weight_fn)

    # Export
    fname = "stag_deer.glb" if is_stag else "doe_deer.glb"
    filepath = os.path.join(OUT_DIR, fname)
    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.export_scene.gltf(
        filepath=filepath,
        export_format='GLB',
        export_yup=True,
        export_apply=False,
        export_materials='EXPORT',
        export_skins=True,
        export_animations=False,
        export_vertex_color='MATERIAL',
    )

    mins = Vector((1e9, 1e9, 1e9))
    maxs = Vector((-1e9, -1e9, -1e9))
    for corner in deer_obj.bound_box:
        wc = deer_obj.matrix_world @ Vector(corner)
        mins.x, mins.y, mins.z = min(mins.x, wc.x), min(mins.y, wc.y), min(mins.z, wc.z)
        maxs.x, maxs.y, maxs.z = max(maxs.x, wc.x), max(maxs.y, wc.y), max(maxs.z, wc.z)

    tris = sum(len(p.vertices) - 2 for p in deer_obj.data.polygons)
    fsize = os.path.getsize(filepath)
    print(f"\n[EXPORTED] {fname} ({fsize/1024:.1f} KB)")
    print(f"  Mesh: {deer_obj.name} | Verts: {len(deer_obj.data.vertices)} | Tris: {tris}")
    print(
        f"  Blender BBox: X[{mins.x:.3f}..{maxs.x:.3f}] "
        f"Y[{mins.y:.3f}..{maxs.y:.3f}] Z[{mins.z:.3f}..{maxs.z:.3f}]"
    )
    print(
        f"  Godot   BBox: X[{mins.x:.3f}..{maxs.x:.3f}] "
        f"Y[{mins.z:.3f}..{maxs.z:.3f}] Z[{-maxs.y:.3f}..{-mins.y:.3f}]"
    )
    bnames = [b.name for b in arm_obj.data.bones]
    print(f"  Armature '{arm_obj.name}' ({len(bnames)} bones): {bnames}")


if __name__ == "__main__":
    print("=== Generating Deer 3D Assets ===")
    build_deer(is_stag=True)
    build_deer(is_stag=False)
    print("\n=== Deer 3D Assets Complete ===")
