"""
Timberline: Bowhunt - Nature & Forest 3D Asset Generator (Blender 5.2 LTS Headless)
Generates:
  - assets/models/nature/pine_tree.glb    (~13m Douglas fir/spruce, 1500-2500 tris for MultiMesh)
  - assets/models/nature/oak_tree.glb     (~11m woodland oak with spreading branches & clustered canopy)
  - assets/models/nature/boulder.glb      (~2.0m displaced granite boulder with mossy top patina)
  - assets/models/nature/fallen_log.glb   (~4.2m weathered mossy woodland log along X at Z=0)
  - assets/models/nature/fern_bush.glb    (~1.2m radiating woodland fern cluster at Z=0)
  - assets/models/nature/twig_cluster.glb (~0.95m pale dry snapped sticks & twigs hazard at Z=0.01..0.11m)
"""

import os
import math
import random
import bpy
import bmesh
from mathutils import Vector, Matrix, Euler
import numpy as np

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
PROJECT_ROOT = os.path.abspath(os.path.join(SCRIPT_DIR, ".."))
OUT_DIR = os.path.join(PROJECT_ROOT, "assets", "models", "nature")
os.makedirs(OUT_DIR, exist_ok=True)


# ---------------------------------------------------------------------------
# Clean Scene Reset & Procedural PBR Textures
# ---------------------------------------------------------------------------

def reset_scene():
    for obj in list(bpy.data.objects):
        bpy.data.objects.remove(obj, do_unlink=True)
    for mesh in list(bpy.data.meshes):
        bpy.data.meshes.remove(mesh, do_unlink=True)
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
        acc += amp * _value_noise_2d(h, w, base_y * (2 ** o), base_x * (2 ** o), seed + o * 37)
        tot += amp
        amp *= 0.5
    return acc / max(tot, 1e-6)


def _height_to_normal_rgba(height, strength=2.5):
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


def make_nature_material(
    name,
    color_a,
    color_b,
    roughness=0.84,
    pattern="bark",
    bump_strength=0.25,
    use_vcol=False,
    seed=1,
    tex_size=256,
):
    mat = bpy.data.materials.new(name=name)
    nt = mat.node_tree
    nodes = nt.nodes
    links = nt.links
    bsdf = nodes.get("Principled BSDF")
    bsdf.inputs["Roughness"].default_value = roughness

    h = w = tex_size
    if pattern == "bark":
        furrows = _fbm_2d(h, w, 4, 28, octaves=4, seed=seed)
        cracks = np.power(np.clip(furrows, 0.0, 1.0), 1.6)
        fine = _fbm_2d(h, w, 16, 40, octaves=2, seed=seed + 9)
        t = np.clip(cracks * 0.72 + fine * 0.28, 0.0, 1.0)
        hmap = t
    elif pattern == "foliage":
        leaves = _fbm_2d(h, w, 14, 14, octaves=4, seed=seed)
        dapple = _fbm_2d(h, w, 5, 5, octaves=2, seed=seed + 5)
        t = np.clip(leaves * 0.6 + dapple * 0.4, 0.0, 1.0)
        hmap = leaves
    elif pattern == "granite":
        coarse = _fbm_2d(h, w, 6, 6, octaves=4, seed=seed)
        speck = _fbm_2d(h, w, 28, 28, octaves=2, seed=seed + 13)
        t = np.clip(coarse * 0.55 + speck * 0.45, 0.0, 1.0)
        hmap = coarse * 0.75 + speck * 0.25
    elif pattern == "moss":
        velvet = _fbm_2d(h, w, 18, 18, octaves=4, seed=seed)
        t = np.clip(velvet, 0.0, 1.0)
        hmap = velvet
    elif pattern == "wood_dry":
        grain = _fbm_2d(h, w, 4, 24, octaves=3, seed=seed)
        t = np.clip(grain, 0.0, 1.0)
        hmap = grain
    else:
        t = _fbm_2d(h, w, 8, 8, octaves=3, seed=seed)
        hmap = t

    ca = np.array(color_a, dtype=np.float32)
    cb = np.array(color_b, dtype=np.float32)
    col_rgba = np.ones((h, w, 4), dtype=np.float32)
    col_rgba[..., :3] = ca[None, None, :] * (1.0 - t[..., None]) + cb[None, None, :] * t[..., None]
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
        norm_rgba = _height_to_normal_rgba(hmap, strength=bump_strength * 5.0)
        norm_img = _make_blender_image(f"{name}_normal", norm_rgba, is_non_color=True)
        tex_norm = nodes.new("ShaderNodeTexImage")
        tex_norm.image = norm_img
        norm_map = nodes.new("ShaderNodeNormalMap")
        norm_map.inputs["Strength"].default_value = min(1.0, bump_strength * 2.5)
        links.new(tex_norm.outputs["Color"], norm_map.inputs["Color"])
        links.new(norm_map.outputs["Normal"], bsdf.inputs["Normal"])

    return mat


# ---------------------------------------------------------------------------
# BMesh Helpers
# ---------------------------------------------------------------------------

def assign_box_uvs(bm, scale=0.8):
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


