#!/usr/bin/env python3
"""Build original procedural anatomical approximations in the source skeleton's frame.
This program never edits the source meshes. Units inside modelling functions: mm.
Requires numpy; the parent package's trimesh/fast_simplification are used for
quality checks and reduction. --render additionally uses matplotlib (Agg only).
"""
from pathlib import Path
import sys, json, argparse, hashlib
HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
sys.path.insert(0, str(ROOT / 'cache/lib'))
import numpy as np
import trimesh


def read_source():
    out = {}
    with (ROOT/'bones.mesh').open('rb') as f:
        for r in json.loads((ROOT/'meshes.json').read_text()):
            v=np.frombuffer(f.read(r['vertices']*12), '<f4').reshape(-1,3).copy()
            t=np.frombuffer(f.read(r['triangles']*12), '<u4').reshape(-1,3).copy()
            out[r['id']] = (v,t)
        assert not f.read(1)
    return out


def smin(a,b,k):
    h=np.maximum(k-np.abs(a-b),0)/k
    return np.minimum(a,b)-h*h*k*.25


def ell(p,c,r):
    q=(p-np.asarray(c))/np.asarray(r)
    k0=np.linalg.norm(q,axis=-1)
    k1=np.linalg.norm(q/np.asarray(r),axis=-1)
    return np.where(k1>1e-10,k0*(k0-1)/np.maximum(k1,1e-10),-min(r))


def taper(p,a,b,ra,rb):
    a=np.asarray(a); b=np.asarray(b); ba=b-a
    t=np.clip(np.sum((p-a)*ba,axis=-1)/np.dot(ba,ba),0,1)
    return np.linalg.norm(p-a-t[...,None]*ba,axis=-1)-(ra+(rb-ra)*t)


def chain(p,pts,rads):
    out=np.full(p.shape[:-1],np.inf)
    for a,b,ra,rb in zip(pts[:-1],pts[1:],rads[:-1],rads[1:]):
        out=smin(out,taper(p,a,b,ra,rb),.12)
    return out


def union(parts,k=.3):
    out=parts[0]
    for part in parts[1:]: out=smin(out,part,k)
    return out

# A consistent six-tetrahedron split of every voxel, including shared faces.
CORNERS=np.array([[0,0,0],[1,0,0],[1,1,0],[0,1,0],[0,0,1],[1,0,1],[1,1,1],[0,1,1]])
TETS=np.array([[0,1,2,6],[0,2,3,6],[0,3,7,6],[0,7,4,6],[0,4,5,6],[0,5,1,6]])
EDGES=np.array([[0,1],[1,2],[2,0],[0,3],[1,3],[2,3]])
# Connectivity of each intersected tetrahedron; normals are oriented from field.
TABLE={1:[[0,3,2]],2:[[0,1,4]],3:[[1,4,2],[2,4,3]],4:[[1,2,5]],5:[[0,3,5],[0,5,1]],6:[[0,2,5],[0,5,4]],7:[[3,5,4]],8:[[3,4,5]],9:[[0,4,5],[0,5,2]],10:[[0,1,5],[0,5,3]],11:[[1,5,2]],12:[[1,2,4],[2,3,4]],13:[[0,4,1]],14:[[0,2,3]]}


