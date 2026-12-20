#!/usr/bin/env python3
"""Non-destructive sacrum derivative: retain Y >= 0.857 m and cap the cut.

The upstream FMA16202 surface visibly includes a coccygeal-shaped tail.
Run alongside build_extras.py to avoid displaying two coccyges. This program
reads the upstream bundle and writes only files in this Extras directory.
Requires Python 3.11 and numpy (can use the parent cache/lib installation).
"""
from pathlib import Path
import argparse
import hashlib
import json
import os
import sys

HERE = Path(__file__).resolve().parent
PARENT = HERE.parent
sys.path.insert(0, str(PARENT / 'cache' / 'lib'))
import numpy as np


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def read_source():
    with (PARENT / 'bones.mesh').open('rb') as stream:
        for row in json.loads((PARENT / 'meshes.json').read_text()):
            v = np.frombuffer(stream.read(row['vertices'] * 12), '<f4').reshape(-1, 3)
            f = np.frombuffer(stream.read(row['triangles'] * 12), '<u4').reshape(-1, 3)
            if row['id'] == 'sacrum':
                return v.astype(np.float64), f.astype(np.int64), row
    raise RuntimeError('sacrum absent from parent bundle')


def clip(vertices, faces, cut_y):
    out_v = []
    old_vertex = {}
    crossing = {}
    out_f = []

    def retained(i):
        i = int(i)
        if i not in old_vertex:
            old_vertex[i] = len(out_v)
            out_v.append(vertices[i].copy())
        return old_vertex[i]

    def intersect(a, b):
        key = tuple(sorted((int(a), int(b))))
        if key not in crossing:
            va, vb = vertices[a], vertices[b]
            t = (cut_y - va[1]) / (vb[1] - va[1])
            p = va + t * (vb - va)
            p[1] = cut_y
            crossing[key] = len(out_v)
            out_v.append(p)
        return crossing[key]

    for tri in faces:
        polygon = []
        for a, b in zip(tri, np.roll(tri, -1)):
            ina, inb = vertices[a, 1] >= cut_y, vertices[b, 1] >= cut_y
            if ina:
                polygon.append(retained(a))
            if ina != inb:
                polygon.append(intersect(a, b))
        for i in range(1, len(polygon) - 1):
            out_f.append([polygon[0], polygon[i], polygon[i + 1]])
    return np.asarray(out_v), np.asarray(out_f, dtype=np.int64), len(crossing)


def topology(faces, vertex_count):
    edges = np.concatenate([faces[:, [0, 1]], faces[:, [1, 2]], faces[:, [2, 0]]])
    keys, inverse, counts = np.unique(np.sort(edges, axis=1), axis=0,
                                      return_inverse=True, return_counts=True)
    signs = np.where(edges[:, 0] < edges[:, 1], 1, -1)
    oriented_sum = np.bincount(inverse, weights=signs, minlength=len(keys))
    boundary = edges[counts[inverse] == 1]
    adjacency = [[] for _ in range(vertex_count)]
    for a, b in keys:
        adjacency[a].append(b)
        adjacency[b].append(a)
    seen = set()
    components = 0
    for start in range(vertex_count):
        if start in seen or not adjacency[start]:
            continue
        components += 1
        stack = [start]
        seen.add(start)
        while stack:
            for nxt in adjacency[stack.pop()]:
                if nxt not in seen:
                    seen.add(nxt)
                    stack.append(nxt)
    return boundary, counts, oriented_sum, components


def boundary_loops(boundary):
    outgoing = {}
    for a, b in boundary:
        if int(a) in outgoing:
            raise RuntimeError('Non-manifold boundary vertex')
        outgoing[int(a)] = int(b)
    loops = []
    while outgoing:
        first = next(iter(outgoing))
        loop = [first]
        current = outgoing.pop(first)
        while current != first:
            loop.append(current)
            if current not in outgoing:
                raise RuntimeError('Open or inconsistent boundary')
            current = outgoing.pop(current)
        loops.append(loop)
    return loops