def add_lofted_tube(bm, rings, segs=10, cap_start=True, cap_end=True, mat_idx=0, wobble_fn=None):
    n_rings = len(rings)
    tangents = []
    for i in range(n_rings):
        if i == 0:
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
        hint = Vector((1, 0, 0)) if abs(t.x) < 0.9 else Vector((0, 1, 0))
        if prev_right is None:
            right = (hint - t * hint.dot(t)).normalized()
        else:
            right = prev_right - t * prev_right.dot(t)
            if right.length < 1e-5:
                right = (hint - t * hint.dot(t)).normalized()
            else:
                right.normalize()
        prev_right = right
        fwd = t.cross(right).normalized()

        rx = ring["rx"]
        ry = ring.get("ry", rx)
        pos = ring["pos"]
        vring = []
        for s in range(segs):
            theta = (2.0 * math.pi * s) / segs
            mult = wobble_fn(theta, i, ring) if wobble_fn else 1.0
            co = pos + right * (math.cos(theta) * rx * mult) + fwd * (math.sin(theta) * ry * mult)
            vring.append(bm.verts.new(co))
        vert_rings.append(vring)

    for i in range(n_rings - 1):
        r0, r1 = vert_rings[i], vert_rings[i + 1]
        rmat = rings[i].get("mat_idx", mat_idx)
        for s in range(segs):
            sn = (s + 1) % segs
            f = bm.faces.new((r0[s], r0[sn], r1[sn], r1[s]))
            f.material_index = rmat
            f.smooth = True

    if cap_start:
        c = bm.verts.new(rings[0]["pos"])
        r0 = vert_rings[0]
        rmat = rings[0].get("mat_idx", mat_idx)
        for s in range(segs):
            sn = (s + 1) % segs
            f = bm.faces.new((c, r0[sn], r0[s]))
            f.material_index = rmat
            f.smooth = True

    if cap_end:
        c = bm.verts.new(rings[-1]["pos"])
        r1 = vert_rings[-1]
        rmat = rings[-1].get("mat_idx", mat_idx)
        for s in range(segs):
            sn = (s + 1) % segs
            f = bm.faces.new((c, r1[s], r1[sn]))
            f.material_index = rmat
            f.smooth = True


def finalize_and_export(name, bm, mats, filename, uv_scale=0.8, subsurf_levels=0, post_fn=None, use_vcol=False):
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    assign_box_uvs(bm, scale=uv_scale)
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()

    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    for m in mats:
        obj.data.materials.append(m)

    if subsurf_levels > 0:
        mod = obj.modifiers.new(name="Subsurf", type='SUBSURF')
        mod.levels = subsurf_levels
        mod.render_levels = subsurf_levels
        bpy.context.view_layer.objects.active = obj
        obj.select_set(True)
        bpy.ops.object.modifier_apply(modifier=mod.name)
        obj.select_set(False)

    obj.data.polygons.foreach_set("use_smooth", [True] * len(obj.data.polygons))
    if post_fn is not None:
        post_fn(obj)
    obj.data.update()

    filepath = os.path.join(OUT_DIR, filename)
    bpy.ops.object.select_all(action='SELECT')
    bpy.ops.export_scene.gltf(
        filepath=filepath,
        export_format='GLB',
        export_yup=True,
        export_apply=False,
        export_materials='EXPORT',
        export_skins=False,
        export_animations=False,
        export_vertex_color='MATERIAL' if use_vcol else 'NONE',
    )

    mins = Vector((1e9, 1e9, 1e9))
    maxs = Vector((-1e9, -1e9, -1e9))
    for corner in obj.bound_box:
        wc = obj.matrix_world @ Vector(corner)
        mins.x, mins.y, mins.z = min(mins.x, wc.x), min(mins.y, wc.y), min(mins.z, wc.z)
        maxs.x, maxs.y, maxs.z = max(maxs.x, wc.x), max(maxs.y, wc.y), max(maxs.z, wc.z)
    tris = sum(len(p.vertices) - 2 for p in obj.data.polygons)
    fsize = os.path.getsize(filepath)
    print(f"\n[EXPORTED] {filename} ({fsize/1024:.1f} KB)")
    print(f"  Mesh: {obj.name} | Verts: {len(obj.data.vertices)} | Tris: {tris}")
    print(
        f"  Blender BBox: X[{mins.x:.3f}..{maxs.x:.3f}] "
        f"Y[{mins.y:.3f}..{maxs.y:.3f}] Z[{mins.z:.3f}..{maxs.z:.3f}]"
    )
    print(
        f"  Godot   BBox: X[{mins.x:.3f}..{maxs.x:.3f}] "
        f"Y[{mins.z:.3f}..{maxs.z:.3f}] Z[{-maxs.y:.3f}..{-mins.y:.3f}]"
    )


# ===========================================================================
# 1. PINE TREE (pine_tree.glb) - ~13m tall, 1500-2500 tris for MultiMesh
# ===========================================================================

