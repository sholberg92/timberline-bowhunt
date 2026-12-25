"""
Timberline: Bowhunt - Hunter 3D Asset Generator (Blender 5.2 LTS Headless)
Generates:
  - assets/models/hunter/archer_human.glb
  - assets/models/hunter/recurve_bow.glb
  - assets/models/hunter/quiver.glb
  - assets/models/hunter/arrow.glb

Orientation convention (Blender -> Godot 4.8 glTF with export_yup=True):
  - Blender +Y -> Godot -Z (Forward)
  - Blender +Z -> Godot +Y (Up)
  - Blender +X -> Godot +X (Right)
  - Therefore character/arrow face +Y, Left is -X, Right is +X, feet at Z=0.
"""

import os
import sys
import math
import random
import bpy
import bmesh
from mathutils import Vector, Matrix, Euler
import numpy as np

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
PROJECT_ROOT = os.path.abspath(os.path.join(SCRIPT_DIR, ".."))
OUT_DIR = os.path.join(PROJECT_ROOT, "assets", "models", "hunter")
os.makedirs(OUT_DIR, exist_ok=True)


# ---------------------------------------------------------------------------
# Scene & Procedural PBR Texture Utilities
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
    # Smoothstep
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
        acc += amp * _value_noise_2d(h, w, base_y * (2 ** o), base_x * (2 ** o), seed + o * 31)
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


def make_pbr_material(
    name,
    base_color,
    roughness=0.65,
    metallic=0.0,
    pattern="none",
    color_alt=None,
    bump_strength=0.18,
    emission_color=None,
    emission_strength=0.0,
    coat_weight=0.0,
    seed=1,
    tex_size=256,
):
    mat = bpy.data.materials.new(name=name)
    nt = mat.node_tree
    nodes = nt.nodes
    links = nt.links
    bsdf = nodes.get("Principled BSDF")
    if bsdf is None:
        bsdf = nodes.new("ShaderNodeBsdfPrincipled")

    bsdf.inputs["Base Color"].default_value = (*base_color, 1.0)
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    if "Coat Weight" in bsdf.inputs and coat_weight > 0.0:
        bsdf.inputs["Coat Weight"].default_value = coat_weight
    if emission_color is not None and emission_strength > 0.0:
        bsdf.inputs["Emission Color"].default_value = (*emission_color, 1.0)
        bsdf.inputs["Emission Strength"].default_value = emission_strength

    if pattern != "none":
        c0 = np.array(base_color, dtype=np.float32)
        c1 = np.array(color_alt if color_alt is not None else tuple(v * 0.72 for v in base_color), dtype=np.float32)
        h = w = tex_size
        if pattern == "wood":
            n = _fbm_2d(h, w, 4, 24, octaves=4, seed=seed)
            xs = np.linspace(0, 1, w)[None, :]
            rings = 0.5 + 0.5 * np.sin((xs * 14.0 + n * 3.8) * math.pi * 2.0)
            fine = _fbm_2d(h, w, 6, 48, octaves=2, seed=seed + 7)
            t = np.clip(rings * 0.65 + fine * 0.35, 0.0, 1.0)
            hmap = t
        elif pattern == "leather":
            grain = _fbm_2d(h, w, 24, 24, octaves=3, seed=seed)
            macro = _fbm_2d(h, w, 5, 5, octaves=3, seed=seed + 11)
            t = np.clip(grain * 0.45 + macro * 0.55, 0.0, 1.0)
            hmap = grain * 0.7 + macro * 0.3
        elif pattern == "wool":
            yy, xx = np.mgrid[0:h, 0:w]
            weave = 0.5 + 0.25 * np.sin(yy * 0.85) + 0.25 * np.sin(xx * 0.85)
            macro = _fbm_2d(h, w, 8, 8, octaves=3, seed=seed)
            t = np.clip(weave * 0.35 + macro * 0.65, 0.0, 1.0)
            hmap = weave * 0.6 + macro * 0.4
        elif pattern == "skin":
            fine = _fbm_2d(h, w, 16, 16, octaves=3, seed=seed)
            macro = _fbm_2d(h, w, 4, 4, octaves=2, seed=seed + 3)
            t = np.clip(fine * 0.3 + macro * 0.7, 0.0, 1.0)
            hmap = fine * 0.5
        elif pattern == "fur":
            streaks = _fbm_2d(h, w, 6, 36, octaves=4, seed=seed)
            t = np.clip(streaks, 0.0, 1.0)
            hmap = streaks
        elif pattern == "metal":
            brush = _fbm_2d(h, w, 4, 32, octaves=3, seed=seed)
            t = np.clip(brush, 0.0, 1.0)
            hmap = brush * 0.4
        else:
            t = _fbm_2d(h, w, 8, 8, octaves=3, seed=seed)
            hmap = t

        col_rgba = np.ones((h, w, 4), dtype=np.float32)
        col_rgba[..., :3] = c0[None, None, :] * (1.0 - t[..., None]) + c1[None, None, :] * t[..., None]
        col_img = _make_blender_image(f"{name}_albedo", col_rgba, is_non_color=False)

        tex_col = nodes.new("ShaderNodeTexImage")
        tex_col.image = col_img
        links.new(tex_col.outputs["Color"], bsdf.inputs["Base Color"])

        if bump_strength > 0.0:
            norm_rgba = _height_to_normal_rgba(hmap, strength=bump_strength * 5.0)
            norm_img = _make_blender_image(f"{name}_normal", norm_rgba, is_non_color=True)
            tex_norm = nodes.new("ShaderNodeTexImage")
            tex_norm.image = norm_img
            norm_map = nodes.new("ShaderNodeNormalMap")
            norm_map.inputs["Strength"].default_value = min(1.0, bump_strength * 2.5)
            links.new(tex_norm.outputs["Color"], norm_map.inputs["Color"])
            links.new(norm_map.outputs["Normal"], bsdf.inputs["Normal"])

        # Keep scalar Roughness & Metallic on Principled BSDF so glTF never packs
        # roughness values into the blue Metallic channel (prevents unintended chrome sheen).
        bsdf.inputs["Roughness"].default_value = roughness
        bsdf.inputs["Metallic"].default_value = metallic

    return mat


# ---------------------------------------------------------------------------
# BMesh Organic Modeling Helpers
# ---------------------------------------------------------------------------

def assign_box_uvs(bm, scale=2.0):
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


def add_lofted_tube(
    bm,
    rings,
    segs=16,
    cap_start=True,
    cap_end=True,
    mat_idx=0,
    profile_fn=None,
):
    """
    rings: list of dicts with:
      - pos: Vector
      - rx, ry: float (local X and local Y radii)
      - dir (optional): Vector tangent direction (auto-computed from neighbors if omitted)
      - up_hint (optional): Vector reference for local X/Y frame
      - profile_args (optional): extra dict passed to profile_fn(theta, ring_idx, ring) -> (sx, sy)
    """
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
            t = Vector((0, 0, 1))
        tangents.append(t)

    vert_rings = []
    prev_right = None
    for i, ring in enumerate(rings):
        t = tangents[i]
        hint = ring.get("up_hint", Vector((1, 0, 0)))
        if prev_right is None:
            if abs(t.dot(hint)) > 0.95:
                hint = Vector((0, 1, 0))
            right = (hint - t * hint.dot(t)).normalized()
        else:
            # Parallel transport frame to prevent twisting
            right = prev_right - t * prev_right.dot(t)
            if right.length < 1e-5:
                right = Vector((1, 0, 0)) if abs(t.x) < 0.9 else Vector((0, 1, 0))
                right = (right - t * right.dot(t)).normalized()
            else:
                right.normalize()
        prev_right = right
        fwd = t.cross(right).normalized()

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
            co = pos + right * cx + fwd * cy
            vring.append(bm.verts.new(co))
        vert_rings.append(vring)

    created_faces = []
    for i in range(n_rings - 1):
        r0 = vert_rings[i]
        r1 = vert_rings[i + 1]
        rmat = rings[i].get("mat_idx", mat_idx)
        for s in range(segs):
            sn = (s + 1) % segs
            f = bm.faces.new((r0[s], r0[sn], r1[sn], r1[s]))
            f.material_index = rmat
            f.smooth = True
            created_faces.append(f)

    if cap_start and len(vert_rings[0]) >= 3:
        center = bm.verts.new(rings[0]["pos"])
        r0 = vert_rings[0]
        rmat = rings[0].get("mat_idx", mat_idx)
        for s in range(segs):
            sn = (s + 1) % segs
            f = bm.faces.new((center, r0[sn], r0[s]))
            f.material_index = rmat
            f.smooth = True
            created_faces.append(f)

    if cap_end and len(vert_rings[-1]) >= 3:
        center = bm.verts.new(rings[-1]["pos"])
        r1 = vert_rings[-1]
        rmat = rings[-1].get("mat_idx", mat_idx)
        for s in range(segs):
            sn = (s + 1) % segs
            f = bm.faces.new((center, r1[s], r1[sn]))
            f.material_index = rmat
            f.smooth = True
            created_faces.append(f)

    return vert_rings, created_faces


def add_ellipsoid(bm, center, radii, rot_euler=(0, 0, 0), segs=16, rings=10, mat_idx=0):
    res = bmesh.ops.create_uvsphere(bm, u_segments=segs, v_segments=rings, radius=1.0)
    verts = res["verts"]
    rot_m = Euler(rot_euler, 'XYZ').to_matrix().to_4x4()
    scale_m = Matrix.Diagonal((radii[0], radii[1], radii[2], 1.0))
    trans_m = Matrix.Translation(center)
    xf = trans_m @ rot_m @ scale_m
    for v in verts:
        v.co = xf @ v.co
    vset = set(verts)
    for f in bm.faces:
        if all(v in vset for v in f.verts):
            f.material_index = mat_idx
            f.smooth = True
    return verts


