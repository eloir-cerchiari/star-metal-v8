#!/usr/bin/env python3
"""
STAR METAL V8 — Headless Blender 4.0 High-Craft 3D Vehicle Sculptor
Builds 5 beveled, smooth-shaded PBR .glb vehicle rigs matching the Nano Banana
concept designs, ready for Godot 4.8 (export_yup=True: Blender +Y -> Godot -Z forward,
Blender +Z -> Godot +Y up, Blender +X -> Godot +X right, wheels grounded at Z = 0).

Outputs:
  assets/models/fox78.glb
  assets/models/sweetwing.glb
  assets/models/coyotev8.glb
  assets/models/wolfzero.glb
  assets/models/darkminion.glb
"""

import math
import os
import sys
import bpy
import bmesh
from mathutils import Vector, Matrix, Euler

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
PROJECT_DIR = os.path.dirname(SCRIPT_DIR)
OUT_DIR = os.path.join(PROJECT_DIR, "assets", "models")
os.makedirs(OUT_DIR, exist_ok=True)


# =============================================================================
# SCENE & MATERIAL UTILITIES (BLENDER 4.0 SAFE)
# =============================================================================

def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    # Remove any orphan data blocks
    for coll in (bpy.data.objects, bpy.data.meshes, bpy.data.materials):
        for item in list(coll):
            coll.remove(item, do_unlink=True)


def make_mat(name, base_color, metallic=0.2, roughness=0.35, coat=0.0,
             emission_color=None, emission_strength=0.0):
    if name in bpy.data.materials:
        return bpy.data.materials[name]
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    if bsdf is not None:
        bsdf.inputs["Base Color"].default_value = (base_color[0], base_color[1], base_color[2], 1.0)
        bsdf.inputs["Metallic"].default_value = metallic
        bsdf.inputs["Roughness"].default_value = roughness
        if "Coat Weight" in bsdf.inputs:
            bsdf.inputs["Coat Weight"].default_value = coat
            bsdf.inputs["Coat Roughness"].default_value = 0.16
        elif "Clearcoat" in bsdf.inputs:
            bsdf.inputs["Clearcoat"].default_value = coat
        if emission_color is not None and emission_strength > 0.0:
            if "Emission Color" in bsdf.inputs:
                bsdf.inputs["Emission Color"].default_value = (
                    emission_color[0], emission_color[1], emission_color[2], 1.0
                )
            elif "Emission" in bsdf.inputs:
                bsdf.inputs["Emission"].default_value = (
                    emission_color[0], emission_color[1], emission_color[2], 1.0
                )
            if "Emission Strength" in bsdf.inputs:
                bsdf.inputs["Emission Strength"].default_value = emission_strength
    return mat


def make_empty(name, loc=(0, 0, 0), rot=(0, 0, 0), parent=None):
    obj = bpy.data.objects.new(name, None)
    obj.empty_display_type = 'PLAIN_AXES'
    obj.location = Vector(loc)
    obj.rotation_euler = Euler(rot, 'XYZ')
    bpy.context.scene.collection.objects.link(obj)
    if parent is not None:
        obj.parent = parent
    return obj


def finalize_mesh_obj(name, bm, mat, loc=(0, 0, 0), rot=(0, 0, 0), parent=None,
                      bevel=0.0, bevel_segs=2, smooth_angle_deg=38.0):
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new(name + "_Mesh")
    bm.to_mesh(mesh)
    bm.free()

    obj = bpy.data.objects.new(name, mesh)
    obj.location = Vector(loc)
    obj.rotation_euler = Euler(rot, 'XYZ')
    bpy.context.scene.collection.objects.link(obj)
    if parent is not None:
        obj.parent = parent

    if mat is not None:
        obj.data.materials.append(mat)

    # Set smooth shading on all faces, then preserve sharp creases via EdgeSplit
    if len(mesh.polygons) > 0:
        mesh.polygons.foreach_set("use_smooth", [True] * len(mesh.polygons))

    if bevel > 0.0005:
        bmod = obj.modifiers.new(name="Bevel", type='BEVEL')
        bmod.width = bevel
        bmod.segments = bevel_segs
        bmod.limit_method = 'ANGLE'
        bmod.angle_limit = math.radians(28.0)
        bmod.harden_normals = False

    if smooth_angle_deg < 179.0:
        es = obj.modifiers.new(name="EdgeSplit", type='EDGE_SPLIT')
        es.use_edge_angle = True
        es.split_angle = math.radians(smooth_angle_deg)

    return obj


# =============================================================================
# GEOMETRY SCULPTING PRIMITIVES (AUTOMOTIVE LOFT, BEVELED BOX, AIRFOIL, WHEELS)
# =============================================================================

def add_loft(name, sections, mat, parent=None, loc=(0, 0, 0), rot=(0, 0, 0),
             bevel=0.03, bevel_segs=2, smooth_angle_deg=42.0):
    """
    Sculpts a closed symmetrical automotive body from cross-section slices along Y.
    Each section is (y, [(x, z), ...]) where points define the RIGHT half (x >= 0)
    ordered from BOTTOM-CENTER -> RIGHT-SIDE -> TOP-CENTER, or full closed loop.
    All sections must have the same number of ring vertices after mirroring.
    """
    bm = bmesh.new()
    rings = []
    for (y, half_pts) in sections:
        # Build full closed loop: start at first pt (x=0 bottom), up right side to top (x=0),
        # then down left side mirrored (-x, z) back toward bottom.
        full_pts = []
        for (x, z) in half_pts:
            full_pts.append((x, y, z))
        # Mirror interior points (skip first and last if x == 0)
        rev = list(reversed(half_pts))
        for i, (x, z) in enumerate(rev):
            if abs(x) < 1e-5:
                continue
            full_pts.append((-x, y, z))
        ring = [bm.verts.new(Vector(p)) for p in full_pts]
        rings.append(ring)

    n_ring = len(rings[0])
    for r_idx in range(len(rings) - 1):
        r0 = rings[r_idx]
        r1 = rings[r_idx + 1]
        for i in range(n_ring):
            ni = (i + 1) % n_ring
            try:
                bm.faces.new((r0[i], r0[ni], r1[ni], r1[i]))
            except ValueError:
                pass

    # Cap front and back
    try:
        bm.faces.new(list(reversed(rings[0])))
    except ValueError:
        pass
    try:
        bm.faces.new(rings[-1])
    except ValueError:
        pass

    return finalize_mesh_obj(name, bm, mat, loc=loc, rot=rot, parent=parent,
                             bevel=bevel, bevel_segs=bevel_segs, smooth_angle_deg=smooth_angle_deg)


def add_box(name, size, loc, mat, rot_deg=(0, 0, 0), parent=None, bevel=0.025,
            bevel_segs=2, smooth_angle_deg=35.0):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    scale_m = Matrix.Diagonal((size[0], size[1], size[2], 1.0))
    bmesh.ops.transform(bm, matrix=scale_m, verts=bm.verts)
    rot = tuple(math.radians(a) for a in rot_deg)
    return finalize_mesh_obj(name, bm, mat, loc=loc, rot=rot, parent=parent,
                             bevel=bevel, bevel_segs=bevel_segs, smooth_angle_deg=smooth_angle_deg)


def add_cyl(name, r_top, r_bot, depth, segs, loc, mat, rot_deg=(0, 0, 0),
            parent=None, bevel=0.0, smooth_angle_deg=44.0):
    bm = bmesh.new()
    bmesh.ops.create_cone(
        bm,
        cap_ends=True,
        cap_tris=False,
        segments=segs,
        radius1=r_bot,
        radius2=r_top,
        depth=depth,
    )
    rot = tuple(math.radians(a) for a in rot_deg)
    return finalize_mesh_obj(name, bm, mat, loc=loc, rot=rot, parent=parent,
                             bevel=bevel, bevel_segs=1, smooth_angle_deg=smooth_angle_deg)


def add_sphere(name, radius, scale, loc, mat, segs=16, rings=10, parent=None,
               rot_deg=(0, 0, 0), smooth_angle_deg=65.0):
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=segs, v_segments=rings, radius=radius)
    scale_m = Matrix.Diagonal((scale[0], scale[1], scale[2], 1.0))
    bmesh.ops.transform(bm, matrix=scale_m, verts=bm.verts)
    rot = tuple(math.radians(a) for a in rot_deg)
    return finalize_mesh_obj(name, bm, mat, loc=loc, rot=rot, parent=parent,
                             bevel=0.0, smooth_angle_deg=smooth_angle_deg)


def add_airfoil_wing(name, side, span, root_y_front, root_y_back, tip_y_front, tip_y_back,
                     root_h, tip_h, tip_z, mat, parent=None, loc=(0, 0, 0), bevel=0.018):
    """Sculpted hexagonal-profile airfoil swept wing extending along +X (side=+1) or -X (side=-1)."""
    bm = bmesh.new()

    def ring_verts(x, yf, yb, h, z_off):
        ym = yf * 0.65 + yb * 0.35
        hh = h * 0.5
        pts = [
            (x, yf, z_off),                 # sharp leading edge
            (x, ym, z_off + hh),            # upper camber crest
            (x, yb, z_off + hh * 0.30),     # upper trailing edge
            (x, yb, z_off - hh * 0.30),     # lower trailing edge
            (x, ym, z_off - hh * 0.85),     # lower camber
        ]
        return [bm.verts.new(Vector(p)) for p in pts]

    r0 = ring_verts(0.0, root_y_front, root_y_back, root_h, 0.0)
    r1 = ring_verts(side * span, tip_y_front, tip_y_back, tip_h, tip_z)
    n = len(r0)
    for i in range(n):
        ni = (i + 1) % n
        if side > 0:
            bm.faces.new((r0[i], r0[ni], r1[ni], r1[i]))
        else:
            bm.faces.new((r0[i], r1[i], r1[ni], r0[ni]))
    bm.faces.new(list(reversed(r0)) if side > 0 else r0)
    bm.faces.new(r1 if side > 0 else list(reversed(r1)))
    return finalize_mesh_obj(name, bm, mat, loc=loc, parent=parent,
                             bevel=bevel, bevel_segs=1, smooth_angle_deg=36.0)


