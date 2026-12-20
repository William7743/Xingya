#!/usr/bin/env python3
"""Independent binary replay and combined Atlas-ID coverage validation."""
from pathlib import Path
import sys,json,hashlib
HERE=Path(__file__).resolve().parent;ROOT=HERE.parent
sys.path.insert(0,str(ROOT/'cache/lib'))
import numpy as np
import trimesh

def read(binary,manifest):
    raw=binary.read_bytes();off=0;out={};checks=[]
    for r in json.loads(manifest.read_text()):
        nv,nt=r['vertices'],r['triangles']
        v=np.frombuffer(raw,dtype='<f4',count=nv*3,offset=off).reshape(-1,3);off+=nv*12
        t=np.frombuffer(raw,dtype='<u4',count=nt*3,offset=off).reshape(-1,3);off+=nt*12
        assert r['id'] not in out
        assert np.isfinite(v).all() and t.max()<nv
        assert np.allclose(v.min(0),r['min'],rtol=0,atol=1e-9)
        assert np.allclose(v.max(0),r['max'],rtol=0,atol=1e-9)
        m=trimesh.Trimesh(v,t,process=False)
        area=np.linalg.norm(np.cross(v[t[:,1]]-v[t[:,0]],v[t[:,2]]-v[t[:,0]]),axis=1)
        assert (area>0).all() and m.is_watertight and m.is_winding_consistent and m.volume>0
        assert len(m.split(only_watertight=False))==1
        if r['id'].endswith('stapes'):assert m.euler_number==0
        elif r['id']!='sacrum':assert m.euler_number==2
        checks.append({'id':r['id'],'replayed':True,'vertices':nv,'triangles':nt,'watertight':bool(m.is_watertight),'euler_number':int(m.euler_number),'volume_m3':float(m.volume)})
        out[r['id']]=(v,t)
    assert off==len(raw)
    return out,checks,hashlib.sha256(raw).hexdigest()

extras,checks,sha=read(HERE/'bones.mesh',HERE/'meshes.json')
sacrum,schecks,ssha=read(HERE/'sacrum.mesh',HERE/'sacrum.json')
base=json.loads((ROOT/'meshes.json').read_text());base_ids={r['id'] for r in base}
bones={r['id'] for r in json.loads((ROOT.parent/'Atlas/bones.json').read_text())}
teeth={r['id'] for r in json.loads((ROOT.parent/'Atlas/teeth.json').read_text())}
assert set(extras).isdisjoint(base_ids)
assert set(sacrum)=={'sacrum'}
combined=base_ids|set(extras)
assert combined==bones|teeth and len(combined&bones)==206 and len(combined&teeth)==32
# Anatomical coordinate sanity checks, not a claim of patient-specific accuracy.
for side,sign in [('L',1),('R',-1)]:
    for name in ['malleus','incus','stapes']:
        v=extras[f'{side}.{name}'][0]
        assert np.all(v[:,0]*sign>0) and v[:,1].min()>1.565 and v[:,1].max()<1.581
for fdi in [18,28,38,48]:
    v=extras[f'tooth{fdi}'][0]
    previous=next(r for r in base if r['id']==f'tooth{fdi-1}')
    assert v[:,2].mean()<np.mean([previous['min'][2],previous['max'][2]])
report=dict(all_passed=True,coverage={'adult_bones':206,'teeth_separate':32,'missing_ids':[],'duplicate_extra_ids':[]},binary_sha256=sha,sacrum_sha256=ssha,meshes=checks+schecks)
(HERE/'replay_validation.json').write_text(json.dumps(report,indent=2)+'\n')
print(json.dumps({k:v for k,v in report.items() if k!='meshes'},indent=2))