def finalize_bmesh_object(name, bm, materials, subsurf_levels=1, uv_scale=2.0):
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    assign_box_uvs(bm, scale=uv_scale)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()

    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    for m in materials:
        obj.data.materials.append(m)

    if subsurf_levels > 0:
        mod = obj.modifiers.new(name="Subsurf", type='SUBSURF')
        mod.levels = subsurf_levels
        mod.render_levels = subsurf_levels
        bpy.context.view_layer.objects.active = obj
        obj.select_set(True)
        bpy.ops.object.modifier_apply(modifier=mod.name)
        obj.select_set(False)

    mesh = obj.data
    mesh.polygons.foreach_set("use_smooth", [True] * len(mesh.polygons))
    mesh.update()
    return obj


# ---------------------------------------------------------------------------
# Rigging & Smooth Skinning Utilities
# ---------------------------------------------------------------------------

def point_to_segment_dist(p, a, b):
    ab = b - a
    ab_len2 = ab.length_squared
    if ab_len2 < 1e-9:
        return (p - a).length, 0.0
    t = max(0.0, min(1.0, (p - a).dot(ab) / ab_len2))
    proj = a + ab * t
    return (p - proj).length, t


def create_armature(name, bone_specs):
    """
    bone_specs: list of tuples (bone_name, parent_name_or_None, head_vec, tail_vec, roll_rad)
    """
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
    """
    Assigns normalized vertex weights (top 4 bones per vertex) via weight_fn(co) -> dict[bone_name, weight].
    """
    mesh_obj.parent = arm_obj
    mod = mesh_obj.modifiers.new(name="Armature", type='ARMATURE')
    mod.object = arm_obj

    bone_names = [b.name for b in arm_obj.data.bones]
    vgroups = {}
    for bname in bone_names:
        vgroups[bname] = mesh_obj.vertex_groups.new(name=bname)

    verts = mesh_obj.data.vertices
    for v in verts:
        wdict = weight_fn(v.co)
        # Filter positive, keep top 4, normalize
        items = [(k, val) for k, val in wdict.items() if val > 1e-5 and k in vgroups]
        if not items:
            items = [(bone_names[0], 1.0)]
        items.sort(key=lambda x: x[1], reverse=True)
        items = items[:4]
        total = sum(val for _, val in items)
        for bname, val in items:
            vgroups[bname].add([v.index], val / total, 'REPLACE')


def export_glb_and_report(filepath, arm_obj=None):
    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.export_scene.gltf(
        filepath=filepath,
        export_format='GLB',
        export_yup=True,
        export_apply=False,
        export_materials='EXPORT',
        export_skins=True,
        export_animations=False,
    )
    # Compute world-space bbox across all mesh objects
    mins = Vector((1e9, 1e9, 1e9))
    maxs = Vector((-1e9, -1e9, -1e9))
    total_verts = 0
    total_tris = 0
    mesh_names = []
    for obj in bpy.data.objects:
        if obj.type == 'MESH':
            mesh_names.append(obj.name)
            total_verts += len(obj.data.vertices)
            total_tris += sum(len(p.vertices) - 2 for p in obj.data.polygons)
            for corner in obj.bound_box:
                wc = obj.matrix_world @ Vector(corner)
                mins.x = min(mins.x, wc.x)
                mins.y = min(mins.y, wc.y)
                mins.z = min(mins.z, wc.z)
                maxs.x = max(maxs.x, wc.x)
                maxs.y = max(maxs.y, wc.y)
                maxs.z = max(maxs.z, wc.z)

    fsize = os.path.getsize(filepath)
    print(f"\n[EXPORTED] {os.path.basename(filepath)} ({fsize/1024:.1f} KB)")
    print(f"  Meshes: {mesh_names} | Verts: {total_verts} | Tris: {total_tris}")
    print(
        f"  Blender BBox: X[{mins.x:.3f}..{maxs.x:.3f}] "
        f"Y[{mins.y:.3f}..{maxs.y:.3f}] Z[{mins.z:.3f}..{maxs.z:.3f}]"
    )
    print(
        f"  Godot   BBox: X[{mins.x:.3f}..{maxs.x:.3f}] "
        f"Y[{mins.z:.3f}..{maxs.z:.3f}] Z[{-maxs.y:.3f}..{-mins.y:.3f}]"
    )
    if arm_obj is not None:
        bnames = [b.name for b in arm_obj.data.bones]
        print(f"  Armature '{arm_obj.name}' ({len(bnames)} bones): {bnames}")


# ===========================================================================
# 1. ARCHER HUMAN (archer_human.glb)
# ===========================================================================

