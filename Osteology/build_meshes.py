#!/usr/bin/env python3
"""Reproduce an attribution-preserving BodyParts3D osteology mesh bundle."""
from pathlib import Path
import sys, json, csv, re, subprocess, concurrent.futures, argparse
BASE=Path(__file__).resolve().parent
CACHE=BASE/'cache'; CACHE.mkdir(exist_ok=True)
sys.path.insert(0,str(CACHE/'lib'))
REV='2c83c698788cff57f6317bddcf712e7acfbea7d8'
ROOT=f'https://raw.githubusercontent.com/Kevin-Mattheus-Moerman/BodyParts3D/{REV}/'
DATA='assets/BodyParts3D_data/'

def download(url,path):
    if not path.exists():
        path.parent.mkdir(parents=True,exist_ok=True)
        temporary = path.with_suffix(path.suffix+'.download')
        subprocess.run(['curl','-fLsS','--retry','3','--connect-timeout','20',url,'-o',str(temporary)],check=True)
        temporary.replace(path)

for file in ['parts_list_e.txt','LICENSE_content']:
    download(ROOT+DATA+file,CACHE/file)
labels={row[1]:row[0] for row in csv.reader((CACHE/'parts_list_e.txt').open(),delimiter='\t')}
ordinal=['','first','second','third','fourth','fifth','sixth','seventh','eighth','ninth','tenth','eleventh','twelfth']
manifest=[]
def add(id,name,extra=None):
    names=[name] if isinstance(name,str) else name
    manifest.append({'id':id,'sources':[labels[n] for n in names], 'names':names, **(extra or {})})
for key,name in [('frontal','frontal bone'),('occipital','occipital bone'),('sphenoid','sphenoid bone'),('ethmoid','ethmoid'),('vomer','vomer'),('mandible','mandible'),('hyoid','hyoid bone')]:add(key,name)
for side,word in [('L','left'),('R','right')]:
    for key in ['parietal','temporal','maxilla','zygomatic','nasal','lacrimal','palatine','inferior_nasal_concha']:
        term=key.replace('_',' ')
        if key not in ['maxilla','inferior_nasal_concha']:term+=' bone'
        add(side+'.'+key,word+' '+term)
for i in range(1,8):add('C'+str(i),{1:'atlas',2:'axis'}.get(i,ordinal[i]+' cervical vertebra'))
for p,n,word in [('T',12,'thoracic'),('L',5,'lumbar')]:
    for i in range(1,n+1):add(p+str(i),ordinal[i]+' '+word+' vertebra')
add('sacrum','sacrum')
add('sternum',['manubrium','body of sternum','xiphoid process'])
for side,word in [('L','left'),('R','right')]:
    for i in range(1,13):add(side+'.rib'+str(i),word+' '+ordinal[i]+' rib')
    for key in ['clavicle','scapula','humerus','radius','ulna','scaphoid','lunate','triquetrum','pisiform','trapezium','trapezoid','capitate','hamate','hip','femur','patella','tibia','fibula','talus','calcaneus','navicular','cuboid','medial_cuneiform','intermediate_cuneiform','lateral_cuneiform']:
        term=key.replace('_',' ')
        if key=='triquetrum':term='triquetral'
        if key in ['hip','cuboid'] or 'cuneiform' in key:term+=' bone'
        name=word+' '+term
        if key=='navicular':name='navicular bone of '+word+' foot'
        add(side+'.'+key,name)
    for i in range(1,6):
        for part in ['metacarpal','metatarsal']:add(side+'.'+part+str(i),word+' '+ordinal[i]+' '+part+' bone')
        for region in ['hand','foot']:
            digit=(['','thumb','index finger','middle finger','ring finger','little finger'] if region=='hand' else ['','big toe','second toe','third toe','fourth toe','little toe'])[i]
            for section in ['proximal','middle','distal']:
                if section=='middle' and i==1:continue
                add(side+'.'+region+'_'+section+str(i),section+' phalanx of '+word+' '+digit)
for quadrant,word,jaw in [(1,'right','upper'),(2,'left','upper'),(3,'left','lower'),(4,'right','lower')]:
    for position in range(1,8):
        term={1:'central secondary incisor',2:'lateral secondary incisor',3:'secondary canine',4:'first secondary premolar',5:'second secondary premolar',6:'first secondary molar',7:'second secondary molar'}[position]
        add('tooth'+str(quadrant)+str(position),word+' '+jaw+' '+term+' tooth',{'kind':'tooth'})
assert len(manifest)==227
(BASE/'sources.json').write_text(json.dumps({'repository':ROOT,'commit':REV,'meshes':manifest},indent=2)+'\n')
args=argparse.ArgumentParser(); args.add_argument('--download-only',action='store_true');args.add_argument('--budget',type=int,default=280000); opt=args.parse_args()
source_ids=sorted(set(s for m in manifest for s in m['sources']))
def fetch(s):
    p=CACHE/'stl'/(s+'.stl');download(ROOT+DATA+'stl/'+s+'.stl',p)
    size=p.stat().st_size
    import struct
    with p.open('rb') as source:
        header=source.read(84)
    if len(header)!=84 or size!=84+struct.unpack('<I',header[80:84])[0]*50:
        raise ValueError(f'Incomplete or invalid binary STL: {p}')
    return size