def build_pine_tree():
    reset_scene()
    rng = random.Random(201)

    m_bark = make_nature_material("PineBark", (0.24, 0.15, 0.09), (0.11, 0.07, 0.04), roughness=0.90, pattern="bark", bump_strength=0.35, seed=201)
    m_needles_deep = make_nature_material("PineNeedlesDeep", (0.06, 0.16, 0.07), (0.03, 0.09, 0.04), roughness=0.82, pattern="foliage", bump_strength=0.22, seed=202)
    m_needles_lit = make_nature_material("PineNeedlesSunlit", (0.13, 0.26, 0.09), (0.07, 0.16, 0.05), roughness=0.78, pattern="foliage", bump_strength=0.20, seed=203)

    mats = [m_bark, m_needles_deep, m_needles_lit]
    M_BARK, M_DEEP, M_LIT = 0, 1, 2

    bm = bmesh.new()

    # Slightly curved gnarled Douglas fir trunk (Z = -0.15 to 12.6m)
    trunk_pts = [
        (Vector((0.00,  0.00, -0.15)), 0.50),
        (Vector((0.00,  0.00,  0.25)), 0.40),
        (Vector((0.04, -0.02,  1.60)), 0.31),
        (Vector((0.09,  0.03,  3.50)), 0.25),
        (Vector((0.06,  0.06,  5.80)), 0.19),
        (Vector((-0.02, 0.04,  8.20)), 0.13),
        (Vector((-0.05, 0.01, 10.60)), 0.075),
        (Vector((-0.03, 0.00, 12.50)), 0.020),
    ]
    trunk_rings = [{"pos": p, "rx": r, "ry": r, "mat_idx": M_BARK} for p, r in trunk_pts]

    def trunk_wobble(theta, i, ring):
        if i <= 1:
            # Flared root buttresses at base!
            return 1.0 + 0.24 * max(0.0, math.sin(theta * 5.0 + 0.4))
        return 1.0 + 0.06 * math.sin(theta * 3.0 + i * 1.1)

    add_lofted_tube(bm, trunk_rings, segs=10, cap_start=True, cap_end=True, wobble_fn=trunk_wobble)

    # 5 Exposed gnarled surface roots meeting Z = 0 solidly
    for ri in range(5):
        ang = (2.0 * math.pi * ri) / 5.0 + rng.uniform(-0.22, 0.22)
        d = Vector((math.cos(ang), math.sin(ang), 0.0))
        rlen = rng.uniform(0.85, 1.25)
        root_rings = [
            {"pos": Vector((0, 0, 0.45)) + d * 0.22, "rx": 0.16, "ry": 0.19, "mat_idx": M_BARK},
            {"pos": Vector((0, 0, 0.14)) + d * (rlen * 0.55), "rx": 0.10, "ry": 0.11, "mat_idx": M_BARK},
            {"pos": Vector((0, 0, -0.08)) + d * rlen, "rx": 0.04, "ry": 0.04, "mat_idx": M_BARK},
        ]
        add_lofted_tube(bm, root_rings, segs=6, cap_start=False, cap_end=True)

    # Helper: get trunk center at height z
    def trunk_pos_at(z):
        for k in range(len(trunk_pts) - 1):
            p0, p1 = trunk_pts[k][0], trunk_pts[k + 1][0]
            if p0.z <= z <= p1.z:
                t = (z - p0.z) / max(1e-5, p1.z - p0.z)
                return p0.lerp(p1, t)
        return trunk_pts[-1][0]

    # 8 Irregular drooping bough tiers (Z = 2.6m up to 13.1m)
    # Build sculpted arched bough pads (each bough is a thick layered diamond-section frond with droop + upturned tip!)
    tiers = [
        # (z_base, bough_count, bough_len, bough_width, droop)
        (2.8,  7, 2.75, 0.92, 0.72),
        (4.1,  7, 2.55, 0.86, 0.65),
        (5.4,  6, 2.30, 0.80, 0.56),
        (6.7,  6, 2.02, 0.72, 0.48),
        (8.0,  6, 1.72, 0.64, 0.40),
        (9.3,  5, 1.40, 0.54, 0.30),
        (10.5, 5, 1.05, 0.44, 0.20),
        (11.6, 4, 0.68, 0.32, 0.10),
    ]

    for ti, (zb, count, blen, bwid, droop) in enumerate(tiers):
        yaw_off = ti * 0.58 + rng.uniform(-0.15, 0.15)
        for bi in range(count):
            ang = yaw_off + (2.0 * math.pi * bi) / count + rng.uniform(-0.20, 0.20)
            z_start = zb + rng.uniform(-0.22, 0.22)
            center = trunk_pos_at(z_start)
            rdir = Vector((math.cos(ang), math.sin(ang), 0.0))
            tdir = Vector((-math.sin(ang), math.cos(ang), 0.0))
            L = blen * rng.uniform(0.86, 1.14)
            W = bwid * rng.uniform(0.85, 1.15)
            D = droop * rng.uniform(0.85, 1.15)

            # Upper tiers and sun-facing boughs get sunlit olive highlights!
            mat_bough = M_LIT if (ti >= 4 or (bi % 2 == 0 and ti >= 2)) else M_DEEP

            # 4-station arched bough frond (thick diamond cross-section = 16 tris per bough -> ~1500 tris total!)
            stations = [
                (0.06, 0.00, 0.16 * W, 0.12 * W),
                (0.38, -0.35 * D, 0.54 * W, 0.22 * W),
                (0.74, -0.82 * D, 0.44 * W, 0.16 * W),
                (1.00, -0.68 * D, 0.05 * W, 0.05 * W),  # gracefully upturned tip!
            ]
            st_verts = []
            for frac, dz, hw, hh in stations:
                p = center + rdir * (L * frac) + Vector((0, 0, dz))
                v_top = bm.verts.new(p + Vector((0, 0, hh * 0.85)))
                v_l = bm.verts.new(p + tdir * hw - Vector((0, 0, hh * 0.25)))
                v_bot = bm.verts.new(p - Vector((0, 0, hh * 0.65)))
                v_r = bm.verts.new(p - tdir * hw - Vector((0, 0, hh * 0.25)))
                st_verts.append((v_top, v_l, v_bot, v_r))

            for k in range(len(st_verts) - 1):
                a, b = st_verts[k], st_verts[k + 1]
                for s in range(4):
                    sn = (s + 1) % 4
                    f = bm.faces.new((a[s], a[sn], b[sn], b[s]))
                    f.material_index = mat_bough
                    f.smooth = True
            # Cap tip
            t_tip = bm.verts.new(center + rdir * (L * 1.05) + Vector((0, 0, -0.62 * D)))
            end_r = st_verts[-1]
            for s in range(4):
                sn = (s + 1) % 4
                f = bm.faces.new((end_r[s], end_r[sn], t_tip))
                f.material_index = mat_bough
                f.smooth = True

    # Spire crown tuft at very top (Z = 12.1 .. 13.2m)
    spire_base = trunk_pos_at(12.2)
    spire_rings = [
        {"pos": spire_base + Vector((0, 0, -0.15)), "rx": 0.34, "ry": 0.34, "mat_idx": M_LIT},
        {"pos": spire_base + Vector((0, 0, 0.35)),  "rx": 0.24, "ry": 0.24, "mat_idx": M_LIT},
        {"pos": spire_base + Vector((0, 0, 0.85)),  "rx": 0.10, "ry": 0.10, "mat_idx": M_LIT},
        {"pos": spire_base + Vector((0, 0, 1.15)),  "rx": 0.015, "ry": 0.015, "mat_idx": M_LIT},
    ]
    add_lofted_tube(bm, spire_rings, segs=7, cap_start=True, cap_end=True)

    finalize_and_export("PineTreeMesh", bm, mats, "pine_tree.glb", uv_scale=0.5, subsurf_levels=0)