def build_archer_human():
    reset_scene()

    # Rich PBR Materials
    m_skin = make_pbr_material("Skin", (0.76, 0.56, 0.44), roughness=0.52, pattern="skin", color_alt=(0.66, 0.46, 0.35), bump_strength=0.06, seed=10)
    m_tunic = make_pbr_material("RangerTunic", (0.14, 0.25, 0.14), roughness=0.84, pattern="wool", color_alt=(0.09, 0.17, 0.09), bump_strength=0.16, seed=11)
    m_tunic_trim = make_pbr_material("TunicTrim", (0.28, 0.21, 0.13), roughness=0.78, pattern="wool", color_alt=(0.20, 0.14, 0.09), bump_strength=0.14, seed=12)
    m_trousers = make_pbr_material("RangerTrousers", (0.19, 0.18, 0.15), roughness=0.85, pattern="wool", color_alt=(0.13, 0.12, 0.10), bump_strength=0.14, seed=13)
    m_leather_dark = make_pbr_material("LeatherDark", (0.17, 0.10, 0.06), roughness=0.52, pattern="leather", color_alt=(0.11, 0.06, 0.03), bump_strength=0.22, seed=14)
    m_leather_warm = make_pbr_material("LeatherWarm", (0.32, 0.18, 0.09), roughness=0.48, pattern="leather", color_alt=(0.22, 0.12, 0.05), bump_strength=0.24, seed=15)
    m_brass = make_pbr_material("Brass", (0.78, 0.61, 0.24), roughness=0.30, metallic=0.92, pattern="metal", color_alt=(0.64, 0.47, 0.16), bump_strength=0.08, seed=16)
    m_hair = make_pbr_material("HairBrown", (0.14, 0.09, 0.06), roughness=0.68, pattern="fur", color_alt=(0.08, 0.05, 0.03), bump_strength=0.18, seed=17)
    m_hood = make_pbr_material("RangerHood", (0.11, 0.20, 0.11), roughness=0.86, pattern="wool", color_alt=(0.07, 0.13, 0.07), bump_strength=0.18, seed=18)
    m_eye_sclera = make_pbr_material("EyeSclera", (0.88, 0.86, 0.83), roughness=0.18, coat_weight=0.8)
    m_eye_iris = make_pbr_material("EyeIris", (0.12, 0.16, 0.10), roughness=0.12, coat_weight=0.9)
    m_boot_sole = make_pbr_material("BootSole", (0.08, 0.06, 0.05), roughness=0.88, pattern="leather", color_alt=(0.05, 0.04, 0.03), bump_strength=0.2, seed=19)

    body_mats = [m_skin, m_tunic, m_tunic_trim, m_trousers, m_leather_dark, m_leather_warm, m_brass, m_boot_sole]
    MAT_SKIN, MAT_TUNIC, MAT_TRIM, MAT_TROUSERS, MAT_LEATHER_DARK, MAT_LEATHER_WARM, MAT_BRASS, MAT_SOLE = range(8)

    # Exact skeleton definition (1.78m tall, standing on Z=0, facing +Y, relaxed A-pose ~35 deg down)
    # Left = -X, Right = +X
    arm_angle = math.radians(35.0)
    sh_l = Vector((-0.185, -0.005, 1.435))
    ua_len = 0.285
    fa_len = 0.255
    ha_len = 0.105

    el_l = sh_l + Vector((-math.cos(arm_angle) * ua_len, -0.025, -math.sin(arm_angle) * ua_len))
    wr_l = el_l + Vector((-math.cos(arm_angle - 0.06) * fa_len, 0.048, -math.sin(arm_angle - 0.06) * fa_len))
    ht_l = wr_l + Vector((-math.cos(arm_angle - 0.06) * ha_len, 0.028, -math.sin(arm_angle - 0.06) * ha_len))

    def mirror_x(v):
        return Vector((-v.x, v.y, v.z))

    sh_r = mirror_x(sh_l)
    el_r = mirror_x(el_l)
    wr_r = mirror_x(wr_l)
    ht_r = mirror_x(ht_l)

    hip_l = Vector((-0.102, 0.0, 0.92))
    knee_l = Vector((-0.108, 0.015, 0.50))
    ank_l = Vector((-0.112, -0.015, 0.088))
    toe_l = Vector((-0.112, 0.145, 0.032))

    hip_r = mirror_x(hip_l)
    knee_r = mirror_x(knee_l)
    ank_r = mirror_x(ank_l)
    toe_r = mirror_x(toe_l)

    bone_specs = [
        ("Hips", None, Vector((0, 0, 0.92)), Vector((0, 0, 1.07)), 0.0),
        ("Spine", "Hips", Vector((0, 0, 1.07)), Vector((0, 0.005, 1.24)), 0.0),
        ("Spine1", "Spine", Vector((0, 0.005, 1.24)), Vector((0, 0.005, 1.38)), 0.0),
        ("Chest", "Spine1", Vector((0, 0.005, 1.38)), Vector((0, 0.0, 1.49)), 0.0),
        ("Neck", "Chest", Vector((0, 0.0, 1.49)), Vector((0, 0.005, 1.585)), 0.0),
        ("Head", "Neck", Vector((0, 0.005, 1.585)), Vector((0, 0.01, 1.78)), 0.0),
        ("Shoulder.L", "Chest", Vector((-0.045, 0.0, 1.435)), sh_l, 0.0),
        ("UpperArm.L", "Shoulder.L", sh_l, el_l, 0.0),
        ("Forearm.L", "UpperArm.L", el_l, wr_l, 0.0),
        ("Hand.L", "Forearm.L", wr_l, ht_l, 0.0),
        ("Shoulder.R", "Chest", Vector((0.045, 0.0, 1.435)), sh_r, 0.0),
        ("UpperArm.R", "Shoulder.R", sh_r, el_r, 0.0),
        ("Forearm.R", "UpperArm.R", el_r, wr_r, 0.0),
        ("Hand.R", "Forearm.R", wr_r, ht_r, 0.0),
        ("Thigh.L", "Hips", hip_l, knee_l, 0.0),
        ("Shin.L", "Thigh.L", knee_l, ank_l, 0.0),
        ("Foot.L", "Shin.L", ank_l, toe_l, 0.0),
        ("Thigh.R", "Hips", hip_r, knee_r, 0.0),
        ("Shin.R", "Thigh.R", knee_r, ank_r, 0.0),
        ("Foot.R", "Shin.R", ank_r, toe_r, 0.0),
    ]
    arm_obj = create_armature("ArcherRig", bone_specs)

    # ------------------------------------------------------------------
    # BODY + CLOTHING + GEAR MESH (BodyMesh)
    # ------------------------------------------------------------------
    bm = bmesh.new()

    def torso_profile(theta, cx, cy, i, ring):
        # Subtle anatomical shaping: fuller pectorals in front (+Y -> sin(theta)>0),
        # slight spine furrow in back (sin(theta)<0), squared shoulder breadth
        st = math.sin(theta)
        ct = math.cos(theta)
        pec = ring.get("pec", 0.0)
        if st > 0:
            # Chest/pectorals
            cy += pec * st * (0.65 + 0.35 * (1.0 - abs(ct)))
        else:
            # Back spine indentation
            cy -= 0.008 * (-st) * (1.0 - abs(ct)) ** 2
        return cx, cy

    # Torso & Ranger Tunic (from lower tunic hem Z=0.73 up to neck collar Z=1.52)
    torso_rings = [
        {"pos": Vector((0, -0.005, 0.74)), "rx": 0.195, "ry": 0.135, "mat_idx": MAT_TRIM},
        {"pos": Vector((0, -0.005, 0.77)), "rx": 0.192, "ry": 0.132, "mat_idx": MAT_TUNIC},
        {"pos": Vector((0, -0.005, 0.86)), "rx": 0.180, "ry": 0.122, "mat_idx": MAT_TUNIC},
        {"pos": Vector((0, 0.000, 0.94)), "rx": 0.172, "ry": 0.118, "mat_idx": MAT_TUNIC},
        {"pos": Vector((0, 0.004, 1.03)), "rx": 0.156, "ry": 0.108, "mat_idx": MAT_TUNIC},
        {"pos": Vector((0, 0.006, 1.12)), "rx": 0.160, "ry": 0.112, "mat_idx": MAT_TUNIC},
        {"pos": Vector((0, 0.010, 1.23)), "rx": 0.178, "ry": 0.125, "mat_idx": MAT_TUNIC, "pec": 0.012},
        {"pos": Vector((0, 0.012, 1.34)), "rx": 0.205, "ry": 0.132, "mat_idx": MAT_TUNIC, "pec": 0.020},
        {"pos": Vector((0, 0.004, 1.435)), "rx": 0.212, "ry": 0.120, "mat_idx": MAT_TUNIC, "pec": 0.010},
        {"pos": Vector((0, 0.002, 1.485)), "rx": 0.125, "ry": 0.088, "mat_idx": MAT_TRIM},
        {"pos": Vector((0, 0.003, 1.520)), "rx": 0.072, "ry": 0.068, "mat_idx": MAT_TRIM},
        {"pos": Vector((0, 0.004, 1.555)), "rx": 0.056, "ry": 0.056, "mat_idx": MAT_SKIN},
    ]
    add_lofted_tube(bm, torso_rings, segs=24, cap_start=True, cap_end=True, profile_fn=torso_profile)

    # Wide leather belt around waist (Z=0.97..1.055)
    belt_rings = [
        {"pos": Vector((0, 0.002, 0.972)), "rx": 0.174, "ry": 0.122, "mat_idx": MAT_LEATHER_DARK},
        {"pos": Vector((0, 0.003, 0.985)), "rx": 0.177, "ry": 0.125, "mat_idx": MAT_LEATHER_DARK},
        {"pos": Vector((0, 0.004, 1.038)), "rx": 0.172, "ry": 0.122, "mat_idx": MAT_LEATHER_DARK},
        {"pos": Vector((0, 0.004, 1.050)), "rx": 0.168, "ry": 0.118, "mat_idx": MAT_LEATHER_DARK},
    ]
    add_lofted_tube(bm, belt_rings, segs=24, cap_start=True, cap_end=True)

    # Brass belt buckle at front (+Y)
    add_ellipsoid(bm, Vector((0, 0.126, 1.012)), (0.036, 0.012, 0.034), mat_idx=MAT_BRASS, segs=12, rings=8)
    add_ellipsoid(bm, Vector((0, 0.130, 1.012)), (0.020, 0.009, 0.018), mat_idx=MAT_LEATHER_WARM, segs=10, rings=6)

    # Leather belt pouch on right hip (+X)
    add_ellipsoid(bm, Vector((0.178, 0.035, 0.945)), (0.034, 0.052, 0.062), rot_euler=(0, 0.12, -0.2), mat_idx=MAT_LEATHER_WARM, segs=14, rings=10)
    add_ellipsoid(bm, Vector((0.186, 0.038, 0.978)), (0.033, 0.050, 0.025), rot_euler=(0, 0.15, -0.2), mat_idx=MAT_LEATHER_DARK, segs=12, rings=8)
    add_ellipsoid(bm, Vector((0.208, 0.044, 0.956)), (0.009, 0.009, 0.009), mat_idx=MAT_BRASS, segs=8, rings=6)

    # Archer Leather Chestguard (covers left chest -X so bowstring clears smoothly) & Diagonal Baldric Strap
    # Build diagonal leather strap wrapping cleanly over left shoulder (-X) down to right hip (+X)
    strap_pts = []
    n_strap = 22
    for k in range(n_strap + 1):
        ang = (2.0 * math.pi * k) / n_strap
        # Diagonal path around torso: at top-left (x=-0.12, z=1.47) to bottom-right (x=+0.17, z=1.01)
        t = 0.5 + 0.5 * math.cos(ang)  # 1 at top-left, 0 at bottom-right
        z = 1.01 + t * 0.455
        x_center = 0.175 * (1.0 - t) - 0.115 * t
        # Front/back offset from torso radius
        rad_y = 0.126 + 0.016 * math.sin(t * math.pi)
        y = math.sin(ang) * rad_y + (0.012 if math.sin(ang) > 0 else -0.004)
        # Keep slightly outside torso hull
        if math.sin(ang) > 0:
            y = max(y, 0.015)
        strap_pts.append(Vector((x_center, y, z)))
    strap_rings = [
        {"pos": p, "rx": 0.024, "ry": 0.009, "mat_idx": MAT_LEATHER_WARM}
        for p in strap_pts
    ]
    add_lofted_tube(bm, strap_rings, segs=10, cap_start=False, cap_end=False)

    # Sculpted leather chestguard pad on left pectoral (-X, +Y)
    add_ellipsoid(
        bm,
        Vector((-0.088, 0.118, 1.325)),
        (0.088, 0.032, 0.105),
        rot_euler=(0.14, 0.18, 0.32),
        mat_idx=MAT_LEATHER_WARM,
        segs=16,
        rings=10,
    )
    # Brass chest buckle on baldric
    add_ellipsoid(bm, Vector((-0.022, 0.142, 1.29)), (0.020, 0.009, 0.022), rot_euler=(0.1, 0, -0.4), mat_idx=MAT_BRASS, segs=10, rings=6)

    # Shoulder pauldrons / tunic sleeve caps (smooth transition into arms)
    for side in (-1, 1):
        s_sh = sh_l if side == -1 else sh_r
        s_el = el_l if side == -1 else el_r
        s_wr = wr_l if side == -1 else wr_r
        s_ht = ht_l if side == -1 else ht_r

        # Arm loft: shoulder -> biceps -> elbow -> forearm -> wrist
        def lerp(a, b, t):
            return a.lerp(b, t)

        arm_rings = [
            {"pos": Vector((side * 0.145, 0.002, 1.445)), "rx": 0.072, "ry": 0.072, "mat_idx": MAT_TUNIC},
            {"pos": s_sh, "rx": 0.068, "ry": 0.066, "mat_idx": MAT_TUNIC},
            {"pos": lerp(s_sh, s_el, 0.35), "rx": 0.058, "ry": 0.056, "mat_idx": MAT_TUNIC},
            {"pos": lerp(s_sh, s_el, 0.72), "rx": 0.052, "ry": 0.050, "mat_idx": MAT_TUNIC},
            {"pos": s_el, "rx": 0.048, "ry": 0.046, "mat_idx": MAT_TUNIC},
            {"pos": lerp(s_el, s_wr, 0.25), "rx": 0.047, "ry": 0.045, "mat_idx": MAT_TUNIC if side == 1 else MAT_LEATHER_WARM},
            {"pos": lerp(s_el, s_wr, 0.55), "rx": 0.042, "ry": 0.040, "mat_idx": MAT_TUNIC if side == 1 else MAT_LEATHER_WARM},
            {"pos": lerp(s_el, s_wr, 0.85), "rx": 0.036, "ry": 0.034, "mat_idx": MAT_TRIM if side == 1 else MAT_LEATHER_DARK},
            {"pos": s_wr, "rx": 0.031, "ry": 0.027, "mat_idx": MAT_SKIN},
        ]
        add_lofted_tube(bm, arm_rings, segs=16, cap_start=True, cap_end=True)

        # Left Forearm Leather Archer Bracer (side == -1, X < 0)
        if side == -1:
            bracer_rings = [
                {"pos": lerp(s_el, s_wr, 0.20), "rx": 0.051, "ry": 0.048, "mat_idx": MAT_LEATHER_WARM},
                {"pos": lerp(s_el, s_wr, 0.42), "rx": 0.049, "ry": 0.046, "mat_idx": MAT_LEATHER_WARM},
                {"pos": lerp(s_el, s_wr, 0.68), "rx": 0.044, "ry": 0.041, "mat_idx": MAT_LEATHER_WARM},
                {"pos": lerp(s_el, s_wr, 0.90), "rx": 0.039, "ry": 0.036, "mat_idx": MAT_LEATHER_DARK},
            ]
            add_lofted_tube(bm, bracer_rings, segs=16, cap_start=True, cap_end=True)
            # 3 leather bracer straps with tiny brass buckles
            for st in (0.30, 0.55, 0.78):
                sp = lerp(s_el, s_wr, st)
                d = (s_wr - s_el).normalized()
                add_lofted_tube(
                    bm,
                    [
                        {"pos": sp - d * 0.008, "rx": 0.052 - st * 0.011, "ry": 0.049 - st * 0.011, "mat_idx": MAT_LEATHER_DARK},
                        {"pos": sp + d * 0.008, "rx": 0.051 - st * 0.011, "ry": 0.048 - st * 0.011, "mat_idx": MAT_LEATHER_DARK},
                    ],
                    segs=14,
                    cap_start=False,
                    cap_end=False,
                )

        # Sculpted Hand (Palm + Curled Fingers + Thumb)
        # Right hand (side == +1) wears dark leather 3-finger shooting glove!
        hand_dir = (s_ht - s_wr).normalized()
        palm_up = Vector((0, 0, 1))
        palm_in = (hand_dir.cross(palm_up)).normalized()
        if side == 1:
            palm_in = -palm_in  # points toward body/forward
        palm_norm = (hand_dir.cross(palm_in)).normalized()

        hand_mat = MAT_LEATHER_DARK if side == 1 else MAT_SKIN
        finger_mat = MAT_LEATHER_DARK if side == 1 else MAT_SKIN

        # Palm loft
        palm_rings = [
            {"pos": s_wr, "rx": 0.028, "ry": 0.019, "mat_idx": hand_mat},
            {"pos": s_wr + hand_dir * 0.032, "rx": 0.036, "ry": 0.017, "mat_idx": hand_mat},
            {"pos": s_wr + hand_dir * 0.068, "rx": 0.037, "ry": 0.015, "mat_idx": hand_mat},
            {"pos": s_wr + hand_dir * 0.082, "rx": 0.032, "ry": 0.012, "mat_idx": hand_mat},
        ]
        add_lofted_tube(bm, palm_rings, segs=12, cap_start=True, cap_end=True)

        # 4 sculpted fingers (index, middle, ring, pinky)
        finger_offsets = [(-0.024, 0.062, 0.0075), (-0.008, 0.068, 0.0078), (0.008, 0.064, 0.0075), (0.023, 0.052, 0.0068)]
        for fi, (foff, flen, frad) in enumerate(finger_offsets):
            # On right hand, 3-finger archery shooting glove covers index, middle, ring (fi in 0,1,2) in dark leather!
            fmat = MAT_LEATHER_DARK if (side == 1 and fi < 3) else MAT_SKIN
            fbase = s_wr + hand_dir * 0.072 + Vector((0, 0.008, 0)) + palm_norm * (foff * 0.9)
            fmid = fbase + hand_dir * (flen * 0.55) + Vector((0, 0.014, -0.008))
            ftip = fmid + hand_dir * (flen * 0.45) + Vector((0, 0.020, -0.012))
            add_lofted_tube(
                bm,
                [
                    {"pos": fbase, "rx": frad, "ry": frad * 0.9, "mat_idx": fmat},
                    {"pos": fmid, "rx": frad * 0.88, "ry": frad * 0.82, "mat_idx": fmat},
                    {"pos": ftip, "rx": frad * 0.65, "ry": frad * 0.62, "mat_idx": fmat},
                ],
                segs=8,
                cap_start=True,
                cap_end=True,
            )

        # Thumb
        tbase = s_wr + hand_dir * 0.028 + Vector((0, 0.024, 0.012))
        tmid = tbase + hand_dir * 0.026 + Vector((0, 0.020, 0.005))
        ttip = tmid + hand_dir * 0.024 + Vector((0, 0.012, -0.004))
        add_lofted_tube(
            bm,
            [
                {"pos": tbase, "rx": 0.011, "ry": 0.010, "mat_idx": MAT_SKIN},
                {"pos": tmid, "rx": 0.0095, "ry": 0.009, "mat_idx": MAT_SKIN},
                {"pos": ttip, "rx": 0.0075, "ry": 0.0072, "mat_idx": MAT_SKIN},
            ],
            segs=8,
            cap_start=True,
            cap_end=True,
        )

    # Legs (Fitted Ranger Trousers + Tall Laced Leather Boots resting at Z=0.0)
    for side in (-1, 1):
        l_hip = hip_l if side == -1 else hip_r
        l_knee = knee_l if side == -1 else knee_r
        l_ank = ank_l if side == -1 else ank_r
        l_toe = toe_l if side == -1 else toe_r

        leg_rings = [
            {"pos": l_hip + Vector((0, 0, 0.04)), "rx": 0.095, "ry": 0.098, "mat_idx": MAT_TROUSERS},
            {"pos": l_hip.lerp(l_knee, 0.25), "rx": 0.088, "ry": 0.090, "mat_idx": MAT_TROUSERS},
            {"pos": l_hip.lerp(l_knee, 0.65), "rx": 0.072, "ry": 0.074, "mat_idx": MAT_TROUSERS},
            {"pos": l_knee, "rx": 0.062, "ry": 0.064, "mat_idx": MAT_TROUSERS},
            # Boot cuff starts below knee (Z ~ 0.39)
            {"pos": l_knee.lerp(l_ank, 0.22), "rx": 0.066, "ry": 0.068, "mat_idx": MAT_LEATHER_DARK},
            {"pos": l_knee.lerp(l_ank, 0.35), "rx": 0.064, "ry": 0.067, "mat_idx": MAT_LEATHER_WARM},
            {"pos": l_knee.lerp(l_ank, 0.65), "rx": 0.052, "ry": 0.056, "mat_idx": MAT_LEATHER_WARM},
            {"pos": l_ank, "rx": 0.044, "ry": 0.049, "mat_idx": MAT_LEATHER_WARM},
            {"pos": Vector((l_ank.x, l_ank.y, 0.025)), "rx": 0.046, "ry": 0.054, "mat_idx": MAT_LEATHER_DARK},
        ]
        add_lofted_tube(bm, leg_rings, segs=16, cap_start=True, cap_end=True)

        # Boot foot & toe box (heel at Y=-0.065, toe at Y=+0.175, bottom at Z=0.002)
        boot_rings = [
            {"pos": Vector((l_ank.x, -0.068, 0.048)), "rx": 0.045, "ry": 0.040, "mat_idx": MAT_LEATHER_WARM},
            {"pos": Vector((l_ank.x, -0.010, 0.050)), "rx": 0.048, "ry": 0.042, "mat_idx": MAT_LEATHER_WARM},
            {"pos": Vector((l_ank.x, 0.065, 0.044)), "rx": 0.050, "ry": 0.036, "mat_idx": MAT_LEATHER_WARM},
            {"pos": Vector((l_ank.x, 0.130, 0.034)), "rx": 0.046, "ry": 0.027, "mat_idx": MAT_LEATHER_DARK},
            {"pos": Vector((l_ank.x, 0.172, 0.026)), "rx": 0.032, "ry": 0.019, "mat_idx": MAT_LEATHER_DARK},
        ]
        add_lofted_tube(bm, boot_rings, segs=14, cap_start=True, cap_end=True)

        # Boot sole cleanly resting at Z = 0.0
        sole_rings = [
            {"pos": Vector((l_ank.x, -0.072, 0.011)), "rx": 0.046, "ry": 0.011, "mat_idx": MAT_SOLE},
            {"pos": Vector((l_ank.x, 0.000, 0.011)), "rx": 0.048, "ry": 0.011, "mat_idx": MAT_SOLE},
            {"pos": Vector((l_ank.x, 0.090, 0.010)), "rx": 0.052, "ry": 0.010, "mat_idx": MAT_SOLE},
            {"pos": Vector((l_ank.x, 0.176, 0.010)), "rx": 0.034, "ry": 0.010, "mat_idx": MAT_SOLE},
        ]
        add_lofted_tube(bm, sole_rings, segs=12, cap_start=True, cap_end=True)

        # Boot ankle strap & buckle
        add_lofted_tube(
            bm,
            [
                {"pos": Vector((l_ank.x, l_ank.y, 0.345)), "rx": 0.067, "ry": 0.069, "mat_idx": MAT_LEATHER_DARK},
                {"pos": Vector((l_ank.x, l_ank.y, 0.372)), "rx": 0.068, "ry": 0.070, "mat_idx": MAT_LEATHER_DARK},
            ],
            segs=16,
            cap_start=False,
            cap_end=False,
        )

    body_obj = finalize_bmesh_object("BodyMesh", bm, body_mats, subsurf_levels=1, uv_scale=2.2)

    # Ensure feet sit strictly at Z >= 0.0
    min_z = min(v.co.z for v in body_obj.data.vertices)
    if abs(min_z) > 1e-4:
        for v in body_obj.data.vertices:
            v.co.z -= min_z
        body_obj.data.update()

    # ------------------------------------------------------------------
    # SEPARATE HEAD MESH (HeadMesh) - Hidden in First-Person mode
    # ------------------------------------------------------------------
    head_mats = [m_skin, m_eye_sclera, m_eye_iris, m_hair]
    H_SKIN, H_SCLERA, H_IRIS, H_BROW = 0, 1, 2, 3
    bm_h = bmesh.new()

    def head_profile(theta, cx, cy, i, ring):
        st = math.sin(theta)
        ct = math.cos(theta)
        # Sculpt facial features onto front (+Y => st > 0)
        z = ring["pos"].z
        if st > 0.2:
            # Chin & jawline taper
            if 1.56 <= z <= 1.62:
                cy += 0.010 * (st ** 2)
                cx *= 0.90
            # Brow ridge around z=1.69
            if 1.675 <= z <= 1.715:
                cy += 0.011 * (st ** 3)
            # Cheekbones around z=1.645
            if 1.63 <= z <= 1.67:
                cx *= 1.0 + 0.05 * (abs(ct) ** 2)
            # Eye socket slight recess
            if 1.658 <= z <= 1.682 and 0.20 < abs(ct) < 0.65:
                cy -= 0.008 * st
        # Back of cranium (occiput) fuller at z=1.66..1.74
        if st < -0.2 and 1.64 <= z <= 1.75:
            cy -= 0.012 * (-st)
        return cx, cy

    head_rings = [
        {"pos": Vector((0, 0.004, 1.535)), "rx": 0.054, "ry": 0.054, "mat_idx": H_SKIN},
        {"pos": Vector((0, 0.008, 1.565)), "rx": 0.053, "ry": 0.056, "mat_idx": H_SKIN},
        {"pos": Vector((0, 0.022, 1.592)), "rx": 0.062, "ry": 0.078, "mat_idx": H_SKIN},  # jaw/chin
        {"pos": Vector((0, 0.018, 1.625)), "rx": 0.072, "ry": 0.086, "mat_idx": H_SKIN},  # mouth
        {"pos": Vector((0, 0.014, 1.655)), "rx": 0.077, "ry": 0.090, "mat_idx": H_SKIN},  # cheekbones
        {"pos": Vector((0, 0.012, 1.682)), "rx": 0.078, "ry": 0.092, "mat_idx": H_SKIN},  # eyes/brow
        {"pos": Vector((0, 0.008, 1.718)), "rx": 0.079, "ry": 0.094, "mat_idx": H_SKIN},  # forehead
        {"pos": Vector((0, 0.002, 1.752)), "rx": 0.068, "ry": 0.080, "mat_idx": H_SKIN},  # upper skull
        {"pos": Vector((0, -0.002, 1.775)), "rx": 0.036, "ry": 0.042, "mat_idx": H_SKIN}, # crown
    ]
    add_lofted_tube(bm_h, head_rings, segs=24, cap_start=True, cap_end=True, profile_fn=head_profile)

    # Sculpted nose bridge & tip
    nose_rings = [
        {"pos": Vector((0, 0.096, 1.678)), "rx": 0.009, "ry": 0.008, "mat_idx": H_SKIN},
        {"pos": Vector((0, 0.111, 1.656)), "rx": 0.011, "ry": 0.010, "mat_idx": H_SKIN},
        {"pos": Vector((0, 0.118, 1.644)), "rx": 0.013, "ry": 0.010, "mat_idx": H_SKIN},
        {"pos": Vector((0, 0.102, 1.637)), "rx": 0.014, "ry": 0.008, "mat_idx": H_SKIN},
    ]
    add_lofted_tube(bm_h, nose_rings, segs=10, cap_start=True, cap_end=True)

    # Subtle sculpted lips
    add_ellipsoid(bm_h, Vector((0, 0.100, 1.622)), (0.022, 0.009, 0.006), mat_idx=H_SKIN, segs=12, rings=6)
    add_ellipsoid(bm_h, Vector((0, 0.099, 1.614)), (0.020, 0.009, 0.006), mat_idx=H_SKIN, segs=12, rings=6)

    # Ears, Eyes, Eyebrows
    for side in (-1, 1):
        # Ear
        add_ellipsoid(
            bm_h,
            Vector((side * 0.080, 0.002, 1.662)),
            (0.010, 0.017, 0.028),
            rot_euler=(0.05, side * -0.18, side * 0.25),
            mat_idx=H_SKIN,
            segs=10,
            rings=8,
        )
        # Eye sclera + iris
        add_ellipsoid(bm_h, Vector((side * 0.030, 0.092, 1.670)), (0.012, 0.011, 0.010), mat_idx=H_SCLERA, segs=12, rings=8)
        add_ellipsoid(bm_h, Vector((side * 0.030, 0.100, 1.670)), (0.0065, 0.0045, 0.0065), mat_idx=H_IRIS, segs=10, rings=6)
        # Eyebrow ridge
        add_ellipsoid(
            bm_h,
            Vector((side * 0.031, 0.099, 1.686)),
            (0.019, 0.006, 0.0045),
            rot_euler=(0, side * -0.12, side * -0.25),
            mat_idx=H_BROW,
            segs=10,
            rings=6,
        )

    head_obj = finalize_bmesh_object("HeadMesh", bm_h, head_mats, subsurf_levels=1, uv_scale=4.0)

    # ------------------------------------------------------------------
    # SEPARATE HAIR & RANGER HOOD MESH (HairHoodMesh)
    # ------------------------------------------------------------------
    hh_mats = [m_hair, m_hood, m_tunic_trim]
    HH_HAIR, HH_HOOD, HH_TRIM = 0, 1, 2
    bm_hh = bmesh.new()

    # Swept-back hair mass framing forehead & temples
    add_ellipsoid(bm_hh, Vector((0, -0.008, 1.725)), (0.084, 0.098, 0.068), rot_euler=(-0.15, 0, 0), mat_idx=HH_HAIR, segs=18, rings=12)
    add_ellipsoid(bm_hh, Vector((0, 0.042, 1.732)), (0.068, 0.052, 0.032), rot_euler=(0.25, 0, 0), mat_idx=HH_HAIR, segs=14, rings=8)
    for side in (-1, 1):
        add_ellipsoid(bm_hh, Vector((side * 0.074, 0.020, 1.698)), (0.018, 0.042, 0.036), rot_euler=(0, 0, side * 0.15), mat_idx=HH_HAIR, segs=10, rings=8)

    # Ranger Hood draped cleanly around back/top of head & cowl framing sides
    hood_rings = [
        {"pos": Vector((0, -0.015, 1.545)), "rx": 0.106, "ry": 0.095, "mat_idx": HH_HOOD},
        {"pos": Vector((0, -0.025, 1.610)), "rx": 0.104, "ry": 0.105, "mat_idx": HH_HOOD},
        {"pos": Vector((0, -0.022, 1.685)), "rx": 0.102, "ry": 0.112, "mat_idx": HH_HOOD},
        {"pos": Vector((0, -0.015, 1.748)), "rx": 0.094, "ry": 0.108, "mat_idx": HH_HOOD},
        {"pos": Vector((0, -0.048, 1.786)), "rx": 0.062, "ry": 0.072, "mat_idx": HH_HOOD},
        {"pos": Vector((0, -0.105, 1.765)), "rx": 0.028, "ry": 0.030, "mat_idx": HH_HOOD},
    ]

    def hood_profile(theta, cx, cy, i, ring):
        # Open the front face (+Y => sin(theta) > 0.35) so face is clearly visible!
        st = math.sin(theta)
        if st > 0.35 and i < 4:
            # Pull front-center vertices back/out slightly to frame the face as a hood opening
            pull = (st - 0.35) / 0.65
            cy -= pull * 0.085
            if i == 0:
                cy += pull * 0.055  # closes under chin as cowl
        return cx, cy

    add_lofted_tube(bm_hh, hood_rings, segs=22, cap_start=False, cap_end=True, profile_fn=hood_profile)
    # Trim border at front hood lip
    add_ellipsoid(bm_hh, Vector((0, -0.005, 1.548)), (0.112, 0.095, 0.028), mat_idx=HH_TRIM, segs=18, rings=8)

    hh_obj = finalize_bmesh_object("HairHoodMesh", bm_hh, hh_mats, subsurf_levels=1, uv_scale=2.5)

    # ------------------------------------------------------------------
    # SMOOTH ANATOMICAL VERTEX WEIGHTING
    # ------------------------------------------------------------------
    # Build lookup of bone segments from arm_obj
    bone_segs = {}
    for b in arm_obj.data.bones:
        bone_segs[b.name] = (b.head_local.copy(), b.tail_local.copy())

    def body_weight_fn(co):
        x, y, z = co.x, co.y, co.z
        w = {}

        # Left/Right arm domain detection: strictly require vertex to lie along the arm
        # (never grab ribcage, belt, belt pouch, or baldric strap vertices!)
        side_sfx = ".L" if x < 0 else ".R"
        arm_only = [f"UpperArm{side_sfx}", f"Forearm{side_sfx}", f"Hand{side_sfx}"]
        min_arm_d = min(point_to_segment_dist(co, bone_segs[bn][0], bone_segs[bn][1])[0] for bn in arm_only)
        is_arm_vertex = (abs(x) > 0.215 and z > 0.96) or (abs(x) > 0.175 and z > 1.30 and min_arm_d < 0.095)
        if is_arm_vertex:
            arm_bones = [f"Shoulder{side_sfx}", f"UpperArm{side_sfx}", f"Forearm{side_sfx}", f"Hand{side_sfx}"]
            # Smoothly blend shoulder socket into Chest
            if abs(x) < 0.26 and z > 1.28:
                arm_bones.append("Chest")
            for bn in arm_bones:
                a, b = bone_segs[bn]
                d, _ = point_to_segment_dist(co, a, b)
                sigma = 0.070 if "Hand" not in bn else 0.052
                w[bn] = math.exp(-(d * d) / (2.0 * sigma * sigma))
            return w

        # Legs domain: below pelvis crease (Z < 0.94)
        if z < 0.92:
            side_sfx = ".L" if x < 0 else ".R"
            leg_bones = [f"Thigh{side_sfx}", f"Shin{side_sfx}", f"Foot{side_sfx}"]
            if z > 0.72:
                leg_bones.append("Hips")
            for bn in leg_bones:
                a, b = bone_segs[bn]
                d, _ = point_to_segment_dist(co, a, b)
                sigma = 0.085 if "Foot" not in bn else 0.065
                w[bn] = math.exp(-(d * d) / (2.0 * sigma * sigma))
            # Smoothly blend tunic hem near hips
            if z > 0.73 and abs(x) < 0.06:
                w["Hips"] = w.get("Hips", 0.0) + 0.6 * ((z - 0.73) / 0.19)
            return w

        # Torso / Spine / Neck domain
        spine_bones = ["Hips", "Spine", "Spine1", "Chest", "Neck"]
        if z > 1.32:
            spine_bones.append("Shoulder.L" if x < 0 else "Shoulder.R")
        for bn in spine_bones:
            a, b = bone_segs[bn]
            d, _ = point_to_segment_dist(co, a, b)
            sigma = 0.105 if bn != "Neck" else 0.065
            w[bn] = math.exp(-(d * d) / (2.0 * sigma * sigma))
        return w

    def head_weight_fn(co):
        if co.z < 1.565:
            t = max(0.0, min(1.0, (co.z - 1.52) / 0.045))
            return {"Head": t, "Neck": 1.0 - t}
        return {"Head": 1.0}

    def hood_weight_fn(co):
        if co.z < 1.585:
            t = max(0.0, min(1.0, (co.z - 1.525) / 0.060))
            return {"Head": t, "Neck": 1.0 - t}
        return {"Head": 1.0}

    attach_mesh_to_armature(body_obj, arm_obj, body_weight_fn)
    attach_mesh_to_armature(head_obj, arm_obj, head_weight_fn)
    attach_mesh_to_armature(hh_obj, arm_obj, hood_weight_fn)

    export_glb_and_report(os.path.join(OUT_DIR, "archer_human.glb"), arm_obj=arm_obj)


