"""Expose an existing duration tensor; preserve every graph node and initializer."""
from pathlib import Path

def varint(data, i):
    n=0; shift=0
    while True:
        b=data[i];i+=1;n|=(b&127)<<shift
        if b<128:return n,i
        shift+=7
        if shift>63:raise ValueError('invalid protobuf varint')

def fields(data):
    i=0
    while i<len(data):
        start=i;tag,i=varint(data,i);kind=tag&7
        if kind==0:value,i=varint(data,i)
        elif kind in (1,5):size=8 if kind==1 else 4;value=data[i:i+size];i+=size
        elif kind==2:size,i=varint(data,i);value=data[i:i+size];i+=size
        else:raise ValueError('unsupported protobuf wire type')
        yield tag>>3,kind,value,data[start:i]

def enc(n):
    out=bytearray()
    while n>127:out.append((n&127)|128);n>>=7
    out.append(n);return bytes(out)
def msg(k,v):return enc(k*8+2)+enc(len(v))+v
def integer(k,v):return enc(k*8)+enc(v)
def texts(node,k):return [v.decode() for f,t,v,r in fields(node) if f==k and t==2]

if __name__=='__main__':
    import sys
    source=Path(sys.argv[1]) if len(sys.argv)>1 else Path(__file__).resolve().parents[2]/'Voice/kokoro-v1.0.int8.onnx'
    data=source.read_bytes();graph=next(v for f,t,v,r in fields(data) if f==7)
    nodes=[v for f,t,v,r in fields(graph) if f==1]
    for i,n in enumerate(nodes):
        op=texts(n,4)[0];name=texts(n,3)
        if op in ('Round','Ceil','Clip','CumSum','Expand','Range') or any('duration' in x.lower() for x in name):
            print(i,op,name,texts(n,1),texts(n,2))