# ===========================================================================
# 2. OAK TREE (oak_tree.glb) - ~11m woodland oak
# ===========================================================================

def build_oak_tree():
    reset_scene()
    rng = random.Random(211)

    m_bark = make_nature_material("OakBark", (0.26, 0.21, 0.16), (0.12, 0.10, 0.08), roughness=0.92, pattern="bark", bump_strength=0.38, seed=211)
    m_leaf_deep = make_nature_material("OakLeafForest", (0.11, 0.24, 0.08), (0.06, 0.14, 0.04), roughness=0.78, pattern="foliage", bump_strength=0.22, seed=212)
    m_leaf_sun = make_nature_material("OakLeafSunlit", (0.24, 0.34, 0.10), (0.14, 0.22, 0.06), roughness=0.75, pattern="foliage", bump_strength=0.20, seed=213)
    m_leaf_warm = make_nature_material("OakLeafAutumn", (0.38, 0.32, 0.10), (0.22, 0.20, 0.06), roughness=0.76, pattern="foliage", bump_strength=0.20, seed=214)

    mats = [m_bark, m_leaf_deep, m_leaf_sun, m_leaf_warm]
    M_BARK, M_DEEP, M_SUN, M_WARM = 0, 1, 2, 3

    bm = bmesh.new()

    # Thick furrowed gnarled oak trunk (Z = -0.15 to 4.3m)
    trunk_pts = [
        (Vector((0.00, 0.00, -0.15)), 0.68),
        (Vector((0.00, 0.00,  0.30)), 0.54),
        (Vector((0.06, -0.04, 1.40)), 0.44),
        (Vector((0.12,  0.02, 2.70)), 0.39),
        (Vector((0.05,  0.06, 4.10)), 0.34),
    ]
    trunk_rings = [{"pos": p, "rx": r, "ry": r, "mat_idx": M_BARK} for p, r in trunk_pts]

    def oak_root_wobble(theta, i, ring):
        if i <= 1:
            return 1.0 + 0.26 * max(0.0, math.sin(theta * 5.0 - 0.3))
        return 1.0 + 0.08 * math.sin(theta * 4.0 + i * 0.9)

    add_lofted_tube(bm, trunk_rings, segs=12, cap_start=True, cap_end=True, wobble_fn=oak_root_wobble)

    # 6 Root buttresses
    for ri in range(6):
        ang = (2.0 * math.pi * ri) / 6.0 + rng.uniform(-0.2, 0.2)
        d = Vector((math.cos(ang), math.sin(ang), 0.0))
        rlen = rng.uniform(1.05, 1.55)
        add_lofted_tube(
            bm,
            [
                {"pos": Vector((0, 0, 0.55)) + d * 0.32, "rx": 0.20, "ry": 0.24, "mat_idx": M_BARK},
                {"pos": Vector((0, 0, 0.18)) + d * (rlen * 0.55), "rx": 0.13, "ry": 0.14, "mat_idx": M_BARK},
                {"pos": Vector((0, 0, -0.10)) + d * rlen, "rx": 0.05, "ry": 0.05, "mat_idx": M_BARK},
            ],
            segs=6,
            cap_start=False,
            cap_end=True,
        )

    # 6 Primary spreading gnarled branches + secondary forks + canopy clusters
    canopy_centers = []
    crown_origin = Vector((0.05, 0.06, 3.85))
    branch_specs = [
        (0.15,  3.8, 3.6, 0.22),
        (1.22,  4.1, 3.3, 0.20),
        (2.28,  3.6, 4.1, 0.21),
        (3.35,  4.2, 3.4, 0.20),
        (4.42,  3.7, 3.9, 0.19),
        (5.45,  3.5, 4.4, 0.21),
    ]
    for bi, (ang, horiz, rise, r0) in enumerate(branch_specs):
        d = Vector((math.cos(ang), math.sin(ang), 0.0))
        side = Vector((-math.sin(ang), math.cos(ang), 0.0))
        p0 = crown_origin + d * 0.15 + Vector((0, 0, rng.uniform(-0.25, 0.25)))
        p1 = p0 + d * (horiz * 0.48) + side * rng.uniform(-0.35, 0.35) + Vector((0, 0, rise * 0.52))
        p2 = p0 + d * horiz + side * rng.uniform(-0.5, 0.5) + Vector((0, 0, rise))

        add_lofted_tube(
            bm,
            [
                {"pos": p0, "rx": r0, "ry": r0, "mat_idx": M_BARK},
                {"pos": p1, "rx": r0 * 0.65, "ry": r0 * 0.65, "mat_idx": M_BARK},
                {"pos": p2, "rx": r0 * 0.28, "ry": r0 * 0.28, "mat_idx": M_BARK},
            ],
            segs=7,
            cap_start=True,
            cap_end=True,
        )
        canopy_centers.append((p2, rng.uniform(1.75, 2.25), M_SUN if bi % 2 == 0 else M_DEEP))

        # Secondary fork from mid-branch reaching higher/wider
        p2b = p1 + d * (horiz * 0.35) + side * (0.95 if bi % 2 == 0 else -0.95) + Vector((0, 0, rise * 0.62))
        add_lofted_tube(
            bm,
            [
                {"pos": p1, "rx": r0 * 0.48, "ry": r0 * 0.48, "mat_idx": M_BARK},
                {"pos": p2b, "rx": r0 * 0.18, "ry": r0 * 0.18, "mat_idx": M_BARK},
            ],
            segs=6,
            cap_start=False,
            cap_end=True,
        )
        canopy_centers.append((p2b, rng.uniform(1.45, 1.95), M_WARM if bi % 3 == 0 else M_SUN))

    # Central leader branch & crown domes reaching ~11.0m
    p_top1 = crown_origin + Vector((0.0, 0.0, 2.2))
    p_top2 = crown_origin + Vector((-0.15, 0.12, 4.6))
    add_lofted_tube(
        bm,
        [
            {"pos": crown_origin, "rx": 0.24, "ry": 0.24, "mat_idx": M_BARK},
            {"pos": p_top1, "rx": 0.16, "ry": 0.16, "mat_idx": M_BARK},
            {"pos": p_top2, "rx": 0.08, "ry": 0.08, "mat_idx": M_BARK},
        ],
        segs=7,
        cap_start=True,
        cap_end=True,
    )
    canopy_centers.append((p_top2 + Vector((0.0, 0.0, 0.8)), 2.15, M_SUN))
    canopy_centers.append((p_top2 + Vector((1.2, 0.8, 0.2)), 1.75, M_WARM))
    canopy_centers.append((p_top2 + Vector((-1.3, -0.7, 0.1)), 1.85, M_DEEP))
    canopy_centers.append((p_top1 + Vector((0.3, -1.1, 1.3)), 1.90, M_DEEP))

    # Create sculpted displaced lobular foliage canopy clusters
    for ci, (center, rad, mat_idx) in enumerate(canopy_centers):
        res = bmesh.ops.create_icosphere(bm, subdivisions=2, radius=1.0)
        verts = res["verts"]
        ph1 = ci * 1.7
        ph2 = ci * 2.9
        for v in verts:
            n = v.co.normalized()
            # Multi-frequency organic lobular displacement
            disp = (
                1.0
                + 0.20 * math.sin(n.x * 3.8 + ph1) * math.cos(n.y * 3.5 + ph2)
                + 0.14 * math.sin(n.z * 4.5 + ph1 * 0.7)
            )
            # Slightly flatter oak canopy dome (wider horizontally than tall)
            v.co = center + Vector((n.x * rad * 1.12 * disp, n.y * rad * 1.12 * disp, n.z * rad * 0.78 * disp))
        vset = set(verts)
        for f in bm.faces:
            if all(v in vset for v in f.verts):
                f.material_index = mat_idx
                f.smooth = True

    finalize_and_export("OakTreeMesh", bm, mats, "oak_tree.glb", uv_scale=0.5, subsurf_levels=0)