# ===========================================================================
# 2. RECURVE BOW (recurve_bow.glb)
# ===========================================================================

def build_recurve_bow():
    reset_scene()

    m_walnut = make_pbr_material("BowWalnut", (0.24, 0.13, 0.06), roughness=0.34, pattern="wood", color_alt=(0.14, 0.07, 0.03), bump_strength=0.10, coat_weight=0.45, seed=21)
    m_maple = make_pbr_material("BowMaple", (0.64, 0.48, 0.29), roughness=0.32, pattern="wood", color_alt=(0.48, 0.34, 0.19), bump_strength=0.08, coat_weight=0.50, seed=22)
    m_grip = make_pbr_material("BowGripLeather", (0.20, 0.11, 0.05), roughness=0.58, pattern="leather", color_alt=(0.12, 0.06, 0.03), bump_strength=0.25, seed=23)
    m_horn = make_pbr_material("BowHornTip", (0.09, 0.08, 0.07), roughness=0.28, coat_weight=0.6)
    m_brass = make_pbr_material("BowSightBrass", (0.76, 0.59, 0.22), roughness=0.28, metallic=0.92, pattern="metal", seed=24)
    m_fiber = make_pbr_material("SightPinGlow", (0.20, 0.98, 0.35), roughness=0.15, emission_color=(0.18, 1.0, 0.32), emission_strength=3.5)
    m_felt = make_pbr_material("ArrowRestFelt", (0.08, 0.08, 0.08), roughness=0.95)

    mats = [m_walnut, m_maple, m_grip, m_horn, m_brass, m_fiber, m_felt]
    M_WALNUT, M_MAPLE, M_GRIP, M_HORN, M_BRASS, M_FIBER, M_FELT = range(7)

    # Recurve bow centerline curve y(z) for z in [-0.76, +0.76]:
    # Back of bow faces +Y (target), belly faces -Y (archer/string)
    def bow_y(z):
        az = abs(z)
        if az <= 0.10:
            # Ergonomic pistol-style grip slight recess toward -Y
            return -0.008 * math.cos((az / 0.10) * math.pi * 0.5)
        elif az <= 0.22:
            # Riser fadeout sweeping slightly forward (+Y)
            t = (az - 0.10) / 0.12
            return 0.022 * math.sin(t * math.pi * 0.5)
        else:
            # Working limb sweeps back toward -Y then gracefully recurves forward (+Y) at tip!
            t = (az - 0.22) / (0.76 - 0.22)  # 0..1
            # Reflex-deflex-recurve profile:
            # 0.0 -> +0.022, 0.58 -> -0.075 (belly sweep), 1.0 -> -0.015 (forward recurve hook!)
            sweep = 0.022 - 0.135 * math.sin(t * math.pi * 0.85) + 0.055 * (t ** 2.6)
            return sweep

    # Armature BowRig with EXACT bone names:
    # Grip, LimbUpper1, LimbUpper2, UpperTip, LimbLower1, LimbLower2, LowerTip
    bone_specs = [
        ("Grip", None, Vector((0, 0, 0)), Vector((0, 0, 0.16)), 0.0),
        ("LimbUpper1", "Grip", Vector((0, bow_y(0.22), 0.22)), Vector((0, bow_y(0.47), 0.47)), 0.0),
        ("LimbUpper2", "LimbUpper1", Vector((0, bow_y(0.47), 0.47)), Vector((0, bow_y(0.71), 0.71)), 0.0),
        ("UpperTip", "LimbUpper2", Vector((0, bow_y(0.71), 0.71)), Vector((0, bow_y(0.76), 0.76)), 0.0),
        ("LimbLower1", "Grip", Vector((0, bow_y(-0.22), -0.22)), Vector((0, bow_y(-0.47), -0.47)), 0.0),
        ("LimbLower2", "LimbLower1", Vector((0, bow_y(-0.47), -0.47)), Vector((0, bow_y(-0.71), -0.71)), 0.0),
        ("LowerTip", "LimbLower2", Vector((0, bow_y(-0.71), -0.71)), Vector((0, bow_y(-0.76), -0.76)), 0.0),
    ]
    arm_obj = create_armature("BowRig", bone_specs)

    bm = bmesh.new()

    # Build continuous laminated riser + limbs along Z from -0.76 to +0.76
    z_samples = [
        -0.76, -0.74, -0.71, -0.65, -0.58, -0.50, -0.42, -0.34, -0.27, -0.22,
        -0.17, -0.12, -0.07, -0.04, 0.0, 0.04, 0.058, 0.075, 0.115, 0.145,
        0.175, 0.22, 0.27, 0.34, 0.42, 0.50, 0.58, 0.65, 0.71, 0.74, 0.76,
    ]
    rings = []
    for z in z_samples:
        az = abs(z)
        y = bow_y(z)
        x_off = 0.0
        if az >= 0.71:
            # Horn nock tip
            t = (az - 0.71) / 0.05
            rx = 0.0085 * (1.0 - 0.45 * t)
            ry = 0.0065 * (1.0 - 0.35 * t)
            mat = M_HORN
        elif az >= 0.22:
            # Tapering flat-oval recurve limb
            t = (az - 0.22) / (0.71 - 0.22)
            rx = 0.020 * (1.0 - 0.56 * t)
            ry = 0.0095 * (1.0 - 0.45 * t)
            mat = M_MAPLE if (0.30 < az < 0.64) else M_WALNUT
        elif az <= 0.058:
            # Ergonomic wrapped leather grip
            rx = 0.0155
            ry = 0.0195
            mat = M_GRIP
        elif 0.060 <= z <= 0.145:
            # Sight window / cutout arrow shelf carved on left side (-X)
            x_off = 0.0075
            rx = 0.0105
            ry = 0.022
            mat = M_WALNUT
        else:
            # Laminated walnut riser fadeouts
            t = (az - 0.06) / 0.16
            rx = 0.0185 + 0.002 * math.sin(t * math.pi)
            ry = 0.023 * (1.0 - 0.52 * t)
            mat = M_WALNUT

        rings.append({
            "pos": Vector((x_off, y, z)),
            "rx": rx,
            "ry": ry,
            "mat_idx": mat,
            "up_hint": Vector((1, 0, 0)),
        })

    def limb_profile(theta, cx, cy, i, ring):
        # Slightly flattened limb faces (rectangular with rounded edges) on working limbs
        az = abs(ring["pos"].z)
        if az > 0.22:
            ct = math.cos(theta)
            st = math.sin(theta)
            # Superellipse flattening
            cx = math.copysign(abs(ct) ** 0.78, ct) * ring["rx"]
            cy = math.copysign(abs(st) ** 0.78, st) * ring["ry"]
        return cx, cy

    add_lofted_tube(bm, rings, segs=16, cap_start=True, cap_end=True, profile_fn=limb_profile)

    # Leather grip wrap ribs (subtle tactile cord ridges)
    for gz in np.linspace(-0.052, 0.052, 8):
        add_lofted_tube(
            bm,
            [
                {"pos": Vector((0, bow_y(gz), gz - 0.004)), "rx": 0.0168, "ry": 0.0208, "mat_idx": M_GRIP},
                {"pos": Vector((0, bow_y(gz), gz + 0.004)), "rx": 0.0168, "ry": 0.0208, "mat_idx": M_GRIP},
            ],
            segs=14,
            cap_start=False,
            cap_end=False,
        )

    # Arrow shelf & dark felt rest pad at Z = 0.058..0.068 on left side (-X)
    add_ellipsoid(bm, Vector((-0.008, 0.002, 0.058)), (0.013, 0.019, 0.0055), mat_idx=M_WALNUT, segs=12, rings=6)
    add_ellipsoid(bm, Vector((-0.008, 0.002, 0.064)), (0.011, 0.016, 0.0025), mat_idx=M_FELT, segs=10, rings=6)

    # Brass sight ring bracket & glowing fiber-optic sight pin at Z ~ 0.098, X ~ -0.016
    # Mount bracket from riser (+X) to sight ring (-X)
    add_lofted_tube(
        bm,
        [
            {"pos": Vector((0.006, 0.016, 0.098)), "rx": 0.0035, "ry": 0.0035, "mat_idx": M_BRASS},
            {"pos": Vector((-0.012, 0.020, 0.098)), "rx": 0.0030, "ry": 0.0030, "mat_idx": M_BRASS},
        ],
        segs=8,
        cap_start=True,
        cap_end=True,
    )
    # Brass sight ring (torus-like ring in XZ plane facing +Y)
    ring_pts = []
    ring_center = Vector((-0.016, 0.024, 0.098))
    ring_r = 0.0135
    for k in range(17):
        ang = (2.0 * math.pi * k) / 16
        ring_pts.append({
            "pos": ring_center + Vector((math.cos(ang) * ring_r, 0.0, math.sin(ang) * ring_r)),
            "rx": 0.0022,
            "ry": 0.0028,
            "mat_idx": M_BRASS,
        })
    add_lofted_tube(bm, ring_pts, segs=8, cap_start=False, cap_end=False)
    # Horizontal brass pin stem & glowing green fiber-optic bead right at ring center
    add_lofted_tube(
        bm,
        [
            {"pos": ring_center + Vector((ring_r, 0, 0)), "rx": 0.0012, "ry": 0.0012, "mat_idx": M_BRASS},
            {"pos": ring_center, "rx": 0.0012, "ry": 0.0012, "mat_idx": M_BRASS},
        ],
        segs=6,
        cap_start=True,
        cap_end=True,
    )
    add_ellipsoid(bm, ring_center, (0.0026, 0.0026, 0.0026), mat_idx=M_FIBER, segs=10, rings=6)

    # Decorative walnut/maple lamination accent plates on riser back & belly
    add_ellipsoid(bm, Vector((0, 0.015, 0.195)), (0.016, 0.005, 0.032), mat_idx=M_MAPLE, segs=12, rings=6)
    add_ellipsoid(bm, Vector((0, 0.015, -0.195)), (0.016, 0.005, 0.032), mat_idx=M_MAPLE, segs=12, rings=6)

    bow_obj = finalize_bmesh_object("RecurveBowMesh", bm, mats, subsurf_levels=1, uv_scale=4.0)

    # Smooth limb weights along Z for clean recurve bending!
    def bow_weight_fn(co):
        z = co.z
        az = abs(z)
        if az <= 0.19:
            return {"Grip": 1.0}
        is_up = z > 0
        b1 = "LimbUpper1" if is_up else "LimbLower1"
        b2 = "LimbUpper2" if is_up else "LimbLower2"
        bt = "UpperTip" if is_up else "LowerTip"

        if az < 0.28:
            t = (az - 0.19) / 0.09
            s = t * t * (3.0 - 2.0 * t)
            return {"Grip": 1.0 - s, b1: s}
        elif az < 0.42:
            return {b1: 1.0}
        elif az < 0.54:
            t = (az - 0.42) / 0.12
            s = t * t * (3.0 - 2.0 * t)
            return {b1: 1.0 - s, b2: s}
        elif az < 0.67:
            return {b2: 1.0}
        elif az < 0.73:
            t = (az - 0.67) / 0.06
            s = t * t * (3.0 - 2.0 * t)
            return {b2: 1.0 - s, bt: s}
        else:
            return {bt: 1.0}

    attach_mesh_to_armature(bow_obj, arm_obj, bow_weight_fn)
    export_glb_and_report(os.path.join(OUT_DIR, "recurve_bow.glb"), arm_obj=arm_obj)