def cap_loop(vertices, boundary):
    # Reverse sidewall boundary order; the new cap then shares every edge
    # in the opposite direction. Its exterior faces inferiorly (-Y).
    polygon = list(reversed(boundary))
    xy = vertices[:, [0, 2]]
    poly_xy = xy[polygon]
    next_xy = np.roll(poly_xy, -1, axis=0)
    area = float(np.sum(poly_xy[:,0]*next_xy[:,1]-poly_xy[:,1]*next_xy[:,0])/2)
    if area <= 0:
        raise RuntimeError('Unexpected cap orientation; expected inferior normal')
    result = []

    def cross2(a, b):
        return a[0] * b[1] - a[1] * b[0]

    while len(polygon) > 3:
        found = False
        for i in range(len(polygon)):
            a, b, c = polygon[i - 1], polygon[i], polygon[(i + 1) % len(polygon)]
            pa, pb, pc = xy[[a, b, c]]
            if cross2(pb - pa, pc - pb) <= 1e-16:
                continue
            others = [x for x in polygon if x not in (a, b, c)]
            p = xy[others]
            # Include points on an ear edge to prevent a diagonal from
            # skipping collinear boundary vertices and creating T junctions.
            checks = np.stack([
                (pb[0]-pa[0])*(p[:,1]-pa[1])-(pb[1]-pa[1])*(p[:,0]-pa[0]),
                (pc[0]-pb[0])*(p[:,1]-pb[1])-(pc[1]-pb[1])*(p[:,0]-pb[0]),
                (pa[0]-pc[0])*(p[:,1]-pc[1])-(pa[1]-pc[1])*(p[:,0]-pc[0])], axis=1)
            if np.any(np.all(checks >= -1e-16, axis=1)):
                continue
            result.append([a, b, c])
            polygon.pop(i)
            found = True
            break
        if not found:
            raise RuntimeError('Could not triangulate cap without degeneracy')
    result.append(polygon)
    return np.asarray(result, dtype=np.int64)