def implicit(field,lo,hi,step,target):
    axes=[np.arange(a,b+step*.5,step) for a,b in zip(lo,hi)]
    dims=np.array([len(x) for x in axes]); ny,nz=dims[1:]
    grid=np.stack(np.meshgrid(*axes,indexing='ij'),axis=-1)
    val=field(grid).astype(np.float64)
    boundary=np.concatenate([val[0].ravel(),val[-1].ravel(),val[:,0].ravel(),val[:,-1].ravel(),val[:,:,0].ravel(),val[:,:,-1].ravel()])
    assert boundary.min()>0, 'Surface clipped by modelling domain'
    ijk=np.stack(np.meshgrid(*(np.arange(n-1) for n in dims),indexing='ij'),axis=-1).reshape(-1,3)
    offsets=CORNERS@np.array([ny*nz,nz,1]); base=ijk@np.array([ny*nz,nz,1])
    cubes=base[:,None]+offsets
    flat=val.ravel(); coords=grid.reshape(-1,3)
    cvals=flat[cubes]; cubes=cubes[(cvals.min(1)<0)&(cvals.max(1)>=0)]
    ts=cubes[:,TETS].reshape(-1,4); signs=(flat[ts]<0)@np.array([1,2,4,8])
    all_edges=[]
    for mask, faces in TABLE.items():
        subset=ts[signs==mask]
        if not len(subset): continue
        es=EDGES[np.asarray(faces)].reshape(-1,2)
        all_edges.append(subset[:,es].reshape(-1,2))
    e=np.sort(np.concatenate(all_edges),axis=1)
    uniq,inv=np.unique(e,axis=0,return_inverse=True)
    a,b=uniq.T; w=flat[a]/(flat[a]-flat[b]); v=coords[a]+w[:,None]*(coords[b]-coords[a]); t=inv.reshape(-1,3)
    normal=np.cross(v[t[:,1]]-v[t[:,0]],v[t[:,2]]-v[t[:,0]])
    centers=v[t].mean(1); h=step*.02
    grad=np.stack([(field(centers+np.eye(3)[i]*h)-field(centers-np.eye(3)[i]*h))/(2*h) for i in range(3)],axis=1)
    flip=np.einsum('ij,ij->i',normal,grad)<0
    t[flip]=t[flip][:,[0,2,1]]
    mesh=trimesh.Trimesh(v,t,process=True)
    mesh.update_faces(mesh.nondegenerate_faces(height=1e-8))
    mesh.update_faces(mesh.unique_faces())
    mesh.remove_unreferenced_vertices()
    parts=sorted(mesh.split(only_watertight=False),key=lambda c:abs(c.volume),reverse=True)
    if len(parts)>1:
        assert sum(abs(c.volume) for c in parts[1:]) < abs(parts[0].volume)*.0001
        mesh=parts[0]  # Discard sub-voxel isolated tip artifacts only.
    mesh.fix_normals(multibody=True)
    raw=mesh
    if len(mesh.faces)>target:
        for face_count in [target,target*2,target*3]:
            candidate=raw.simplify_quadric_decimation(face_count=min(face_count,len(raw.faces)-2),aggression=3)
            candidate.remove_unreferenced_vertices();candidate.fill_holes();candidate.fix_normals(multibody=True)
            if candidate.is_watertight and candidate.is_winding_consistent:
                mesh=candidate;break
    mesh.remove_unreferenced_vertices(); mesh.fix_normals(multibody=True)
    assert mesh.is_watertight and mesh.is_winding_consistent
    components=mesh.split(only_watertight=False)
    if len(components)!=1: print('COMPONENTS',[(len(c.faces), c.volume, c.bounds.tolist()) for c in components],flush=True)
    assert len(components)==1
    return mesh.vertices.copy(),mesh.faces.copy()


def malleus(p):
    # Head, neck and tapering curved manubrium, with lateral/anterior processes.
    return union([
        ell(p,[0,2.7,-.15],[1.1,1.45,1.25]),
        chain(p,[[0,2.1,0],[.15,1.05,.15],[.0,.1,.30],[-.55,-2.2,.55],[-1.05,-4.3,.8]], [1.0,.7,.51,.30,.17]),
        chain(p,[[0,.6,.25],[-1.05,.25,.4],[-1.35,.1,.48]],[.5,.3,.12]),
        chain(p,[[.1,1.0,.4],[.1,.8,1.55],[.15,.5,2.3]],[.37,.20,.10]),
    ],.27)


def incus(p):
    # Anvil body, short posterior process and long inferior/lenticular process.
    return union([
        ell(p,[.1,2.65,-2.55],[1.05,1.22,1.10]),
        chain(p,[[.2,2.8,-2.6],[.4,2.3,-4.2],[.5,1.8,-4.9]],[.8,.45,.20]),
        chain(p,[[.5,2.2,-2.1],[.9,.9,-1.9],[1.15,-.6,-1.65],[1.25,-1.8,-1.3],[1.9,-2.0,-1.15]],[.68,.48,.33,.25,.26]),
        ell(p,[2.02,-2.0,-1.15],[.30,.37,.36])
    ],.20)