# ===========================================================================
# 3. GRANITE BOULDER WITH MOSS PATINA (boulder.glb) - ~2.0m natural boulder
# ===========================================================================

def build_boulder():
    reset_scene()

    m_rock = make_nature_material(
        "GraniteMossRock",
        (0.66, 0.65, 0.62),
        (0.46, 0.45, 0.42),
        roughness=0.88,
        pattern="granite",
        bump_strength=0.35,
        use_vcol=True,
        seed=221,
    )
    mats = [m_rock]

    bm = bmesh.new()
    res = bmesh.ops.create_icosphere(bm, subdivisions=3, radius=1.0)
    verts = res["verts"]

    for v in verts:
        n = v.co.normalized()
        # Natural craggy angular granite strata displacement
        f1 = math.sin(n.x * 2.7 + 0.5) * math.cos(n.y * 2.4 - 0.3)
        f2 = math.sin(n.z * 4.2 + n.x * 2.1) * 0.5
        f3 = math.cos(n.y * 5.8 - n.z * 4.9 + 1.1) * 0.25
        # Quantized strata ledges
        strata = math.sin(n.z * 7.0 + f1 * 1.5) * 0.045
        r = 1.0 + 0.18 * f1 + 0.11 * f2 + 0.06 * f3 + strata

        x = n.x * 1.06 * r
        y = n.y * 0.94 * r
        z = (n.z * 0.68 * r) + 0.56
        # Flatten bottom solidly onto Z = 0.0
        if z < 0.04:
            z = max(0.0, z * 0.25)
        v.co = Vector((x, y, z))

    for f in bm.faces:
        f.material_index = 0
        f.smooth = True

    def paint_moss(obj):
        mesh = obj.data
        mesh.calc_normals_split() if hasattr(mesh, "calc_normals_split") else None
        col_attr = mesh.color_attributes.new(name="Color", type='BYTE_COLOR', domain='CORNER')
        c_granite = Vector((0.86, 0.84, 0.80))
        c_crevice = Vector((0.55, 0.54, 0.52))
        c_moss_deep = Vector((0.24, 0.42, 0.16))
        c_moss_bright = Vector((0.38, 0.56, 0.20))

        verts = mesh.vertices
        for poly in mesh.polygons:
            for li in poly.loop_indices:
                v = verts[mesh.loops[li].vertex_index]
                co = v.co
                nz = v.normal.z
                # Organic moss patch mask on upward-facing surfaces above Z=0.35
                patch = 0.5 + 0.5 * math.sin(co.x * 3.4 + co.y * 2.7) * math.cos(co.y * 4.1 - co.z * 2.5)
                moss_t = max(0.0, min(1.0, (nz - 0.36) * 2.3 + (patch - 0.5) * 0.45))
                if co.z < 0.22:
                    moss_t *= max(0.0, co.z / 0.22)
                base = c_crevice.lerp(c_granite, max(0.0, min(1.0, co.z / 0.85)))
                moss_col = c_moss_deep.lerp(c_moss_bright, patch)
                col = base.lerp(moss_col, moss_t)
                col_attr.data[li].color = (col.x, col.y, col.z, 1.0)

    finalize_and_export("BoulderMesh", bm, mats, "boulder.glb", uv_scale=1.0, subsurf_levels=0, post_fn=paint_moss, use_vcol=True)


