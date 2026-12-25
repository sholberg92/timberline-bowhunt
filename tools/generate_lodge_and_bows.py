"""
Timberline: Bowhunt - Lodge & Bows 3D Asset Generator (Blender 5.2 LTS Headless)
Generates 5 organically detailed PBR .glb models:
  1. assets/models/hunter/longbow.glb       (1.72m Traditional Yew/Ash War Longbow, 7-bone BowRig)
  2. assets/models/hunter/compound_bow.glb  (1.08m Modern Apex Compound Bow, 7-bone BowRig)
  3. assets/models/lodge/hunting_lodge.glb  (Enterable Rustic Timber Hunting Lodge, exact Godot Y-up specs)
  4. assets/models/lodge/lodge_bed.glb      (1.35m x 2.15m Cozy Cabin Timber Bed w/ Plaid Blanket)
  5. assets/models/lodge/bow_rack.glb       (1.45m x 1.38m Wall-Mounted 3-Bow Walnut Rack)

Orientation convention (Blender -> Godot 4.8 glTF with export_yup=True):
  - Blender +X -> Godot +X (Right)
  - Blender +Y -> Godot -Z (Forward)
  - Blender +Z -> Godot +Y (Up)
  - Therefore Godot (gx, gy, gz) == Blender (gx, -gz, gy).

PBR rule:
  - Keep scalar Roughness & Metallic directly on Principled BSDF (never wire an RGB image
    into Roughness/Metallic) to prevent metallic chrome artifacts on glTF export.
  - Pack rich procedural albedo & normal textures into every .glb.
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
HUNTER_OUT_DIR = os.path.join(PROJECT_ROOT, "assets", "models", "hunter")
LODGE_OUT_DIR = os.path.join(PROJECT_ROOT, "assets", "models", "lodge")
os.makedirs(HUNTER_OUT_DIR, exist_ok=True)
os.makedirs(LODGE_OUT_DIR, exist_ok=True)


# ---------------------------------------------------------------------------
# Coordinate Conversion: Godot Y-up -> Blender Z-up
# ---------------------------------------------------------------------------

def g2b(gx, gy, gz):
    """Convert Godot (X, Y, Z) -> Blender (X, -Z, Y)."""
    return Vector((float(gx), float(-gz), float(gy)))


# ---------------------------------------------------------------------------
# Clean Scene Reset & Procedural PBR Texture Utilities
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
    roughness=0.68,
    metallic=0.0,
    pattern="none",
    color_alt=None,
    color_accent=None,
    bump_strength=0.18,
    emission_color=None,
    emission_strength=0.0,
    coat_weight=0.0,
    seed=1,
    tex_size=256,
):
    """
    Create a PBR material with packed procedural albedo + normal textures.
    IMPORTANT: Scalar Roughness & Metallic remain directly on Principled BSDF
    (never wire an image into Roughness or Metallic).
    """
    mat = bpy.data.materials.new(name=name)
    nt = mat.node_tree
    nodes = nt.nodes
    links = nt.links
    bsdf = nodes.get("Principled BSDF")
    if bsdf is None:
        bsdf = nodes.new("ShaderNodeBsdfPrincipled")

    bsdf.inputs["Base Color"].default_value = (*base_color, 1.0)
    bsdf.inputs["Metallic"].default_value = float(metallic)
    bsdf.inputs["Roughness"].default_value = float(roughness)
    if "Coat Weight" in bsdf.inputs and coat_weight > 0.0:
        bsdf.inputs["Coat Weight"].default_value = float(coat_weight)
    if emission_color is not None and emission_strength > 0.0:
        bsdf.inputs["Emission Color"].default_value = (*emission_color, 1.0)
        bsdf.inputs["Emission Strength"].default_value = float(emission_strength)

    if pattern != "none":
        c0 = np.array(base_color, dtype=np.float32)
        c1 = np.array(color_alt if color_alt is not None else tuple(v * 0.72 for v in base_color), dtype=np.float32)
        c2 = np.array(color_accent if color_accent is not None else tuple(v * 0.48 for v in base_color), dtype=np.float32)
        h = w = tex_size
        col_rgb = None
        hmap = None

        if pattern == "wood":
            n = _fbm_2d(h, w, 4, 22, octaves=4, seed=seed)
            xs = np.linspace(0, 1, w)[None, :]
            rings = 0.5 + 0.5 * np.sin((xs * 14.0 + n * 3.8) * math.pi * 2.0)
            fine = _fbm_2d(h, w, 6, 48, octaves=2, seed=seed + 7)
            t = np.clip(rings * 0.65 + fine * 0.35, 0.0, 1.0)
            hmap = t

        elif pattern == "wood_horiz":
            # Horizontal pine log grain with subtle chinked shadow edge
            n = _fbm_2d(h, w, 24, 4, octaves=4, seed=seed)
            ys = np.linspace(0, 1, h)[:, None]
            rings = 0.5 + 0.5 * np.sin((ys * 12.0 + n * 3.5) * math.pi * 2.0)
            fine = _fbm_2d(h, w, 48, 6, octaves=2, seed=seed + 13)
            knots = np.power(np.clip(_fbm_2d(h, w, 8, 8, octaves=2, seed=seed + 29), 0.0, 1.0), 3.0)
            t = np.clip(rings * 0.55 + fine * 0.35 + knots * 0.25, 0.0, 1.0)
            hmap = t

        elif pattern == "planks":
            # Wide-plank cabin floorboards with staggered seams & rich pine grain
            n = _fbm_2d(h, w, 4, 20, octaves=4, seed=seed)
            yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
            u = xx / w
            v = yy / h
            n_planks = 6
            plank_id = np.floor(u * n_planks).astype(np.int32)
            plank_u = (u * n_planks) % 1.0
            # Per-plank tint variation
            rng = np.random.default_rng(seed + 41)
            plank_shade = rng.uniform(0.0, 0.45, size=n_planks + 1).astype(np.float32)
            base_var = plank_shade[plank_id]
            # Vertical plank seam groove
            seam_x = (plank_u < 0.032) | (plank_u > 0.968)
            # Staggered butt joints along v
            stagger = (plank_id * 0.37) % 1.0
            butt_v = (v + stagger) % 1.0
            seam_y = (butt_v < 0.012)
            seam = seam_x | seam_y
            grain = 0.5 + 0.5 * np.sin((plank_u * 8.0 + n * 3.2) * math.pi * 2.0)
            t = np.clip(grain * 0.45 + base_var * 0.55, 0.0, 1.0)
            col_rgb = c0[None, None, :] * (1.0 - t[..., None]) + c1[None, None, :] * t[..., None]
            col_rgb = np.where(seam[..., None], c2[None, None, :], col_rgb)
            hmap = np.where(seam, 0.05, 0.55 + 0.45 * grain)

        elif pattern == "shingle":
            # Overlapping staggered dark cedar roof shingles
            yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
            u = xx / w
            v = yy / h
            rows = 8
            cols = 10
            row_id = np.floor(v * rows).astype(np.int32)
            row_v = (v * rows) % 1.0
            col_u = ((u + (row_id % 2) * 0.5 / cols) * cols) % 1.0
            col_id = np.floor(((u + (row_id % 2) * 0.5 / cols) * cols)).astype(np.int32)
            rng = np.random.default_rng(seed + 53)
            cell_tone = rng.uniform(0.0, 1.0, size=(rows + 2, cols + 2)).astype(np.float32)
            ct = cell_tone[row_id % (rows + 2), col_id % (cols + 2)]
            grain = _fbm_2d(h, w, 6, 36, octaves=3, seed=seed)
            gap_x = (col_u < 0.045) | (col_u > 0.955)
            gap_y = (row_v < 0.08)
            overlap_shade = np.clip(row_v * 1.15, 0.35, 1.0)
            t = np.clip(ct * 0.55 + grain * 0.45, 0.0, 1.0)
            col_rgb = (c0[None, None, :] * (1.0 - t[..., None]) + c1[None, None, :] * t[..., None]) * overlap_shade[..., None]
            col_rgb = np.where((gap_x | gap_y)[..., None], c2[None, None, :], col_rgb)
            hmap = np.where(gap_x | gap_y, 0.05, 0.35 + 0.50 * row_v + 0.15 * grain)

        elif pattern == "stone":
            # Irregular mountain fieldstone masonry with recessed dark mortar
            yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
            u = xx / w
            v = yy / h
            # Staggered Voronoi-like stone centers
            rng = np.random.default_rng(seed + 71)
            nx_cells, ny_cells = 6, 8
            pts_x = []
            pts_y = []
            pts_col = []
            for cy in range(ny_cells):
                for cx in range(nx_cells):
                    ox = (cx + 0.5 * (cy % 2) + rng.uniform(0.18, 0.82)) / nx_cells
                    oy = (cy + rng.uniform(0.22, 0.78)) / ny_cells
                    pts_x.append(ox % 1.0)
                    pts_y.append(oy % 1.0)
                    pts_col.append(rng.uniform(0.0, 1.0))
            pts_x = np.array(pts_x, dtype=np.float32)
            pts_y = np.array(pts_y, dtype=np.float32)
            pts_col = np.array(pts_col, dtype=np.float32)

            d1 = np.full((h, w), 1e9, dtype=np.float32)
            d2 = np.full((h, w), 1e9, dtype=np.float32)
            stone_tone = np.zeros((h, w), dtype=np.float32)
            # Warp coords slightly for organic hand-laid edges
            wx = (_fbm_2d(h, w, 10, 10, octaves=2, seed=seed + 3) - 0.5) * 0.028
            wy = (_fbm_2d(h, w, 10, 10, octaves=2, seed=seed + 5) - 0.5) * 0.028
            uu = (u + wx) % 1.0
            vv = (v + wy) % 1.0

            for idx in range(len(pts_x)):
                dx = np.abs(uu - pts_x[idx])
                dx = np.minimum(dx, 1.0 - dx) * 0.85  # wider horizontal river stones
                dy = np.abs(vv - pts_y[idx])
                dy = np.minimum(dy, 1.0 - dy) * 1.25
                dist = np.sqrt(dx * dx + dy * dy)
                closer = dist < d1
                d2 = np.where(closer, d1, np.minimum(d2, dist))
                stone_tone = np.where(closer, pts_col[idx], stone_tone)
                d1 = np.where(closer, dist, d1)

            edge = d2 - d1
            mortar_mask = edge < 0.015
            rock_grain = _fbm_2d(h, w, 18, 18, octaves=4, seed=seed + 19)
            t = np.clip(stone_tone * 0.62 + rock_grain * 0.38, 0.0, 1.0)
            col_rgb = c0[None, None, :] * (1.0 - t[..., None]) + c1[None, None, :] * t[..., None]
            # Slight stone edge bevel shading
            bevel = np.clip((edge - 0.012) / 0.025, 0.0, 1.0)
            col_rgb = col_rgb * (0.72 + 0.28 * bevel[..., None])
            col_rgb = np.where(mortar_mask[..., None], c2[None, None, :], col_rgb)
            hmap = np.where(mortar_mask, 0.08, 0.35 + 0.45 * bevel + 0.20 * rock_grain)

        elif pattern == "plaid":
            # Cozy cabin tartan plaid wool (crimson, forest olive, warm cream, charcoal)
            yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
            u = (xx / w * 3.0) % 1.0
            v = (yy / h * 3.0) % 1.0
            # Twill weave texture
            twill = 0.5 + 0.25 * np.sin((xx + yy) * 1.15) + 0.25 * np.sin((xx - yy) * 0.9)
            fuzz = _fbm_2d(h, w, 16, 16, octaves=3, seed=seed)

            def stripe_band(coord, center, half_w):
                d = np.abs(((coord - center + 0.5) % 1.0) - 0.5)
                return np.clip(1.0 - np.maximum(0.0, d - half_w) / 0.015, 0.0, 1.0)

            # Broad dark forest green bands
            gx = stripe_band(u, 0.25, 0.16)
            gy = stripe_band(v, 0.25, 0.16)
            # Thin charcoal crossbars
            kx = stripe_band(u, 0.75, 0.045)
            ky = stripe_band(v, 0.75, 0.045)
            # Crisp warm gold-cream accent pin-stripes
            px = stripe_band(u, 0.25, 0.016) + stripe_band(u, 0.58, 0.012)
            py = stripe_band(v, 0.25, 0.016) + stripe_band(v, 0.58, 0.012)

            col_crimson = c0
            col_forest = c1
            col_cream = c2
            col_dark = np.array((0.08, 0.09, 0.08), dtype=np.float32)

            # Mix warp & weft
            col_rgb = np.broadcast_to(col_crimson, (h, w, 3)).copy()
            green_f = np.clip((gx + gy) * 0.55, 0.0, 1.0)
            col_rgb = col_rgb * (1.0 - green_f[..., None]) + col_forest[None, None, :] * green_f[..., None]
            dark_f = np.clip((kx + ky) * 0.58, 0.0, 1.0)
            col_rgb = col_rgb * (1.0 - dark_f[..., None]) + col_dark[None, None, :] * dark_f[..., None]
            cream_f = np.clip((px + py) * 0.65, 0.0, 1.0)
            col_rgb = col_rgb * (1.0 - cream_f[..., None]) + col_cream[None, None, :] * cream_f[..., None]
            col_rgb *= (0.86 + 0.16 * twill[..., None] + 0.08 * (fuzz[..., None] - 0.5))
            hmap = np.clip(twill * 0.65 + fuzz * 0.35, 0.0, 1.0)

        elif pattern == "rug":
            # Rustic geometric cabin woven tapestry rug
            yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
            u = xx / w
            v = yy / h
            weave = 0.5 + 0.35 * np.sin(xx * 1.4) * np.sin(yy * 0.9)
            fuzz = _fbm_2d(h, w, 12, 12, octaves=3, seed=seed)
            # Diamond geometric motif + border bands
            du = np.abs(((u * 4.0) % 1.0) - 0.5)
            dv = np.abs(((v * 4.0) % 1.0) - 0.5)
            diam = du + dv
            ring1 = (diam > 0.24) & (diam < 0.34)
            ring2 = (diam < 0.13)
            col_rgb = np.broadcast_to(c0, (h, w, 3)).copy()
            col_rgb = np.where(ring1[..., None], c1[None, None, :], col_rgb)
            col_rgb = np.where(ring2[..., None], c2[None, None, :], col_rgb)
            col_rgb *= (0.85 + 0.18 * weave[..., None] + 0.10 * (fuzz[..., None] - 0.5))
            hmap = np.clip(weave * 0.6 + fuzz * 0.4, 0.0, 1.0)

        elif pattern == "carbon":
            # 2x2 diagonal twill carbon-fiber weave
            yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
            cell = 8.0
            cx = np.floor(xx / cell).astype(np.int32)
            cy = np.floor(yy / cell).astype(np.int32)
            fx = (xx % cell) / cell
            fy = (yy % cell) / cell
            phase = (cx + cy) % 4
            is_warp = phase < 2
            shade = np.where(
                is_warp,
                0.35 + 0.65 * np.sin(fx * math.pi),
                0.20 + 0.55 * np.sin(fy * math.pi),
            )
            t = np.clip(shade, 0.0, 1.0)
            hmap = t

        elif pattern == "leather":
            grain = _fbm_2d(h, w, 26, 26, octaves=3, seed=seed)
            macro = _fbm_2d(h, w, 5, 5, octaves=3, seed=seed + 11)
            t = np.clip(grain * 0.45 + macro * 0.55, 0.0, 1.0)
            hmap = grain * 0.72 + macro * 0.28

        elif pattern == "linen":
            yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
            weave = 0.5 + 0.25 * np.sin(yy * 1.4) + 0.25 * np.sin(xx * 1.4)
            macro = _fbm_2d(h, w, 6, 6, octaves=3, seed=seed)
            t = np.clip(weave * 0.35 + macro * 0.65, 0.0, 1.0)
            hmap = weave * 0.65 + macro * 0.35

        elif pattern == "metal":
            brush = _fbm_2d(h, w, 4, 32, octaves=3, seed=seed)
            fine = _fbm_2d(h, w, 24, 24, octaves=2, seed=seed + 5)
            t = np.clip(brush * 0.65 + fine * 0.35, 0.0, 1.0)
            hmap = brush * 0.35 + fine * 0.15

        elif pattern == "ember":
            cracks = _fbm_2d(h, w, 12, 12, octaves=4, seed=seed)
            hot = np.power(np.clip(cracks, 0.0, 1.0), 2.2)
            t = hot
            hmap = 1.0 - hot

        elif pattern == "bone":
            stri = _fbm_2d(h, w, 4, 28, octaves=3, seed=seed)
            mottle = _fbm_2d(h, w, 8, 8, octaves=3, seed=seed + 17)
            t = np.clip(stri * 0.45 + mottle * 0.55, 0.0, 1.0)
            hmap = stri * 0.5 + mottle * 0.5

        else:
            t = _fbm_2d(h, w, 8, 8, octaves=3, seed=seed)
            hmap = t

        col_rgba = np.ones((h, w, 4), dtype=np.float32)
        if col_rgb is not None:
            col_rgba[..., :3] = np.clip(col_rgb, 0.0, 1.0)
        else:
            col_rgba[..., :3] = np.clip(
                c0[None, None, :] * (1.0 - t[..., None]) + c1[None, None, :] * t[..., None],
                0.0,
                1.0,
            )

        col_img = _make_blender_image(f"{name}_albedo", col_rgba, is_non_color=False)
        tex_col = nodes.new("ShaderNodeTexImage")
        tex_col.image = col_img
        links.new(tex_col.outputs["Color"], bsdf.inputs["Base Color"])

        if bump_strength > 0.0 and hmap is not None:
            norm_rgba = _height_to_normal_rgba(hmap, strength=bump_strength * 5.0)
            norm_img = _make_blender_image(f"{name}_normal", norm_rgba, is_non_color=True)
            tex_norm = nodes.new("ShaderNodeTexImage")
            tex_norm.image = norm_img
            norm_map = nodes.new("ShaderNodeNormalMap")
            norm_map.inputs["Strength"].default_value = min(1.0, bump_strength * 2.5)
            links.new(tex_norm.outputs["Color"], norm_map.inputs["Color"])
            links.new(norm_map.outputs["Normal"], bsdf.inputs["Normal"])

        # Re-assert scalar Roughness & Metallic (NO texture plugged into them)
        bsdf.inputs["Roughness"].default_value = float(roughness)
        bsdf.inputs["Metallic"].default_value = float(metallic)

    return mat


# ---------------------------------------------------------------------------
# BMesh Organic & Architectural Modeling Helpers
# ---------------------------------------------------------------------------

def assign_box_uvs(bm, scale=1.5):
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
    face_mat_fn=None,
    smooth=True,
):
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
            f.material_index = face_mat_fn(s, segs, i, rings[i], rmat) if face_mat_fn is not None else rmat
            f.smooth = smooth
            created_faces.append(f)

    if cap_start and len(vert_rings[0]) >= 3:
        center = bm.verts.new(rings[0]["pos"])
        r0 = vert_rings[0]
        rmat = rings[0].get("cap_mat_idx", rings[0].get("mat_idx", mat_idx))
        for s in range(segs):
            sn = (s + 1) % segs
            f = bm.faces.new((center, r0[sn], r0[s]))
            f.material_index = rmat
            f.smooth = smooth
            created_faces.append(f)

    if cap_end and len(vert_rings[-1]) >= 3:
        center = bm.verts.new(rings[-1]["pos"])
        r1 = vert_rings[-1]
        rmat = rings[-1].get("cap_mat_idx", rings[-1].get("mat_idx", mat_idx))
        for s in range(segs):
            sn = (s + 1) % segs
            f = bm.faces.new((center, r1[s], r1[sn]))
            f.material_index = rmat
            f.smooth = smooth
            created_faces.append(f)

    return vert_rings, created_faces


def add_ellipsoid(bm, center, radii, rot_euler=(0, 0, 0), segs=14, rings=8, mat_idx=0, smooth=True):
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
            f.smooth = smooth
    return verts


def add_beveled_box(bm, center, size, rot_euler=(0, 0, 0), bevel=0.0, bevel_segs=1, mat_idx=0, smooth=False):
    """Create a box in Blender coordinates with optional edge bevel."""
    res = bmesh.ops.create_cube(bm, size=1.0)
    verts = res["verts"]
    scale_m = Matrix.Diagonal((size[0], size[1], size[2], 1.0))
    for v in verts:
        v.co = scale_m @ v.co
    vset = set(verts)
    edges = [e for e in bm.edges if e.verts[0] in vset and e.verts[1] in vset]

    if bevel > 0.0:
        max_b = min(size[0], size[1], size[2]) * 0.42
        b_amt = min(bevel, max_b)
        if b_amt > 1e-5:
            bres = bmesh.ops.bevel(
                bm,
                geom=edges,
                offset=b_amt,
                offset_type='OFFSET',
                segments=bevel_segs,
                profile=0.5,
                affect='EDGES',
                clamp_overlap=True,
            )
            vset = {v for v in vset if v.is_valid}
            for v in bres["verts"]:
                if v.is_valid:
                    vset.add(v)

    rot_m = Euler(rot_euler, 'XYZ').to_matrix().to_4x4()
    trans_m = Matrix.Translation(center)
    xf = trans_m @ rot_m
    for v in vset:
        v.co = xf @ v.co

    for f in bm.faces:
        if all(v in vset for v in f.verts):
            f.material_index = mat_idx
            f.smooth = smooth
    return list(vset)


def add_box_godot(bm, x0, x1, y0, y1, z0, z1, mat_idx=0, bevel=0.0, bevel_segs=1, smooth=False):
    """Add an axis-aligned box specified in exact Godot Y-up bounds [x0..x1], [y0..y1], [z0..z1]."""
    cx = 0.5 * (x0 + x1)
    cy = 0.5 * (y0 + y1)
    cz = 0.5 * (z0 + z1)
    sx = abs(x1 - x0)
    sy = abs(y1 - y0)
    sz = abs(z1 - z0)
    # Godot (sx, sy, sz) -> Blender (sx, sz, sy)
    return add_beveled_box(
        bm,
        g2b(cx, cy, cz),
        (sx, sz, sy),
        bevel=bevel,
        bevel_segs=bevel_segs,
        mat_idx=mat_idx,
        smooth=smooth,
    )


def add_cylinder_pts(
    bm,
    p0,
    p1,
    r0,
    r1=None,
    segs=12,
    cap_start=True,
    cap_end=True,
    mat_idx=0,
    cap_mat_idx=None,
    smooth=True,
    subdivs=2,
    wobble=0.0,
    seed=0,
):
    """Create a cylinder/log between two Blender points p0 -> p1 with optional organic wobble."""
    if r1 is None:
        r1 = r0
    if cap_mat_idx is None:
        cap_mat_idx = mat_idx
    rng = random.Random(seed)
    axis = p1 - p0
    length = axis.length
    if length < 1e-6:
        return
    d = axis / length
    hint = Vector((1, 0, 0)) if abs(d.x) < 0.85 else Vector((0, 1, 0))
    rings = []
    n_steps = max(1, subdivs)
    for k in range(n_steps + 1):
        t = k / n_steps
        pos = p0.lerp(p1, t)
        if wobble > 0.0 and 0 < k < n_steps:
            # Subtle organic timber hand-hewn curve
            perp1 = (hint - d * hint.dot(d)).normalized()
            perp2 = d.cross(perp1).normalized()
            pos = pos + perp1 * rng.uniform(-wobble, wobble) + perp2 * rng.uniform(-wobble, wobble)
        r = r0 * (1.0 - t) + r1 * t
        if wobble > 0.0:
            rx = r * (1.0 + rng.uniform(-0.04, 0.04))
            ry = r * (1.0 + rng.uniform(-0.04, 0.04))
        else:
            rx = ry = r
        rings.append({
            "pos": pos,
            "rx": rx,
            "ry": ry,
            "mat_idx": mat_idx,
            "cap_mat_idx": cap_mat_idx,
            "up_hint": hint,
        })
    add_lofted_tube(bm, rings, segs=segs, cap_start=cap_start, cap_end=cap_end, smooth=smooth)


def add_log_godot(bm, p0_g, p1_g, radius, segs=12, mat_idx=0, end_mat_idx=None, wobble=0.006, seed=0, subdivs=3):
    """Create a round rustic timber log between two Godot (X, Y, Z) endpoints."""
    add_cylinder_pts(
        bm,
        g2b(*p0_g),
        g2b(*p1_g),
        r0=radius,
        r1=radius * 0.985,
        segs=segs,
        cap_start=True,
        cap_end=True,
        mat_idx=mat_idx,
        cap_mat_idx=end_mat_idx if end_mat_idx is not None else mat_idx,
        smooth=True,
        subdivs=subdivs,
        wobble=wobble,
        seed=seed,
    )


def finalize_bmesh_object(name, bm, materials, subsurf_levels=0, uv_scale=2.0, force_smooth=None):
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
    if force_smooth is not None:
        mesh.polygons.foreach_set("use_smooth", [bool(force_smooth)] * len(mesh.polygons))
    mesh.update()
    return obj


# ---------------------------------------------------------------------------
# Rigging & Export Utilities
# ---------------------------------------------------------------------------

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
    vgroups = {}
    for bname in bone_names:
        vgroups[bname] = mesh_obj.vertex_groups.new(name=bname)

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
    print(f"\n[EXPORTED] {filepath} ({fsize/1024:.1f} KB)")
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
# 1. TRADITIONAL YEW / ASH WAR LONGBOW (assets/models/hunter/longbow.glb)
# ===========================================================================

def build_longbow():
    reset_scene()

    # Materials: golden sapwood back + rich reddish-amber heartwood belly, suede grip, bone inlay, buffalo horn nocks
    m_sapwood = make_pbr_material(
        "YewSapwood", (0.76, 0.60, 0.34), roughness=0.38, pattern="wood",
        color_alt=(0.60, 0.44, 0.22), bump_strength=0.09, coat_weight=0.35, seed=101
    )
    m_heartwood = make_pbr_material(
        "YewHeartwood", (0.48, 0.22, 0.08), roughness=0.36, pattern="wood",
        color_alt=(0.30, 0.12, 0.04), bump_strength=0.10, coat_weight=0.38, seed=102
    )
    m_suede = make_pbr_material(
        "LongbowSuedeGrip", (0.28, 0.16, 0.08), roughness=0.78, pattern="leather",
        color_alt=(0.18, 0.10, 0.05), bump_strength=0.28, seed=103
    )
    m_stitch = make_pbr_material(
        "GripStitchCord", (0.62, 0.50, 0.34), roughness=0.82, pattern="linen",
        color_alt=(0.48, 0.38, 0.24), bump_strength=0.15, seed=104
    )
    m_bone = make_pbr_material(
        "CarvedBoneInlay", (0.87, 0.82, 0.71), roughness=0.32, pattern="bone",
        color_alt=(0.74, 0.67, 0.54), bump_strength=0.06, coat_weight=0.40, seed=105
    )
    m_horn = make_pbr_material(
        "BuffaloHornNock", (0.08, 0.07, 0.06), roughness=0.24, pattern="bone",
        color_alt=(0.16, 0.14, 0.11), bump_strength=0.05, coat_weight=0.65, seed=106
    )

    mats = [m_sapwood, m_heartwood, m_suede, m_stitch, m_bone, m_horn]
    M_SAP, M_HEART, M_SUEDE, M_STITCH, M_BONE, M_HORN = range(6)

    # Classic D-arc English war longbow centerline: Z in [-0.86, +0.86]
    # Back of bow faces +Y (Godot -Z), belly faces -Y (Godot +Z)
    def lb_y(z):
        t = abs(z) / 0.86
        # Smooth continuous traditional longbow curve (zero reflex hook)
        return -0.118 * (t ** 2.08)

    # EXACT 7-bone BowRig (matches recurve_bow.glb)
    bone_specs = [
        ("Grip", None, Vector((0, 0, 0)), Vector((0, 0, 0.16)), 0.0),
        ("LimbUpper1", "Grip", Vector((0, lb_y(0.16), 0.16)), Vector((0, lb_y(0.48), 0.48)), 0.0),
        ("LimbUpper2", "LimbUpper1", Vector((0, lb_y(0.48), 0.48)), Vector((0, lb_y(0.805), 0.805)), 0.0),
        ("UpperTip", "LimbUpper2", Vector((0, lb_y(0.805), 0.805)), Vector((0, lb_y(0.86), 0.86)), 0.0),
        ("LimbLower1", "Grip", Vector((0, lb_y(-0.16), -0.16)), Vector((0, lb_y(-0.48), -0.48)), 0.0),
        ("LimbLower2", "LimbLower1", Vector((0, lb_y(-0.48), -0.48)), Vector((0, lb_y(-0.805), -0.805)), 0.0),
        ("LowerTip", "LimbLower2", Vector((0, lb_y(-0.805), -0.805)), Vector((0, lb_y(-0.86), -0.86)), 0.0),
    ]
    arm_obj = create_armature("BowRig", bone_specs)

    bm = bmesh.new()

    # Sample Z carefully from -0.860 to +0.860
    z_samples = [
        -0.860, -0.846, -0.834, -0.822, -0.805, -0.76, -0.70, -0.62, -0.53,
        -0.44, -0.35, -0.26, -0.18, -0.11, -0.075, -0.04, 0.0, 0.04, 0.075,
        0.11, 0.18, 0.26, 0.35, 0.44, 0.53, 0.62, 0.70, 0.76, 0.805, 0.822,
        0.834, 0.846, 0.860,
    ]
    rings = []
    for z in z_samples:
        az = abs(z)
        y = lb_y(z)
        if az >= 0.805:
            # Sculpted buffalo horn nock cone with string groove pinch at az=0.834
            t = (az - 0.805) / 0.055
            rx = 0.0096 * (1.0 - 0.55 * t)
            ry = 0.0092 * (1.0 - 0.52 * t)
            if abs(az - 0.834) < 0.003:
                rx *= 0.80
                ry *= 0.84
            mat = M_HORN
        elif az <= 0.075:
            # Suede-wrapped handle
            rx = 0.0172
            ry = 0.0195
            mat = M_SUEDE
        else:
            # Smooth continuous D-section yew stave taper from grip to horn nock
            t = (az - 0.075) / (0.805 - 0.075)
            rx = 0.0170 * (1.0 - 0.46 * (t ** 0.92))
            ry = 0.0185 * (1.0 - 0.52 * (t ** 0.88))
            mat = M_HEART

        rings.append({
            "pos": Vector((0.0, y, z)),
            "rx": rx,
            "ry": ry,
            "mat_idx": mat,
            "up_hint": Vector((1, 0, 0)),
        })

    def d_section_profile(theta, cx, cy, i, ring):
        """
        Authentic English warbow D-section:
        In add_lofted_tube, tangent t is along +Z, right is +X, fwd = t x right = +Y!
        So sin(theta) > 0 is the +Y back (flatter crowned sapwood back),
        and sin(theta) < 0 is the -Y belly (deeply rounded heartwood belly)!
        """
        az = abs(ring["pos"].z)
        if 0.075 < az < 0.805:
            st = math.sin(theta)
            ct = math.cos(theta)
            if st > 0.0:
                # Gently crowned flat back (+Y sapwood)
                cy = (st ** 0.72) * ring["ry"] * 0.62
                cx = math.copysign(abs(ct) ** 0.86, ct) * ring["rx"] * 1.04
            else:
                # Deep rounded D-belly (-Y heartwood)
                cy = st * ring["ry"] * 1.24
                cx = ct * ring["rx"] * 0.98
        return cx, cy

    def yew_face_mat(s, segs, i, ring, default_mat):
        """Split working limbs into golden sapwood back (+Y) and reddish-amber heartwood belly (-Y)."""
        az = abs(ring["pos"].z)
        if 0.075 < az < 0.805:
            theta_mid = (2.0 * math.pi * (s + 0.5)) / segs
            # Sapwood forms the outer ~34% of stave thickness on the +Y back
            if math.sin(theta_mid) > 0.18:
                return M_SAP
            return M_HEART
        return default_mat

    add_lofted_tube(
        bm, rings, segs=18, cap_start=True, cap_end=True,
        profile_fn=d_section_profile, face_mat_fn=yew_face_mat, smooth=True
    )

    # Raised suede leather grip wrap ribs & top/bottom binding collars
    for gz in np.linspace(-0.068, 0.068, 9):
        add_lofted_tube(
            bm,
            [
                {"pos": Vector((0, lb_y(gz), gz - 0.0045)), "rx": 0.0182, "ry": 0.0205, "mat_idx": M_SUEDE},
                {"pos": Vector((0, lb_y(gz), gz + 0.0045)), "rx": 0.0182, "ry": 0.0205, "mat_idx": M_SUEDE},
            ],
            segs=16, cap_start=False, cap_end=False
        )
    # Trim collars at top and bottom of leather grip
    for cz in (-0.075, 0.075):
        add_lofted_tube(
            bm,
            [
                {"pos": Vector((0, lb_y(cz), cz - 0.005)), "rx": 0.0190, "ry": 0.0212, "mat_idx": M_STITCH},
                {"pos": Vector((0, lb_y(cz), cz + 0.005)), "rx": 0.0190, "ry": 0.0212, "mat_idx": M_STITCH},
            ],
            segs=16, cap_start=True, cap_end=True
        )
    # Cross-stitched cord seam down the grip belly (-Y)
    for sz in np.linspace(-0.062, 0.062, 10):
        add_ellipsoid(
            bm,
            Vector((0.0, lb_y(sz) - 0.0205, sz)),
            (0.0048, 0.0022, 0.0022),
            mat_idx=M_STITCH, segs=8, rings=5
        )

    # Carved ivory bone arrow pass inlay flush on left (-X) side just above grip (NO modern sight pin!)
    add_ellipsoid(
        bm,
        Vector((-0.0168, lb_y(0.098) + 0.001, 0.098)),
        (0.0032, 0.0085, 0.0185),
        mat_idx=M_BONE, segs=12, rings=8
    )

    # Sculpted buffalo horn nock collar rings & angled nock shoulder notches at both tips
    for sign in (-1.0, 1.0):
        z_collar = sign * 0.806
        add_lofted_tube(
            bm,
            [
                {"pos": Vector((0, lb_y(z_collar - sign * 0.005), z_collar - sign * 0.005)), "rx": 0.0108, "ry": 0.0106, "mat_idx": M_HORN},
                {"pos": Vector((0, lb_y(z_collar + sign * 0.005), z_collar + sign * 0.005)), "rx": 0.0102, "ry": 0.0100, "mat_idx": M_HORN},
            ],
            segs=14, cap_start=True, cap_end=True
        )
        # Decorative carved horn tip finial
        z_tip = sign * 0.858
        add_ellipsoid(
            bm,
            Vector((0, lb_y(z_tip), z_tip)),
            (0.0048, 0.0052, 0.0042),
            mat_idx=M_HORN, segs=10, rings=6
        )

    bow_obj = finalize_bmesh_object("LongbowMesh", bm, mats, subsurf_levels=1, uv_scale=4.0, force_smooth=True)

    # Smooth D-arc bending weights across the 7 BowRig bones
    def longbow_weight_fn(co):
        z = co.z
        az = abs(z)
        if az <= 0.12:
            return {"Grip": 1.0}
        is_up = z > 0.0
        b1 = "LimbUpper1" if is_up else "LimbLower1"
        b2 = "LimbUpper2" if is_up else "LimbLower2"
        bt = "UpperTip" if is_up else "LowerTip"

        if az < 0.24:
            t = (az - 0.12) / 0.12
            s = t * t * (3.0 - 2.0 * t)
            return {"Grip": 1.0 - s, b1: s}
        elif az < 0.42:
            return {b1: 1.0}
        elif az < 0.56:
            t = (az - 0.42) / 0.14
            s = t * t * (3.0 - 2.0 * t)
            return {b1: 1.0 - s, b2: s}
        elif az < 0.76:
            return {b2: 1.0}
        elif az < 0.815:
            t = (az - 0.76) / 0.055
            s = t * t * (3.0 - 2.0 * t)
            return {b2: 1.0 - s, bt: s}
        else:
            return {bt: 1.0}

    attach_mesh_to_armature(bow_obj, arm_obj, longbow_weight_fn)
    export_glb_and_report(os.path.join(HUNTER_OUT_DIR, "longbow.glb"), arm_obj=arm_obj)


# ===========================================================================
# 2. MODERN APEX HUNTING COMPOUND BOW (assets/models/hunter/compound_bow.glb)
# ===========================================================================

def build_compound_bow():
    reset_scene()

    m_olive = make_pbr_material(
        "CompoundRiserOlive", (0.20, 0.24, 0.16), roughness=0.44, metallic=0.62,
        pattern="metal", color_alt=(0.14, 0.17, 0.11), bump_strength=0.06, seed=201
    )
    m_graphite = make_pbr_material(
        "CompoundGraphite", (0.11, 0.12, 0.13), roughness=0.38, metallic=0.72,
        pattern="metal", color_alt=(0.07, 0.08, 0.09), bump_strength=0.05, seed=202
    )
    m_carbon = make_pbr_material(
        "CompoundCarbonLimb", (0.10, 0.105, 0.11), roughness=0.34, metallic=0.18,
        pattern="carbon", color_alt=(0.04, 0.045, 0.05), bump_strength=0.12, coat_weight=0.45, seed=203
    )
    m_rubber = make_pbr_material(
        "CompoundRubberGrip", (0.065, 0.068, 0.070), roughness=0.86, metallic=0.0,
        pattern="leather", color_alt=(0.04, 0.04, 0.04), bump_strength=0.22, seed=204
    )
    m_cam_bronze = make_pbr_material(
        "CamBronzeAccent", (0.52, 0.38, 0.19), roughness=0.30, metallic=0.88,
        pattern="metal", color_alt=(0.38, 0.26, 0.12), bump_strength=0.05, seed=205
    )
    m_steel = make_pbr_material(
        "AxleSteel", (0.64, 0.66, 0.70), roughness=0.24, metallic=0.94,
        pattern="metal", color_alt=(0.48, 0.50, 0.54), bump_strength=0.04, seed=206
    )
    m_pin_green = make_pbr_material(
        "SightPinGreen", (0.16, 1.0, 0.30), roughness=0.15,
        emission_color=(0.15, 1.0, 0.28), emission_strength=4.5
    )
    m_pin_amber = make_pbr_material(
        "SightPinAmber", (1.0, 0.68, 0.10), roughness=0.15,
        emission_color=(1.0, 0.65, 0.08), emission_strength=4.5
    )
    m_pin_red = make_pbr_material(
        "SightPinRed", (1.0, 0.16, 0.12), roughness=0.15,
        emission_color=(1.0, 0.14, 0.10), emission_strength=4.5
    )

    mats = [
        m_olive, m_graphite, m_carbon, m_rubber, m_cam_bronze,
        m_steel, m_pin_green, m_pin_amber, m_pin_red
    ]
    M_OLIVE, M_GRAPH, M_CARBON, M_RUBBER, M_BRONZE, M_STEEL, M_GREEN, M_AMBER, M_RED = range(9)

    # Compact ~1.08m hunting compound bow: Z in [-0.540, +0.540]
    # Riser: Z in [-0.34, +0.34]
    # Split limbs: Z in [±0.34 .. ±0.485], sweeping from Y=+0.052 to Y=-0.112
    # Dual eccentric cams centered at (0, -0.112, ±0.485), extending to Z = ±0.540
    bone_specs = [
        ("Grip", None, Vector((0, 0, 0)), Vector((0, 0, 0.14)), 0.0),
        ("LimbUpper1", "Grip", Vector((0, 0.052, 0.34)), Vector((0, -0.025, 0.425)), 0.0),
        ("LimbUpper2", "LimbUpper1", Vector((0, -0.025, 0.425)), Vector((0, -0.112, 0.485)), 0.0),
        ("UpperTip", "LimbUpper2", Vector((0, -0.112, 0.485)), Vector((0, -0.120, 0.540)), 0.0),
        ("LimbLower1", "Grip", Vector((0, 0.052, -0.34)), Vector((0, -0.025, -0.425)), 0.0),
        ("LimbLower2", "LimbLower1", Vector((0, -0.025, -0.425)), Vector((0, -0.112, -0.485)), 0.0),
        ("LowerTip", "LimbLower2", Vector((0, -0.112, -0.485)), Vector((0, -0.120, -0.540)), 0.0),
    ]
    arm_obj = create_armature("BowRig", bone_specs)

    bm = bmesh.new()

    def add_strut(p0, p1, wx, wy, mat_idx=M_OLIVE, bevel=0.0025):
        """Machined rectangular CNC aluminum riser bar between p0 and p1."""
        d = p1 - p0
        length = d.length
        if length < 1e-5:
            return
        mid = 0.5 * (p0 + p1)
        # Align local Z with d
        rot_q = Vector((0, 0, 1)).rotation_difference(d.normalized())
        add_beveled_box(
            bm, mid, (wx, wy, length),
            rot_euler=rot_q.to_euler('XYZ'),
            bevel=bevel, bevel_segs=1, mat_idx=mat_idx, smooth=False
        )

    # 1. Ergonomic Rubberized Pistol Grip centered at (0, 0, 0)
    grip_rings = [
        {"pos": Vector((0, 0.008, -0.072)), "rx": 0.015, "ry": 0.022, "mat_idx": M_OLIVE},
        {"pos": Vector((0, -0.002, -0.052)), "rx": 0.0145, "ry": 0.020, "mat_idx": M_RUBBER},
        {"pos": Vector((0, -0.007, -0.020)), "rx": 0.0140, "ry": 0.0185, "mat_idx": M_RUBBER},
        {"pos": Vector((0, -0.008, 0.005)), "rx": 0.0135, "ry": 0.0180, "mat_idx": M_RUBBER},
        {"pos": Vector((0, -0.002, 0.038)), "rx": 0.0142, "ry": 0.0195, "mat_idx": M_RUBBER},
        {"pos": Vector((0, 0.008, 0.062)), "rx": 0.0155, "ry": 0.022, "mat_idx": M_OLIVE},
    ]
    add_lofted_tube(bm, grip_rings, segs=14, cap_start=True, cap_end=True, smooth=True)
    # Side rubber grip inlay panels
    for sx in (-1.0, 1.0):
        add_ellipsoid(bm, Vector((sx * 0.0145, -0.003, -0.005)), (0.0032, 0.012, 0.044), mat_idx=M_RUBBER, segs=10, rings=6)

    # 2. CNC-Machined Cutout Truss Riser (Upper & Lower halves with open cutouts!)
    # Sight window offset (+X = 0.013) from z=0.055 to z=0.205 so arrow passes cleanly at X=0!
    front_rail_pts = [
        Vector((0.0,    0.058, -0.335)),
        Vector((0.0,    0.048, -0.235)),
        Vector((0.0,    0.036, -0.140)),
        Vector((0.0,    0.022, -0.068)),
        Vector((0.012,  0.026,  0.060)),
        Vector((0.014,  0.038,  0.145)),
        Vector((0.010,  0.044,  0.220)),
        Vector((0.0,    0.058,  0.335)),
    ]
    rear_rail_pts = [
        Vector((0.0,    0.018, -0.325)),
        Vector((0.0,    0.012, -0.235)),
        Vector((0.0,    0.004, -0.140)),
        Vector((0.0,   -0.005, -0.068)),
        Vector((0.012, -0.004,  0.060)),
        Vector((0.014,  0.004,  0.145)),
        Vector((0.010,  0.010,  0.220)),
        Vector((0.0,    0.018,  0.325)),
    ]
    # Build lower truss (indices 0..3) and upper truss (indices 4..7)
    for idx_range in ((0, 1, 2), (4, 5, 6)):
        for i in idx_range:
            add_strut(front_rail_pts[i], front_rail_pts[i + 1], 0.022, 0.013, mat_idx=M_OLIVE)
            add_strut(rear_rail_pts[i], rear_rail_pts[i + 1], 0.018, 0.011, mat_idx=M_GRAPH)
            # Diagonal CNC truss cross-braces creating triangular cutouts!
            add_strut(front_rail_pts[i], rear_rail_pts[i + 1], 0.015, 0.009, mat_idx=M_OLIVE)
            add_strut(front_rail_pts[i], rear_rail_pts[i], 0.020, 0.010, mat_idx=M_GRAPH)
    # Close ends at limb pockets and grip transitions
    for idx in (0, 3, 4, 7):
        add_strut(front_rail_pts[idx], rear_rail_pts[idx], 0.024, 0.014, mat_idx=M_OLIVE)
    # Connect grip top to sight window base cleanly
    add_strut(Vector((0.0, 0.012, 0.055)), Vector((0.012, 0.014, 0.065)), 0.024, 0.024, mat_idx=M_OLIVE)

    # 3. Limb Pockets & Bronze Tension Bolts at Z = ±0.34
    for sign in (-1.0, 1.0):
        pz = sign * 0.342
        add_beveled_box(bm, Vector((0.0, 0.044, pz)), (0.046, 0.048, 0.036), bevel=0.004, mat_idx=M_GRAPH)
        # Bronze limb tension bolt head on +Y front face
        add_cylinder_pts(
            bm,
            Vector((0.0, 0.056, pz)),
            Vector((0.0, 0.074, pz)),
            r0=0.0085, r1=0.0085, segs=12, mat_idx=M_BRONZE, smooth=True, subdivs=1
        )

    # 4. Split Carbon-Fiber Limbs (twin parallel left/right blades sweeping back toward -Y!)
    for sign in (-1.0, 1.0):
        for sx in (-0.0155, 0.0155):
            limb_pts = [
                Vector((sx,  0.048, sign * 0.345)),
                Vector((sx,  0.018, sign * 0.382)),
                Vector((sx, -0.024, sign * 0.422)),
                Vector((sx, -0.070, sign * 0.458)),
                Vector((sx, -0.112, sign * 0.485)),
            ]
            lrings = []
            for k, lp in enumerate(limb_pts):
                t = k / (len(limb_pts) - 1)
                lrings.append({
                    "pos": lp,
                    "rx": 0.0072 * (1.0 - 0.15 * t),   # blade width along X
                    "ry": 0.0046 * (1.0 - 0.18 * t),   # blade thickness
                    "mat_idx": M_CARBON,
                    "up_hint": Vector((1, 0, 0)),
                })

            def flat_limb_prof(theta, cx, cy, idx_r, ring):
                ct, st = math.cos(theta), math.sin(theta)
                return (
                    math.copysign(abs(ct) ** 0.55, ct) * ring["rx"],
                    math.copysign(abs(st) ** 0.55, st) * ring["ry"],
                )

            add_lofted_tube(bm, lrings, segs=12, cap_start=True, cap_end=True, profile_fn=flat_limb_prof, smooth=True)

        # Rubber limb vibration dampener nestled between split limbs
        add_ellipsoid(
            bm, Vector((0.0, -0.020, sign * 0.420)),
            (0.011, 0.013, 0.013), mat_idx=M_RUBBER, segs=12, rings=8
        )
        add_ellipsoid(
            bm, Vector((0.0, -0.020, sign * 0.420)),
            (0.013, 0.006, 0.006), mat_idx=M_OLIVE, segs=10, rings=6
        )

    # 5. Dual Eccentric Cam Wheels at Upper & Lower Tips (Z = ±0.485, Y = -0.112)
    # Extending vertically up to Z = ±0.540!
    for sign in (-1.0, 1.0):
        axle = Vector((0.0, -0.112, sign * 0.485))
        # Stainless axle pin bridging split limb tips
        add_cylinder_pts(
            bm,
            axle + Vector((-0.024, 0, 0)),
            axle + Vector((0.024, 0, 0)),
            r0=0.0042, r1=0.0042, segs=12, mat_idx=M_STEEL, smooth=True, subdivs=1
        )
        # Axle bronze bearing caps
        for sx in (-0.024, 0.024):
            add_ellipsoid(bm, axle + Vector((sx, 0, 0)), (0.003, 0.0065, 0.0065), mat_idx=M_BRONZE, segs=10, rings=6)

        # Eccentric cam wheel center offset slightly toward tip (+Z/-Z) and rear (-Y)
        cam_c = axle + Vector((0.0, -0.008, sign * 0.008))
        # Outer rim torus-like grooved wheel (elliptical eccentric cam, max Z reaches ±0.540!)
        ry_cam = 0.036
        rz_cam = 0.044
        n_seg = 24
        rim_pts = []
        for k in range(n_seg + 1):
            ang = (2.0 * math.pi * k) / n_seg
            # Eccentric cam lobe shape
            lobe = 1.0 + 0.10 * math.sin(ang * 2.0 + sign * 0.5)
            py = math.cos(ang) * ry_cam * lobe
            pz = math.sin(ang) * rz_cam * lobe
            # Clamp vertical extent strictly to <= 0.538
            world_z = cam_c.z + pz
            if abs(world_z) > 0.537:
                pz = math.copysign(0.537, world_z) - cam_c.z
            rim_pts.append({
                "pos": cam_c + Vector((0.0, py, pz)),
                "rx": 0.0055,
                "ry": 0.0048,
                "mat_idx": M_GRAPH,
                "up_hint": Vector((1, 0, 0)),
            })
        add_lofted_tube(bm, rim_pts, segs=8, cap_start=False, cap_end=False, smooth=True)

        # 5 machined cam spokes + inner draw-stop bronze module hub
        add_cylinder_pts(
            bm,
            axle + Vector((-0.006, 0, 0)),
            axle + Vector((0.006, 0, 0)),
            r0=0.015, r1=0.015, segs=14, mat_idx=M_BRONZE, smooth=True, subdivs=1
        )
        for sp in range(5):
            ang = (2.0 * math.pi * sp) / 5.0 + 0.3
            p_rim = cam_c + Vector((0.0, math.cos(ang) * ry_cam * 0.92, math.sin(ang) * rz_cam * 0.90))
            add_strut(axle, p_rim, 0.0065, 0.0065, mat_idx=M_GRAPH, bevel=0.001)
        # Eccentric inner power module crescent
        add_ellipsoid(
            bm, axle + Vector((0.005, -0.012, -sign * 0.006)),
            (0.0035, 0.017, 0.020), mat_idx=M_OLIVE, segs=12, rings=6
        )

    # 6. Front Carbon Vibration Stabilizer Rod (+Y) below grip (Z = -0.095)
    stab_z = -0.095
    # Quick-disconnect olive mount collar
    add_cylinder_pts(
        bm, Vector((0, 0.022, stab_z)), Vector((0, 0.056, stab_z)),
        r0=0.0125, r1=0.011, segs=14, mat_idx=M_OLIVE, subdivs=1
    )
    # Carbon stabilizer tube
    add_cylinder_pts(
        bm, Vector((0, 0.054, stab_z)), Vector((0, 0.215, stab_z)),
        r0=0.0092, r1=0.0085, segs=16, mat_idx=M_CARBON, subdivs=2
    )
    # Fluted rubber vibration damper + steel end weight
    add_cylinder_pts(
        bm, Vector((0, 0.213, stab_z)), Vector((0, 0.248, stab_z)),
        r0=0.016, r1=0.016, segs=16, mat_idx=M_RUBBER, subdivs=2
    )
    for dy in (0.222, 0.232, 0.242):
        add_ellipsoid(bm, Vector((0, dy, stab_z)), (0.0185, 0.0035, 0.0185), mat_idx=M_RUBBER, segs=14, rings=6)
    add_cylinder_pts(
        bm, Vector((0, 0.247, stab_z)), Vector((0, 0.268, stab_z)),
        r0=0.0155, r1=0.0140, segs=16, mat_idx=M_GRAPH, subdivs=1
    )
    add_cylinder_pts(
        bm, Vector((0, 0.254, stab_z)), Vector((0, 0.260, stab_z)),
        r0=0.0162, r1=0.0162, segs=16, mat_idx=M_BRONZE, subdivs=1
    )

    # 7. Cable Guard Rod extending rearward (-Y) on right side (+X)
    cg_x, cg_z = 0.024, -0.032
    add_beveled_box(bm, Vector((0.012, 0.006, cg_z)), (0.024, 0.014, 0.016), bevel=0.002, mat_idx=M_GRAPH)
    add_cylinder_pts(
        bm, Vector((cg_x, 0.005, cg_z)), Vector((cg_x, -0.142, cg_z)),
        r0=0.0042, r1=0.0040, segs=10, mat_idx=M_CARBON, subdivs=1
    )
    # Cable slide polymer roller block
    add_beveled_box(bm, Vector((cg_x - 0.004, -0.118, cg_z)), (0.016, 0.020, 0.016), bevel=0.003, mat_idx=M_RUBBER)

    # 8. Whisker / Drop-Away Arrow Rest at Z = +0.068, X = -0.006
    add_strut(Vector((0.010, 0.018, 0.068)), Vector((-0.006, 0.012, 0.068)), 0.008, 0.008, mat_idx=M_GRAPH)
    rest_c = Vector((-0.008, 0.012, 0.082))
    rest_pts = []
    for k in range(13):
        ang = (2.0 * math.pi * k) / 12
        rest_pts.append({
            "pos": rest_c + Vector((math.cos(ang) * 0.010, 0.0, math.sin(ang) * 0.010)),
            "rx": 0.0020, "ry": 0.0024, "mat_idx": M_RUBBER,
        })
    add_lofted_tube(bm, rest_pts, segs=6, cap_start=False, cap_end=False)

    # 9. Hooded Circular Multi-Pin Fiber-Optic Sight Housing (Green / Amber / Red)
    # Dovetail extension mount from riser (+X=0.014, Y=0.036, Z=0.112) forward & left
    add_beveled_box(bm, Vector((0.002, 0.056, 0.112)), (0.014, 0.056, 0.018), bevel=0.002, mat_idx=M_GRAPH)
    add_beveled_box(bm, Vector((-0.012, 0.082, 0.112)), (0.022, 0.016, 0.024), bevel=0.002, mat_idx=M_OLIVE)
    # Micro-adjust elevation/windage brass knobs
    add_cylinder_pts(bm, Vector((-0.012, 0.082, 0.124)), Vector((-0.012, 0.082, 0.134)), r0=0.005, segs=10, mat_idx=M_BRONZE, subdivs=1)

    sight_c = Vector((-0.026, 0.090, 0.112))
    hood_r = 0.0225
    hood_d = 0.024
    # Circular cylindrical sight hood (open front +Y and rear -Y so archer looks through it!)
    hood_segs = 22
    outer_r = hood_r + 0.0032
    inner_r = hood_r
    for side_y0, side_y1 in ((sight_c.y - hood_d * 0.5, sight_c.y + hood_d * 0.5),):
        v_of, v_ob, v_if, v_ib = [], [], [], []
        for k in range(hood_segs):
            ang = (2.0 * math.pi * k) / hood_segs
            ca, sa = math.cos(ang), math.sin(ang)
            v_ob.append(bm.verts.new(Vector((sight_c.x + ca * outer_r, side_y0, sight_c.z + sa * outer_r))))
            v_of.append(bm.verts.new(Vector((sight_c.x + ca * outer_r, side_y1, sight_c.z + sa * outer_r))))
            v_ib.append(bm.verts.new(Vector((sight_c.x + ca * inner_r, side_y0, sight_c.z + sa * inner_r))))
            v_if.append(bm.verts.new(Vector((sight_c.x + ca * inner_r, side_y1, sight_c.z + sa * inner_r))))
        for k in range(hood_segs):
            kn = (k + 1) % hood_segs
            for fverts, fmat in (
                ((v_ob[k], v_ob[kn], v_of[kn], v_of[k]), M_GRAPH),
                ((v_ib[kn], v_ib[k], v_if[k], v_if[kn]), M_GRAPH),
                ((v_of[k], v_of[kn], v_if[kn], v_if[k]), M_GRAPH),
                ((v_ib[k], v_ib[kn], v_ob[kn], v_ob[k]), M_GREEN),  # Hi-vis green peep alignment ring facing archer (-Y)!
            ):
                f = bm.faces.new(fverts)
                f.material_index = fmat
                f.smooth = True

    # 3 Glowing Micro-Pins inside sight hood (Green top, Amber mid, Red bottom)
    for dz, pmat in ((0.0075, M_GREEN), (0.000, M_AMBER), (-0.0075, M_RED)):
        pin_pos = sight_c + Vector((0.0, 0.0, dz))
        # Horizontal matte black pin stem from right inner wall of hood to center
        add_cylinder_pts(
            bm,
            pin_pos + Vector((inner_r - 0.001, 0.0, 0.0)),
            pin_pos,
            r0=0.0010, r1=0.0009, segs=6, mat_idx=M_GRAPH, subdivs=1
        )
        # Bright glowing fiber-optic micro-bead
        add_ellipsoid(bm, pin_pos, (0.0022, 0.0024, 0.0022), mat_idx=pmat, segs=10, rings=6)

    # Small glowing bubble level vial at bottom of sight hood
    add_cylinder_pts(
        bm,
        sight_c + Vector((-0.007, -0.006, -hood_r + 0.004)),
        sight_c + Vector((0.007, -0.006, -hood_r + 0.004)),
        r0=0.0022, r1=0.0022, segs=8, mat_idx=M_GREEN, subdivs=1
    )

    bow_obj = finalize_bmesh_object("CompoundBowMesh", bm, mats, subsurf_levels=0, uv_scale=4.5)

    # Weighting:
    # - Riser, grip, stabilizer, cable guard, sight -> 100% Grip
    # - Split limbs -> smooth blend Grip -> LimbUpper1/Lower1 -> LimbUpper2/Lower2 -> UpperTip/LowerTip
    # - Dual eccentric cam wheels (|z| >= 0.45 and y <= -0.068) -> 100% UpperTip / LowerTip (rigid cams!)
    def compound_weight_fn(co):
        z = co.z
        az = abs(z)
        if az <= 0.345:
            return {"Grip": 1.0}
        is_up = z > 0.0
        b1 = "LimbUpper1" if is_up else "LimbLower1"
        b2 = "LimbUpper2" if is_up else "LimbLower2"
        bt = "UpperTip" if is_up else "LowerTip"

        # Entire cam wheel assembly rigidly weighted to UpperTip / LowerTip so cams never shear
        cam_center = Vector((0.0, -0.118, 0.492 if is_up else -0.492))
        if (co - cam_center).length < 0.062 or az >= 0.482:
            return {bt: 1.0}

        if az < 0.380:
            t = (az - 0.345) / 0.035
            s = t * t * (3.0 - 2.0 * t)
            return {"Grip": 1.0 - s, b1: s}
        elif az < 0.425:
            return {b1: 1.0}
        elif az < 0.460:
            t = (az - 0.425) / 0.035
            s = t * t * (3.0 - 2.0 * t)
            return {b1: 1.0 - s, b2: s}
        else:
            t = min(1.0, (az - 0.460) / 0.022)
            s = t * t * (3.0 - 2.0 * t)
            return {b2: 1.0 - s, bt: s}

    attach_mesh_to_armature(bow_obj, arm_obj, compound_weight_fn)
    export_glb_and_report(os.path.join(HUNTER_OUT_DIR, "compound_bow.glb"), arm_obj=arm_obj)


# ===========================================================================
# 3. ENTERABLE RUSTIC TIMBER HUNTING LODGE (assets/models/lodge/hunting_lodge.glb)
# ===========================================================================

def build_hunting_lodge():
    reset_scene()

    # Materials (all scalar Roughness & Metallic, zero roughness-texture chrome risk!)
    m_stone = make_pbr_material(
        "LodgeFieldstone", (0.36, 0.34, 0.31), roughness=0.88, pattern="stone",
        color_alt=(0.24, 0.23, 0.21), color_accent=(0.14, 0.13, 0.12), bump_strength=0.34, seed=301, tex_size=512
    )
    m_soot = make_pbr_material(
        "FireboxSootStone", (0.09, 0.085, 0.08), roughness=0.95, pattern="stone",
        color_alt=(0.05, 0.05, 0.048), color_accent=(0.03, 0.03, 0.03), bump_strength=0.28, seed=302
    )
    m_log = make_pbr_material(
        "PineWallLog", (0.42, 0.26, 0.14), roughness=0.72, pattern="wood_horiz",
        color_alt=(0.28, 0.16, 0.08), bump_strength=0.24, seed=303, tex_size=512
    )
    m_log_end = make_pbr_material(
        "PineLogCutEnd", (0.64, 0.47, 0.28), roughness=0.78, pattern="wood",
        color_alt=(0.48, 0.33, 0.18), bump_strength=0.18, seed=304
    )
    m_chink = make_pbr_material(
        "LogChinking", (0.58, 0.54, 0.46), roughness=0.92, pattern="linen",
        color_alt=(0.46, 0.42, 0.35), bump_strength=0.16, seed=305
    )
    m_floor = make_pbr_material(
        "WidePlankPineFloor", (0.48, 0.32, 0.17), roughness=0.58, pattern="planks",
        color_alt=(0.35, 0.22, 0.11), color_accent=(0.14, 0.08, 0.04), bump_strength=0.16, seed=306, tex_size=512
    )
    m_deck = make_pbr_material(
        "WeatheredPorchDeck", (0.36, 0.25, 0.16), roughness=0.80, pattern="planks",
        color_alt=(0.26, 0.18, 0.11), color_accent=(0.11, 0.08, 0.05), bump_strength=0.20, seed=307, tex_size=512
    )
    m_trim = make_pbr_material(
        "DarkTimberTrim", (0.24, 0.14, 0.075), roughness=0.62, pattern="wood",
        color_alt=(0.15, 0.085, 0.045), bump_strength=0.16, seed=308
    )
    m_shingle = make_pbr_material(
        "DarkCedarShingle", (0.16, 0.13, 0.11), roughness=0.84, pattern="shingle",
        color_alt=(0.11, 0.09, 0.075), color_accent=(0.05, 0.04, 0.035), bump_strength=0.30, seed=309, tex_size=512
    )
    m_ceiling = make_pbr_material(
        "WarmCeilingPlanks", (0.52, 0.36, 0.20), roughness=0.68, pattern="planks",
        color_alt=(0.40, 0.26, 0.13), color_accent=(0.20, 0.12, 0.06), bump_strength=0.14, seed=310
    )
    m_iron = make_pbr_material(
        "WroughtIron", (0.10, 0.10, 0.11), roughness=0.46, metallic=0.86,
        pattern="metal", color_alt=(0.06, 0.06, 0.07), bump_strength=0.14, seed=311
    )
    m_lantern_glow = make_pbr_material(
        "LanternAmberGlow", (1.0, 0.78, 0.38), roughness=0.18,
        emission_color=(1.0, 0.70, 0.26), emission_strength=5.5
    )
    m_ember = make_pbr_material(
        "HearthEmberGlow", (0.95, 0.28, 0.04), roughness=0.75, pattern="ember",
        color_alt=(0.12, 0.05, 0.03), bump_strength=0.25,
        emission_color=(1.0, 0.30, 0.04), emission_strength=4.8, seed=312
    )
    m_firewood = make_pbr_material(
        "CharredFirewood", (0.18, 0.11, 0.06), roughness=0.88, pattern="wood",
        color_alt=(0.07, 0.05, 0.04), bump_strength=0.28, seed=313
    )
    m_rug = make_pbr_material(
        "CabinWovenRug", (0.48, 0.14, 0.11), roughness=0.92, pattern="rug",
        color_alt=(0.18, 0.26, 0.16), color_accent=(0.76, 0.66, 0.48), bump_strength=0.22, seed=314, tex_size=512
    )
    m_plaque = make_pbr_material(
        "TrophyWalnutPlaque", (0.20, 0.10, 0.05), roughness=0.38, pattern="wood",
        color_alt=(0.12, 0.06, 0.03), bump_strength=0.08, coat_weight=0.35, seed=315
    )
    m_bone = make_pbr_material(
        "AntlerTrophyBone", (0.82, 0.76, 0.64), roughness=0.52, pattern="bone",
        color_alt=(0.62, 0.54, 0.42), bump_strength=0.18, seed=316
    )
    m_parchment = make_pbr_material(
        "HuntingMapParchment", (0.80, 0.72, 0.54), roughness=0.78, pattern="linen",
        color_alt=(0.68, 0.58, 0.40), bump_strength=0.10, seed=317
    )
    m_brass = make_pbr_material(
        "LodgeBrass", (0.78, 0.60, 0.22), roughness=0.30, metallic=0.92,
        pattern="metal", color_alt=(0.62, 0.46, 0.15), bump_strength=0.06, seed=318
    )

    # ------------------------------------------------------------------
    # PART A: Stone Foundation Plinth & Fieldstone Fireplace / Chimney
    # ------------------------------------------------------------------
    stone_mats = [m_stone, m_soot, m_trim, m_iron, m_ember, m_firewood, m_plaque, m_bone]
    S_STONE, S_SOOT, S_TRIM, S_IRON, S_EMBER, S_FIREWOOD, S_PLAQUE, S_BONE = range(8)
    bm_stone = bmesh.new()

    # Main raised stone foundation plinth under cabin: X=-4.24..+4.24, Y=0.0..0.36, Z=-3.44..+3.44
    add_box_godot(bm_stone, -4.24, 4.24, 0.0, 0.34, -3.44, 3.44, mat_idx=S_STONE, bevel=0.025)
    # Slight protruding stone cap lip
    add_box_godot(bm_stone, -4.28, 4.28, 0.30, 0.355, -3.48, 3.48, mat_idx=S_STONE, bevel=0.015)

    # Stone pier footings under front porch posts (Y=0.0..0.14)
    for px in (-4.05, -1.40, 1.40, 4.05):
        for pz in (-5.28, -4.35):
            add_box_godot(bm_stone, px - 0.18, px + 0.18, 0.0, 0.14, pz - 0.18, pz + 0.18, mat_idx=S_STONE, bevel=0.02)

    # Fieldstone Hearth Fireplace on Back Wall (Godot Z = +3.4m, centered X = 0.0)
    # Raised hearth slab protruding onto interior floor
    add_box_godot(bm_stone, -1.36, 1.36, 0.355, 0.455, 2.20, 3.45, mat_idx=S_STONE, bevel=0.018)
    # Left & right stone firebox piers (X=-1.15..-0.60 and X=+0.60..+1.15, Z=+2.55..+3.55, Y=0.45..1.66)
    add_box_godot(bm_stone, -1.15, -0.60, 0.45, 1.66, 2.55, 3.60, mat_idx=S_STONE, bevel=0.025)
    add_box_godot(bm_stone,  0.60,  1.15, 0.45, 1.66, 2.55, 3.60, mat_idx=S_STONE, bevel=0.025)
    # Back stone wall of firebox (recessed opening X=-0.60..+0.60, Y=0.45..1.45)
    add_box_godot(bm_stone, -0.65, 0.65, 0.45, 1.66, 3.18, 3.62, mat_idx=S_STONE, bevel=0.015)
    # Dark soot-lined interior firebox back & side cheeks
    add_box_godot(bm_stone, -0.59, 0.59, 0.455, 1.46, 3.12, 3.19, mat_idx=S_SOOT)
    add_box_godot(bm_stone, -0.60, -0.56, 0.455, 1.46, 2.60, 3.16, mat_idx=S_SOOT)
    add_box_godot(bm_stone,  0.56,  0.60, 0.455, 1.46, 2.60, 3.16, mat_idx=S_SOOT)
    add_box_godot(bm_stone, -0.60,  0.60, 0.455, 0.48, 2.60, 3.16, mat_idx=S_SOOT)
    # Stone lintel arch across top of firebox (Y = 1.45..1.66)
    add_box_godot(bm_stone, -0.66, 0.66, 1.44, 1.68, 2.53, 3.58, mat_idx=S_STONE, bevel=0.02)
    # Upper chimney breast (tapered slightly above mantel: Y = 1.68..3.45, then stack up to Y = 5.72!)
    add_box_godot(bm_stone, -1.08, 1.08, 1.66, 2.65, 2.58, 3.62, mat_idx=S_STONE, bevel=0.03)
    add_box_godot(bm_stone, -0.88, 0.88, 2.62, 3.60, 2.66, 3.66, mat_idx=S_STONE, bevel=0.03)
    # Tall exterior/roof chimney stack rising cleanly through roof to Y = 5.72m!
    add_box_godot(bm_stone, -0.64, 0.64, 3.55, 5.62, 2.74, 3.74, mat_idx=S_STONE, bevel=0.03)
    # Chimney stone crown cap & dark recessed flue
    add_box_godot(bm_stone, -0.72, 0.72, 5.60, 5.72, 2.66, 3.82, mat_idx=S_STONE, bevel=0.02)
    add_box_godot(bm_stone, -0.36, 0.36, 5.65, 5.73, 2.98, 3.50, mat_idx=S_SOOT)

    # Heavy Hewn Timber Mantel Shelf at Y = 1.68m + sculpted corbel brackets
    add_box_godot(bm_stone, -1.32, 1.32, 1.62, 1.75, 2.30, 2.62, mat_idx=S_TRIM, bevel=0.016)
    for cx in (-0.92, 0.92):
        add_box_godot(bm_stone, cx - 0.08, cx + 0.08, 1.46, 1.63, 2.38, 2.58, mat_idx=S_TRIM, bevel=0.015)

    # Firebox Iron Grate, Glowing Red-Orange Ember Bed & Stacked Split Firewood Logs
    for gx in (-0.36, -0.18, 0.0, 0.18, 0.36):
        add_box_godot(bm_stone, gx - 0.016, gx + 0.016, 0.50, 0.535, 2.72, 3.06, mat_idx=S_IRON)
    for gz in (2.74, 3.02):
        add_box_godot(bm_stone, -0.44, 0.44, 0.50, 0.535, gz - 0.016, gz + 0.016, mat_idx=S_IRON)
    for ax in (-0.42, 0.42):
        add_box_godot(bm_stone, ax - 0.022, ax + 0.022, 0.46, 0.66, 2.68, 2.73, mat_idx=S_IRON)
        add_ellipsoid(bm_stone, g2b(ax, 0.68, 2.705), (0.036, 0.036, 0.036), mat_idx=S_IRON, segs=10, rings=6)

    # Glowing ember mound bed
    add_ellipsoid(bm_stone, g2b(0.0, 0.52, 2.90), (0.40, 0.20, 0.085), mat_idx=S_EMBER, segs=16, rings=8)
    for ex, ey, ez, rx, ry, rz in (
        (-0.20, 0.54, 2.84, 0.13, 0.09, 0.06),
        (0.18,  0.55, 2.94, 0.14, 0.09, 0.055),
        (0.02,  0.56, 2.86, 0.16, 0.11, 0.065),
        (-0.10, 0.53, 2.98, 0.12, 0.08, 0.05),
    ):
        add_ellipsoid(bm_stone, g2b(ex, ey, ez), (rx, ry, rz), mat_idx=S_EMBER, segs=10, rings=6)

    # Stacked split firewood logs resting on the iron grate
    add_log_godot(bm_stone, (-0.38, 0.58, 2.96), (0.38, 0.59, 2.92), 0.068, segs=10, mat_idx=S_FIREWOOD, wobble=0.008, seed=1)
    add_log_godot(bm_stone, (-0.35, 0.58, 2.80), (0.36, 0.57, 2.84), 0.062, segs=10, mat_idx=S_FIREWOOD, wobble=0.008, seed=2)
    add_log_godot(bm_stone, (-0.28, 0.69, 2.88), (0.30, 0.67, 2.92), 0.058, segs=10, mat_idx=S_FIREWOOD, wobble=0.008, seed=3)
    add_log_godot(bm_stone, (-0.10, 0.62, 2.78), (0.20, 0.78, 2.96), 0.050, segs=10, mat_idx=S_FIREWOOD, wobble=0.006, seed=4)

    # Mounted Deer Antler Skull Trophy Plaque above mantel at Y = 2.45m, Z = +2.55m!
    # Carved dark walnut shield plaque
    plaque_pts = [
        (0.0, 2.70), (0.16, 2.66), (0.21, 2.54), (0.19, 2.34),
        (0.11, 2.22), (0.0, 2.17), (-0.11, 2.22), (-0.19, 2.34),
        (-0.21, 2.54), (-0.16, 2.66),
    ]
    z_front, z_back = 2.53, 2.58
    v_pf = [bm_stone.verts.new(g2b(px, py, z_front)) for px, py in plaque_pts]
    v_pb = [bm_stone.verts.new(g2b(px, py, z_back)) for px, py in plaque_pts]
    f_front = bm_stone.faces.new(v_pf)
    f_front.material_index = S_PLAQUE
    f_back = bm_stone.faces.new(list(reversed(v_pb)))
    f_back.material_index = S_PLAQUE
    for k in range(len(plaque_pts)):
        kn = (k + 1) % len(plaque_pts)
        fs = bm_stone.faces.new((v_pf[k], v_pb[k], v_pb[kn], v_pf[kn]))
        fs.material_index = S_PLAQUE

    # Bleached ivory deer skull cap & snout
    add_ellipsoid(bm_stone, g2b(0.0, 2.46, 2.46), (0.085, 0.095, 0.095), mat_idx=S_BONE, segs=14, rings=8)
    add_ellipsoid(bm_stone, g2b(0.0, 2.34, 2.39), (0.048, 0.080, 0.095), rot_euler=(0.45, 0, 0), mat_idx=S_BONE, segs=12, rings=6)

    # Symmetrical 8-point sculpted antlers sweeping out into the lodge (-Z)
    for sx in (-1.0, 1.0):
        main_beam = [
            (sx * 0.05, 2.52, 2.45),
            (sx * 0.14, 2.62, 2.38),
            (sx * 0.28, 2.68, 2.26),
            (sx * 0.36, 2.74, 2.12),
            (sx * 0.32, 2.86, 2.02),
            (sx * 0.24, 2.94, 1.98),
        ]
        arings = []
        for idx, pt in enumerate(main_beam):
            r = 0.022 * (1.0 - 0.14 * idx)
            arings.append({"pos": g2b(*pt), "rx": r, "ry": r, "mat_idx": S_BONE})
        add_lofted_tube(bm_stone, arings, segs=10, cap_start=True, cap_end=True)

        # Brow tine, G2, G3 upward tines
        tines = [
            [(sx * 0.11, 2.59, 2.40), (sx * 0.13, 2.69, 2.32), (sx * 0.11, 2.78, 2.28)],
            [(sx * 0.24, 2.66, 2.28), (sx * 0.28, 2.82, 2.22), (sx * 0.26, 2.96, 2.19)],
            [(sx * 0.34, 2.72, 2.15), (sx * 0.37, 2.88, 2.12), (sx * 0.34, 3.00, 2.10)],
        ]
        for tpts in tines:
            trings = [
                {"pos": g2b(*tpts[0]), "rx": 0.015, "ry": 0.015, "mat_idx": S_BONE},
                {"pos": g2b(*tpts[1]), "rx": 0.010, "ry": 0.010, "mat_idx": S_BONE},
                {"pos": g2b(*tpts[2]), "rx": 0.003, "ry": 0.003, "mat_idx": S_BONE},
            ]
            add_lofted_tube(bm_stone, trings, segs=8, cap_start=True, cap_end=True)

    finalize_bmesh_object("LodgeFoundationFireplace", bm_stone, stone_mats, uv_scale=0.65)

    # ------------------------------------------------------------------
    # PART B: Interior Wide-Plank Floor, Porch Deck, Steps, Railings & Columns
    # ------------------------------------------------------------------
    floor_mats = [m_floor, m_deck, m_log, m_log_end, m_trim]
    F_FLOOR, F_DECK, F_LOG, F_LOGEND, F_TRIM = range(5)
    bm_floor = bmesh.new()

    # Exact walkable interior wide-plank floor: top surface at Y = 0.360m!
    add_box_godot(bm_floor, -4.16, 4.16, 0.31, 0.360, -3.36, 3.36, mat_idx=F_FLOOR, bevel=0.005)

    # Exact walkable front porch deck: Z = -5.40..-3.36, top surface at Y = 0.360m!
    # Individual wide deck boards along X for subtle plank relief
    n_boards = 12
    z_start, z_end = -5.40, -3.36
    board_d = (z_end - z_start) / n_boards
    for bi in range(n_boards):
        bz0 = z_start + bi * board_d + 0.004
        bz1 = z_start + (bi + 1) * board_d - 0.004
        add_box_godot(bm_floor, -4.24, 4.24, 0.315, 0.360, bz0, bz1, mat_idx=F_DECK, bevel=0.005)
    # Porch rim joists
    add_box_godot(bm_floor, -4.24, 4.24, 0.18, 0.315, -5.38, -5.24, mat_idx=F_TRIM, bevel=0.01)
    add_box_godot(bm_floor, -4.24, -4.10, 0.18, 0.315, -5.38, -3.40, mat_idx=F_TRIM, bevel=0.01)
    add_box_godot(bm_floor,  4.10,  4.24, 0.18, 0.315, -5.38, -3.40, mat_idx=F_TRIM, bevel=0.01)

    # Timber deck support posts under front porch (Y = 0.12..0.32)
    for px in (-4.05, -1.40, 1.40, 4.05):
        for pz in (-5.28, -4.35):
            add_log_godot(bm_floor, (px, 0.10, pz), (px, 0.32, pz), 0.11, segs=10, mat_idx=F_LOG, end_mat_idx=F_LOGEND, wobble=0.003, subdivs=1)

    # Wide Front Wooden Porch Steps at center (X = -1.35..+1.35, Z = -5.40 down to -6.30, 3 smooth steps!)
    # Step risers: 0.09, 0.18, 0.27 -> porch 0.36 (3 clean steps of 0.30m depth each)
    step_specs = [
        (-5.70, -5.40, 0.270),
        (-6.00, -5.70, 0.180),
        (-6.30, -6.00, 0.090),
    ]
    for sz0, sz1, sy_top in step_specs:
        # Solid riser base + thick overhanging timber step tread
        add_box_godot(bm_floor, -1.32, 1.32, 0.0, sy_top - 0.035, sz0 + 0.025, sz1, mat_idx=F_TRIM)
        add_box_godot(bm_floor, -1.35, 1.35, sy_top - 0.042, sy_top, sz0, sz1 + 0.01, mat_idx=F_DECK, bevel=0.008)
    # Left & right stair side stringers
    for sx in (-1.35, 1.35):
        add_box_godot(bm_floor, sx - 0.045, sx + 0.045, 0.0, 0.28, -5.70, -5.40, mat_idx=F_TRIM, bevel=0.006)
        add_box_godot(bm_floor, sx - 0.045, sx + 0.045, 0.0, 0.19, -6.00, -5.70, mat_idx=F_TRIM, bevel=0.006)
        add_box_godot(bm_floor, sx - 0.045, sx + 0.045, 0.0, 0.10, -6.30, -6.00, mat_idx=F_TRIM, bevel=0.006)

    # Sturdy Timber Porch Columns supporting front overhanging eaves (Z = -5.28, Y = 0.36..3.38)
    for idx, px in enumerate((-4.05, -1.40, 1.40, 4.05)):
        add_log_godot(bm_floor, (px, 0.36, -5.28), (px, 3.38, -5.28), 0.125, segs=14, mat_idx=F_LOG, end_mat_idx=F_LOGEND, wobble=0.005, seed=40 + idx)
        # Column stone/timber base collar
        add_box_godot(bm_floor, px - 0.145, px + 0.145, 0.36, 0.44, -5.425, -5.135, mat_idx=F_TRIM, bevel=0.012)
        # Decorative diagonal knee-braces at top of columns
        for dx in (-1, 1):
            if (px < -3.5 and dx < 0) or (px > 3.5 and dx > 0):
                continue
            add_log_godot(
                bm_floor,
                (px, 2.86, -5.28),
                (px + dx * 0.48, 3.34, -5.28),
                0.055, segs=10, mat_idx=F_TRIM, end_mat_idx=F_LOGEND, wobble=0.0, subdivs=1
            )
    # Heavy Front Porch Header Beam at Y = 3.38, Z = -5.28
    add_log_godot(bm_floor, (-4.42, 3.38, -5.28), (4.42, 3.38, -5.28), 0.135, segs=14, mat_idx=F_LOG, end_mat_idx=F_LOGEND, wobble=0.004, seed=55)
    # Side Porch Header Beams connecting front wall to front columns
    for sx in (-4.05, 4.05):
        add_log_godot(bm_floor, (sx, 3.38, -5.50), (sx, 3.38, -3.34), 0.130, segs=12, mat_idx=F_LOG, end_mat_idx=F_LOGEND, wobble=0.004, seed=56)

    # Rustic Log Porch Railings (left & right of center steps + left & right porch sides)
    rail_segments = [
        ((-4.05, -5.28), (-1.40, -5.28), 8),
        (( 1.40, -5.28), ( 4.05, -5.28), 8),
        ((-4.05, -5.28), (-4.05, -3.40), 6),
        (( 4.05, -5.28), ( 4.05, -3.40), 6),
    ]
    for seg_i, ((x0, z0), (x1, z1), n_bal) in enumerate(rail_segments):
        # Top & bottom peeled rails
        add_log_godot(bm_floor, (x0, 1.24, z0), (x1, 1.24, z1), 0.048, segs=10, mat_idx=F_LOG, end_mat_idx=F_LOGEND, wobble=0.004, seed=60 + seg_i)
        add_log_godot(bm_floor, (x0, 0.50, z0), (x1, 0.50, z1), 0.040, segs=10, mat_idx=F_LOG, end_mat_idx=F_LOGEND, wobble=0.004, seed=70 + seg_i)
        for k in range(1, n_bal):
            t = k / n_bal
            bx = x0 + (x1 - x0) * t
            bz = z0 + (z1 - z0) * t
            add_log_godot(bm_floor, (bx, 0.50, bz), (bx, 1.24, bz), 0.026, segs=8, mat_idx=F_LOG, end_mat_idx=F_LOGEND, wobble=0.003, seed=80 + seg_i * 10 + k, subdivs=1)

    finalize_bmesh_object("LodgeFloorAndPorch", bm_floor, floor_mats, uv_scale=0.65)

    # ------------------------------------------------------------------
    # PART C: Stacked Horizontal Log Walls w/ Corner Saddle-Notches,
    #         Open Doorway, Swung-Open Door, & Open Panoramic Windows
    # ------------------------------------------------------------------
    wall_mats = [m_log, m_log_end, m_chink, m_trim, m_iron]
    W_LOG, W_LOGEND, W_CHINK, W_TRIM, W_IRON = range(5)
    bm_walls = bmesh.new()

    # Wall centerlines:
    #   Left/Right walls at X = ±4.14m (inner surface ~ ±3.99m, outer ~ ±4.29m; leaves X=-3.95 flush for bow rack!)
    #   Front/Back walls at Z = ±3.34m (inner surface ~ ±3.19m, outer ~ ±3.49m)
    # Saddle-notch corner extensions: +0.34m past centerlines
    WX = 4.14
    WZ = 3.34
    OVER = 0.34
    LOG_R = 0.145
    N_COURSES = 12
    Y_BASE = 0.36
    Y_TOP = 3.45
    COURSE_H = (Y_TOP - Y_BASE) / N_COURSES  # ~0.2575m

    def add_segmented_wall_course(y_center, fixed_coord, span_a, span_b, openings, along_x=True, seed_base=0):
        """
        Place horizontal log segments along X or Z, cleanly cutting out any openings
        whose vertical Y range overlaps this log course!
        """
        intervals = [(span_a, span_b)]
        for (o0, o1, oy0, oy1) in openings:
            if y_center + LOG_R * 0.72 > oy0 and y_center - LOG_R * 0.72 < oy1:
                next_iv = []
                for a, b in intervals:
                    if b <= o0 or a >= o1:
                        next_iv.append((a, b))
                    else:
                        if a < o0:
                            next_iv.append((a, o0))
                        if b > o1:
                            next_iv.append((o1, b))
                intervals = next_iv

        for idx, (a, b) in enumerate(intervals):
            if b - a < 0.08:
                continue
            if along_x:
                p0 = (a, y_center, fixed_coord)
                p1 = (b, y_center, fixed_coord)
                # Subtle chinking strip tucked inside wall centerline between courses
                add_box_godot(bm_walls, a + 0.02, b - 0.02, y_center - COURSE_H * 0.56, y_center - COURSE_H * 0.34,
                              fixed_coord - 0.07, fixed_coord + 0.07, mat_idx=W_CHINK)
            else:
                p0 = (fixed_coord, y_center, a)
                p1 = (fixed_coord, y_center, b)
                add_box_godot(bm_walls, fixed_coord - 0.07, fixed_coord + 0.07,
                              y_center - COURSE_H * 0.56, y_center - COURSE_H * 0.34, a + 0.02, b - 0.02, mat_idx=W_CHINK)
            add_log_godot(
                bm_walls, p0, p1, LOG_R, segs=12, mat_idx=W_LOG, end_mat_idx=W_LOGEND,
                wobble=0.005, seed=seed_base + idx * 7, subdivs=3
            )

    # Define exact wall openings (Godot coordinates)
    front_openings = [
        (-0.90,  0.90, 0.36, 2.70),  # Center open walk-through doorway
        (-3.25, -1.65, 1.25, 2.45),  # Left panoramic window
        ( 1.65,  3.25, 1.25, 2.45),  # Right panoramic window
    ]
    back_openings = [
        (-1.05,  1.05, 0.36, 3.45),  # Fireplace stone chimney breast integrated cleanly
    ]
    left_openings = []               # Clean interior left wall for bow rack!
    right_openings = [
        (-1.20,  0.20, 1.35, 2.35),  # Right side window
    ]

    for c in range(N_COURSES):
        yc_fb = Y_BASE + (c + 0.48) * COURSE_H
        yc_lr = Y_BASE + (c + 0.96) * COURSE_H  # Half-course offset for authentic saddle-notch interlocking!

        # Front wall (Z = -3.34)
        add_segmented_wall_course(yc_fb, -WZ, -WX - OVER, WX + OVER, front_openings, along_x=True, seed_base=100 + c * 13)
        # Back wall (Z = +3.34)
        add_segmented_wall_course(yc_fb,  WZ, -WX - OVER, WX + OVER, back_openings, along_x=True, seed_base=300 + c * 13)
        # Left wall (X = -4.14) - cap below eaves
        if yc_lr <= Y_TOP + 0.08:
            add_segmented_wall_course(yc_lr, -WX, -WZ - OVER, WZ + OVER, left_openings, along_x=False, seed_base=500 + c * 13)
            # Right wall (X = +4.14)
            add_segmented_wall_course(yc_lr,  WX, -WZ - OVER, WZ + OVER, right_openings, along_x=False, seed_base=700 + c * 13)

    # Bottom half-log sill on left & right walls so no gap below first offset course
    add_log_godot(bm_walls, (-WX, Y_BASE + 0.04, -WZ - OVER), (-WX, Y_BASE + 0.04, WZ + OVER), LOG_R * 0.85, segs=10, mat_idx=W_LOG, end_mat_idx=W_LOGEND, wobble=0.004, seed=901)
    add_log_godot(bm_walls, ( WX, Y_BASE + 0.04, -WZ - OVER), ( WX, Y_BASE + 0.04, WZ + OVER), LOG_R * 0.85, segs=10, mat_idx=W_LOG, end_mat_idx=W_LOGEND, wobble=0.004, seed=902)

    # Heavy Timber Doorframe around Front Doorway (X = -0.90..+0.90, Y = 0.36..2.70, Z = -3.34)
    add_box_godot(bm_walls, -0.96, -0.87, 0.36, 2.74, -WZ - 0.18, -WZ + 0.18, mat_idx=W_TRIM, bevel=0.012)
    add_box_godot(bm_walls,  0.87,  0.96, 0.36, 2.74, -WZ - 0.18, -WZ + 0.18, mat_idx=W_TRIM, bevel=0.012)
    add_box_godot(bm_walls, -1.04,  1.04, 2.66, 2.80, -WZ - 0.20, -WZ + 0.20, mat_idx=W_TRIM, bevel=0.014)
    # Threshold oak sill
    add_box_godot(bm_walls, -0.92,  0.92, 0.355, 0.382, -WZ - 0.20, -WZ + 0.18, mat_idx=W_TRIM, bevel=0.008)

    # Open Timber Plank Door hinged at right jamb (X = +0.86, Z = -3.18), swung inward ~105 deg!
    # So door extends from (0.86, -3.18) inward toward (1.28, -1.62) — totally clear of walk-through opening (-0.90..+0.90)!
    door_w = 1.56
    door_h = 2.26
    door_th = 0.062
    hinge_g = Vector((0.86, 0.385, -3.16))
    swing_ang = math.radians(104.0)  # Swung inward & slightly toward right wall
    # Local door axes in Godot: door runs along dir_u = (cos(ang_from_neg_x), 0, sin(...))
    # Closed door runs from +0.86 toward -X (-1, 0, 0). Rotating inward (+Z) by 104 deg:
    # u_x = -cos(104°) = +0.242, u_z = +sin(104°) = +0.970
    u_g = Vector((-math.cos(swing_ang), 0.0, math.sin(swing_ang))).normalized()
    n_g = Vector((-u_g.z, 0.0, u_g.x)).normalized()  # Door thickness normal

    def add_door_box(u0, u1, y0, y1, n0, n1, mat_idx):
        cu = 0.5 * (u0 + u1)
        cy = 0.5 * (y0 + y1)
        cn = 0.5 * (n0 + n1)
        center_g = hinge_g + u_g * cu + Vector((0, cy, 0)) + n_g * cn
        center_b = g2b(center_g.x, center_g.y, center_g.z)
        # Orientation in Blender: local X along g2b(u), local Y along g2b(n), local Z along +Z
        ub = Vector((u_g.x, -u_g.z, 0.0)).normalized()
        nb = Vector((n_g.x, -n_g.z, 0.0)).normalized()
        zb = Vector((0.0, 0.0, 1.0))
        rot_m = Matrix((
            (ub.x, nb.x, zb.x),
            (ub.y, nb.y, zb.y),
            (ub.z, nb.z, zb.z),
        ))
        add_beveled_box(
            bm_walls, center_b, (abs(u1 - u0), abs(n1 - n0), abs(y1 - y0)),
            rot_euler=rot_m.to_euler('XYZ'), bevel=0.006, mat_idx=mat_idx
        )

    # 6 vertical tongue-and-groove timber planks
    n_dp = 6
    for pi in range(n_dp):
        pu0 = (pi / n_dp) * door_w + 0.004
        pu1 = ((pi + 1) / n_dp) * door_w - 0.004
        add_door_box(pu0, pu1, 0.0, door_h, -door_th * 0.5, door_th * 0.5, W_LOG)
    # Top, middle, bottom horizontal cross battens + wrought-iron strap hinges & ring handle
    for by in (0.28, 1.12, 1.96):
        add_door_box(0.04, door_w - 0.04, by - 0.08, by + 0.08, -door_th * 0.5 - 0.025, -door_th * 0.5 + 0.005, W_TRIM)
    for hy in (0.34, 1.90):
        add_door_box(0.0, 0.52, hy - 0.032, hy + 0.032, door_th * 0.5 - 0.002, door_th * 0.5 + 0.015, W_IRON)
    # Forged iron latch plate & ring pull
    add_door_box(door_w - 0.16, door_w - 0.08, 0.98, 1.16, -door_th * 0.5 - 0.015, door_th * 0.5 + 0.015, W_IRON)

    # Rustic Wooden Window Frames, Sills & Cross Mullions (NO opaque glass!)
    def add_window_frame_front(x0, x1, y0, y1, z_wall):
        # Sill (protruding inside & out), lintel, side jambs
        add_box_godot(bm_walls, x0 - 0.08, x1 + 0.08, y0 - 0.07, y0 + 0.02, z_wall - 0.21, z_wall + 0.21, mat_idx=W_TRIM, bevel=0.01)
        add_box_godot(bm_walls, x0 - 0.08, x1 + 0.08, y1 - 0.02, y1 + 0.07, z_wall - 0.19, z_wall + 0.19, mat_idx=W_TRIM, bevel=0.01)
        add_box_godot(bm_walls, x0 - 0.06, x0 + 0.04, y0, y1, z_wall - 0.17, z_wall + 0.17, mat_idx=W_TRIM, bevel=0.008)
        add_box_godot(bm_walls, x1 - 0.04, x1 + 0.06, y0, y1, z_wall - 0.17, z_wall + 0.17, mat_idx=W_TRIM, bevel=0.008)
        # Slender cross mullions (+)
        xm = 0.5 * (x0 + x1)
        ym = 0.5 * (y0 + y1)
        add_box_godot(bm_walls, xm - 0.022, xm + 0.022, y0 + 0.02, y1 - 0.02, z_wall - 0.024, z_wall + 0.024, mat_idx=W_TRIM, bevel=0.004)
        add_box_godot(bm_walls, x0 + 0.04, x1 - 0.04, ym - 0.022, ym + 0.022, z_wall - 0.024, z_wall + 0.024, mat_idx=W_TRIM, bevel=0.004)

    add_window_frame_front(-3.25, -1.65, 1.25, 2.45, -WZ)
    add_window_frame_front( 1.65,  3.25, 1.25, 2.45, -WZ)

    # Right Wall Window Frame (Z = -1.20..+0.20, Y = 1.35..2.35, X = +WX)
    add_box_godot(bm_walls, WX - 0.21, WX + 0.21, 1.28, 1.37, -1.28, 0.28, mat_idx=W_TRIM, bevel=0.01)
    add_box_godot(bm_walls, WX - 0.19, WX + 0.19, 2.33, 2.42, -1.28, 0.28, mat_idx=W_TRIM, bevel=0.01)
    add_box_godot(bm_walls, WX - 0.17, WX + 0.17, 1.35, 2.35, -1.26, -1.16, mat_idx=W_TRIM, bevel=0.008)
    add_box_godot(bm_walls, WX - 0.17, WX + 0.17, 1.35, 2.35,  0.16,  0.26, mat_idx=W_TRIM, bevel=0.008)
    # Cross mullions
    add_box_godot(bm_walls, WX - 0.024, WX + 0.024, 1.37, 2.33, -0.522, -0.478, mat_idx=W_TRIM, bevel=0.004)
    add_box_godot(bm_walls, WX - 0.024, WX + 0.024, 1.828, 1.872, -1.16, 0.16, mat_idx=W_TRIM, bevel=0.004)

    # Triangular Gable Log Walls closing front (Z=-3.34) & back (Z=+3.34) from Y=3.45 up to Y=5.15!
    def roof_y_at_x(ax):
        # Ridge at X=0, Y=5.15; at wall X=4.14, Y=3.45
        return 5.15 - (ax / WX) * (5.15 - 3.45)

    for z_gable, gseed in ((-WZ, 920), (WZ, 950)):
        for gc in range(7):
            gy = 3.56 + gc * 0.23
            if gy >= 5.08:
                break
            half_w = WX * max(0.0, (5.15 - gy) / (5.15 - 3.45)) + 0.06
            if half_w < 0.18:
                continue
            if z_gable > 0:
                # Leave gap for stone chimney stack (-0.64..+0.64) on back gable
                if half_w > 0.70:
                    add_log_godot(bm_walls, (-half_w, gy, z_gable), (-0.62, gy, z_gable), 0.125, segs=10, mat_idx=W_LOG, end_mat_idx=W_LOGEND, wobble=0.003, seed=gseed + gc)
                    add_log_godot(bm_walls, ( 0.62, gy, z_gable), ( half_w, gy, z_gable), 0.125, segs=10, mat_idx=W_LOG, end_mat_idx=W_LOGEND, wobble=0.003, seed=gseed + gc + 20)
            else:
                add_log_godot(bm_walls, (-half_w, gy, z_gable), (half_w, gy, z_gable), 0.125, segs=10, mat_idx=W_LOG, end_mat_idx=W_LOGEND, wobble=0.003, seed=gseed + gc)

    # Decorative Front Porch Gable Timber Truss (King Post + Struts at Z = -5.28)
    add_log_godot(bm_walls, (0.0, 3.38, -5.28), (0.0, 5.05, -5.28), 0.095, segs=10, mat_idx=W_TRIM, end_mat_idx=W_LOGEND, wobble=0.0, subdivs=1)
    for sx in (-1.0, 1.0):
        add_log_godot(bm_walls, (0.0, 3.72, -5.28), (sx * 1.55, 4.38, -5.28), 0.072, segs=10, mat_idx=W_TRIM, end_mat_idx=W_LOGEND, wobble=0.0, subdivs=1)
        add_log_godot(bm_walls, (sx * 1.40, 3.38, -5.28), (sx * 2.55, 3.96, -5.28), 0.068, segs=10, mat_idx=W_TRIM, end_mat_idx=W_LOGEND, wobble=0.0, subdivs=1)

    finalize_bmesh_object("LodgeLogWalls", bm_walls, wall_mats, uv_scale=0.72)

    # ------------------------------------------------------------------
    # PART D: Peaked Gable Roof (Cedar Shingles Outside, Warm Decking &
    #         Exposed Timber Rafters + Collar Ties Inside)
    # ------------------------------------------------------------------
    roof_mats = [m_shingle, m_ceiling, m_trim, m_log, m_log_end]
    R_SHINGLE, R_CEIL, R_TRIM, R_LOG, R_LOGEND = range(5)
    bm_roof = bmesh.new()

    Z_ROOF_FRONT = -5.65
    Z_ROOF_BACK = 3.95
    X_EAVE = 4.78
    Y_RIDGE = 5.15
    Y_WALL_EAVE = 3.45
    slope = (Y_RIDGE - Y_WALL_EAVE) / WX  # ~0.4106
    Y_OUTER_EAVE = Y_RIDGE - slope * X_EAVE  # ~3.187m

    # Build thick sloped roof slabs (left & right slopes): outer cedar shingles, inner warm timber ceiling planks!
    slab_th = 0.14
    for sx in (-1.0, 1.0):
        # Slope vector from ridge (0, Y_RIDGE) to outer eave (sx*X_EAVE, Y_OUTER_EAVE)
        p_ridge = Vector((0.0, Y_RIDGE, 0.0))
        p_eave = Vector((sx * X_EAVE, Y_OUTER_EAVE, 0.0))
        v_slope = (p_eave - p_ridge).normalized()
        # Outward upward normal in Godot XY
        n_up = Vector((sx * slope, 1.0, 0.0)).normalized()

        # Outer shingle layer (top half of slab) & inner warm ceiling decking (bottom half)
        for layer_d0, layer_d1, lmat in (
            (0.04, slab_th + 0.04, R_SHINGLE),
            (-0.04, 0.04, R_CEIL),
        ):
            r0 = p_ridge + n_up * layer_d0
            r1 = p_ridge + n_up * layer_d1
            e0 = p_eave + n_up * layer_d0
            e1 = p_eave + n_up * layer_d1

            # 8 corner verts (front Z_ROOF_FRONT and back Z_ROOF_BACK)
            pts_g = [
                (r0.x, r0.y, Z_ROOF_FRONT), (e0.x, e0.y, Z_ROOF_FRONT),
                (e1.x, e1.y, Z_ROOF_FRONT), (r1.x, r1.y, Z_ROOF_FRONT),
                (r0.x, r0.y, Z_ROOF_BACK),  (e0.x, e0.y, Z_ROOF_BACK),
                (e1.x, e1.y, Z_ROOF_BACK),  (r1.x, r1.y, Z_ROOF_BACK),
            ]
            vs = [bm_roof.verts.new(g2b(*p)) for p in pts_g]
            quads = [
                (0, 1, 2, 3), (7, 6, 5, 4),
                (3, 2, 6, 7), (0, 4, 5, 1),
                (1, 5, 6, 2), (0, 3, 7, 4),
            ]
            for q in quads:
                f = bm_roof.faces.new([vs[i] for i in q])
                f.material_index = lmat
                f.smooth = False

    # Heavy Ridge Cap Timber Beam (outside cap + exposed interior ridge log)
    add_box_godot(bm_roof, -0.14, 0.14, Y_RIDGE + 0.08, Y_RIDGE + 0.23, Z_ROOF_FRONT - 0.04, Z_ROOF_BACK + 0.04, mat_idx=R_TRIM, bevel=0.018)
    add_log_godot(bm_roof, (0.0, Y_RIDGE - 0.12, Z_ROOF_FRONT + 0.12), (0.0, Y_RIDGE - 0.12, Z_ROOF_BACK - 0.12), 0.125, segs=12, mat_idx=R_LOG, end_mat_idx=R_LOGEND, wobble=0.004, seed=980)

    # Exposed Interior & Porch Timber Rafters + Horizontal Collar Ties!
    rafter_zs = [-5.28, -4.32, -3.34, -2.25, -1.15, -0.05, 1.05, 2.15, 3.15]
    for ri, rz in enumerate(rafter_zs):
        for sx in (-1.0, 1.0):
            add_log_godot(
                bm_roof,
                (0.0, Y_RIDGE - 0.13, rz),
                (sx * (X_EAVE - 0.10), Y_OUTER_EAVE - 0.08, rz),
                0.082, segs=10, mat_idx=R_LOG, end_mat_idx=R_LOGEND, wobble=0.003, seed=990 + ri, subdivs=2
            )
        # Interior collar ties across the cabin vault (at Y = 3.85m, clear headroom!)
        if -2.5 <= rz <= 2.3:
            tie_half_x = (Y_RIDGE - 3.85) / slope - 0.12
            add_log_godot(
                bm_roof,
                (-tie_half_x, 3.85, rz),
                ( tie_half_x, 3.85, rz),
                0.075, segs=10, mat_idx=R_LOG, end_mat_idx=R_LOGEND, wobble=0.003, seed=1010 + ri, subdivs=2
            )

    # Gable Fascia Trim Boards along Front & Back Roof Edges
    for fz in (Z_ROOF_FRONT + 0.03, Z_ROOF_BACK - 0.03):
        for sx in (-1.0, 1.0):
            p0 = g2b(0.0, Y_RIDGE + 0.06, fz)
            p1 = g2b(sx * X_EAVE, Y_OUTER_EAVE + 0.06, fz)
            d = p1 - p0
            mid = 0.5 * (p0 + p1)
            rot_q = Vector((0, 0, 1)).rotation_difference(d.normalized())
            add_beveled_box(bm_roof, mid, (0.06, 0.22, d.length + 0.08), rot_euler=rot_q.to_euler('XYZ'), bevel=0.008, mat_idx=R_TRIM)

    finalize_bmesh_object("LodgeRoofAndRafters", bm_roof, roof_mats, uv_scale=0.80)

    # ------------------------------------------------------------------
    # PART E: Cozy Interior Props (Woven Rug, Map/Gear Side Table) &
    #         Wrought-Iron Hanging Lanterns (Porch & Ceiling)
    # ------------------------------------------------------------------
    prop_mats = [m_rug, m_trim, m_floor, m_parchment, m_brass, m_iron, m_lantern_glow]
    P_RUG, P_TRIM, P_WOOD, P_MAP, P_BRASS, P_IRON, P_GLOW = range(7)
    bm_props = bmesh.new()

    # 1. Rustic Woven Cabin Rug centered on floor (Y = 0.36..0.382m)
    add_box_godot(bm_props, -1.45, 1.45, 0.360, 0.382, -1.25, 1.15, mat_idx=P_RUG, bevel=0.009)
    # Subtle woven fringe tassels along Z = -1.25 and Z = +1.15
    for fz in (-1.29, 1.19):
        for fx in np.linspace(-1.38, 1.38, 22):
            add_box_godot(bm_props, fx - 0.015, fx + 0.015, 0.360, 0.370, fz - 0.04, fz + 0.04, mat_idx=P_MAP)

    # 2. Sturdy Wooden Map / Gear Side Table near front-right window (X = +2.80, Z = -1.80)
    tx, tz = 2.80, -1.80
    tw, td = 1.08, 0.68
    t_top_y = 1.14  # 0.78m above floor Y=0.36
    # Thick beveled plank tabletop
    add_box_godot(bm_props, tx - tw * 0.5, tx + tw * 0.5, t_top_y - 0.055, t_top_y, tz - td * 0.5, tz + td * 0.5, mat_idx=P_WOOD, bevel=0.012)
    # Apron rails
    add_box_godot(bm_props, tx - tw * 0.44, tx + tw * 0.44, t_top_y - 0.14, t_top_y - 0.05, tz - td * 0.42, tz + td * 0.42, mat_idx=P_TRIM, bevel=0.006)
    # 4 sturdy corner legs + lower shelf
    for lx in (-tw * 0.42, tw * 0.42):
        for lz in (-td * 0.38, td * 0.38):
            add_box_godot(bm_props, tx + lx - 0.036, tx + lx + 0.036, 0.36, t_top_y - 0.05, tz + lz - 0.036, tz + lz + 0.036, mat_idx=P_TRIM, bevel=0.008)
    add_box_godot(bm_props, tx - tw * 0.42, tx + tw * 0.42, 0.54, 0.575, tz - td * 0.38, tz + td * 0.38, mat_idx=P_WOOD, bevel=0.006)

    # Unrolled hunting map parchment + brass compass + rolled map scroll on tabletop
    add_box_godot(bm_props, tx - 0.34, tx + 0.16, t_top_y, t_top_y + 0.008, tz - 0.22, tz + 0.18, mat_idx=P_MAP, bevel=0.002)
    add_cylinder_pts(bm_props, g2b(tx - 0.34, t_top_y + 0.022, tz - 0.22), g2b(tx - 0.34, t_top_y + 0.022, tz + 0.18), 0.020, 0.020, segs=12, mat_idx=P_MAP, subdivs=1)
    add_cylinder_pts(bm_props, g2b(tx + 0.30, t_top_y + 0.024, tz - 0.14), g2b(tx + 0.34, t_top_y + 0.024, tz + 0.20), 0.024, 0.024, segs=12, mat_idx=P_MAP, subdivs=1)
    # Brass pocket compass weighting down map corner
    add_cylinder_pts(bm_props, g2b(tx + 0.08, t_top_y + 0.008, tz - 0.10), g2b(tx + 0.08, t_top_y + 0.032, tz - 0.10), 0.042, 0.040, segs=14, mat_idx=P_BRASS, subdivs=1)

    # 3. Wrought-Iron Hanging Lanterns (2 on front porch header + 2 on interior ceiling collar ties)
    def add_hanging_lantern(lx, ly_top, ly_lamp, lz):
        # Iron suspension chain / rod
        add_cylinder_pts(bm_props, g2b(lx, ly_top, lz), g2b(lx, ly_lamp + 0.17, lz), 0.009, 0.009, segs=8, mat_idx=P_IRON, subdivs=1)
        # Top hanging ring & vented iron lantern cap
        add_ellipsoid(bm_props, g2b(lx, ly_lamp + 0.16, lz), (0.032, 0.032, 0.032), mat_idx=P_IRON, segs=10, rings=6)
        add_cylinder_pts(bm_props, g2b(lx, ly_lamp + 0.14, lz), g2b(lx, ly_lamp + 0.07, lz), 0.038, 0.135, segs=12, mat_idx=P_IRON, subdivs=1)
        # Warm glowing amber glass lantern core
        add_cylinder_pts(bm_props, g2b(lx, ly_lamp + 0.07, lz), g2b(lx, ly_lamp - 0.10, lz), 0.072, 0.062, segs=12, mat_idx=P_GLOW, subdivs=1)
        # 4 corner iron cage guard bars
        for k in range(4):
            ang = math.radians(k * 90.0 + 45.0)
            ox, oz = math.cos(ang) * 0.088, math.sin(ang) * 0.088
            add_cylinder_pts(
                bm_props,
                g2b(lx + ox, ly_lamp + 0.075, lz + oz),
                g2b(lx + ox * 0.88, ly_lamp - 0.115, lz + oz * 0.88),
                0.008, 0.008, segs=6, mat_idx=P_IRON, subdivs=1
            )
        # Bottom iron base pan & finial
        add_cylinder_pts(bm_props, g2b(lx, ly_lamp - 0.10, lz), g2b(lx, ly_lamp - 0.145, lz), 0.095, 0.065, segs=12, mat_idx=P_IRON, subdivs=1)
        add_ellipsoid(bm_props, g2b(lx, ly_lamp - 0.155, lz), (0.024, 0.024, 0.026), mat_idx=P_IRON, segs=8, rings=5)

    # Front porch hanging lanterns flanking the front entry
    add_hanging_lantern(-1.40, 3.30, 2.74, -5.06)
    add_hanging_lantern( 1.40, 3.30, 2.74, -5.06)
    # Interior ceiling hanging lanterns from collar ties (Z=-1.15 and Z=+1.05, Y=3.85 down to 3.15)
    add_hanging_lantern(-1.20, 3.82, 3.16, -1.15)
    add_hanging_lantern( 1.20, 3.82, 3.16,  1.05)

    finalize_bmesh_object("LodgeInteriorPropsAndLanterns", bm_props, prop_mats, uv_scale=1.2)

    export_glb_and_report(os.path.join(LODGE_OUT_DIR, "hunting_lodge.glb"))


# ===========================================================================
# 4. COZY CABIN TIMBER BED (assets/models/lodge/lodge_bed.glb)
# ===========================================================================

def build_lodge_bed():
    reset_scene()

    m_log = make_pbr_material(
        "BedHewnLog", (0.38, 0.23, 0.12), roughness=0.66, pattern="wood",
        color_alt=(0.24, 0.13, 0.065), bump_strength=0.22, seed=401
    )
    m_log_end = make_pbr_material(
        "BedLogEnd", (0.60, 0.44, 0.25), roughness=0.74, pattern="wood",
        color_alt=(0.45, 0.30, 0.16), bump_strength=0.16, seed=402
    )
    m_mattress = make_pbr_material(
        "BedCreamMattress", (0.88, 0.84, 0.76), roughness=0.86, pattern="linen",
        color_alt=(0.79, 0.74, 0.65), bump_strength=0.14, seed=403
    )
    m_plaid = make_pbr_material(
        "BedPlaidWoolBlanket", (0.52, 0.12, 0.10), roughness=0.92, pattern="plaid",
        color_alt=(0.14, 0.24, 0.14), color_accent=(0.82, 0.74, 0.56), bump_strength=0.22, seed=404, tex_size=512
    )
    m_pillow = make_pbr_material(
        "BedLinenPillow", (0.91, 0.88, 0.82), roughness=0.84, pattern="linen",
        color_alt=(0.82, 0.78, 0.71), bump_strength=0.12, seed=405
    )

    # Separate frame and soft bedding so plaid UV scale & smoothing look crisp!
    # Dimensions (Godot Y-up):
    #   Width X: 1.35m (-0.675..+0.675)
    #   Length Z: 2.15m (-1.075..+1.075), headboard at Z = +1.01, footboard at Z = -1.01
    #   Headboard height Y: 1.18m (0.0..1.18)
    frame_mats = [m_log, m_log_end]
    bm_frame = bmesh.new()

    post_x = 0.615
    z_head = 1.015
    z_foot = -1.015
    post_r = 0.058

    # 4 corner log posts resting squarely on Y = 0.0
    for idx, (px, pz, ph) in enumerate((
        (-post_x, z_head, 1.15), (post_x, z_head, 1.15),
        (-post_x, z_foot, 0.72), (post_x, z_foot, 0.72),
    )):
        add_log_godot(bm_frame, (px, 0.0, pz), (px, ph, pz), post_r, segs=14, mat_idx=0, end_mat_idx=1, wobble=0.004, seed=410 + idx)
        # Rounded finial cap reaching Y = 1.18 on headboard
        add_ellipsoid(bm_frame, g2b(px, ph + 0.015, pz), (post_r * 0.96, post_r * 0.96, 0.028), mat_idx=0, segs=12, rings=6)

    # Heavy horizontal side rails & head/foot crossbars
    for sx in (-post_x, post_x):
        add_log_godot(bm_frame, (sx, 0.28, z_foot), (sx, 0.28, z_head), 0.052, segs=12, mat_idx=0, end_mat_idx=1, wobble=0.004, seed=420)
    # Support deck slats beneath mattress
    for sz in np.linspace(-0.92, 0.92, 8):
        add_box_godot(bm_frame, -post_x + 0.03, post_x - 0.03, 0.28, 0.32, sz - 0.04, sz + 0.04, mat_idx=0, bevel=0.005)

    # Rustic Log Headboard (Z = z_head, Y = 0.28..1.10)
    add_log_godot(bm_frame, (-post_x, 0.28, z_head), (post_x, 0.28, z_head), 0.050, segs=12, mat_idx=0, end_mat_idx=1, wobble=0.003, seed=425)
    add_log_godot(bm_frame, (-post_x, 0.64, z_head), (post_x, 0.64, z_head), 0.044, segs=12, mat_idx=0, end_mat_idx=1, wobble=0.003, seed=426)
    add_log_godot(bm_frame, (-post_x, 1.08, z_head), (post_x, 1.08, z_head), 0.052, segs=12, mat_idx=0, end_mat_idx=1, wobble=0.004, seed=427)
    # Vertical peeled spindles in headboard
    for k, hx in enumerate(np.linspace(-0.46, 0.46, 7)):
        add_log_godot(bm_frame, (hx, 0.64, z_head), (hx, 1.08, z_head), 0.025, segs=10, mat_idx=0, end_mat_idx=1, wobble=0.003, seed=430 + k, subdivs=2)
    # Footboard rails & spindles (Z = z_foot, Y = 0.28..0.66)
    add_log_godot(bm_frame, (-post_x, 0.28, z_foot), (post_x, 0.28, z_foot), 0.048, segs=12, mat_idx=0, end_mat_idx=1, wobble=0.003, seed=440)
    add_log_godot(bm_frame, (-post_x, 0.65, z_foot), (post_x, 0.65, z_foot), 0.045, segs=12, mat_idx=0, end_mat_idx=1, wobble=0.003, seed=441)
    for k, fx in enumerate(np.linspace(-0.46, 0.46, 7)):
        add_log_godot(bm_frame, (fx, 0.28, z_foot), (fx, 0.65, z_foot), 0.022, segs=10, mat_idx=0, end_mat_idx=1, wobble=0.003, seed=450 + k, subdivs=1)

    finalize_bmesh_object("BedTimberFrame", bm_frame, frame_mats, uv_scale=1.6)

    # Soft Bedding: Cream Mattress, Draped Plaid Wool Blanket & Plump Linen Pillows
    soft_mats = [m_mattress, m_plaid, m_pillow]
    B_MATT, B_PLAID, B_PILLOW = range(3)
    bm_soft = bmesh.new()

    # Thick cream pillow-top mattress (Y = 0.32..0.58)
    add_box_godot(bm_soft, -0.59, 0.59, 0.32, 0.58, -0.96, 0.96, mat_idx=B_MATT, bevel=0.055, bevel_segs=3, smooth=True)

    # Folded Forest-Plaid / Crimson-Olive Wool Blanket draped organically over foot 2/3 of bed!
    # Main top blanket body covering Z = -0.98..+0.30, slightly puffy
    add_box_godot(bm_soft, -0.615, 0.615, 0.54, 0.615, -0.975, 0.28, mat_idx=B_PLAID, bevel=0.032, bevel_segs=2, smooth=True)
    # Soft folded-back top cuff roll along Z = +0.20..+0.36
    add_box_godot(bm_soft, -0.625, 0.625, 0.56, 0.642, 0.16, 0.36, mat_idx=B_PLAID, bevel=0.036, bevel_segs=2, smooth=True)
    # Draped blanket side overhangs on left (-X), right (+X), and foot (-Z)
    add_box_godot(bm_soft, -0.645, -0.585, 0.31, 0.595, -0.975, 0.34, mat_idx=B_PLAID, bevel=0.022, bevel_segs=2, smooth=True)
    add_box_godot(bm_soft,  0.585,  0.645, 0.31, 0.595, -0.975, 0.34, mat_idx=B_PLAID, bevel=0.022, bevel_segs=2, smooth=True)
    add_box_godot(bm_soft, -0.635,  0.635, 0.33, 0.595, -0.995, -0.93, mat_idx=B_PLAID, bevel=0.022, bevel_segs=2, smooth=True)

    # Subtle organic wrinkle waves on blanket surface
    for v in bm_soft.verts:
        # In Blender: v.co.y = -gz, v.co.z = gy
        if v.co.z > 0.55 and v.co.y > -0.35:
            wave = 0.008 * math.sin(v.co.x * 7.5 + v.co.y * 4.2) + 0.005 * math.cos(v.co.y * 9.0)
            v.co.z += wave

    # Two Plump Linen Pillows resting against headboard (Z = +0.62..+0.93)
    for px, yaw_deg in ((-0.285, 4.0), (0.285, -3.5)):
        pverts = add_ellipsoid(
            bm_soft,
            g2b(px, 0.665, 0.76),
            (0.275, 0.175, 0.095),
            rot_euler=(math.radians(-16.0), 0.0, math.radians(yaw_deg)),
            segs=18, rings=12, mat_idx=B_PILLOW, smooth=True
        )
        # Gently square/pinch pillow profile so it looks like a plush stitched pillow case
        c_b = g2b(px, 0.665, 0.76)
        for v in pverts:
            d = v.co - c_b
            v.co.x = c_b.x + math.copysign(abs(d.x) ** 0.88, d.x) * (0.275 ** 0.12)
            v.co.y = c_b.y + math.copysign(abs(d.y) ** 0.88, d.y) * (0.175 ** 0.12)

    finalize_bmesh_object("BedSoftBedding", bm_soft, soft_mats, uv_scale=1.1, force_smooth=True)

    export_glb_and_report(os.path.join(LODGE_OUT_DIR, "lodge_bed.glb"))


# ===========================================================================
# 5. WALL-MOUNTED 3-BOW TIMBER RACK (assets/models/lodge/bow_rack.glb)
# ===========================================================================

def build_bow_rack():
    reset_scene()

    m_walnut = make_pbr_material(
        "RackDarkWalnut", (0.20, 0.105, 0.052), roughness=0.38, pattern="wood",
        color_alt=(0.11, 0.055, 0.025), bump_strength=0.10, coat_weight=0.38, seed=501, tex_size=512
    )
    m_walnut_light = make_pbr_material(
        "RackWalnutTrim", (0.29, 0.16, 0.08), roughness=0.40, pattern="wood",
        color_alt=(0.18, 0.095, 0.045), bump_strength=0.10, coat_weight=0.32, seed=502
    )
    m_leather = make_pbr_material(
        "RackPegSuede", (0.32, 0.17, 0.08), roughness=0.78, pattern="leather",
        color_alt=(0.20, 0.10, 0.045), bump_strength=0.26, seed=503
    )
    m_brass = make_pbr_material(
        "RackPolishedBrass", (0.80, 0.62, 0.22), roughness=0.26, metallic=0.92,
        pattern="metal", color_alt=(0.64, 0.47, 0.14), bump_strength=0.06, seed=504
    )

    mats = [m_walnut, m_walnut_light, m_leather, m_brass]
    M_WAL, M_WLIGHT, M_LEATH, M_BRASS = range(4)

    bm = bmesh.new()

    # Exact Godot Y-up specs:
    #   Origin (0, 0, 0) centered against wall mounting plane (X = 0), protruding toward +X!
    #   Backboard: 1.45m wide along Z (-0.725..+0.725) x 1.38m tall along Y (-0.690..+0.690)
    #   3 pairs of sculpted leather-lined bow pegs protruding +0.16m along +X at:
    #     Top:    Y = +0.46m, Z = -0.34m and +0.34m
    #     Middle: Y =  0.00m, Z = -0.34m and +0.34m
    #     Bottom: Y = -0.46m, Z = -0.34m and +0.34m

    # 1. Carved Dark Walnut Backboard Panel (X = 0.000..0.028)
    add_box_godot(bm, 0.000, 0.026, -0.665, 0.665, -0.710, 0.710, mat_idx=M_WAL, bevel=0.008)
    # Routed stepped outer molding border reaching exact 1.45m (Z) x 1.38m (Y)
    add_box_godot(bm, 0.000, 0.036,  0.640,  0.690, -0.725,  0.725, mat_idx=M_WLIGHT, bevel=0.008)
    add_box_godot(bm, 0.000, 0.036, -0.690, -0.640, -0.725,  0.725, mat_idx=M_WLIGHT, bevel=0.008)
    add_box_godot(bm, 0.000, 0.036, -0.690,  0.690, -0.725, -0.675, mat_idx=M_WLIGHT, bevel=0.008)
    add_box_godot(bm, 0.000, 0.036, -0.690,  0.690,  0.675,  0.725, mat_idx=M_WLIGHT, bevel=0.008)

    # Two sturdy carved vertical walnut peg stiles at Z = -0.34m and Z = +0.34m
    for sz in (-0.34, 0.34):
        add_box_godot(bm, 0.020, 0.044, -0.635, 0.635, sz - 0.068, sz + 0.068, mat_idx=M_WLIGHT, bevel=0.009)
        # Decorative horizontal divider inlays between tiers
        for dy in (-0.23, 0.23):
            add_box_godot(bm, 0.022, 0.032, dy - 0.012, dy + 0.012, -0.66, 0.66, mat_idx=M_WLIGHT, bevel=0.004)

    # 2. Brass Corner Accents & Dome Rivets at all 4 corners
    for sy in (-1.0, 1.0):
        for sz in (-1.0, 1.0):
            cy = sy * 0.655
            cz = sz * 0.690
            # L-shaped brass corner bracket plate
            add_box_godot(bm, 0.032, 0.042, cy - 0.032, cy + 0.032, cz - 0.032, cz + 0.032, mat_idx=M_BRASS, bevel=0.003)
            add_box_godot(bm, 0.032, 0.041, cy - sy * 0.075, cy + sy * 0.025, cz - 0.018, cz + 0.018, mat_idx=M_BRASS, bevel=0.002)
            add_box_godot(bm, 0.032, 0.041, cy - 0.018, cy + 0.018, cz - sz * 0.075, cz + sz * 0.025, mat_idx=M_BRASS, bevel=0.002)
            # Raised brass dome stud
            add_ellipsoid(bm, g2b(0.043, cy, cz), (0.007, 0.011, 0.011), mat_idx=M_BRASS, segs=10, rings=6)

    # 3. 3 Pairs of Sculpted Wooden Leather-Lined Bow Pegs protruding +0.16m along +X!
    #    Exact local Godot heights: Top +0.46, Mid 0.00, Bottom -0.46 at Z = ±0.34m
    tier_heights = (0.46, 0.00, -0.46)
    for ty in tier_heights:
        for sz in (-0.34, 0.34):
            # Carved wooden rosette backing plate on stile
            add_box_godot(bm, 0.040, 0.054, ty - 0.048, ty + 0.048, sz - 0.048, sz + 0.048, mat_idx=M_WAL, bevel=0.009)
            # Sculpted J-hook wooden peg protruding +0.16m from backboard (X = 0.035 -> 0.195)
            # Saddle cradle sits right at Y = ty so resting bows sit cleanly at Y = ty!
            peg_pts = [
                (0.035, ty - 0.008, sz, 0.022, 0.024),
                (0.078, ty - 0.012, sz, 0.019, 0.020),
                (0.125, ty - 0.016, sz, 0.018, 0.018),  # Cradle valley (top surface at Y ≈ ty!)
                (0.162, ty - 0.006, sz, 0.017, 0.017),
                (0.185, ty + 0.018, sz, 0.015, 0.015),  # Upward retaining lip
                (0.195, ty + 0.034, sz, 0.012, 0.012),
            ]
            prings = []
            for px, py, pz, rx, ry in peg_pts:
                prings.append({
                    "pos": g2b(px, py, pz),
                    "rx": rx,
                    "ry": ry,
                    "mat_idx": M_WAL,
                    "up_hint": Vector((0, 1, 0)),
                })
            add_lofted_tube(bm, prings, segs=14, cap_start=True, cap_end=True, smooth=True)
            # Brass decorative cap button on tip of wooden peg
            add_ellipsoid(bm, g2b(0.196, ty + 0.036, sz), (0.006, 0.010, 0.010), mat_idx=M_BRASS, segs=10, rings=6)

            # Warm Suede Leather Liner Pad wrapped over the cradle saddle!
            leath_pts = [
                (0.082, ty - 0.010, sz, 0.021, 0.022),
                (0.125, ty - 0.014, sz, 0.0205, 0.021),
                (0.160, ty - 0.004, sz, 0.0195, 0.020),
            ]
            lrings = [
                {"pos": g2b(px, py, pz), "rx": rx, "ry": ry, "mat_idx": M_LEATH, "up_hint": Vector((0, 1, 0))}
                for px, py, pz, rx, ry in leath_pts
            ]
            add_lofted_tube(bm, lrings, segs=14, cap_start=True, cap_end=True, smooth=True)

        # 4. Small Brass Nameplate Plaque centered under each tier (Z = 0.0)
        py_plate = ty - 0.145
        add_box_godot(bm, 0.024, 0.034, py_plate - 0.028, py_plate + 0.028, -0.125, 0.125, mat_idx=M_BRASS, bevel=0.004)
        # Small corner brass tacks on nameplate
        for tz_pin in (-0.105, 0.105):
            add_ellipsoid(bm, g2b(0.035, py_plate, tz_pin), (0.003, 0.005, 0.005), mat_idx=M_BRASS, segs=8, rings=5)

    finalize_bmesh_object("BowRackMesh", bm, mats, uv_scale=1.8)
    export_glb_and_report(os.path.join(LODGE_OUT_DIR, "bow_rack.glb"))


# ===========================================================================
# Main Entrypoint
# ===========================================================================

if __name__ == "__main__":
    print("=== Timberline: Bowhunt - Generating Lodge & Bows 3D Assets ===")
    build_longbow()
    build_compound_bow()
    build_hunting_lodge()
    build_lodge_bed()
    build_bow_rack()
    print("\n=== All 5 Lodge & Bows Assets Generated Successfully ===")