def stapes(p):
    # Stirrup: lenticular head laterally, two narrow crura, oval medial footplate.
    # The opening is true mesh topology, not a painted/solid substitute.
    return union([
        ell(p,[2.80,-2.0,-1.15],[.32,.38,.40]),
        chain(p,[[2.65,-2.0,-1.5],[3.2,-1.95,-2.12],[4.25,-1.9,-2.3],[5.12,-1.9,-2.28]],[.22,.18,.17,.21]),
        chain(p,[[2.65,-2.0,-.8],[3.3,-2.05,-.08],[4.3,-2.05,.18],[5.12,-2.05,.03]],[.23,.19,.18,.21]),
        ell(p,[5.12,-1.97,-1.10],[.17,.71,1.53])
    ],.10)


def tooth_field(upper,side):
    def f(p):
        p=p.copy();p[...,0] *= (-side if upper else side)
        x,y,z=np.moveaxis(p,-1,0)
        # Heart-shaped upper outline; rounded rectangular lower outline.
        ry=np.interp(y,[-6,-4.5,-2.5,-.3,2.4],[.74,.84,1.,.95,.72])
        rx=4.35 if upper else 4.65; rz=4.05 if upper else 4.65
        heart=1-.16*np.maximum(-x/rx,0)*np.maximum(-z/rz,0) if upper else 1-.055*(-z/rz)
        radial=((np.abs(x/(rx*heart))**3.4+np.abs(z/rz)**3.4)**(1/3.4)-ry)*4.1
        # Unequal cusps and intersecting occlusal fissures.
        cusps=[(-2.25,1.8,1.7),(2.15,1.9,1.35),(2.1,-1.9,1.25)] if upper else [(-2.3,2.1,1.55),(2.25,2.0,1.45),(-2.3,-1.9,1.35),(2.1,-2.0,1.30)]
        top=np.full_like(x,.22)
        for cx,cz,height in cusps: top+=height*np.exp(-((x-cx)**2+(z-cz)**2)/2.6)
        top-=.16*np.exp(-x*x/.16)+.12*np.exp(-z*z/.2)
        crown=np.maximum.reduce([radial,y-top,-5.15-y])
        # Fused cervical root trunk; apical roots curve distally.
        parts=[crown,ell(p,[0,-5.0,0],[3.15,2.0,2.9])]
        if upper:
            roots=[([[-2,-5.2,.9],[-2.3,-8.3,.1],[-1.7,-12.5,-1.0]],[1.6,1.05,.22]),([[1.9,-5.2,1.4],[2.2,-8.3,.4],[1.4,-11.5,-1.4]],[1.35,.88,.18]),([[1.2,-5.2,-1.7],[1.6,-8.1,-2.0],[.6,-11.8,-2.4]],[1.35,.85,.18])]
        else:
            roots=[([[-.2,-5.4,2.1],[-.1,-9.4,1.6],[.4,-13.0,.2]],[2.0,1.3,.23]),([[0,-5.4,-2.2],[.5,-9.0,-2.7],[1.0,-12.1,-3.5]],[1.85,1.16,.21])]
        for pts,rs in roots: parts.append(chain(p,pts,rs))
        return union(parts,.55)
    return f


def coccyx_field(p):
    x,y,z=np.moveaxis(p,-1,0)
    # y runs inferiorly as negative; four fused segments and anterior curvature.
    s=np.clip(-y,0,31)
    center_z=.010*s*s
    width=np.interp(s,[0,4,8,11,16,19,24,27,31],[9.8,10.0,8.0,6.1,5.2,4.6,3.7,3.1,1.1])
    depth=np.interp(s,[0,5,11,18,25,31],[5.0,4.8,3.9,3.0,2.3,1.2])
    # Narrow but shallow segment-junction grooves at three transverse levels.
    grooves=sum(.42*np.exp(-((s-a)/.7)**2) for a in [8.5,16.5,24.0])
    q=np.sqrt((x/(width-grooves))**2+((z-center_z)/(depth-grooves*.5))**2)
    body=np.maximum.reduce([(q-1)*3.8,y,-31.6-y])
    parts=[body,ell(p,[0,-31.0,9.6],[1.3,1.6,1.35])]
    # Co1 transverse processes, and paired superior-facing posterior cornua.
    for side in [-1,1]:
        parts.append(chain(p,[[side*7.3,-5.5,0],[side*11.2,-7.2,-.1],[side*16.0,-7.4,.3]],[3.4,2.8,.85]))
        parts.append(chain(p,[[side*5,-2.5,-3.0],[side*5.3,.1,-3.8],[side*5.5,3.7,-4.8]],[1.7,1.15,.45]))
    return union(parts,.65)