# ===========================================================================
# 4. FALLEN LOG (fallen_log.glb) - ~4.2m along X at Z=0
# ===========================================================================

def build_fallen_log():
    reset_scene()

    m_bark = make_nature_material("LogWeatheredBark", (0.23, 0.17, 0.12), (0.11, 0.08, 0.05), roughness=0.92, pattern="bark", bump_strength=0.40, seed=231)
    m_heartwood = make_nature_material("LogHeartwood", (0.54, 0.41, 0.26), (0.36, 0.25, 0.14), roughness=0.84, pattern="wood_dry", bump_strength=0.22, seed=232)
    m_moss = make_nature_material("LogMossCushion", (0.17, 0.34, 0.10), (0.09, 0.21, 0.05), roughness=0.94, pattern="moss", bump_strength=0.32, seed=233)

    mats = [m_bark, m_heartwood, m_moss]
    M_BARK, M_WOOD, M_MOSS = 0, 1, 2

    bm = bmesh.new()

    # Main fallen trunk resting along X (-2.1 to +2.1 -> 4.2m long), bottom resting at Z=0
    n_seg = 16
    rings = []
    for i in range(n_seg + 1):
        t = i / n_seg
        x = -2.10 + 4.20 * t
        # Gentle organic bend in Y
        y = 0.14 * math.sin(t * math.pi * 1.15)
        # Tapering radius from root end (-X) to crown end (+X)
        rad = 0.30 * (1.0 - 0.26 * t) + 0.025 * math.sin(t * 11.0)
        z = rad * 0.88  # embeds slightly flat on forest floor
        rings.append({"pos": Vector((x, y, z)), "rx": rad, "ry": rad * 0.94, "mat_idx": M_BARK})

    def bark_ridge_wobble(theta, i, ring):
        # Furrowed bark ridges + slight root flare at i==0
        flare = 1.16 if i == 0 else (1.06 if i == 1 else 1.0)
        return flare * (1.0 + 0.075 * math.sin(theta * 7.0 + i * 0.4) + 0.04 * math.cos(theta * 13.0))

    add_lofted_tube(bm, rings, segs=18, cap_start=True, cap_end=True, wobble_fn=bark_ridge_wobble)

    # Set broken end cap faces to pale heartwood!
    for f in bm.faces:
        c = f.calc_center_median()
        if abs(c.x) > 2.02 and abs(f.normal.x) > 0.7:
            f.material_index = M_WOOD

    # 2 Broken gnarled branch stubs jutting from the log
    stubs = [
        (Vector((-0.65, 0.12, 0.30)), Vector((-0.45, 0.42, 0.72)), 0.105, 0.042),
        (Vector((0.88, 0.04, 0.24)),  Vector((1.18, -0.34, 0.56)), 0.085, 0.032),
    ]
    for p0, p1, r0, r1 in stubs:
        pm = p0.lerp(p1, 0.55) + Vector((0, 0, 0.04))
        add_lofted_tube(
            bm,
            [
                {"pos": p0, "rx": r0, "ry": r0, "mat_idx": M_BARK},
                {"pos": pm, "rx": r0 * 0.72, "ry": r0 * 0.72, "mat_idx": M_BARK},
                {"pos": p1, "rx": r1, "ry": r1, "mat_idx": M_WOOD},
            ],
            segs=8,
            cap_start=False,
            cap_end=True,
        )

    # Cushiony woodland moss patches draped across the top of the log!
    moss_patches = [
        (Vector((-1.25, 0.08, 0.50)), (0.58, 0.21, 0.07)),
        (Vector((-0.15, 0.14, 0.47)), (0.68, 0.22, 0.075)),
        (Vector((1.15, 0.05, 0.41)),  (0.54, 0.18, 0.065)),
    ]
    for mc, mr in moss_patches:
        res = bmesh.ops.create_icosphere(bm, subdivisions=2, radius=1.0)
        verts = res["verts"]
        for v in verts:
            n = v.co.normalized()
            wob = 1.0 + 0.18 * math.sin(n.x * 5.0) * math.cos(n.y * 5.0)
            # Drape down sides slightly
            z_drape = n.z * mr[2] - 0.045 * (n.y * n.y)
            v.co = mc + Vector((n.x * mr[0] * wob, n.y * mr[1] * wob, z_drape))
        vset = set(verts)
        for f in bm.faces:
            if all(v in vset for v in f.verts):
                f.material_index = M_MOSS
                f.smooth = True

    def ground_log(obj):
        min_z = min(v.co.z for v in obj.data.vertices)
        for v in obj.data.vertices:
            v.co.z = max(0.0, v.co.z - min_z)

    finalize_and_export("FallenLogMesh", bm, mats, "fallen_log.glb", uv_scale=1.0, subsurf_levels=0, post_fn=ground_log)