def build_detailed_wheel(name, pos, side, radius, width, mat_tire, mat_rim, mat_accent,
                         parent, chunky_tread=True, hover_glow_mat=None):
    """
    Creates Wheel_<ID> pivot -> <name>_Spin child with a REAL hollow revolved rubber tire
    (never covering the rim!), subtle tread ribs, deep-dish metallic rim barrel,
    5 clearly visible sculpted alloy spokes, dark brake rotor, hubcap, and optional
    underside hover thruster disc. Bottom of tire touches Z = 0 when pos[2] == radius.
    """
    pivot = make_empty(name, loc=pos, parent=parent)
    spinner = make_empty(name + "_Spin", loc=(0, 0, 0), parent=pivot)

    # 1. Real hollow revolved rubber tire profile (revolved around X axis)
    segs = 20
    hw = width * 0.50
    r_out = radius * 0.99
    r_sh = radius * 0.93
    r_in = radius * 0.60
    # Cross-section (x, radial_r) ordered CCW around the hollow tire tube
    prof = [
        (-hw * 0.86, r_in),
        (-hw,        r_in + (r_sh - r_in) * 0.35),
        (-hw,        r_sh),
        (-hw * 0.82, r_out),
        ( hw * 0.82, r_out),
        ( hw,        r_sh),
        ( hw,        r_in + (r_sh - r_in) * 0.35),
        ( hw * 0.86, r_in),
    ]
    bm_tire = bmesh.new()
    rings = []
    for i in range(segs):
        ang = (2.0 * math.pi * i) / segs
        ca, sa = math.cos(ang), math.sin(ang)
        ring = [bm_tire.verts.new(Vector((px, ca * pr, sa * pr))) for (px, pr) in prof]
        rings.append(ring)
    np = len(prof)
    for i in range(segs):
        r0 = rings[i]
        r1 = rings[(i + 1) % segs]
        for j in range(np):
            nj = (j + 1) % np
            bm_tire.faces.new((r0[j], r0[nj], r1[nj], r1[j]))
    finalize_mesh_obj(name + "_Tire", bm_tire, mat_tire, parent=spinner, bevel=0.0, smooth_angle_deg=50.0)

    # 2. Subtle molded off-road tread ribs flush on outer tire crown
    if chunky_tread:
        lug_count = 14
        lug_w = width * 0.72
        lug_h = radius * 0.038
        lug_t = (2.0 * math.pi * radius / lug_count) * 0.36
        bm_lugs = bmesh.new()
        for i in range(lug_count):
            ang = (2.0 * math.pi * i) / lug_count
            cy = math.cos(ang) * (r_out - lug_h * 0.20)
            cz = math.sin(ang) * (r_out - lug_h * 0.20)
            mat_xform = Matrix.Translation((0.0, cy, cz)) @ Matrix.Rotation(-ang, 4, 'X') @ Matrix.Diagonal((lug_w, lug_h * 1.4, lug_t, 1.0))
            bmesh.ops.create_cube(bm_lugs, size=1.0, matrix=mat_xform)
        finalize_mesh_obj(name + "_Treads", bm_lugs, mat_tire, parent=spinner, bevel=0.0, smooth_angle_deg=30.0)

    # 3. Deep-dish outer alloy rim lip (hollow ring so spokes sit recessed inside!)
    rim_r = r_in * 1.03
    rim_in = rim_r * 0.84
    rim_prof = [
        (-hw * 0.65, rim_in),
        ( hw * 0.78, rim_in),
        ( hw * 0.84, rim_r),
        (-hw * 0.65, rim_r),
    ]
    bm_rim = bmesh.new()
    rrings = []
    for i in range(18):
        ang = (2.0 * math.pi * i) / 18
        ca, sa = math.cos(ang), math.sin(ang)
        rrings.append([bm_rim.verts.new(Vector((px * side, ca * pr, sa * pr))) for (px, pr) in rim_prof])
    for i in range(18):
        r0 = rrings[i]
        r1 = rrings[(i + 1) % 18]
        for j in range(4):
            nj = (j + 1) % 4
            if side > 0:
                bm_rim.faces.new((r0[j], r0[nj], r1[nj], r1[j]))
            else:
                bm_rim.faces.new((r0[j], r1[j], r1[nj], r0[nj]))
    finalize_mesh_obj(name + "_RimLip", bm_rim, mat_rim, parent=spinner, bevel=0.0, smooth_angle_deg=42.0)

    # 4. Dark recessed brake disc backing behind spokes
    add_cyl(name + "_BrakeDisc", rim_in * 0.96, rim_in * 0.96, width * 0.14, 16,
            (-side * hw * 0.18, 0, 0), mat_tire, rot_deg=(0, 90, 0), parent=spinner)

    # 5. Five clearly visible sculpted alloy spokes on the outer face
    bm_spokes = bmesh.new()
    outer_x = side * (hw * 0.34)
    for i in range(5):
        ang = (2.0 * math.pi * i) / 5.0
        sy = math.cos(ang) * (rim_in * 0.50)
        sz = math.sin(ang) * (rim_in * 0.50)
        m = Matrix.Translation((outer_x, sy, sz)) @ Matrix.Rotation(ang, 4, 'X') @ Matrix.Diagonal((width * 0.14, rim_in * 0.94, rim_in * 0.24, 1.0))
        bmesh.ops.create_cube(bm_spokes, size=1.0, matrix=m)
    finalize_mesh_obj(name + "_Spokes", bm_spokes, mat_rim, parent=spinner, bevel=0.008)

    # 6. Center lug hubcap
    add_cyl(name + "_Hub", rim_r * 0.26, rim_r * 0.30, width * 0.26, 12,
            (side * hw * 0.36, 0, 0), mat_accent, rot_deg=(0, 90, 0), parent=spinner)

    # 7. Optional glowing hover thruster ring on inner wheel face (for Sweet Wing Hover Jet Mode)
    if hover_glow_mat is not None:
        add_cyl(name + "_HoverCore", rim_r * 0.78, rim_r * 0.78, 0.10, 14,
                (-side * hw * 0.78, 0, 0), hover_glow_mat, rot_deg=(0, 90, 0), parent=spinner)

    return pivot


def add_wheel_arch_flare(name, pos, side, radius, depth, thickness, mat, parent, max_arc_deg=160.0):
    """Sculpted low-profile bolted fender flare tightly framing a wheel well without protruding above hood."""
    bm = bmesh.new()
    segs = 6
    r_in = radius + 0.05
    r_out = r_in + thickness
    start_deg = (180.0 - max_arc_deg) * 0.5
    for i in range(segs):
        a0 = math.radians(start_deg + (max_arc_deg * i) / segs)
        a1 = math.radians(start_deg + (max_arc_deg * (i + 1)) / segs)
        x0 = 0.0
        x1 = side * depth
        # Compress Z slightly so arch hugs fender shoulder cleanly
        z_scale = 0.82
        p0 = bm.verts.new(Vector((x0, math.cos(a0) * r_in, math.sin(a0) * r_in * z_scale)))
        p1 = bm.verts.new(Vector((x0, math.cos(a1) * r_in, math.sin(a1) * r_in * z_scale)))
        p2 = bm.verts.new(Vector((x1, math.cos(a1) * r_out, math.sin(a1) * r_out * z_scale)))
        p3 = bm.verts.new(Vector((x1, math.cos(a0) * r_out, math.sin(a0) * r_out * z_scale)))
        q0 = bm.verts.new(Vector((x0, math.cos(a0) * r_out, math.sin(a0) * r_out * z_scale)))
        q1 = bm.verts.new(Vector((x0, math.cos(a1) * r_out, math.sin(a1) * r_out * z_scale)))
        if side > 0:
            bm.faces.new((p0, p1, p2, p3))
            bm.faces.new((p3, p2, q1, q0))
        else:
            bm.faces.new((p0, p3, p2, p1))
            bm.faces.new((p3, q0, q1, p2))
    return finalize_mesh_obj(name, bm, mat, loc=pos, parent=parent, bevel=0.012, smooth_angle_deg=35.0)


def _join_meshes_per_parent():
    """Apply modifiers and join all direct MESH children of each animated Empty container
    into a single multi-material mesh, cutting Godot draw calls from ~45 to ~7 per vehicle."""
    groups = {}
    for obj in list(bpy.data.objects):
        if obj.type != 'MESH':
            continue
        p = obj.parent
        key = p.name if p is not None else "__ROOT__"
        groups.setdefault(key, []).append(obj)

    for key, objs in groups.items():
        if not objs:
            continue
        # Convert modifiers on every object first
        bpy.ops.object.select_all(action='DESELECT')
        for o in objs:
            o.select_set(True)
        bpy.context.view_layer.objects.active = objs[0]
        bpy.ops.object.convert(target='MESH')
        if len(objs) > 1:
            bpy.ops.object.join()
        merged = bpy.context.view_layer.objects.active
        merged.name = f"{key}_Geo"


def export_glb(filepath):
    _join_meshes_per_parent()
    bpy.context.view_layer.update()
    bpy.ops.export_scene.gltf(
        filepath=filepath,
        export_format='GLB',
        export_yup=True,
        export_apply=True,
        export_materials='EXPORT',
        export_normals=True,
        export_tangents=False,
        export_texcoords=True,
        export_extras=False,
        export_lights=False,
        export_cameras=False,
    )
    tri_count = 0
    mesh_nodes = 0
    depsgraph = bpy.context.evaluated_depsgraph_get()
    for obj in bpy.data.objects:
        if obj.type == 'MESH':
            mesh_nodes += 1
            ev = obj.evaluated_get(depsgraph)
            me = ev.to_mesh()
            me.calc_loop_triangles()
            tri_count += len(me.loop_triangles)
            ev.to_mesh_clear()
    sz_kb = os.path.getsize(filepath) / 1024.0
    print(f"[BLENDER] Exported {os.path.basename(filepath):16s} | {mesh_nodes:2d} mesh nodes | {tri_count:5d} tris | {sz_kb:6.1f} KB")


# =============================================================================
# 1. FOX-78 ARWING — 1978 DeLorean Retro Wedge Coupe + Star Fox G-Diffuser Wings
# =============================================================================