def tooth_transform(source,fdi):
    upper=fdi<30; side=1 if fdi in [28,38] else -1
    def crown_center(v):
        part=v[v[:,1]<v[:,1].min()+.003] if upper else v[v[:,1]>v[:,1].max()-.003]
        return part.mean(0)
    c1=crown_center(source[f'tooth{fdi-2}'][0]); c2=crown_center(source[f'tooth{fdi-1}'][0])
    posterior=c2-c1
    # Extrapolate the local arch tangent without unbounded elevation.
    posterior[1]=0; posterior/=np.linalg.norm(posterior)
    spacing=.0089 if upper else .0101
    c=c2+posterior*spacing
    c[1]+= .0024 if upper else .0029
    # z points mesially, x buccolingually; coronal axis follows curve of Spee.
    z=-posterior; x=np.array([z[2],0,-z[0]])
    y=np.array([0,-1 if upper else 1,0.])
    # modest distal root inclination relative to crown; deterministic by arch
    tilt=.10 if upper else .16
    y=(y+posterior*tilt); y/=np.linalg.norm(y)
    z=z-y*np.dot(z,y); z/=np.linalg.norm(z); x=np.cross(y,z)
    # Local occlusal average top ~0.8 mm, center placed from source crown band.
    c=c-y*.0007
    return np.column_stack([x,y,z]),c,dict(reference=[f'tooth{fdi-2}',f'tooth{fdi-1}'],occlusal_anchor=c.tolist(),method='Local first-to-second molar crown tangent, extrapolated distal spacing; ideal erupted third molar')