# ===========================================================================
# 5. FERN BUSH (fern_bush.glb) - ~1.2m diameter radiating fronds at Z=0
# ===========================================================================

def build_fern_bush():
    reset_scene()
    rng = random.Random(241)

    m_fern = make_nature_material(
        "WoodlandFern",
        (0.88, 0.96, 0.78),
        (0.64, 0.80, 0.52),
        roughness=0.68,
        pattern="foliage",
        bump_strength=0.14,
        use_vcol=True,
        seed=241,
    )
    m_stem = make_nature_material("FernCrown", (0.16, 0.12, 0.07), (0.09, 0.07, 0.04), roughness=0.92, pattern="bark", bump_strength=0.2, seed=242)
    mats = [m_fern, m_stem]

    bm = bmesh.new()

    # Small central dark rhizome crown at Z=0.04
    res = bmesh.ops.create_icosphere(bm, subdivisions=1, radius=0.07)
    for v in res["verts"]:
        v.co = Vector((v.co.x * 1.2, v.co.y * 1.2, max(0.0, v.co.z * 0.8 + 0.035)))
    vset = set(res["verts"])
    for f in bm.faces:
        if all(v in vset for v in f.verts):
            f.material_index = 1
            f.smooth = True

    # 11 Arched woodland fern fronds (7 outer lush arching fronds + 4 inner upright young fronds)
    frond_configs = []
    for i in range(7):
        ang = (2.0 * math.pi * i) / 7.0 + rng.uniform(-0.18, 0.18)
        frond_configs.append((ang, rng.uniform(0.56, 0.65), rng.uniform(0.28, 0.36), rng.uniform(0.14, 0.18)))
    for i in range(4):
        ang = (2.0 * math.pi * i) / 4.0 + 0.42 + rng.uniform(-0.22, 0.22)
        frond_configs.append((ang, rng.uniform(0.38, 0.46), rng.uniform(0.40, 0.50), rng.uniform(0.11, 0.14)))

    for ang, flen, fheight, fwidth in frond_configs:
        rdir = Vector((math.cos(ang), math.sin(ang), 0.0))
        tdir = Vector((-math.sin(ang), math.cos(ang), 0.0))
        n_segs = 11
        prev_row = None

        for k in range(n_segs + 1):
            t = k / n_segs
            # Parabolic arch rising from crown then gracefully drooping toward tip
            horiz = flen * (t ** 0.92)
            z = 0.03 + fheight * math.sin(t * math.pi * 0.86) * (1.0 - 0.15 * t)
            center = rdir * horiz + Vector((0, 0, z))

            # Classic lanceolate fern silhouette with serrated pinnate notches!
            env = math.sin(t * math.pi) ** 0.72
            serration = 1.0 if (k % 2 == 1) else 0.72
            if k == 0:
                hw = 0.008
            elif k == n_segs:
                hw = 0.003
            else:
                hw = fwidth * env * serration

            # Slight V-trough crease along rachis so fronds catch sunlight cleanly!
            v_l = bm.verts.new(center + tdir * hw + Vector((0, 0, hw * 0.12)))
            v_c = bm.verts.new(center - Vector((0, 0, 0.006)))
            v_r = bm.verts.new(center - tdir * hw + Vector((0, 0, hw * 0.12)))

            if prev_row is not None:
                pl, pc, pr = prev_row
                f1 = bm.faces.new((pl, v_l, v_c, pc))
                f2 = bm.faces.new((pc, v_c, v_r, pr))
                for f in (f1, f2):
                    f.material_index = 0
                    f.smooth = True
            prev_row = (v_l, v_c, v_r)

    def paint_fern(obj):
        mesh = obj.data
        col_attr = mesh.color_attributes.new(name="Color", type='BYTE_COLOR', domain='CORNER')
        c_base = Vector((0.12, 0.28, 0.08))
        c_mid = Vector((0.22, 0.44, 0.12))
        c_tip = Vector((0.40, 0.56, 0.16))
        verts = mesh.vertices
        for poly in mesh.polygons:
            for li in poly.loop_indices:
                v = verts[mesh.loops[li].vertex_index]
                r_dist = math.hypot(v.co.x, v.co.y)
                t = max(0.0, min(1.0, r_dist / 0.62))
                col = c_base.lerp(c_mid, min(1.0, t * 1.6)) if t < 0.6 else c_mid.lerp(c_tip, (t - 0.6) / 0.4)
                col_attr.data[li].color = (col.x, col.y, col.z, 1.0)

    finalize_and_export("FernBushMesh", bm, mats, "fern_bush.glb", uv_scale=2.5, subsurf_levels=0, post_fn=paint_fern, use_vcol=True)