def build_fox78():
    clear_scene()
    root = make_empty("BodyRoot")

    # Materials (rich automotive contrast under warm sunset lighting)
    mat_body = make_mat("Mat_PaintBody", (0.76, 0.79, 0.84), metallic=0.38, roughness=0.26, coat=0.80)
    mat_accent = make_mat("Mat_PaintAccent", (0.06, 0.24, 0.68), metallic=0.45, roughness=0.26, coat=0.70)
    mat_trim = make_mat("Mat_PaintTrim", (0.98, 0.58, 0.08), metallic=0.35, roughness=0.28, coat=0.55)
    mat_dark = make_mat("Mat_DarkSteel", (0.05, 0.055, 0.07), metallic=0.68, roughness=0.42)
    mat_chrome = make_mat("Mat_Chrome", (0.78, 0.82, 0.88), metallic=0.92, roughness=0.18)
    mat_tire = make_mat("Mat_Tire", (0.022, 0.022, 0.026), metallic=0.0, roughness=0.92)
    mat_glass = make_mat("Mat_Glass", (0.02, 0.08, 0.14), metallic=0.18, roughness=0.05, coat=0.95,
                         emission_color=(0.06, 0.36, 0.56), emission_strength=0.14)
    mat_cyan = make_mat("Mat_EmCyan", (0.25, 0.92, 1.0), metallic=0.1, roughness=0.2,
                        emission_color=(0.25, 0.94, 1.0), emission_strength=3.6)
    mat_red = make_mat("Mat_EmRed", (1.0, 0.20, 0.12), metallic=0.1, roughness=0.2,
                       emission_color=(1.0, 0.22, 0.10), emission_strength=3.2)
    mat_amber = make_mat("Mat_EmAmber", (1.0, 0.68, 0.14), metallic=0.1, roughness=0.2,
                         emission_color=(1.0, 0.68, 0.14), emission_strength=2.8)

    # Sculpted DeLorean wedge fuselage lofted along Y (-2.45 rear -> +2.85 nose)
    sections = [
        # y, [(x, z) from bottom-center -> outer rocker -> beltline -> upper deck/roof -> top-center]
        (-2.42, [(0.0, 0.44), (0.98, 0.46), (1.14, 0.72), (1.08, 1.08), (0.86, 1.20), (0.0, 1.20)]),
        (-1.85, [(0.0, 0.40), (1.08, 0.42), (1.26, 0.74), (1.20, 1.12), (0.82, 1.34), (0.0, 1.36)]),
        (-0.85, [(0.0, 0.38), (1.10, 0.40), (1.26, 0.74), (1.16, 1.10), (0.76, 1.52), (0.0, 1.54)]),
        (0.15,  [(0.0, 0.38), (1.10, 0.40), (1.24, 0.74), (1.14, 1.08), (0.74, 1.50), (0.0, 1.52)]),
        (0.95,  [(0.0, 0.38), (1.08, 0.40), (1.24, 0.72), (1.14, 1.04), (0.88, 1.08), (0.0, 1.10)]),
        (1.85,  [(0.0, 0.38), (1.06, 0.40), (1.22, 0.68), (1.12, 0.94), (0.84, 0.96), (0.0, 0.96)]),
        (2.58,  [(0.0, 0.38), (0.96, 0.40), (1.10, 0.58), (0.98, 0.76), (0.68, 0.78), (0.0, 0.78)]),
        (2.85,  [(0.0, 0.40), (0.78, 0.42), (0.90, 0.52), (0.80, 0.62), (0.48, 0.64), (0.0, 0.65)]),
    ]
    add_loft("ChassisHull", sections, mat_body, parent=root, bevel=0.032, bevel_segs=2, smooth_angle_deg=38.0)

    # Dark armored undertray + front blue chin splitter
    add_box("Undertray", (2.05, 4.95, 0.22), (0.0, 0.15, 0.34), mat_dark, parent=root, bevel=0.02)
    add_box("FrontSplitter", (2.28, 0.55, 0.18), (0.0, 2.66, 0.38), mat_accent, rot_deg=(-8, 0, 0), parent=root, bevel=0.025)
    add_box("NoseBlueBand", (2.04, 0.36, 0.20), (0.0, 2.74, 0.57), mat_accent, rot_deg=(-16, 0, 0), parent=root, bevel=0.02)
    add_box("NoseAmberStripe", (1.96, 0.14, 0.05), (0.0, 2.52, 0.76), mat_trim, rot_deg=(-14, 0, 0), parent=root, bevel=0.01)

    # Hood blue center stripe + twin matte-black hood vents + flush trapezoidal fender brows
    add_box("HoodBlueStripe", (0.58, 1.55, 0.05), (0.0, 1.78, 0.98), mat_accent, rot_deg=(-10, 0, 0), parent=root, bevel=0.01)
    for sx in (-1.0, 1.0):
        add_box(f"HoodVent_{'R' if sx > 0 else 'L'}", (0.42, 0.48, 0.06), (sx * 0.56, 1.32, 1.05), mat_dark, rot_deg=(-10, 0, 0), parent=root, bevel=0.01)
        # Recessed glowing cyan twin LED headlights
        add_box(f"Headlight_{'R' if sx > 0 else 'L'}", (0.46, 0.12, 0.11), (sx * 0.64, 2.84, 0.58), mat_cyan, rot_deg=(-12, 0, sx * -8), parent=root, bevel=0.01)
        # Blue side skirt + flush wheel-arch fender lips (hugging body height cleanly!)
        add_box(f"SideSkirt_{'R' if sx > 0 else 'L'}", (0.14, 2.02, 0.22), (sx * 1.18, 0.05, 0.42), mat_accent, parent=root, bevel=0.02)
        add_box(f"FenderLipF_{'R' if sx > 0 else 'L'}", (0.18, 0.88, 0.08), (sx * 1.24, 1.65, 0.95), mat_dark, rot_deg=(-8, 0, 0), parent=root, bevel=0.012)
        add_box(f"FenderLipR_{'R' if sx > 0 else 'L'}", (0.20, 0.96, 0.09), (sx * 1.26, -1.48, 1.06), mat_dark, rot_deg=(4, 0, 0), parent=root, bevel=0.012)

    # Sloped dark glass windshield + side cabin windows
    add_box("Windshield", (1.66, 0.98, 0.08), (0.0, 0.62, 1.31), mat_glass, rot_deg=(-31, 0, 0), parent=root, bevel=0.015)
    for sx in (-1.0, 1.0):
        add_box(f"SideWindow_{'R' if sx > 0 else 'L'}", (0.08, 1.22, 0.36), (sx * 0.98, -0.25, 1.33), mat_glass, rot_deg=(0, sx * -32, 0), parent=root, bevel=0.01)

    # Iconic DeLorean rear slatted black louvers (7 angled slats down the fastback!)
    for i in range(7):
        t = i / 6.0
        ly = -0.82 - t * 1.35
        lz = 1.50 - t * 0.27
        lw = 1.48 + t * 0.24
        add_box(f"Louver_{i}", (lw, 0.14, 0.045), (0.0, ly, lz), mat_dark, rot_deg=(12, 0, 0), parent=root, bevel=0.008)

    # Rear ducktail spoiler lip, segmented amber/red tail light bar, and rear diffuser fins
    add_box("RearSpoilerLip", (1.92, 0.22, 0.10), (0.0, -2.38, 1.24), mat_body, rot_deg=(12, 0, 0), parent=root, bevel=0.015)
    add_box("RearFascia", (2.06, 0.14, 0.42), (0.0, -2.44, 0.88), mat_dark, parent=root, bevel=0.015)
    for sx in (-1.0, 1.0):
        add_box(f"TailLightRed_{'R' if sx > 0 else 'L'}", (0.58, 0.08, 0.11), (sx * 0.66, -2.50, 0.96), mat_red, parent=root, bevel=0.008)
        add_box(f"TailLightAmb_{'R' if sx > 0 else 'L'}", (0.56, 0.08, 0.08), (sx * 0.66, -2.50, 0.84), mat_amber, parent=root, bevel=0.008)
    for dx in (-0.75, -0.35, 0.0, 0.35, 0.75):
        add_box(f"DiffuserFin_{dx:.2f}", (0.06, 0.42, 0.22), (dx, -2.35, 0.38), mat_dark, parent=root, bevel=0.008)

    # Twin rear plasma afterburner nozzles + Thruster_0/1 markers
    for idx, sx in enumerate((-1.0, 1.0)):
        nx = sx * 0.52
        add_cyl(f"Nozzle_{idx}", 0.24, 0.28, 0.44, 16, (nx, -2.44, 0.58), mat_dark, rot_deg=(90, 0, 0), parent=root, bevel=0.015)
        add_cyl(f"NozzleCore_{idx}", 0.19, 0.19, 0.12, 16, (nx, -2.62, 0.58), mat_cyan, rot_deg=(90, 0, 0), parent=root)
        make_empty(f"Thruster_{idx}", loc=(nx, -2.68, 0.58), parent=root)

    # 4 grounded off-road tires (Z center == radius so tires touch Z = 0!)
    build_detailed_wheel("Wheel_FL", (-1.28, 1.65, 0.48), -1.0, 0.48, 0.46, mat_tire, mat_chrome, mat_dark, root, chunky_tread=True)
    build_detailed_wheel("Wheel_FR", ( 1.28, 1.65, 0.48),  1.0, 0.48, 0.46, mat_tire, mat_chrome, mat_dark, root, chunky_tread=True)
    build_detailed_wheel("Wheel_RL", (-1.32, -1.48, 0.52), -1.0, 0.52, 0.54, mat_tire, mat_chrome, mat_dark, root, chunky_tread=True)
    build_detailed_wheel("Wheel_RR", ( 1.32, -1.48, 0.52),  1.0, 0.52, 0.54, mat_tire, mat_chrome, mat_dark, root, chunky_tread=True)

    # Iconic Star Fox G-Diffuser side mounts & folding wings (Wing_L / Wing_R)
    for sx, tag in ((-1.0, "L"), (1.0, "R")):
        # Sleek angled blue/white G-Diffuser shoulder nacelle + swept triangular dorsal fin
        add_box(f"GDiffuserPod_{tag}", (0.28, 1.15, 0.34), (sx * 1.24, -0.56, 0.88), mat_accent, rot_deg=(0, 0, sx * 6), parent=root, bevel=0.02)
        fin_obj = add_airfoil_wing(
            f"GDiffuserDorsalFin_{tag}", sx, 0.96, 0.52, -0.58, -0.45, -0.92,
            0.14, 0.05, 0.0, mat_accent, parent=root, loc=(sx * 1.18, -0.78, 1.02), bevel=0.01
        )
        fin_obj.rotation_euler = Euler((0.0, sx * math.radians(-68.0), 0.0), 'XYZ')
        add_box(f"GDiffuserAmberTrim_{tag}", (0.09, 0.58, 0.10), (sx * 1.38, -1.08, 1.56), mat_trim, rot_deg=(-22, sx * 22, 0), parent=root, bevel=0.008)

        # Animated unfolding delta wing pivot!
        wp = make_empty(f"Wing_{tag}", loc=(sx * 1.18, -0.45, 0.88), parent=root)
        add_airfoil_wing(f"MainWing_{tag}", sx, 3.15, 0.72, -1.05, -0.10, -1.20, 0.22, 0.08, -0.04, mat_body, parent=wp, bevel=0.015)
        add_airfoil_wing(f"AccentWing_{tag}", sx, 2.55, 0.25, -0.68, -0.18, -0.95, 0.26, 0.10, 0.02, mat_accent, parent=wp, bevel=0.012)
        # Upturned glowing cyan winglet + wingtip laser cannon
        add_box(f"Winglet_{tag}", (0.12, 0.82, 0.44), (sx * 3.18, -0.66, 0.14), mat_body, rot_deg=(-12, sx * 26, 0), parent=wp, bevel=0.01)
        add_box(f"WingtipGlow_{tag}", (0.14, 0.64, 0.08), (sx * 3.24, -0.64, 0.30), mat_cyan, rot_deg=(-12, sx * 26, 0), parent=wp, bevel=0.006)
        add_cyl(f"WingCannon_{tag}", 0.09, 0.12, 1.65, 10, (sx * 2.15, 0.18, -0.14), mat_dark, rot_deg=(90, 0, 0), parent=wp)
        add_cyl(f"WingMuzzle_{tag}", 0.11, 0.11, 0.14, 10, (sx * 2.15, 1.02, -0.14), mat_cyan, rot_deg=(90, 0, 0), parent=wp)

    export_glb(os.path.join(OUT_DIR, "fox78.glb"))


