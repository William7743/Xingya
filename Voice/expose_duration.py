from pathlib import Path
import sys
sys.path.insert(0,str(Path(__file__).resolve().parent))
from onnx_duration import *
source=Path(sys.argv[1]) if len(sys.argv)>1 else Path(__file__).resolve().parents[2]/'Voice/kokoro-v1.0.int8.onnx'
data=source.read_bytes();graph=next(v for f,t,v,r in fields(data) if f==7)
nodes=[v for f,t,v,r in fields(graph) if f==1]
if any("duration" in texts(v,1) for f,t,v,raw in fields(graph) if f==12):
    raise SystemExit("The graph already has a duration output. Use the original unmodified Kokoro model.")
if not any("/encoder/Gather_output_0" in texts(n,2) for n in nodes):
    raise SystemExit("No compatible duration tensor in this model")
# The existing int64 per-token durations feed CumSum/Range, i.e. the actual
# length regulator. Identity exposes them without running another predictor.
name=b'/encoder/Gather_output_0'
identity=msg(1,name)+msg(2,b'duration')+msg(3,b'VisemeDurationOutput')+msg(4,b'Identity')
shape=msg(1,msg(2,b'phoneme_count'))
type_info=msg(1,integer(1,7)+msg(2,shape))
value_info=msg(1,b'duration')+msg(2,type_info)
newgraph=graph+msg(1,identity)+msg(12,value_info)
patched=b''.join(msg(7,newgraph) if f==7 else raw for f,t,v,raw in fields(data))
dest=Path(sys.argv[2]) if len(sys.argv)>2 else Path(__file__).resolve().parent/'kokoro-duration.onnx'
if dest.resolve()==source.resolve():raise SystemExit('Choose a new output file')
dest.write_bytes(patched)
print('wrote',dest,len(patched)-len(data),'bytes of metadata/Identity added')