# ===========================================================================
# 3. LEATHER BACK QUIVER (quiver.glb)
# ===========================================================================

def build_quiver():
    reset_scene()

    m_leather = make_pbr_material("QuiverLeather", (0.20, 0.11, 0.06), roughness=0.52, pattern="leather", color_alt=(0.12, 0.06, 0.03), bump_strength=0.26, seed=31)
    m_trim = make_pbr_material("QuiverTrim", (0.12, 0.06, 0.03), roughness=0.45, pattern="leather", color_alt=(0.07, 0.04, 0.02), bump_strength=0.22, seed=32)
    m_fur = make_pbr_material("QuiverFurLip", (0.68, 0.62, 0.52), roughness=0.92, pattern="fur", color_alt=(0.48, 0.42, 0.34), bump_strength=0.30, seed=33)
    m_brass = make_pbr_material("QuiverBrass", (0.76, 0.59, 0.22), roughness=0.30, metallic=0.92, pattern="metal", seed=34)

    mats = [m_leather, m_trim, m_fur, m_brass]
    M_LEATHER, M_TRIM, M_FUR, M_BRASS = range(4)

    bm = bmesh.new()

    # Hollow tapered oval quiver body: Z = -0.26 to +0.26 (0.52m tall), opening facing +Z
    # Construct thick-walled hollow shell (outer wall up, lip over, inner wall down to closed inner floor)
    segs = 24
    z_steps = [
        (-0.260, 0.046, 0.035),
        (-0.245, 0.051, 0.038),
        (-0.140, 0.058, 0.042),
        (0.000,  0.065, 0.046),
        (0.140,  0.072, 0.050),
        (0.245,  0.078, 0.054),
        (0.260,  0.076, 0.052),  # top rim outer
        (0.260,  0.069, 0.045),  # top rim inner
        (0.240,  0.068, 0.044),
        (0.000,  0.058, 0.039),
        (-0.235, 0.042, 0.030),  # inner floor
    ]
    rings = []
    for idx, (z, rx, ry) in enumerate(z_steps):
        rings.append({
            "pos": Vector((0, 0, z)),
            "rx": rx,
            "ry": ry,
            "mat_idx": M_TRIM if idx in (0, 6, 7) else M_LEATHER,
        })
    add_lofted_tube(bm, rings, segs=segs, cap_start=True, cap_end=True)

    # Soft fur-lined lip ring around top opening (+Z = 0.245..0.275)
    fur_pts = []
    for k in range(segs + 1):
        ang = (2.0 * math.pi * k) / segs
        wobble = 1.0 + 0.04 * math.sin(ang * 7.0)
        fur_pts.append({
            "pos": Vector((math.cos(ang) * 0.074 * wobble, math.sin(ang) * 0.050 * wobble, 0.258)),
            "rx": 0.015,
            "ry": 0.015,
            "mat_idx": M_FUR,
        })
    add_lofted_tube(bm, fur_pts, segs=10, cap_start=False, cap_end=False)

    # 3 Embossed decorative leather reinforcement bands + brass studs
    for bz, brx, bry in ((-0.21, 0.055, 0.042), (0.02, 0.068, 0.049), (0.19, 0.078, 0.055)):
        add_lofted_tube(
            bm,
            [
                {"pos": Vector((0, 0, bz - 0.016)), "rx": brx, "ry": bry, "mat_idx": M_TRIM},
                {"pos": Vector((0, 0, bz + 0.016)), "rx": brx + 0.001, "ry": bry + 0.001, "mat_idx": M_TRIM},
            ],
            segs=segs,
            cap_start=False,
            cap_end=False,
        )
        # Brass rivets around band
        for k in range(6):
            ang = (2.0 * math.pi * k) / 6.0
            add_ellipsoid(
                bm,
                Vector((math.cos(ang) * (brx + 0.002), math.sin(ang) * (bry + 0.002), bz)),
                (0.0045, 0.0045, 0.0045),
                mat_idx=M_BRASS,
                segs=8,
                rings=6,
            )

    # Strap anchor loops & brass buckles on back (-Y side)
    for bz, bry in ((-0.14, 0.046), (0.16, 0.056)):
        add_ellipsoid(bm, Vector((0, -bry - 0.008, bz)), (0.018, 0.012, 0.018), mat_idx=M_BRASS, segs=10, rings=6)

    # Curved diagonal leather back-strap running between upper & lower buckles
    strap_rings = [
        {"pos": Vector((0.0, -0.056, 0.16)), "rx": 0.017, "ry": 0.0045, "mat_idx": M_TRIM},
        {"pos": Vector((0.012, -0.078, 0.06)), "rx": 0.017, "ry": 0.0045, "mat_idx": M_TRIM},
        {"pos": Vector((0.010, -0.075, -0.04)), "rx": 0.017, "ry": 0.0045, "mat_idx": M_TRIM},
        {"pos": Vector((0.0, -0.048, -0.14)), "rx": 0.017, "ry": 0.0045, "mat_idx": M_TRIM},
    ]
    add_lofted_tube(bm, strap_rings, segs=10, cap_start=True, cap_end=True)

    finalize_bmesh_object("QuiverMesh", bm, mats, subsurf_levels=1, uv_scale=3.0)
    export_glb_and_report(os.path.join(OUT_DIR, "quiver.glb"))