def render_check(vertices, faces, cap_count, original_vertices, original_faces, cut_y):
    os.environ.setdefault('MPLCONFIGDIR', str(HERE / 'registration_check' / 'mpl'))
    import matplotlib
    matplotlib.use('Agg')
    import matplotlib.pyplot as plt
    from matplotlib.collections import PolyCollection
    fig, axes = plt.subplots(1, 3, figsize=(13, 6))
    q, old_q = vertices[faces], original_vertices[original_faces]
    for ax, x, y, depth, direction, title in [
            (axes[0],0,1,2,1,'Anterior: tail removed'),
            (axes[1],2,1,0,1,'Left lateral: planar interface'),
            (axes[2],0,2,1,-1,'Inferior: closed cut face')]:
        if depth != 1:
            ax.add_collection(PolyCollection(old_q[:,:,[x,y]], facecolors=(.6,.7,.8,.13),
                                               edgecolors=(.2,.35,.5,.1), linewidth=.2))
        order = np.argsort(q[:,:,depth].mean(axis=1)*direction)
        tri = q[order]
        normals = np.cross(tri[:,1]-tri[:,0],tri[:,2]-tri[:,0])
        normals /= np.maximum(np.linalg.norm(normals,axis=1,keepdims=True),1e-20)
        light = np.array([.3,.6,.7]); light /= np.linalg.norm(light)
        shade = .4+.6*np.abs(normals@light)
        colors = shade[:,None]*np.array([.9,.85,.7])[None,:]
        colors[order >= len(faces)-cap_count] = [.1,.55,.72]
        ax.add_collection(PolyCollection(tri[:,:,[x,y]],facecolors=colors,
                                         edgecolors=(0,0,0,.17),linewidth=.25))
        ax.autoscale(); ax.set_aspect('equal'); ax.grid(alpha=.2)
        ax.set_title(title); ax.set_xlabel(['X left (m)','Y up (m)','Z anterior (m)'][x])
        ax.set_ylabel(['X left (m)','Y up (m)','Z anterior (m)'][y])
        if depth != 1:
            ax.axhline(cut_y, color='#108dab', linewidth=.8)
        else:
            ax.set_xlim(-.015,.015); ax.set_ylim(-.103,-.083)
    fig.suptitle('Derived sacrum — Y ≥ 0.857 m; original tail shown as pale reference')
    fig.tight_layout(); fig.savefig(HERE/'sacrum_preview.png',dpi=170); plt.close(fig)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cut-y', type=float, default=0.857)
    parser.add_argument('--render', action='store_true', help='save optional matplotlib verification image')
    args = parser.parse_args()
    source_hash = sha256(PARENT / 'bones.mesh')
    sv, sf, source_row = read_source()
    v, side_faces, intersections = clip(sv, sf, args.cut_y)
    boundary, _, _, _ = topology(side_faces, len(v))
    if not len(boundary):
        raise RuntimeError('Cut generated no boundary')
    if not np.allclose(v[np.unique(boundary), 1], args.cut_y, atol=1e-12):
        raise RuntimeError('Retained upstream region has additional open edges')
    loops = boundary_loops(boundary)
    caps = np.concatenate([cap_loop(v, loop) for loop in loops])
    f = np.concatenate([side_faces, caps])
    # Verify the representation that will actually be consumed by the app.
    v = v.astype('<f4')
    f = f.astype('<u4')
    row = {'id': 'sacrum', 'vertices': len(v), 'triangles': len(f),
           'min': v.min(axis=0).tolist(), 'max': v.max(axis=0).tolist(),
           'source': 'FMA16202; BodyParts3D derivative: retain Y>=%.6fm, planar cut cap; CC BY-SA 2.1 JP' % args.cut_y}
    output = HERE / 'sacrum.mesh'
    with output.open('wb') as stream:
        stream.write(v.tobytes())
        stream.write(f.tobytes())
    (HERE / 'sacrum.json').write_text(json.dumps([row], indent=2) + '\n')
    raw = output.read_bytes()
    rv = np.frombuffer(raw, '<f4', count=len(v)*3).reshape(-1, 3)
    rf = np.frombuffer(raw, '<u4', offset=len(v)*12).reshape(-1, 3)
    vd = rv.astype(np.float64)
    q = vd[rf]
    normals = np.cross(q[:, 1] - q[:, 0], q[:, 2] - q[:, 0])
    area2 = np.linalg.norm(normals, axis=1)
    boundary, counts, oriented, components = topology(rf, len(rv))
    volume = float(np.sum(q[:, 0] * np.cross(q[:, 1], q[:, 2])) / 6)
    cap_normals = normals[-len(caps):]
    serialized_vertex_set = {tuple(x) for x in rv}
    validation = {
        'status': 'pass', 'sourceBinarySHA256': source_hash,
        'sourceUnchanged': source_hash == sha256(PARENT / 'bones.mesh'),
        'outputBinarySHA256': sha256(output), 'cutY': args.cut_y,
        'sourceVertices': len(sv), 'sourceTriangles': len(sf),
        'vertices': len(rv), 'triangles': len(rf),
        'sideTriangles': len(side_faces), 'capTriangles': len(caps),
        'cutBoundaryLoops': len(loops), 'cutBoundaryVertices': intersections,
        'capLoopsVertexCounts': [len(loop) for loop in loops],
        'actualBytes': len(raw), 'expectedBytes': (len(rv)+len(rf))*12,
        'finiteCoordinates': bool(np.isfinite(rv).all()),
        'indicesValid': bool(rf.max() < len(rv)),
        'boundaryEdges': len(boundary), 'nonmanifoldEdges': int(np.sum(counts != 2)),
        'watertight': bool(np.all(counts == 2)),
        'windingConsistent': bool(np.all(oriented == 0)),
        'connectedComponents': components, 'signedVolumeM3': volume,
        'minimumTriangleAreaM2': float(area2.min()/2),
        'degenerateTriangles': int(np.sum(area2 <= 1e-16)),
        'capFacingInferior': bool(np.all(cap_normals[:, 1] < 0)),
        'capAreaM2': float(area2[-len(caps):].sum()/2),
        'capYFloat32': float(np.float32(args.cut_y)),
        'capPlaneMaxErrorM': float(np.abs(rv[caps][:, :, 1] - np.float32(args.cut_y)).max()),
        'retainedSourceCoordinatesUnchanged': bool(all(
            tuple(x) in serialized_vertex_set for x in sv[sv[:,1]>=args.cut_y].astype('<f4'))),
        'notes': [
            'Original FMA16202 tail has coccygeal-shaped segments; cut avoids duplicate coccyx.',
            'This is a non-destructive derived source mesh, not a new scan.',
            'The original source has an extra non-watertight triangle in the removed tail region.',
            'Cap is an artificial planar interface, not a scanned sacrococcygeal articular surface.'
        ]}
    assert validation['sourceUnchanged'] and validation['actualBytes'] == validation['expectedBytes']
    assert validation['finiteCoordinates'] and validation['indicesValid']
    assert validation['watertight'] and validation['windingConsistent']
    assert components == 1 and volume > 0 and validation['degenerateTriangles'] == 0
    assert validation['capFacingInferior'] and validation['retainedSourceCoordinatesUnchanged']
    (HERE / 'sacrum_validation.json').write_text(json.dumps(validation, indent=2) + '\n')
    if args.render:
        render_check(rv, rf, len(caps), sv, sf, args.cut_y)
    print(json.dumps(validation, indent=2))


if __name__ == '__main__':
    main()