# =============================================================================
# 2. SWEET WING — Armored Battle Ice-Cream Truck + Flaming Clown Mask Turret
# =============================================================================

def build_sweetwing():
    clear_scene()
    root = make_empty("BodyRoot")

    mat_body = make_mat("Mat_PaintBody", (0.92, 0.88, 0.79), metallic=0.14, roughness=0.42, coat=0.35)
    mat_accent = make_mat("Mat_PaintAccent", (0.80, 0.14, 0.18), metallic=0.18, roughness=0.38, coat=0.40)
    mat_trim = make_mat("Mat_PaintTrim", (0.98, 0.72, 0.14), metallic=0.25, roughness=0.38)
    mat_rust = make_mat("Mat_RustSteel", (0.30, 0.24, 0.20), metallic=0.72, roughness=0.62)
    mat_dark = make_mat("Mat_DarkSteel", (0.13, 0.13, 0.15), metallic=0.70, roughness=0.50)
    mat_chrome = make_mat("Mat_Chrome", (0.82, 0.84, 0.88), metallic=0.92, roughness=0.20)
    mat_tire = make_mat("Mat_Tire", (0.022, 0.022, 0.026), metallic=0.0, roughness=0.92)
    mat_glass = make_mat("Mat_Glass", (0.08, 0.16, 0.22), metallic=0.3, roughness=0.12)
    mat_head = make_mat("Mat_Headlight", (1.0, 0.90, 0.62), emission_color=(1.0, 0.90, 0.62), emission_strength=3.2)
    mat_red = make_mat("Mat_EmRed", (1.0, 0.16, 0.14), emission_color=(1.0, 0.16, 0.14), emission_strength=3.0)
    mat_orange = make_mat("Mat_EmOrange", (1.0, 0.36, 0.04), emission_color=(1.0, 0.34, 0.03), emission_strength=2.1)
    mat_yellow = make_mat("Mat_EmYellow", (1.0, 0.78, 0.12), emission_color=(1.0, 0.76, 0.10), emission_strength=2.5)
    mat_siren_r = make_mat("Mat_SirenRed", (1.0, 0.14, 0.16), emission_color=(1.0, 0.14, 0.16), emission_strength=3.8)
    mat_siren_c = make_mat("Mat_SirenCyan", (0.18, 0.90, 1.0), emission_color=(0.18, 0.90, 1.0), emission_strength=3.8)
    mat_clown = make_mat("Mat_ClownMetal", (0.92, 0.90, 0.88), metallic=0.45, roughness=0.28, coat=0.55)

    # Rounded-bevel armored step-van body lofted along Y (-2.65 rear -> +2.78 front grille)
    sections = [
        (-2.65, [(0.0, 0.68), (1.18, 0.72), (1.28, 1.15), (1.26, 2.48), (1.02, 2.74), (0.0, 2.78)]),
        (1.25,  [(0.0, 0.66), (1.22, 0.70), (1.30, 1.15), (1.26, 2.50), (1.02, 2.76), (0.0, 2.80)]),
        (1.92,  [(0.0, 0.66), (1.20, 0.70), (1.28, 1.15), (1.22, 2.42), (0.96, 2.66), (0.0, 2.70)]),
        (2.15,  [(0.0, 0.68), (1.18, 0.72), (1.24, 1.12), (1.16, 1.66), (0.96, 1.72), (0.0, 1.74)]),
        (2.74,  [(0.0, 0.70), (1.12, 0.74), (1.16, 1.10), (1.08, 1.54), (0.86, 1.58), (0.0, 1.60)]),
    ]
    add_loft("VanBody", sections, mat_body, parent=root, bevel=0.05, bevel_segs=2, smooth_angle_deg=38.0)

    # Twin bold crimson stripes running up hood, roof, and along flanks
    for sx in (-1.0, 1.0):
        add_box(f"RoofStripe_{'R' if sx > 0 else 'L'}", (0.24, 3.65, 0.06), (sx * 0.24, -0.55, 2.81), mat_accent, parent=root, bevel=0.01)
        add_box(f"HoodStripe_{'R' if sx > 0 else 'L'}", (0.24, 0.72, 0.06), (sx * 0.24, 2.38, 1.69), mat_accent, rot_deg=(-14, 0, 0), parent=root, bevel=0.01)
        add_box(f"SideStripe_{'R' if sx > 0 else 'L'}", (0.06, 4.45, 0.22), (sx * 1.31, -0.35, 1.38), mat_accent, parent=root, bevel=0.01)
        # Heavy arched wheel wells
        add_wheel_arch_flare(f"Flare_F{'R' if sx > 0 else 'L'}", (sx * 1.16, 1.68, 0.64), sx, 0.66, 0.28, 0.14, mat_dark, root)
        add_wheel_arch_flare(f"Flare_R{'R' if sx > 0 else 'L'}", (sx * 1.20, -1.62, 0.64), sx, 0.66, 0.28, 0.14, mat_dark, root)

    # Iconic striped ice-cream awning on the right side (+X)
    awning_y0 = -1.65
    for i in range(7):
        ay = awning_y0 + i * 0.26
        am = mat_accent if (i % 2 == 0) else mat_body
        add_box(f"AwningSlat_{i}", (0.58, 0.25, 0.06), (1.52, ay, 2.32), am, rot_deg=(0, 26, 0), parent=root, bevel=0.008)
    # Serving window dark recess under awning
    add_box("ServingWindow", (0.10, 1.65, 0.78), (1.28, -0.88, 1.88), mat_glass, parent=root, bevel=0.01)

    # Slatted armored steel windshield + chrome front grille + quad headlights
    add_box("WindshieldGlass", (2.06, 0.12, 0.72), (0.0, 2.02, 2.15), mat_glass, rot_deg=(-16, 0, 0), parent=root, bevel=0.015)
    for slat_z in (1.92, 2.07, 2.22, 2.37):
        add_box(f"WindshieldBar_{slat_z:.2f}", (2.14, 0.10, 0.05), (0.0, 2.09 - (slat_z - 1.92) * 0.28, slat_z), mat_dark, rot_deg=(-16, 0, 0), parent=root, bevel=0.008)
    add_box("FrontGrille", (1.38, 0.14, 0.62), (0.0, 2.76, 1.18), mat_dark, parent=root, bevel=0.02)
    for gz in (1.02, 1.14, 1.26, 1.38):
        add_box(f"GrilleBar_{gz:.2f}", (1.32, 0.10, 0.04), (0.0, 2.81, gz), mat_chrome, parent=root, bevel=0.005)
    for sx in (-1.0, 1.0):
        add_cyl(f"Headlight_{'R' if sx > 0 else 'L'}", 0.15, 0.15, 0.12, 12, (sx * 0.90, 2.76, 1.26), mat_head, rot_deg=(90, 0, 0), parent=root)
        add_box(f"TailLight_{'R' if sx > 0 else 'L'}", (0.28, 0.10, 0.42), (sx * 0.94, -2.68, 1.24), mat_red, parent=root, bevel=0.01)
        # Armored side exhaust pipe curving up behind front wheel
        add_cyl(f"ExhaustPipe_{'R' if sx > 0 else 'L'}", 0.09, 0.09, 1.15, 10, (sx * 1.36, 0.25, 1.28), mat_dark, rot_deg=(58, 0, 0), parent=root)

    # Massive spiked rusted V-wedge front plow + hazard stripe bar!
    for sx in (-1.0, 1.0):
        add_box(f"PlowWing_{'R' if sx > 0 else 'L'}", (1.46, 0.20, 0.86), (sx * 0.68, 3.16, 0.66), mat_rust, rot_deg=(-22, 0, sx * -16), parent=root, bevel=0.02)
        add_box(f"PlowHazard_{'R' if sx > 0 else 'L'}", (1.42, 0.14, 0.12), (sx * 0.68, 3.06, 1.04), mat_trim, rot_deg=(-22, 0, sx * -16), parent=root, bevel=0.01)
    # 6 wicked steel spikes along the plow edge
    for i, sx_pos in enumerate((-1.22, -0.74, -0.26, 0.26, 0.74, 1.22)):
        py = 3.46 - abs(sx_pos) * 0.24
        add_cyl(f"PlowSpike_{i}", 0.0, 0.11, 0.44, 6, (sx_pos, py, 0.40), mat_chrome, rot_deg=(105, 0, 0), parent=root)

    # Rooftop siren lightbar
    add_box("SirenBarBase", (1.35, 0.26, 0.10), (0.0, 1.28, 2.82), mat_dark, parent=root, bevel=0.01)
    add_box("SirenRed", (0.46, 0.22, 0.18), (-0.40, 1.28, 2.94), mat_siren_r, parent=root, bevel=0.015)
    add_box("SirenCyan", (0.46, 0.22, 0.18), (0.40, 1.28, 2.94), mat_siren_c, parent=root, bevel=0.015)

    # Iconic Sculpted Flaming Metallic CLOWN MASK ROOFTOP TURRET (`Turret`)!
    turret = make_empty("Turret", loc=(0.0, 0.25, 2.80), parent=root)
    add_cyl("TurretCollar", 0.56, 0.68, 0.34, 14, (0, 0, 0.16), mat_rust, parent=turret, bevel=0.02)
    # Sculpted clown skull + jaw + cheeks
    add_sphere("ClownSkull", 0.76, (0.94, 0.90, 1.08), (0, 0, 0.96), mat_clown, segs=18, rings=12, parent=turret)
    add_sphere("ClownChin", 0.46, (0.96, 0.85, 0.68), (0, 0.24, 0.46), mat_clown, segs=14, rings=8, parent=turret)
    # Ear pods (metal bolt caps)
    for sx in (-1.0, 1.0):
        add_cyl(f"ClownEar_{'R' if sx > 0 else 'L'}", 0.24, 0.28, 0.24, 12, (sx * 0.74, -0.02, 0.96), mat_accent, rot_deg=(0, 90, 0), parent=turret, bevel=0.02)
        # Evil glowing orange eyes + angled brow ridge
        add_sphere(f"ClownEye_{'R' if sx > 0 else 'L'}", 0.15, (1.15, 0.55, 0.85), (sx * 0.28, 0.62, 1.06), mat_orange, segs=10, rings=8, parent=turret)
        add_box(f"ClownBrow_{'R' if sx > 0 else 'L'}", (0.34, 0.14, 0.08), (sx * 0.28, 0.64, 1.22), mat_accent, rot_deg=(0, sx * 22, sx * -14), parent=turret, bevel=0.01)
    # Big crimson clown nose + maniacal grin teeth bar
    add_sphere("ClownNose", 0.20, (1.0, 1.0, 1.0), (0, 0.76, 0.84), mat_accent, segs=12, rings=8, parent=turret)
    add_box("ClownMouthRecess", (0.68, 0.14, 0.20), (0, 0.64, 0.54), mat_dark, parent=turret, bevel=0.01)
    add_box("ClownTeeth", (0.60, 0.10, 0.11), (0, 0.69, 0.55), mat_clown, parent=turret, bevel=0.008)

    # Multi-layered sculpted flames on top of the clown head (animated by Godot as Flame_0..3!)
    flame_specs = [
        ("Flame_0", (0.0, -0.08, 1.66), 0.52, 1.55, -18),
        ("Flame_1", (-0.34, -0.18, 1.52), 0.34, 1.15, -24),
        ("Flame_2", (0.34, -0.18, 1.52), 0.34, 1.15, -24),
        ("Flame_3", (0.0, -0.34, 1.44), 0.38, 1.25, -34),
    ]
    for fname, floc, frad, fh, tilt_x in flame_specs:
        fp = make_empty(fname, loc=floc, parent=turret)
        add_cyl(fname + "_Out", 0.0, frad, fh, 10, (0, -0.12, fh * 0.45), mat_orange, rot_deg=(tilt_x, 0, 0), parent=fp)
        add_cyl(fname + "_In", 0.0, frad * 0.58, fh * 0.68, 8, (0, -0.08, fh * 0.32), mat_yellow, rot_deg=(tilt_x, 0, 0), parent=fp)

    # 4 massive monster off-road tires with underside glowing hover thruster cores!
    build_detailed_wheel("Wheel_FL", (-1.42, 1.68, 0.64), -1.0, 0.64, 0.62, mat_tire, mat_chrome, mat_dark, root, chunky_tread=True, hover_glow_mat=mat_orange)
    build_detailed_wheel("Wheel_FR", ( 1.42, 1.68, 0.64),  1.0, 0.64, 0.62, mat_tire, mat_chrome, mat_dark, root, chunky_tread=True, hover_glow_mat=mat_orange)
    build_detailed_wheel("Wheel_RL", (-1.46, -1.62, 0.64), -1.0, 0.64, 0.68, mat_tire, mat_chrome, mat_dark, root, chunky_tread=True, hover_glow_mat=mat_orange)
    build_detailed_wheel("Wheel_RR", ( 1.46, -1.62, 0.64),  1.0, 0.64, 0.68, mat_tire, mat_chrome, mat_dark, root, chunky_tread=True, hover_glow_mat=mat_orange)

    # Side-mounted rocket pods + unfolding battle wings (`Wing_L`, `Wing_R`)
    for idx, (sx, tag) in enumerate(((-1.0, "L"), (1.0, "R"))):
        wp = make_empty(f"Wing_{tag}", loc=(sx * 1.28, -0.78, 1.42), parent=root)
        # Armored turbine rocket nacelle
        add_cyl(f"RocketPod_{tag}", 0.28, 0.36, 1.55, 14, (sx * 0.34, 0.0, 0.0), mat_rust, rot_deg=(90, 0, 0), parent=wp, bevel=0.02)
        add_cyl(f"RocketIntake_{tag}", 0.26, 0.26, 0.14, 14, (sx * 0.34, 0.78, 0.0), mat_accent, rot_deg=(90, 0, 0), parent=wp)
        add_cyl(f"RocketCore_{tag}", 0.24, 0.24, 0.12, 14, (sx * 0.34, -0.78, 0.0), mat_orange, rot_deg=(90, 0, 0), parent=wp)
        # Stubby armored battle wing extending outward from pod + under-wing cannon
        add_airfoil_wing(f"StubWing_{tag}", sx, 2.20, 0.56, -0.68, 0.12, -0.82, 0.24, 0.10, 0.0, mat_body, parent=wp, loc=(sx * 0.22, 0.0, 0.0), bevel=0.015)
        add_box(f"WingStripe_{tag}", (1.95, 0.24, 0.08), (sx * 1.22, -0.22, 0.10), mat_accent, parent=wp, bevel=0.008)
        add_cyl(f"UnderCannon_{tag}", 0.09, 0.11, 1.42, 10, (sx * 1.62, 0.16, -0.22), mat_dark, rot_deg=(90, 0, 0), parent=wp)

        # Rear main thrusters
        add_cyl(f"Nozzle_{idx}", 0.36, 0.42, 0.48, 14, (sx * 0.76, -2.68, 1.02), mat_dark, rot_deg=(90, 0, 0), parent=root, bevel=0.02)
        add_cyl(f"NozzleCore_{idx}", 0.28, 0.28, 0.12, 14, (sx * 0.76, -2.90, 1.02), mat_orange, rot_deg=(90, 0, 0), parent=root)
        make_empty(f"Thruster_{idx}", loc=(sx * 0.76, -2.95, 1.02), parent=root)

    export_glb(os.path.join(OUT_DIR, "sweetwing.glb"))