def main():
    ap=argparse.ArgumentParser();ap.add_argument('--render',action='store_true');args=ap.parse_args()
    source=read_source(); result=[]; registration={}
    # Ear anchors registered against the external meatus / petrous temporal region.
    anchors={'L':np.array([.0425,1.5735,-.0125]),'R':np.array([-.0425,1.5735,-.0125])}
    for side in ['L','R']:
        # local +x is medial, local +z anterior, +y superior.
        rot=np.diag([-1 if side=='L' else 1,1,1])
        for name,field,lo,hi,step,target in [
            ('malleus',malleus,[-2,-5,-2],[2,5,3],.16,2300),
            ('incus',incus,[-1.5,-3,-6],[3,4.5,0],.14,2400),
            ('stapes',stapes,[1.9,-3,-3],[5.7,-.9,1],.075,2600)]:
            print('Building',side,name,flush=True)
            v,t=implicit(field,lo,hi,step,target);v=v@rot.T*.001+anchors[side]
            if np.linalg.det(rot)<0:t=t[:,[0,2,1]]
            result.append((f'{side}.{name}',v,t))
            registration[f'{side}.{name}']={'reference':f'{side}.temporal','anchor':anchors[side].tolist(),'method':'Hand registered anatomical middle-ear region; local medial x, superior y, anterior z','uncertainty':'Approximate middle-ear location; source does not resolve middle-ear cavity/oval window'}
    # This source's caudal sacral profile must be checked; base is registered to it.
    sv=source['sacrum'][0]
    anchor=np.array([-.00032,.8566,-.09286])
    v,t=implicit(coccyx_field,[-19.013,-34.017,-7.011],[19,5,12],.63,4600)
    v=v*.001+anchor
    result.append(('coccyx',v,t));registration['coccyx']={'reference':'sacrum','anchor':anchor.tolist(),'method':'Base 0.4 mm inferior to the Y=0.857 m replacement sacrum cut plane; anterior-curving four-segment illustration','uncertainty':'Use Extras/sacrum.mesh replacement to avoid double-counting the source merged coccygeal tail; division is anatomical approximation'}
    for fdi in [18,28,38,48]:
        field=tooth_field(fdi<30,1 if fdi in [28,38] else -1)
        v,t=implicit(field,[-6.017,-15.013,-6.011],[6,3,6],.49,4200)
        rot,c,reg=tooth_transform(source,fdi);v=v@rot.T*.001+c
        if np.linalg.det(rot)<0:t=t[:,[0,2,1]]
        result.append((f'tooth{fdi}',v,t));registration[f'tooth{fdi}']=reg
    # Exact Atlas IDs, with teeth kept outside the adult-bone count.
    atlas=json.loads((ROOT.parent/'Atlas/bones.json').read_text())+json.loads((ROOT.parent/'Atlas/teeth.json').read_text())
    names={r['id']:r['name'] for r in atlas}; manifest=[];checks=[]
    assert set(source).isdisjoint(id for id,_,_ in result)
    assert set(source)|{id for id,_,_ in result} == set(names)
    with (HERE/'bones.mesh').open('wb') as f:
        for id,v,t in result:
            v=v.astype('<f4');t=t.astype('<u4')
            # World float32 at Y~1.57 m has ~0.12 micrometre steps.
            # Protect rare collapsed, submicron triangles without deleting
            # their topological faces: nudge only affected vertices by 0.5 um.
            for iteration in range(8):
                area2=np.linalg.norm(np.cross(v[t[:,1]]-v[t[:,0]],v[t[:,2]]-v[t[:,0]]),axis=1)
                bad=np.flatnonzero(area2==0)
                if not len(bad):break
                for face_id in bad:
                    face=t[face_id]
                    for j,vi in enumerate(face):
                        v[vi,j] += np.float32(5e-7*(1+iteration))
            assert np.all(np.linalg.norm(np.cross(v[t[:,1]]-v[t[:,0]],v[t[:,2]]-v[t[:,0]]),axis=1)>0)
            f.write(v.tobytes());f.write(t.tobytes())
            assert id in names
            manifest.append(dict(id=id,vertices=len(v),triangles=len(t),min=v.min(0).tolist(),max=v.max(0).tolist(),source='PROCEDURAL-ANATOMICAL-APPROXIMATION-v1'))
            m=trimesh.Trimesh(v,t,process=False); components=len(m.split(only_watertight=False))
            area=np.linalg.norm(np.cross(v[t[:,1]]-v[t[:,0]],v[t[:,2]]-v[t[:,0]]),axis=1)*.5
            checks.append(dict(id=id,name=names[id],vertices=len(v),triangles=len(t),finite=bool(np.isfinite(v).all()),indices_valid=bool(t.max()<len(v)),watertight=bool(m.is_watertight),winding_consistent=bool(m.is_winding_consistent),components=components,volume_m3=float(m.volume),min_triangle_area_m2=float(area.min()),euler_number=int(m.euler_number),bounds_mm=(np.ptp(v,axis=0)*1000).tolist()))
            print('Checking',id,len(t),m.is_watertight,m.is_winding_consistent,m.volume,components,area.min(),flush=True)
            assert m.is_watertight and m.is_winding_consistent and m.volume>0 and components==1 and area.min()>0
    (HERE/'meshes.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n')
    (HERE/'registration.json').write_text(json.dumps(registration,ensure_ascii=False,indent=2)+'\n')
    expected=sum((r['vertices']+r['triangles'])*12 for r in manifest)
    data=(HERE/'bones.mesh').read_bytes();assert len(data)==expected
    report=dict(meshes=len(manifest),adult_bones=7,teeth=4,source_bones=199,combined_adult_bones=206,source_teeth=28,combined_teeth=32,vertices=sum(x['vertices'] for x in manifest),triangles=sum(x['triangles'] for x in manifest),bytes=len(data),expected_bytes=expected,sha256=hashlib.sha256(data).hexdigest(),all_passed=True,meshes_validation=checks)
    (HERE/'validation.json').write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n')
    print(json.dumps({k:v for k,v in report.items() if k!='meshes_validation'},indent=2))
    if args.render: render(source,result)