with concurrent.futures.ThreadPoolExecutor(max_workers=12) as pool:
    total=sum(pool.map(fetch,source_ids))
print(f'Downloaded {len(source_ids)} STL parts, {total/1e6:.1f} MB',flush=True)
if opt.download_only:sys.exit()

import numpy as np
import trimesh
import fast_simplification
meshes=[]
for item in manifest:
    meshes.append(trimesh.util.concatenate([trimesh.load_mesh(CACHE/'stl'/(s+'.stl'),process=True) for s in item['sources']]))
for key in ['L.femur','R.femur','frontal','occipital','L.foot_distal1','C1','sacrum','sternum']:
    m=meshes[next(i for i,x in enumerate(manifest) if x['id']==key)]
    print(key, 'centroid',m.centroid,'bounds',m.bounds.tolist(),flush=True)
# BodyParts3D source: X toward anatomical left, Y posterior, Z superior.
# Rotation is proper (determinant +1): target (X,Y,Z)=(source X, source Z, -source Y).
rotation=np.array([[1.,0.,0.],[0.,0.,1.],[0.,-1.,0.]])
all_bounds=np.array([m.bounds @ rotation.T for m in meshes]);
lo=all_bounds.reshape(-1,3).min(axis=0);hi=all_bounds.reshape(-1,3).max(axis=0)
# Source bounds corner transform may invert Z; min/max above intentionally recomputed.
scale=1.7/(hi[1]-lo[1]);offset=np.array([(lo[0]+hi[0])/2,lo[1],(lo[2]+hi[2])/2])
counts=np.array([len(m.faces) for m in meshes]);print('Raw triangles:',sum(counts),flush=True)
# Preserve a floor for small bones; distribute the remaining budget in proportion to sqrt(area).
minimum=np.minimum(counts,350)
weights=np.sqrt(np.array([m.area for m in meshes]))
budgets=np.minimum(counts,minimum+np.floor(max(0,opt.budget-sum(minimum))*weights/weights.sum()).astype(int))
# Distribute spare faces to high complexity surfaces without exceeding total budget.
while sum(budgets)<min(opt.budget,sum(counts)):
    remaining=counts-budgets; available=np.where(remaining>0)[0]
    if not len(available):break
    extra=max(1,(opt.budget-sum(budgets))//len(available));budgets[available]+=np.minimum(remaining[available],extra)
meta=[]; quality=[]
with (BASE/'bones.mesh').open('wb') as output:
    for item,m,target in zip(manifest,meshes,budgets):
        m.remove_unreferenced_vertices()
        if len(m.faces)>target:
            points,faces=fast_simplification.simplify(np.asarray(m.vertices,dtype=np.float64),np.asarray(m.faces,dtype=np.int32),target_count=int(target),agg=7)
            m=trimesh.Trimesh(vertices=points,faces=faces,process=True)
        m.update_faces(m.nondegenerate_faces());m.update_faces(m.unique_faces());m.remove_unreferenced_vertices()
        # Establish winding per connected component wherever supported by the source topology.
        trimesh.repair.fix_normals(m,multibody=True)
        points=((m.vertices@rotation.T)-offset)*scale
        points=np.asarray(points,dtype='<f4');faces=np.asarray(m.faces,dtype='<u4')
        output.write(points.tobytes());output.write(faces.tobytes())
        meta.append({'id':item['id'],'vertices':len(points),'triangles':len(faces),'min':points.min(axis=0).tolist(),'max':points.max(axis=0).tolist(),'source':'+'.join(item['sources'])})
        quality.append({'id':item['id'],'watertight':bool(m.is_watertight),'windingConsistent':bool(m.is_winding_consistent),'signedVolume':float(m.volume*scale**3)})
        print(item['id'],len(points),len(faces),flush=True)
(BASE/'meshes.json').write_text(json.dumps(meta,indent=2)+'\n')
transform={'sourceAxes':{'X':'anatomical left','Y':'posterior','Z':'superior'},'targetAxes':{'X':'anatomical left / viewer right','Y':'superior','Z':'anterior / viewer'},'formula':'target = (rotation @ source - offset) * scale','rotation':rotation.tolist(),'offset':offset.tolist(),'scale':scale,'targetHeightMeters':1.7}
(BASE/'transform.json').write_text(json.dumps(transform,indent=2)+'\n')
(BASE/'quality.json').write_text(json.dumps(quality,indent=2)+'\n')
missing=['coccyx']+[side+'.'+name for side in ['L','R'] for name in ['malleus','incus','stapes']]+['tooth18','tooth28','tooth38','tooth48']
(BASE/'missing.json').write_text(json.dumps(missing,indent=2)+'\n')
print('Finished:',len(meta),'meshes,',sum(x['triangles'] for x in meta),'triangles;',transform,flush=True)
