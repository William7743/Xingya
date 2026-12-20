#!/usr/bin/env python3
"""Build immutable, directly memory-mappable FAFB data. No threshold or sampling."""
from pathlib import Path
import argparse, csv, gzip, hashlib, json, struct, subprocess, collections
import numpy as np

BASE="https://storage.googleapis.com/flywire-data/codex/data/fafb/783/"
HASHES={
    "classification":"e946b552f4056dfc977707be0674609832c3f64332a22d69dc0d9615e7aae663",
    "consolidated_cell_types":"8aba246d71dc40361677493629972ce3883048c3d02010adc42bda22962a1a2d",
    "coordinates":"14337121f451f98c2576cee72c24409ada5aaf7948b7c7ca8de9040296840e05",
    "neurons":"6a6b3759e635f0f35a677d169052362131ec61d95f55919298b55c43fce4e719",
    "connections_princeton_no_threshold":"62c2e562a7470bfd32cbb98e36af3daa607ba0822b37223b34f2aa45250a920e",
}
TYPES=['other','LC10a','AOTU019','AOTU025','DNa02','LC9','DNp09','PFL3','DNa01','LPLC2','LC4','DNp01','LC16','MDN','EPG','LPLC1','DNp03','DNp06','LC11','DNp02','DNa03','DNp04','LC6','LC12','DNp11','PFL2']
CLASSES=['other','optic','central','sensory','visual_projection','ascending','descending','sensory_ascending','visual_centrifugal','motor','endocrine']
NT=['','ACH','GABA','GLUT','DA','OCT','SER']
SIDE=['','left','right','center']
def sha(path):
    with open(path,'rb') as f: return hashlib.file_digest(f,'sha256').hexdigest()
def require(b,reason):
    if not b: raise ValueError(reason)
def main():
    cli=argparse.ArgumentParser()
    cli.add_argument('--cache',type=Path,default=Path('Research/FAFB'))
    cli.add_argument('--out',type=Path,default=Path('FlyWire'))
    cli.add_argument('--download',action='store_true')
    args=cli.parse_args()
    args.cache.mkdir(exist_ok=True,parents=True)
    args.out.mkdir(exist_ok=True,parents=True)
    def path(k): return args.cache/(k+'.csv.gz')
    for name,digest in HASHES.items():
        p=path(name)
        if args.download and not p.exists():
            tmp=p.with_suffix('.gz.part')
            subprocess.run(['curl','-fsSL','--retry','3','-o',str(tmp),BASE+p.name],check=True)
            require(sha(tmp)==digest,"remote version changed: "+name);tmp.replace(p)
        require(sha(p)==digest,"source changed: "+name)
    print('Five public files verified.',flush=True)
    def table(k):
        with gzip.open(path(k),'rt') as f: yield from csv.DictReader(f)
    neurons={r['root_id']:r['nt_type'] for r in table('neurons')}
    cls={r['root_id']:(r['side'],r['super_class']) for r in table('classification')}
    types={r['root_id']:r['primary_type'] for r in table('consolidated_cell_types')}
    points={}
    for r in table('coordinates'):
        i=r['root_id']
        if i not in points: points[i]=tuple(map(int,r['position'][1:-1].split()))
    ids=sorted(neurons);n=len(ids)
    require(n==139255 and neurons.keys()==cls.keys()==points.keys(),'Mismatched root IDs')
    lookup={k.encode():i for i,k in enumerate(ids)}
    nodes=bytearray()
    for k in ids:
        side,cl=cls[k]; typ=types.get(k,'')
        nodes+=struct.pack('<QfffBBBB',int(k),*points[k],TYPES.index(typ) if typ in TYPES else 0,SIDE.index(side),CLASSES.index(cl),NT.index(neurons[k]))
    # Sort by (pre,post). Each original region row has its own edge.
    # Edge payload is lossless for all used fields (target, transmitter, count).
    count_ids={0:0}
    raw=np.empty(24000000,dtype=np.uint64); m=0
    nts={k.encode():i for i,k in enumerate(NT)}
    with gzip.open(path('connections_princeton_no_threshold'),'rb') as f:
        require(f.readline().strip()==b'pre_root_id,post_root_id,neuropil,syn_count,nt_type','unexpected schema')
        for line in f:
            a,b,_,c,chem=line.rstrip().split(b',');num=int(c);nt=nts[chem]
            code=count_ids.setdefault(num,len(count_ids))
            if not 0<num or nt==0 or code>=2048: raise ValueError(line)
            raw[m]=(lookup[a]<<32)|(lookup[b]<<14)|(nt<<11)|code;m+=1
            if m%5000000==0: print(m,'edges decoded',flush=True)
    raw=raw[:m];raw.sort()
    pres=(raw>>32).astype(np.int32)
    offsets=np.zeros(n+1,dtype='<u4')
    offsets[1:]=np.bincount(pres,minlength=n).cumsum()
    pairs=int(np.count_nonzero((raw[1:]^raw[:-1])>>14))+1
    edges=raw.astype('<u4')
    strength=np.zeros(2048,dtype='<u4')
    for val,key in count_ids.items(): strength[key]=val
    counts=strength[edges & 2047]
    syn=int(counts.sum())
    post=edges>>14
    out=args.out/'FAFB783.bin'
    with open(out.with_suffix('.tmp'),'wb') as f:
        f.write(struct.pack('<8sIIQQ',b'FW783A01',n,m,syn,pairs));strength.tofile(f);f.write(nodes)
        offsets.tofile(f);edges.tofile(f)
    out.with_suffix('.tmp').replace(out)
    results=dict(neurons=n,region_rows=m,synapses=syn,directed_pairs=pairs,inputs=int(np.count_nonzero(np.bincount(post))),outputs=int(np.count_nonzero(np.diff(offsets))),autapses=int(np.count_nonzero(pres==post)),largest_synapse_count=int(counts.max()),cells_with_no_incident_edges=int(np.count_nonzero((np.bincount(post,minlength=n)==0)&(np.diff(offsets)==0))))
    print(results,flush=True)
    labels=np.array([TYPES.index(types[k]) if types.get(k) in TYPES else 0 for k in ids])
    traces=collections.Counter()
    for i in np.flatnonzero(labels):
        for j in range(int(offsets[i]),int(offsets[i+1])):
            t=post[j]
            if not labels[t]: continue
            ai=ids[i];bi=ids[t]
            desc=types[ai]+'_'+cls[ai][0]+' -> '+types[bi]+'_'+cls[bi][0]
            traces[desc]+=int(counts[j])
    manifest={'snapshot':'FlyWire FAFB 783','license':'CC BY-NC 4.0','base_url':BASE,'source_sha256':HASHES,'graph_sha256':sha(out),'counts':results,'cell_groups':TYPES,'classes':CLASSES,'side':SIDE,'nt':NT,'group_synapses':dict(sorted(traces.items()))}
    (args.out/'FAFB783.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n')
    print('SHA256',manifest['graph_sha256'])
if __name__=='__main__': main()