def render(source,result):
    import matplotlib
    matplotlib.use('Agg')
    import matplotlib.pyplot as plt
    from mpl_toolkits.mplot3d.art3d import Poly3DCollection
    extra={id:(v,t) for id,v,t in result}
    if (HERE/'sacrum.json').exists():
        r=json.loads((HERE/'sacrum.json').read_text())[0]
        with (HERE/'sacrum.mesh').open('rb') as f:
            v=np.frombuffer(f.read(r['vertices']*12),'<f4').reshape(-1,3)
            t=np.frombuffer(f.read(r['triangles']*12),'<u4').reshape(-1,3)
        source['sacrum']=(v,t)
    def add(ax,pair,color,alpha=1):
        v,t=pair;coll=Poly3DCollection(v[t]*1000,facecolors=color,linewidths=0,alpha=alpha,shade=True);ax.add_collection3d(coll)
    def setup(ax,title,bounds,elev,azim):
        ax.set_title(title,fontsize=10);ax.set_xlim(*bounds[0]);ax.set_ylim(*bounds[2]);ax.set_zlim(*bounds[1]);ax.view_init(elev,azim);ax.set_box_aspect([np.ptp(b) for b in [bounds[0],bounds[2],bounds[1]]]);ax.set_xlabel('X left (mm)');ax.set_ylabel('Z anterior (mm)');ax.set_zlabel('Y superior (mm)')
    # Reorder coordinates so matplotlib's vertical is anatomical superior.
    src={k:(v[:,[0,2,1]],t) for k,(v,t) in source.items()};ex={k:(v[:,[0,2,1]],t) for k,(v,t) in extra.items()}
    fig=plt.figure(figsize=(16,12),facecolor='#f6f4ef')
    ax=fig.add_subplot(231,projection='3d')
    for k,c in [('L.malleus','#d0883d'),('L.incus','#68a6a5'),('L.stapes','#b56a7f')]:add(ax,ex[k],c)
    setup(ax,'Left ossicular chain - actual scale',[(36,45),(1568,1579),(-19,-9)],15,110)
    ax=fig.add_subplot(232,projection='3d');add(ax,src['L.temporal'],'#c9c4b9',.12)
    for k in ['L.malleus','L.incus','L.stapes']:add(ax,ex[k],'#bd682e')
    setup(ax,'Registered inside left temporal region',[(10,75),(1540,1620),(-68,35)],12,120)
    ax=fig.add_subplot(233,projection='3d');add(ax,src['sacrum'],'#ccc3b0');add(ax,ex['coccyx'],'#bc7637')
    setup(ax,'Caudal sacral contour and illustrative coccyx',[(-70,70),(780,980),(-115,0)],12,20)
    ax=fig.add_subplot(234,projection='3d')
    for k in ['tooth14','tooth15','tooth16','tooth17','tooth24','tooth25','tooth26','tooth27']:add(ax,src[k],'#d4c7ae')
    for k in ['tooth18','tooth28']:add(ax,ex[k],'#c78246')
    setup(ax,'Maxillary third molars, crowns / roots',[(-40,40),(1520,1555),(.01*1000,60)],-15,-75)
    ax=fig.add_subplot(235,projection='3d')
    for k in ['tooth34','tooth35','tooth36','tooth37','tooth44','tooth45','tooth46','tooth47']:add(ax,src[k],'#d4c7ae')
    for k in ['tooth38','tooth48']:add(ax,ex[k],'#c78246')
    setup(ax,'Mandibular third molars, crowns / roots',[(-42,42),(1505,1540),(5,60)],30,-85)
    ax=fig.add_subplot(236,projection='3d');add(ax,ex['tooth38'],'#c78246')
    v=extra['tooth38'][0]*1000;bounds=[(v[:,i].min()-1,v[:,i].max()+1) for i in range(3)]
    setup(ax,'Procedural third molar: cusps, fissures, roots',bounds,25,-60)
    fig.suptitle('Procedural anatomical supplements - original models, not scans',fontsize=16)
    fig.tight_layout();fig.savefig(HERE/'preview.png',dpi=180);plt.close(fig)


if __name__=='__main__':main()