# =============================================================================
# 3. COYOTE V8 — 1970s Mad Max Widebody Muscle Car + Supercharger + Miniguns
# =============================================================================

def build_coyotev8():
    clear_scene()
    root = make_empty("BodyRoot")

    mat_body = make_mat("Mat_PaintBody", (0.78, 0.26, 0.07), metallic=0.38, roughness=0.34, coat=0.62)
    mat_accent = make_mat("Mat_PaintAccent", (0.11, 0.12, 0.14), metallic=0.30, roughness=0.58)
    mat_trim = make_mat("Mat_PaintTrim", (0.98, 0.78, 0.22), metallic=0.45, roughness=0.28)
    mat_dark = make_mat("Mat_DarkSteel", (0.14, 0.14, 0.16), metallic=0.75, roughness=0.46)
    mat_chrome = make_mat("Mat_Chrome", (0.88, 0.90, 0.94), metallic=0.96, roughness=0.14)
    mat_tire = make_mat("Mat_Tire", (0.022, 0.022, 0.026), metallic=0.0, roughness=0.92)
    mat_glass = make_mat("Mat_Glass", (0.08, 0.14, 0.18), metallic=0.30, roughness=0.10, coat=0.85)
    mat_head = make_mat("Mat_Headlight", (1.0, 0.94, 0.74), emission_color=(1.0, 0.94, 0.74), emission_strength=3.4)
    mat_red = make_mat("Mat_EmRed", (1.0, 0.14, 0.12), emission_color=(1.0, 0.14, 0.12), emission_strength=3.2)
    mat_amber = make_mat("Mat_EmAmber", (1.0, 0.62, 0.12), emission_color=(1.0, 0.62, 0.12), emission_strength=3.4)

    # Classic 70s fastback muscle coupe silhouette (long hood, muscular rear haunches)
    sections = [
        (-2.64, [(0.0, 0.46), (1.08, 0.50), (1.24, 0.80), (1.18, 1.18), (0.94, 1.24), (0.0, 1.24)]),
        (-1.75, [(0.0, 0.42), (1.16, 0.46), (1.32, 0.80), (1.22, 1.20), (0.86, 1.38), (0.0, 1.40)]),
        (-0.82, [(0.0, 0.40), (1.16, 0.44), (1.28, 0.78), (1.16, 1.16), (0.78, 1.62), (0.0, 1.64)]),
        (0.18,  [(0.0, 0.40), (1.14, 0.44), (1.26, 0.76), (1.14, 1.14), (0.76, 1.60), (0.0, 1.62)]),
        (0.86,  [(0.0, 0.40), (1.14, 0.44), (1.24, 0.74), (1.14, 1.12), (0.94, 1.16), (0.0, 1.18)]),
        (1.88,  [(0.0, 0.40), (1.12, 0.44), (1.24, 0.72), (1.12, 1.06), (0.92, 1.10), (0.0, 1.12)]),
        (2.62,  [(0.0, 0.44), (1.06, 0.48), (1.18, 0.72), (1.08, 0.98), (0.86, 1.00), (0.0, 1.02)]),
    ]
    add_loft("MuscleHull", sections, mat_body, parent=root, bevel=0.036, bevel_segs=2, smooth_angle_deg=38.0)

    # Matte-black hood center blackout panel & front dark grille recess
    add_box("HoodBlackout", (1.26, 1.72, 0.06), (0.0, 1.72, 1.14), mat_accent, rot_deg=(-4, 0, 0), parent=root, bevel=0.015)
    add_box("FrontGrille", (2.16, 0.14, 0.40), (0.0, 2.62, 0.78), mat_dark, parent=root, bevel=0.015)

    # Windshield + fastback rear glass
    add_box("Windshield", (1.68, 0.84, 0.08), (0.0, 0.56, 1.40), mat_glass, rot_deg=(-36, 0, 0), parent=root, bevel=0.015)
    add_box("RearWindow", (1.62, 1.08, 0.08), (0.0, -1.32, 1.46), mat_glass, rot_deg=(24, 0, 0), parent=root, bevel=0.015)

    # Heavy tubular steel front bullbar + winch + dual auxiliary rally lights
    add_box("FrontBumper", (2.46, 0.24, 0.24), (0.0, 2.74, 0.54), mat_dark, parent=root, bevel=0.02)
    add_cyl("BullbarTop", 0.065, 0.065, 2.28, 10, (0.0, 2.86, 0.96), mat_dark, rot_deg=(0, 90, 0), parent=root)
    add_cyl("BullbarMid", 0.055, 0.055, 2.24, 10, (0.0, 2.88, 0.64), mat_dark, rot_deg=(0, 90, 0), parent=root)
    for sx in (-0.98, -0.42, 0.42, 0.98):
        add_cyl(f"BullbarPost_{sx:.2f}", 0.06, 0.06, 0.54, 10, (sx, 2.84, 0.74), mat_dark, parent=root)
    add_box("WinchBox", (0.58, 0.26, 0.24), (0.0, 2.84, 0.54), mat_chrome, parent=root, bevel=0.015)
    for sx in (-1.0, 1.0):
        # Rally lamps + quad round headlights
        add_cyl(f"RallyLamp_{'R' if sx > 0 else 'L'}", 0.13, 0.13, 0.12, 12, (sx * 0.34, 2.90, 0.80), mat_head, rot_deg=(90, 0, 0), parent=root)
        add_cyl(f"HeadOut_{'R' if sx > 0 else 'L'}", 0.14, 0.14, 0.12, 12, (sx * 0.86, 2.66, 0.82), mat_head, rot_deg=(90, 0, 0), parent=root)
        add_cyl(f"HeadIn_{'R' if sx > 0 else 'L'}", 0.12, 0.12, 0.12, 12, (sx * 0.58, 2.66, 0.82), mat_head, rot_deg=(90, 0, 0), parent=root)
        # Wide muscle tail lights
        add_box(f"TailLight_{'R' if sx > 0 else 'L'}", (0.68, 0.10, 0.18), (sx * 0.66, -2.66, 0.92), mat_red, parent=root, bevel=0.01)
        # Riveted matte-black widebody wheel arch flares!
        add_wheel_arch_flare(f"Flare_F{'R' if sx > 0 else 'L'}", (sx * 1.16, 1.72, 0.50), sx, 0.52, 0.28, 0.15, mat_accent, root)
        add_wheel_arch_flare(f"Flare_R{'R' if sx > 0 else 'L'}", (sx * 1.22, -1.56, 0.60), sx, 0.62, 0.32, 0.16, mat_accent, root)
        # Heavy chrome side exhaust pipes along rocker panels
        add_cyl(f"SidePipe_{'R' if sx > 0 else 'L'}", 0.10, 0.10, 2.35, 12, (sx * 1.32, 0.08, 0.42), mat_chrome, rot_deg=(90, 0, 0), parent=root)
        # Armored mesh cage bars on side windows
        for bz in (1.30, 1.44):
            add_box(f"CageBar_{'R' if sx > 0 else 'L'}_{bz:.2f}", (0.04, 1.05, 0.03), (sx * 1.02, -0.32, bz), mat_dark, rot_deg=(0, sx * -26, 0), parent=root, bevel=0.0)

    # Rear ducktail muscle wing fins + spoiler
    add_box("RearSpoiler", (2.36, 0.38, 0.10), (0.0, -2.44, 1.34), mat_body, rot_deg=(18, 0, 0), parent=root, bevel=0.015)
    for sx in (-1.0, 1.0):
        add_box(f"TailFin_{'R' if sx > 0 else 'L'}", (0.10, 0.58, 0.36), (sx * 1.14, -2.26, 1.40), mat_body, rot_deg=(24, 0, 0), parent=root, bevel=0.012)

    # MASSIVE CHROME V8 SUPERCHARGER BLOWER + 3-BARREL BUG CATCHER SCOOP!
    blower = make_empty("Supercharger", loc=(0.0, 1.62, 1.16), parent=root)
    add_box("BlowerBlock", (0.74, 0.92, 0.36), (0.0, 0.0, 0.14), mat_chrome, parent=blower, bevel=0.025)
    for sx in (-1.0, 1.0):
        add_box(f"ValveCover_{'R' if sx > 0 else 'L'}", (0.22, 0.88, 0.18), (sx * 0.48, 0.0, 0.06), mat_chrome, rot_deg=(0, sx * 22, 0), parent=blower, bevel=0.015)
    add_box("ScoopBody", (0.76, 0.72, 0.28), (0.0, -0.02, 0.46), mat_chrome, parent=blower, bevel=0.03)
    # 3 butterfly intake barrels facing forward (+Y)
    for bx in (-0.23, 0.0, 0.23):
        add_cyl(f"ScoopBarrel_{bx:.2f}", 0.10, 0.10, 0.18, 12, (bx, 0.34, 0.46), mat_dark, rot_deg=(90, 0, 0), parent=blower)
        add_cyl(f"Butterfly_{bx:.2f}", 0.07, 0.07, 0.04, 10, (bx, 0.40, 0.46), mat_red, rot_deg=(90, 0, 0), parent=blower)
    # Front drive belt pulley drums
    add_cyl("PulleyTop", 0.14, 0.14, 0.12, 14, (0.0, 0.50, 0.20), mat_chrome, rot_deg=(90, 0, 0), parent=blower)
    add_cyl("PulleyBot", 0.12, 0.12, 0.12, 14, (0.0, 0.50, 0.02), mat_dark, rot_deg=(90, 0, 0), parent=blower)

    # DUAL ROOF-MOUNTED 6-BARREL ROTARY MINIGUNS (`Turret`)!
    turret = make_empty("Turret", loc=(0.0, -0.25, 1.64), parent=root)
    for sx in (-1.0, 1.0):
        gx = sx * 0.50
        add_box(f"MinigunMount_{'R' if sx > 0 else 'L'}", (0.28, 0.62, 0.24), (gx, 0.0, 0.14), mat_dark, parent=turret, bevel=0.015)
        add_box(f"AmmoBox_{'R' if sx > 0 else 'L'}", (0.20, 0.34, 0.20), (gx + sx * 0.20, -0.06, 0.14), mat_accent, parent=turret, bevel=0.01)
        # 6-barrel cluster
        for b_i in range(6):
            ba = (2.0 * math.pi * b_i) / 6.0
            bx = gx + math.cos(ba) * 0.065
            bz = 0.20 + math.sin(ba) * 0.065
            add_cyl(f"Barrel_{'R' if sx > 0 else 'L'}_{b_i}", 0.022, 0.022, 1.15, 6, (bx, 0.72, bz), mat_dark, rot_deg=(90, 0, 0), parent=turret)
        add_cyl(f"Clamp_{'R' if sx > 0 else 'L'}", 0.10, 0.10, 0.10, 12, (gx, 1.12, 0.20), mat_chrome, rot_deg=(90, 0, 0), parent=turret)

    # Staggered muscle wheels (front r=0.50, wide rear drag slicks r=0.60!)
    build_detailed_wheel("Wheel_FL", (-1.36, 1.72, 0.50), -1.0, 0.50, 0.48, mat_tire, mat_chrome, mat_dark, root, chunky_tread=False)
    build_detailed_wheel("Wheel_FR", ( 1.36, 1.72, 0.50),  1.0, 0.50, 0.48, mat_tire, mat_chrome, mat_dark, root, chunky_tread=False)
    build_detailed_wheel("Wheel_RL", (-1.44, -1.56, 0.60), -1.0, 0.60, 0.68, mat_tire, mat_chrome, mat_dark, root, chunky_tread=False)
    build_detailed_wheel("Wheel_RR", ( 1.44, -1.56, 0.60),  1.0, 0.60, 0.68, mat_tire, mat_chrome, mat_dark, root, chunky_tread=False)

    # Tucked battle wings + rear muscle jet thrusters
    for idx, (sx, tag) in enumerate(((-1.0, "L"), (1.0, "R"))):
        wp = make_empty(f"Wing_{tag}", loc=(sx * 1.20, -0.45, 0.90), parent=root)
        add_airfoil_wing(f"MuscleWing_{tag}", sx, 2.75, 0.78, -0.95, -0.25, -1.25, 0.22, 0.09, -0.02, mat_accent, parent=wp, bevel=0.015)
        add_airfoil_wing(f"MuscleWingTrim_{tag}", sx, 2.55, 0.42, -0.18, -0.18, -0.68, 0.25, 0.11, 0.01, mat_body, parent=wp, bevel=0.012)
        add_cyl(f"WingPod_{tag}", 0.11, 0.14, 1.55, 10, (sx * 2.52, -0.58, 0.0), mat_dark, rot_deg=(90, 0, 0), parent=wp)

        add_cyl(f"Nozzle_{idx}", 0.30, 0.36, 0.46, 14, (sx * 0.66, -2.68, 0.72), mat_dark, rot_deg=(90, 0, 0), parent=root, bevel=0.018)
        add_cyl(f"NozzleCore_{idx}", 0.24, 0.24, 0.12, 14, (sx * 0.66, -2.88, 0.72), mat_amber, rot_deg=(90, 0, 0), parent=root)
        make_empty(f"Thruster_{idx}", loc=(sx * 0.66, -2.94, 0.72), parent=root)

    export_glb(os.path.join(OUT_DIR, "coyotev8.glb"))


