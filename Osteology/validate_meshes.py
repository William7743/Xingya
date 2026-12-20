#!/usr/bin/env python3
from pathlib import Path
import sys,json,hashlib,os
p=Path(__file__).resolve().parent
sys.path.insert(0,str(p/'cache/lib'))
import numpy as np
meta=json.load((p/'meshes.json').open());data=(p/'bones.mesh').read_bytes();offset=0;meshes={};fingerprints={}
for m in meta:
    vc,tc=m['vertices'],m['triangles']
    verts=np.frombuffer(data,dtype='<f4',count=vc*3,offset=offset).reshape(-1,3);offset+=vc*12
    faces=np.frombuffer(data,dtype='<u4',count=tc*3,offset=offset).reshape(-1,3);offset+=tc*12
    assert np.isfinite(verts).all() and faces.max()<vc
    assert len(np.unique(verts,axis=0))==vc
    assert len(np.unique(np.sort(faces,axis=1),axis=0))==tc
    assert np.all(np.linalg.norm(np.cross(verts[faces[:,1]]-verts[faces[:,0]],verts[faces[:,2]]-verts[faces[:,0]]),axis=1)>0)
    assert np.allclose(verts.min(axis=0),m['min']) and np.allclose(verts.max(axis=0),m['max'])
    digest=hashlib.sha256(verts.tobytes()+faces.tobytes()).hexdigest()
    assert digest not in fingerprints,(m['id'],fingerprints.get(digest))
    fingerprints[digest]=m['id'];meshes[m['id']]=(verts,faces)
assert offset==len(data)
assert len(meta)==227 and len([x for x in meta if x['id'].startswith('tooth')])==28
assert meshes['L.femur'][0][:,0].mean()>0>meshes['R.femur'][0][:,0].mean()
assert meshes['frontal'][0][:,2].mean()>meshes['occipital'][0][:,2].mean()
report={'meshes':len(meta),'boneMeshes':199,'toothMeshes':28,'triangles':sum(x['triangles'] for x in meta),'vertices':sum(x['vertices'] for x in meta),'binaryBytes':len(data),'sha256':hashlib.sha256(data).hexdigest(),'allIndicesInRange':True,'allPositionsFinite':True,'noDuplicateMeshes':True,'noDuplicateVerticesPerMesh':True,'noDegenerateFaces':True,'noDuplicateFacesPerMesh':True,'orientationLandmarksPassed':True}
(p/'validation.json').write_text(json.dumps(report,indent=2)+'\n');print(json.dumps(report,indent=2))
if '--render' in sys.argv:
    os.environ['MPLCONFIGDIR']=str(p/'cache/matplotlib')
    import matplotlib
    matplotlib.use('Agg')
    import matplotlib.pyplot as plt
    from matplotlib.collections import PolyCollection
    fig,axes=plt.subplots(1,3,figsize=(11,11),facecolor='#182330')
    for ax,angle,title in zip(axes,[0,np.pi/2,np.pi/6],['Front: anatomical left is viewer right','Left profile: anterior faces right','Oblique']):
        rot=np.array([[np.cos(angle),0,np.sin(angle)],[0,1,0],[-np.sin(angle),0,np.cos(angle)]])
        tris=[];colors=[];depth=[]
        for j,(id,(v,f)) in enumerate(meshes.items()):
            xyz=(v@rot.T)[f]; normals=np.cross(xyz[:,1]-xyz[:,0],xyz[:,2]-xyz[:,0]);normals/=np.maximum(np.linalg.norm(normals,axis=1)[:,None],1e-12)
            visible=normals[:,2]>0
            xyz=xyz[visible];normals=normals[visible]
            shade=np.clip(0.42+0.58*np.maximum(normals@np.array([-.3,.4,.866]),0),0,1)
            base=np.array([.96,.90,.75]) if not id.startswith('tooth') else np.array([1.,1.,1.])
            tris.append(xyz[:,:,:2]);depth.append(xyz[:,:,2].mean(axis=1));colors.append(shade[:,None]*base)
        tris=np.concatenate(tris);depth=np.concatenate(depth);colors=np.concatenate(colors);order=np.argsort(depth)
        ax.add_collection(PolyCollection(tris[order],facecolors=colors[order],edgecolors='none',antialiased=False))
        ax.set(xlim=(-.39,.39),ylim=(-.03,1.74),aspect='equal');ax.axis('off');ax.set_facecolor('#182330');ax.set_title(title,color='white',fontsize=10)
    fig.tight_layout();fig.savefig(p/'cache/preview.png',dpi=160,facecolor=fig.get_facecolor());plt.close(fig)