# ===========================================================================
# 6. DRY TWIG CLUSTER HAZARD (twig_cluster.glb) - ~0.95m diameter, Z=0.01..0.11m
# ===========================================================================

def build_twig_cluster():
    reset_scene()
    rng = random.Random(251)

    # Light bleached pale-tan & weathered-driftwood dry sticks so hunter can visibly spot twig hazards!
    m_twig_pale = make_nature_material("DryTwigPale", (0.72, 0.61, 0.44), (0.50, 0.40, 0.27), roughness=0.88, pattern="wood_dry", bump_strength=0.28, seed=251)
    m_twig_tan = make_nature_material("DryTwigWeathered", (0.58, 0.47, 0.33), (0.38, 0.29, 0.19), roughness=0.90, pattern="wood_dry", bump_strength=0.30, seed=252)
    m_snap = make_nature_material("DryTwigSnapEnd", (0.86, 0.78, 0.60), (0.72, 0.62, 0.45), roughness=0.82, pattern="wood_dry", bump_strength=0.18, seed=253)

    mats = [m_twig_pale, m_twig_tan, m_snap]
    M_PALE, M_TAN, M_SNAP = 0, 1, 2

    bm = bmesh.new()

    # 9 crooked, overlapping dry fallen sticks & snapped twigs spanning ~0.95m diameter (radius ~0.46m), Z=0.01..0.11m
    stick_specs = [
        # (center_xy, yaw_rad, length, radius, z_low, z_high, mat_idx)
        ((-0.02,  0.00),  0.22, 0.88, 0.016, 0.016, 0.052, M_PALE),
        (( 0.04, -0.05), -0.85, 0.82, 0.015, 0.022, 0.068, M_TAN),
        ((-0.06,  0.07),  1.42, 0.76, 0.013, 0.018, 0.088, M_PALE),
        (( 0.08,  0.04), -2.25, 0.72, 0.014, 0.025, 0.076, M_PALE),
        ((-0.10, -0.08),  0.74, 0.66, 0.012, 0.014, 0.058, M_TAN),
        (( 0.12, -0.10), -0.30, 0.62, 0.011, 0.020, 0.064, M_PALE),
        ((-0.04,  0.14),  2.05, 0.58, 0.011, 0.024, 0.095, M_TAN),
        (( 0.00, -0.14),  0.08, 0.64, 0.012, 0.015, 0.046, M_PALE),
        (( 0.02,  0.02), -1.55, 0.54, 0.010, 0.032, 0.102, M_PALE),
    ]

    for si, ((cx, cy), yaw, length, rad, z0, z1, m_idx) in enumerate(stick_specs):
        d = Vector((math.cos(yaw), math.sin(yaw), 0.0))
        side = Vector((-math.sin(yaw), math.cos(yaw), 0.0))
        n_pts = 5
        rings = []
        pts = []
        for k in range(n_pts):
            t = k / (n_pts - 1)
            along = (t - 0.5) * length
            crook = math.sin(t * math.pi * 1.6 + si * 1.3) * 0.055
            # Keep stick cleanly between Z=0.012 and Z=0.105
            z = z0 + (z1 - z0) * (0.5 + 0.5 * math.sin(t * math.pi - 0.4 + si * 0.7))
            p = Vector((cx, cy, z)) + d * along + side * crook
            r = rad * (1.0 - 0.35 * t) * rng.uniform(0.88, 1.12)
            pts.append((p, r))
            rings.append({"pos": p, "rx": r, "ry": r * 0.9, "mat_idx": m_idx})

        add_lofted_tube(bm, rings, segs=7, cap_start=True, cap_end=True)

        # Add 1-2 crisp forked side twigs branching off!
        if si < 6:
            bp, br = pts[2]
            fang = yaw + (0.65 if si % 2 == 0 else -0.68)
            fd = Vector((math.cos(fang), math.sin(fang), 0.0))
            flen = rng.uniform(0.16, 0.28)
            p_end = bp + fd * flen + Vector((0, 0, rng.uniform(0.005, 0.032)))
            p_end.z = max(0.014, min(0.105, p_end.z))
            add_lofted_tube(
                bm,
                [
                    {"pos": bp, "rx": br * 0.72, "ry": br * 0.72, "mat_idx": m_idx},
                    {"pos": bp.lerp(p_end, 0.5) + Vector((0, 0, 0.008)), "rx": br * 0.52, "ry": br * 0.52, "mat_idx": m_idx},
                    {"pos": p_end, "rx": br * 0.25, "ry": br * 0.25, "mat_idx": M_SNAP},
                ],
                segs=6,
                cap_start=False,
                cap_end=True,
            )

    # Highlight snapped end caps with pale fresh-snapped heartwood color
    for f in bm.faces:
        if len(f.verts) == 3:
            f.material_index = M_SNAP

    finalize_and_export("TwigClusterMesh", bm, mats, "twig_cluster.glb", uv_scale=4.0, subsurf_levels=0)


if __name__ == "__main__":
    print("=== Generating Nature & Forest 3D Assets ===")
    build_pine_tree()
    build_oak_tree()
    build_boulder()
    build_fallen_log()
    build_fern_bush()
    build_twig_cluster()
    print("\n=== Nature & Forest 3D Assets Complete ===")