# =============================================================================
# 4. WOLF-ZERO — Faceted Gunmetal/Crimson Stealth Hypercar + Forward-Swept Wings
# =============================================================================

def build_wolfzero():
    clear_scene()
    root = make_empty("BodyRoot")

    mat_body = make_mat("Mat_PaintBody", (0.24, 0.26, 0.30), metallic=0.72, roughness=0.26, coat=0.68)
    mat_accent = make_mat("Mat_PaintAccent", (0.82, 0.10, 0.16), metallic=0.45, roughness=0.28, coat=0.60)
    mat_trim = make_mat("Mat_PaintTrim", (0.22, 0.90, 1.0), metallic=0.15, roughness=0.20,
                        emission_color=(0.24, 0.92, 1.0), emission_strength=3.6)
    mat_dark = make_mat("Mat_DarkSteel", (0.09, 0.10, 0.12), metallic=0.65, roughness=0.42)
    mat_chrome = make_mat("Mat_Chrome", (0.78, 0.82, 0.88), metallic=0.92, roughness=0.18)
    mat_tire = make_mat("Mat_Tire", (0.022, 0.022, 0.026), metallic=0.0, roughness=0.92)
    mat_glass = make_mat("Mat_Glass", (0.12, 0.08, 0.12), metallic=0.35, roughness=0.06, coat=0.95,
                         emission_color=(0.75, 0.14, 0.22), emission_strength=0.32)
    mat_red = make_mat("Mat_EmRed", (1.0, 0.14, 0.24), emission_color=(1.0, 0.14, 0.24), emission_strength=3.6)

    # Razor-sharp Lamborghini-meets-Star-Wolf stealth hypercar body!
    sections = [
        (-2.46, [(0.0, 0.36), (0.98, 0.38), (1.22, 0.66), (1.16, 1.04), (0.74, 1.14), (0.0, 1.12)]),
        (-1.62, [(0.0, 0.32), (1.10, 0.36), (1.30, 0.68), (1.20, 1.08), (0.68, 1.32), (0.0, 1.36)]),
        (-0.55, [(0.0, 0.30), (1.12, 0.34), (1.28, 0.66), (1.14, 1.02), (0.66, 1.40), (0.0, 1.44)]),
        (0.45,  [(0.0, 0.30), (1.10, 0.34), (1.24, 0.62), (1.08, 0.96), (0.64, 1.34), (0.0, 1.38)]),
        (1.25,  [(0.0, 0.30), (1.08, 0.34), (1.22, 0.60), (1.08, 0.92), (0.74, 0.94), (0.0, 0.90)]),
        (2.18,  [(0.0, 0.30), (1.04, 0.34), (1.16, 0.54), (1.02, 0.74), (0.58, 0.72), (0.0, 0.68)]),
        (2.82,  [(0.0, 0.32), (0.84, 0.34), (0.96, 0.44), (0.80, 0.56), (0.36, 0.54), (0.0, 0.52)]),
        (3.08,  [(0.0, 0.34), (0.38, 0.35), (0.44, 0.40), (0.34, 0.46), (0.14, 0.46), (0.0, 0.46)]),
    ]
    add_loft("StealthHull", sections, mat_body, parent=root, bevel=0.022, bevel_segs=1, smooth_angle_deg=32.0)

    # Crimson hood accent chevron + dorsal spine + carbon front splitter with crimson edge!
    add_box("HoodCrimson", (0.78, 0.96, 0.06), (0.0, 1.45, 0.92), mat_accent, rot_deg=(-12, 0, 0), parent=root, bevel=0.01)
    add_box("RoofSpine", (0.52, 1.65, 0.08), (0.0, -0.78, 1.42), mat_accent, rot_deg=(6, 0, 0), parent=root, bevel=0.012)
    add_box("FrontSplitter", (2.28, 0.65, 0.10), (0.0, 2.74, 0.32), mat_dark, parent=root, bevel=0.015)

    # Low fighter canopy glass
    add_box("Windshield", (1.42, 1.12, 0.08), (0.0, 0.85, 1.18), mat_glass, rot_deg=(-26, 0, 0), parent=root, bevel=0.015)

    for sx in (-1.0, 1.0):
        # Crimson splitter blades + twin chin plasma blasters!
        add_box(f"SplitterBlade_{'R' if sx > 0 else 'L'}", (0.78, 0.48, 0.14), (sx * 0.78, 2.72, 0.38), mat_accent, rot_deg=(0, 0, sx * -14), parent=root, bevel=0.01)
        add_cyl(f"ChinBlaster_{'R' if sx > 0 else 'L'}", 0.07, 0.09, 0.78, 10, (sx * 0.74, 2.86, 0.42), mat_dark, rot_deg=(90, 0, 0), parent=root)
        add_cyl(f"ChinMuzzle_{'R' if sx > 0 else 'L'}", 0.075, 0.075, 0.10, 10, (sx * 0.74, 3.24, 0.42), mat_trim, rot_deg=(90, 0, 0), parent=root)

        # Razor-thin glowing cyan Y-shaped DRL headlights & flank LED edges!
        add_box(f"DRL_Top_{'R' if sx > 0 else 'L'}", (0.58, 0.10, 0.055), (sx * 0.80, 2.66, 0.62), mat_trim, rot_deg=(-12, sx * -14, sx * -24), parent=root, bevel=0.005)
        add_box(f"DRL_Side_{'R' if sx > 0 else 'L'}", (0.08, 0.46, 0.055), (sx * 1.06, 2.48, 0.56), mat_trim, rot_deg=(-18, 0, sx * 10), parent=root, bevel=0.005)
        add_box(f"FlankGlow_{'R' if sx > 0 else 'L'}", (0.06, 1.95, 0.055), (sx * 1.24, 0.08, 0.78), mat_trim, rot_deg=(-8, 0, 0), parent=root, bevel=0.005)
        add_box(f"SideSkirtRed_{'R' if sx > 0 else 'L'}", (0.14, 2.15, 0.12), (sx * 1.22, 0.02, 0.34), mat_accent, parent=root, bevel=0.01)

        # Twin swept razor-sharp triangular V-tail stealth stabilizers with crimson accent
        vfin = add_airfoil_wing(
            f"VTail_{'R' if sx > 0 else 'L'}", sx, 0.88, 0.48, -0.58, -0.44, -0.82,
            0.12, 0.04, 0.0, mat_body, parent=root, loc=(sx * 0.72, -1.68, 1.24), bevel=0.008
        )
        vfin.rotation_euler = Euler((0.0, sx * math.radians(-62.0), 0.0), 'XYZ')
        vred = add_airfoil_wing(
            f"VTailRed_{'R' if sx > 0 else 'L'}", sx, 0.82, 0.46, 0.05, -0.42, -0.62,
            0.14, 0.05, 0.0, mat_accent, parent=root, loc=(sx * 0.74, -1.64, 1.25), bevel=0.006
        )
        vred.rotation_euler = Euler((0.0, sx * math.radians(-62.0), 0.0), 'XYZ')

        # Forward-swept Star Wolf stealth wings (`Wing_L`, `Wing_R`)!
        tag = "R" if sx > 0 else "L"
        wp = make_empty(f"Wing_{tag}", loc=(sx * 1.12, -0.92, 0.92), parent=root)
        add_airfoil_wing(f"WolfWing_{tag}", sx, 3.05, 0.75, -0.82, 1.48, 0.36, 0.20, 0.07, 0.08, mat_body, parent=wp, bevel=0.012)
        add_airfoil_wing(f"WolfBlade_{tag}", sx, 2.75, 0.35, -0.45, 1.12, 0.32, 0.23, 0.09, 0.10, mat_accent, parent=wp, bevel=0.01)
        # Forward laser claw + glowing cyan trim
        add_cyl(f"WolfCannon_{tag}", 0.08, 0.11, 1.85, 10, (sx * 2.92, 1.15, 0.08), mat_dark, rot_deg=(90, 0, 0), parent=wp)
        add_cyl(f"WolfMuzzle_{tag}", 0.10, 0.10, 0.16, 10, (sx * 2.92, 2.08, 0.08), mat_red, rot_deg=(90, 0, 0), parent=wp)
        add_box(f"WingCyan_{tag}", (2.45, 0.07, 0.06), (sx * 1.42, 0.76, 0.14), mat_trim, rot_deg=(0, 0, sx * 14), parent=wp, bevel=0.005)

    # Quad rear plasma thrusters (2 inner crimson-cyan, 2 outer cyan)
    t_idx = 0
    for sx in (-1.0, 1.0):
        for ox, oz, nr, cm in ((0.44, 0.82, 0.24, mat_red), (0.94, 0.76, 0.20, mat_trim)):
            add_cyl(f"Nozzle_{t_idx}", nr * 0.9, nr * 1.05, 0.42, 14, (sx * ox, -2.50, oz), mat_dark, rot_deg=(90, 0, 0), parent=root, bevel=0.012)
            add_cyl(f"NozzleCore_{t_idx}", nr * 0.74, nr * 0.74, 0.10, 14, (sx * ox, -2.68, oz), cm, rot_deg=(90, 0, 0), parent=root)
            make_empty(f"Thruster_{t_idx}", loc=(sx * ox, -2.74, oz), parent=root)
            t_idx += 1

    # Sleek low-profile stealth wheels (grounded at Z = 0, radius = 0.48)
    build_detailed_wheel("Wheel_FL", (-1.34, 1.66, 0.48), -1.0, 0.48, 0.48, mat_tire, mat_dark, mat_chrome, root, chunky_tread=False)
    build_detailed_wheel("Wheel_FR", ( 1.34, 1.66, 0.48),  1.0, 0.48, 0.48, mat_tire, mat_dark, mat_chrome, root, chunky_tread=False)
    build_detailed_wheel("Wheel_RL", (-1.38, -1.52, 0.48), -1.0, 0.48, 0.56, mat_tire, mat_dark, mat_chrome, root, chunky_tread=False)
    build_detailed_wheel("Wheel_RR", ( 1.38, -1.52, 0.48),  1.0, 0.48, 0.56, mat_tire, mat_dark, mat_chrome, root, chunky_tread=False)

    export_glb(os.path.join(OUT_DIR, "wolfzero.glb"))