# ===========================================================================
# 4. HUNTING ARROW (arrow.glb)
# ===========================================================================

def build_arrow():
    reset_scene()

    m_cedar = make_pbr_material("ArrowCedar", (0.58, 0.39, 0.21), roughness=0.38, pattern="wood", color_alt=(0.42, 0.26, 0.13), bump_strength=0.06, coat_weight=0.35, seed=41)
    m_nock = make_pbr_material("ArrowNock", (0.86, 0.80, 0.68), roughness=0.32, coat_weight=0.4)
    m_feather_white = make_pbr_material("FeatherCream", (0.92, 0.89, 0.82), roughness=0.78, pattern="fur", color_alt=(0.78, 0.74, 0.66), bump_strength=0.14, seed=42)
    m_feather_red = make_pbr_material("FeatherCrimson", (0.68, 0.10, 0.09), roughness=0.75, pattern="fur", color_alt=(0.45, 0.06, 0.05), bump_strength=0.14, seed=43)
    m_crest = make_pbr_material("ArrowCrest", (0.14, 0.09, 0.06), roughness=0.45)
    m_brass = make_pbr_material("ArrowBrassCollar", (0.78, 0.61, 0.23), roughness=0.28, metallic=0.92, pattern="metal", seed=44)
    m_steel = make_pbr_material("BroadheadSteel", (0.64, 0.66, 0.70), roughness=0.22, metallic=0.96, pattern="metal", color_alt=(0.42, 0.44, 0.48), bump_strength=0.05, seed=45)

    mats = [m_cedar, m_nock, m_feather_white, m_feather_red, m_crest, m_brass, m_steel]
    M_CEDAR, M_NOCK, M_FWHITE, M_FRED, M_CREST, M_BRASS, M_STEEL = range(7)

    bm = bmesh.new()

    # Origin (0,0,0) at Nock, extends along +Y to Y=0.78m!
    # 1. Nock (Y = 0.0 .. 0.022) with notched prongs for string
    nock_rings = [
        {"pos": Vector((0, 0.006, 0)), "rx": 0.0046, "ry": 0.0046, "mat_idx": M_NOCK, "up_hint": Vector((1, 0, 0))},
        {"pos": Vector((0, 0.012, 0)), "rx": 0.0049, "ry": 0.0049, "mat_idx": M_NOCK, "up_hint": Vector((1, 0, 0))},
        {"pos": Vector((0, 0.022, 0)), "rx": 0.0046, "ry": 0.0046, "mat_idx": M_NOCK, "up_hint": Vector((1, 0, 0))},
    ]
    add_lofted_tube(bm, nock_rings, segs=12, cap_start=True, cap_end=False)
    # Two small nock ears at Y=0.000..0.008 along +-Z (so vertical string fits into U-groove)
    for sz in (-1, 1):
        add_ellipsoid(bm, Vector((0, 0.004, sz * 0.0032)), (0.0032, 0.0042, 0.0018), mat_idx=M_NOCK, segs=8, rings=6)

    # 2. Cedar shaft (Y = 0.020 .. 0.720) with cresting bands at Y = 0.16..0.19
    shaft_rings = [
        {"pos": Vector((0, 0.020, 0)), "rx": 0.0045, "ry": 0.0045, "mat_idx": M_CEDAR, "up_hint": Vector((1, 0, 0))},
        {"pos": Vector((0, 0.155, 0)), "rx": 0.0045, "ry": 0.0045, "mat_idx": M_CEDAR, "up_hint": Vector((1, 0, 0))},
        {"pos": Vector((0, 0.160, 0)), "rx": 0.0046, "ry": 0.0046, "mat_idx": M_CREST, "up_hint": Vector((1, 0, 0))},
        {"pos": Vector((0, 0.175, 0)), "rx": 0.0046, "ry": 0.0046, "mat_idx": M_CREST, "up_hint": Vector((1, 0, 0))},
        {"pos": Vector((0, 0.180, 0)), "rx": 0.0045, "ry": 0.0045, "mat_idx": M_CEDAR, "up_hint": Vector((1, 0, 0))},
        {"pos": Vector((0, 0.188, 0)), "rx": 0.0046, "ry": 0.0046, "mat_idx": M_FRED, "up_hint": Vector((1, 0, 0))},
        {"pos": Vector((0, 0.194, 0)), "rx": 0.0045, "ry": 0.0045, "mat_idx": M_CEDAR, "up_hint": Vector((1, 0, 0))},
        {"pos": Vector((0, 0.715, 0)), "rx": 0.0045, "ry": 0.0045, "mat_idx": M_CEDAR, "up_hint": Vector((1, 0, 0))},
    ]
    add_lofted_tube(bm, shaft_rings, segs=12, cap_start=False, cap_end=False)

    # 3. Brass Collar / Ferrule (Y = 0.715 .. 0.730)
    collar_rings = [
        {"pos": Vector((0, 0.714, 0)), "rx": 0.0049, "ry": 0.0049, "mat_idx": M_BRASS, "up_hint": Vector((1, 0, 0))},
        {"pos": Vector((0, 0.728, 0)), "rx": 0.0051, "ry": 0.0051, "mat_idx": M_BRASS, "up_hint": Vector((1, 0, 0))},
        {"pos": Vector((0, 0.731, 0)), "rx": 0.0046, "ry": 0.0046, "mat_idx": M_BRASS, "up_hint": Vector((1, 0, 0))},
    ]
    add_lofted_tube(bm, collar_rings, segs=12, cap_start=True, cap_end=False)

    # 4. 3-Blade Steel Hunting Broadhead (Y = 0.728 .. 0.780)
    # Central tapered steel tip ferrule
    bh_rings = [
        {"pos": Vector((0, 0.728, 0)), "rx": 0.0046, "ry": 0.0046, "mat_idx": M_STEEL, "up_hint": Vector((1, 0, 0))},
        {"pos": Vector((0, 0.758, 0)), "rx": 0.0032, "ry": 0.0032, "mat_idx": M_STEEL, "up_hint": Vector((1, 0, 0))},
        {"pos": Vector((0, 0.780, 0)), "rx": 0.0004, "ry": 0.0004, "mat_idx": M_STEEL, "up_hint": Vector((1, 0, 0))},
    ]
    add_lofted_tube(bm, bh_rings, segs=12, cap_start=False, cap_end=True)

    # 3 razor-sharp triangular beveled blades spaced 120 deg
    for bi in range(3):
        ang = math.radians(bi * 120.0 + 30.0)
        rad_dir = Vector((math.cos(ang), 0.0, math.sin(ang)))
        tan_dir = Vector((-math.sin(ang), 0.0, math.cos(ang)))
        thick = 0.0009
        y_base = 0.728
        y_tip = 0.779
        r_base = 0.0155
        r_inner = 0.0030

        # Build sharp diamond-section wedge blade
        v_in_b1 = bm.verts.new(Vector((0, y_base, 0)) + rad_dir * r_inner + tan_dir * thick)
        v_in_b2 = bm.verts.new(Vector((0, y_base, 0)) + rad_dir * r_inner - tan_dir * thick)
        v_out_b = bm.verts.new(Vector((0, y_base + 0.004, 0)) + rad_dir * r_base)
        v_mid_1 = bm.verts.new(Vector((0, y_base + 0.018, 0)) + rad_dir * (r_base * 0.55) + tan_dir * (thick * 0.7))
        v_mid_2 = bm.verts.new(Vector((0, y_base + 0.018, 0)) + rad_dir * (r_base * 0.55) - tan_dir * (thick * 0.7))
        v_tip = bm.verts.new(Vector((0, y_tip, 0)) + rad_dir * 0.0006)

        for verts_f in (
            (v_in_b1, v_out_b, v_mid_1),
            (v_mid_1, v_out_b, v_tip),
            (v_in_b1, v_mid_1, v_tip),
            (v_in_b2, v_mid_2, v_out_b),
            (v_mid_2, v_tip, v_out_b),
            (v_in_b2, v_tip, v_mid_2),
            (v_in_b1, v_in_b2, v_out_b),
        ):
            f = bm.faces.new(verts_f)
            f.material_index = M_STEEL
            f.smooth = False

    # 5. 3 Sculpted Parabolic Feather Fletching Vanes (Y = 0.030 .. 0.150)
    # 1 Crimson cock feather at angle=180 deg (-X), 2 Cream hen feathers at +60 deg, -60 deg
    vane_configs = [
        (math.radians(180.0), M_FRED),    # Cock feather (crimson red)
        (math.radians(60.0),  M_FWHITE),  # Hen feather (cream white)
        (math.radians(-60.0), M_FWHITE),  # Hen feather (cream white)
    ]
    n_seg_y = 10
    for base_ang, fmat in vane_configs:
        y0, y1 = 0.030, 0.150
        prev_quad = None
        for k in range(n_seg_y + 1):
            t = k / n_seg_y
            y = y0 + (y1 - y0) * t
            # Slight helical twist (4 deg) for authentic arrow spin
            ang = base_ang + math.radians(4.0 * (t - 0.5))
            rdir = Vector((math.cos(ang), 0.0, math.sin(ang)))
            tdir = Vector((-math.sin(ang), 0.0, math.cos(ang)))
            # Parabolic feather height profile (steep trailing back, smooth tapering front)
            h_vane = 0.0155 * (math.sin(t * math.pi) ** 0.55) * (1.0 - 0.35 * t)
            if t < 0.08:
                h_vane *= t / 0.08
            half_th = 0.00055
            p_base = Vector((0, y, 0)) + rdir * 0.0042
            p_top = Vector((0, y, 0)) + rdir * (0.0042 + max(0.0006, h_vane))

            v_bl = bm.verts.new(p_base + tdir * half_th)
            v_br = bm.verts.new(p_base - tdir * half_th)
            v_tl = bm.verts.new(p_top + tdir * (half_th * 0.45))
            v_tr = bm.verts.new(p_top - tdir * (half_th * 0.45))

            if prev_quad is not None:
                p_bl, p_br, p_tl, p_tr = prev_quad
                for fv in (
                    (p_bl, v_bl, v_tl, p_tl),
                    (p_br, p_tr, v_tr, v_br),
                    (p_tl, v_tl, v_tr, p_tr),
                ):
                    f = bm.faces.new(fv)
                    f.material_index = fmat
                    f.smooth = True
            prev_quad = (v_bl, v_br, v_tl, v_tr)

    # Do NOT over-subsurf the sharp broadhead blades (use subsurf_levels=0 and high-seg smooth tubes!)
    obj = finalize_bmesh_object("ArrowMesh", bm, mats, subsurf_levels=0, uv_scale=6.0)
    # Keep broadhead crisp while smoothing shaft/feathers
    for p in obj.data.polygons:
        p.use_smooth = (p.material_index != M_STEEL)
    obj.data.update()

    export_glb_and_report(os.path.join(OUT_DIR, "arrow.glb"))


if __name__ == "__main__":
    print("=== Generating Hunter 3D Assets ===")
    build_archer_human()
    build_recurve_bow()
    build_quiver()
    build_arrow()
    print("\n=== Hunter 3D Assets Complete ===")