# =============================================================================
# 5. DARK MINION CARRIER (BOSS) — Armored Semi-Truck + Dropship Dreadnought
# =============================================================================

def build_darkminion():
    clear_scene()
    root = make_empty("BodyRoot")

    mat_body = make_mat("Mat_PaintBody", (0.28, 0.25, 0.24), metallic=0.62, roughness=0.48)
    mat_accent = make_mat("Mat_PaintAccent", (0.64, 0.22, 0.14), metallic=0.48, roughness=0.52)
    mat_trim = make_mat("Mat_PaintTrim", (0.94, 0.68, 0.18), metallic=0.50, roughness=0.38)
    mat_dark = make_mat("Mat_DarkSteel", (0.12, 0.12, 0.14), metallic=0.76, roughness=0.46)
    mat_chrome = make_mat("Mat_Chrome", (0.78, 0.80, 0.84), metallic=0.92, roughness=0.22)
    mat_tire = make_mat("Mat_Tire", (0.022, 0.022, 0.026), metallic=0.0, roughness=0.92)
    mat_glass = make_mat("Mat_Glass", (0.14, 0.06, 0.06), metallic=0.30, roughness=0.14,
                         emission_color=(1.0, 0.24, 0.12), emission_strength=1.2)
    mat_core = make_mat("Mat_BossCore", (1.0, 0.16, 0.18), metallic=0.10, roughness=0.18,
                        emission_color=(1.0, 0.16, 0.18), emission_strength=4.2)
    mat_amber = make_mat("Mat_EmAmber", (1.0, 0.76, 0.18), emission_color=(1.0, 0.76, 0.18), emission_strength=3.6)

    # Massive faceted armored dropship carrier hull behind the semi cab (~11.5m wide x 16.5m long)
    carrier_sections = [
        (-11.2, [(0.0, 2.4), (3.8, 2.6), (5.2, 4.2), (4.6, 6.2), (2.8, 7.0), (0.0, 7.1)]),
        (-5.5,  [(0.0, 2.2), (4.6, 2.4), (6.0, 4.2), (5.4, 6.6), (3.4, 7.4), (0.0, 7.5)]),
        (2.5,   [(0.0, 2.2), (4.6, 2.4), (5.8, 4.2), (5.0, 6.4), (3.2, 7.2), (0.0, 7.3)]),
        (5.4,   [(0.0, 2.4), (3.6, 2.6), (4.6, 4.0), (3.8, 5.6), (2.2, 6.2), (0.0, 6.3)]),
    ]
    add_loft("CarrierHull", carrier_sections, mat_body, parent=root, bevel=0.14, bevel_segs=2, smooth_angle_deg=36.0)

    # Rusted crimson armor rib bands + ventral bomb-bay glowing crimson hatches
    for by in (-8.0, -3.0, 1.5):
        add_box(f"ArmorBand_{by:.1f}", (11.8, 1.35, 0.55), (0.0, by, 6.85), mat_accent, parent=root, bevel=0.06)
    for by in (-7.2, -3.8, -0.4):
        add_box(f"BombBayGlow_{by:.1f}", (4.2, 2.1, 0.28), (0.0, by, 2.22), mat_core, parent=root, bevel=0.03)

    # Armored Semi-Truck Cab + long diesel nose in front (+Y from 5.2 to 11.4)!
    add_box("SemiCab", (5.4, 3.6, 3.8), (0.0, 6.8, 4.3), mat_accent, parent=root, bevel=0.12)
    add_box("SemiWindshield", (4.6, 0.25, 1.25), (0.0, 8.62, 5.10), mat_glass, rot_deg=(-8, 0, 0), parent=root, bevel=0.03)
    add_box("SemiHood", (4.4, 3.4, 2.5), (0.0, 9.8, 3.55), mat_accent, parent=root, bevel=0.12)
    add_box("SemiGrille", (3.6, 0.30, 2.2), (0.0, 11.52, 3.45), mat_chrome, parent=root, bevel=0.04)
    # Tall twin semi-truck vertical exhaust smokestacks behind cab
    for sx in (-1.0, 1.0):
        add_cyl(f"SmokeStack_{'R' if sx > 0 else 'L'}", 0.26, 0.30, 5.2, 12, (sx * 3.05, 5.15, 5.4), mat_chrome, parent=root)
        add_box(f"SemiHeadlight_{'R' if sx > 0 else 'L'}", (0.72, 0.22, 0.48), (sx * 1.95, 11.45, 2.65), mat_amber, parent=root, bevel=0.02)
        # Rear dorsal vertical carrier fins
        add_box(f"TailFin_{'R' if sx > 0 else 'L'}", (0.42, 4.8, 2.8), (sx * 3.4, -8.8, 8.1), mat_accent, rot_deg=(-22, sx * 12, 0), parent=root, bevel=0.05)

    # Massive spiked ramming cowcatcher plow across front bumper!
    add_box("BossPlowBase", (6.8, 1.2, 2.2), (0.0, 11.8, 1.95), mat_dark, rot_deg=(-18, 0, 0), parent=root, bevel=0.06)
    for i in range(-3, 4):
        add_cyl(f"BossSpike_{i}", 0.0, 0.36, 1.95, 6, (i * 1.02, 12.65, 1.45), mat_chrome, rot_deg=(102, 0, 0), parent=root)

    # Rotating dorsal Twin-Barrel Heavy Plasma Cannon (`Turret`)!
    turret = make_empty("Turret", loc=(0.0, -2.2, 7.45), parent=root)
    add_cyl("TurretBase", 2.1, 2.6, 1.1, 16, (0, 0, 0.55), mat_dark, parent=turret, bevel=0.06)
    add_box("TurretHousing", (3.6, 4.4, 1.65), (0, -0.2, 1.55), mat_body, parent=turret, bevel=0.10)
    add_box("TurretSensor", (1.6, 0.4, 0.55), (0, 2.02, 1.72), mat_amber, parent=turret, bevel=0.03)
    for sx in (-1.0, 1.0):
        add_cyl(f"PlasmaBarrel_{'R' if sx > 0 else 'L'}", 0.34, 0.44, 6.8, 14, (sx * 1.15, 4.4, 1.55), mat_chrome, rot_deg=(90, 0, 0), parent=turret, bevel=0.02)
        add_cyl(f"PlasmaMuzzle_{'R' if sx > 0 else 'L'}", 0.46, 0.46, 0.65, 14, (sx * 1.15, 7.85, 1.55), mat_core, rot_deg=(90, 0, 0), parent=turret)

    # Twin Colossal Cylindrical Side Turbo-Nacelle Pods (`Wing_L`, `Wing_R`) with pulsing crimson cores!
    for idx, (sx, tag) in enumerate(((-1.0, "L"), (1.0, "R"))):
        wp = make_empty(f"Wing_{tag}", loc=(sx * 5.6, -2.6, 4.6), parent=root)
        # Armored pylon arm
        add_box(f"NacellePylon_{tag}", (3.4, 5.2, 1.8), (sx * 1.6, 0.0, 0.0), mat_accent, parent=wp, bevel=0.08)
        # Giant cylindrical jet turbine nacelle
        add_cyl(f"NacelleDrum_{tag}", 2.45, 2.75, 9.6, 20, (sx * 4.2, -0.4, 0.1), mat_body, rot_deg=(90, 0, 0), parent=wp, bevel=0.10)
        add_cyl(f"NacelleRingF_{tag}", 2.68, 2.68, 1.1, 20, (sx * 4.2, 4.1, 0.1), mat_dark, rot_deg=(90, 0, 0), parent=wp, bevel=0.06)
        add_cyl(f"NacelleRingR_{tag}", 2.55, 2.55, 1.2, 20, (sx * 4.2, -4.8, 0.1), mat_dark, rot_deg=(90, 0, 0), parent=wp, bevel=0.06)
        # Glowing crimson plasma reactor cores front & back!
        add_sphere(f"ReactorFront_{tag}", 1.85, (1.0, 0.85, 1.0), (sx * 4.2, 4.45, 0.1), mat_core, segs=16, rings=10, parent=wp)
        add_cyl(f"ReactorBack_{tag}", 1.75, 1.75, 0.45, 16, (sx * 4.2, -5.35, 0.1), mat_core, rot_deg=(90, 0, 0), parent=wp)
        # Ventral thruster winglet
        add_box(f"NacelleFin_{tag}", (0.36, 4.8, 2.2), (sx * 5.8, -1.8, -1.6), mat_accent, rot_deg=(14, sx * -22, 0), parent=wp, bevel=0.04)

    # Quad huge rear thrusters
    t_idx = 0
    for sx in (-1.0, 1.0):
        for ox, oz, nr in ((2.6, 4.2, 1.25), (9.8, 4.7, 1.45)):
            ny = -11.3 if ox < 5.0 else -8.1
            add_cyl(f"BossNozzle_{t_idx}", nr * 0.9, nr * 1.05, 1.4, 16, (sx * ox, ny, oz), mat_dark, rot_deg=(90, 0, 0), parent=root)
            make_empty(f"Thruster_{t_idx}", loc=(sx * ox, ny - 0.85, oz), parent=root)
            t_idx += 1

    # 6 colossal monster armored truck tires grounded precisely at Z = 0 (radius = 1.65)!
    for row_tag, ry, rx in (("F", 8.6, 3.65), ("M", -1.4, 5.25), ("R", -6.2, 5.25)):
        build_detailed_wheel(f"Wheel_{row_tag}L", (-rx, ry, 1.65), -1.0, 1.65, 1.55, mat_tire, mat_chrome, mat_accent, root, chunky_tread=True)
        build_detailed_wheel(f"Wheel_{row_tag}R", ( rx, ry, 1.65),  1.0, 1.65, 1.55, mat_tire, mat_chrome, mat_accent, root, chunky_tread=True)

    export_glb(os.path.join(OUT_DIR, "darkminion.glb"))


if __name__ == "__main__":
    print(f"[BLENDER] Building STAR METAL V8 3D models into {OUT_DIR} ...")
    build_fox78()
    build_sweetwing()
    build_coyotev8()
    build_wolfzero()
    build_darkminion()
    print("[BLENDER] All 5 high-craft .glb models built successfully!")
