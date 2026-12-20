import sys, os, io, wave, re, struct, json, time
from pathlib import Path
root=Path(__file__).resolve().parent
assets=Path(os.environ.get('XY_VOICE_ROOT',str(root)))
sys.path.insert(0,str(assets/'lib'))
sys.path.insert(0,str(root))
out=sys.stdout.buffer
sys.stdout=sys.stderr
import numpy as np, onnxruntime as rt
from kokoro_onnx import Kokoro
from viseme_map import targets
from voice_chunks import split_small
opt=rt.SessionOptions();opt.intra_op_num_threads=4;opt.inter_op_num_threads=1
opt.add_session_config_entry('session.intra_op.allow_spinning','0')
model=root/'kokoro-duration.onnx'
if not model.exists():model=assets/'kokoro-duration.onnx'
if not model.exists():model=assets/'kokoro-v1.0.int8.onnx'
session=rt.InferenceSession(str(model),sess_options=opt,providers=['CPUExecutionProvider'])
engine=Kokoro.from_session(session,str(assets/'voices-v1.0.bin'))
g2p=None
def parts(text):
    # Keep typographic contractions in one English phrase ("I'll", "don't").
    # Only replace apostrophes between Latin letters, leaving quotes in Chinese intact.
    text=re.sub(r"(?<=[A-Za-z])[\u2018\u2019\u02bc\uff07](?=[A-Za-z])","'",text)
    text=re.sub(r'```[\s\S]*?```|https?://\S+|[*#`_]',' ',text)
    text=re.sub(r'\[([^]]+)\]\([^)]*\)',r'\1',text)
    pattern=r"([A-Za-z][A-Za-z0-9\s.,!?\x27:;\-]*)"
    first=True
    for bit in re.split(pattern,text):
        bit=bit.strip()
        if not re.search(r'[a-zA-Z0-9\u4e00-\u9fff]',bit):continue
        english=bool(re.search('[a-zA-Z]',bit))
        for part in split_small(bit,english,first):
            yield english,part;first=False


def generate(text):
    global g2p
    for english,part in parts(text):
        started=time.perf_counter()
        if english:source=part;voice='af_heart';speed=1.02;is_phonemes=False
        else:
            if g2p is None:
                from misaki.zh import ZHG2P
                g2p=ZHG2P()
            source=g2p(part)[0];voice='zf_xiaoxiao';speed=1.03;is_phonemes=True
            if not source.strip():continue
        # Identical batching, style selection, speed and trimming to old create().
        # Bypass create_timed's optional new punctuation-padding pass so the
        # original audio path is unchanged; no second inference/alignment pass.
        style,phonemes,batches=engine._prepare(source,voice,speed,'en-us',is_phonemes,.25,.1)
        data,spoken=engine._create_batches(batches,style,speed,True)
        if not data.size or not np.isfinite(data).all():continue
        shapes=targets(''.join(t.phoneme for t in spoken))
        events=[{'p':t.phoneme,'s':t.start+.020,'e':t.end+.020,'c':shape[0],'v':shape[1]}
                for t,shape in zip(spoken,shapes) if t.end>t.start]
        metadata={'version':1,'source':'kokoro-duration' if engine.has_timings else 'amplitude-only',
                  'rate':24000,'paddingSamples':[480,2400],'text':part,'lang':'en' if english else 'zh',
                  'events':events,'synthesisSeconds':time.perf_counter()-started}
        pcm=(np.pad(data.clip(-.98,.98),(480,2400))*32767).astype('<i2').tobytes()
        metadata['samples']=len(pcm)//2
        yield pcm,metadata

def wav(pcm):
    b=io.BytesIO()
    with wave.open(b,'wb') as f:f.setparams((1,2,24000,0,'NONE',''));f.writeframes(pcm)
    return b.getvalue()

def send(payload):
    out.write(struct.pack('>I',len(payload))+payload);out.flush()

def timed_packet(pcm,meta,request_id=None):
    if request_id is not None:meta['id']=request_id
    js=json.dumps(meta,ensure_ascii=False,separators=(',',':')).encode()
    return b'VSM1'+struct.pack('>I',len(js))+js+wav(pcm)

if __name__=='__main__':
    if '--server' in sys.argv:
        # The model/session and language frontends persist across turns.
        # No microphone, audio output, network, or intermediate audio files.
        send(b'CTL1'+json.dumps({'kind':'ready'}).encode())
        for line in sys.stdin.buffer:
            request_id=None;count=0
            try:
                request=json.loads(line);request_id=int(request['id']);text=str(request['text'])
                if len(text)>100000:raise ValueError('request too long')
                for pcm,meta in generate(text):send(timed_packet(pcm,meta,request_id));count+=1
                send(b'CTL1'+json.dumps({'kind':'done','id':request_id,'ok':count>0}).encode())
            except Exception as error:
                print(type(error).__name__+': '+str(error),file=sys.stderr)
                send(b'CTL1'+json.dumps({'kind':'done','id':request_id,'ok':False}).encode())
    else:
        text=sys.stdin.buffer.read().decode('utf-8')
        if '--qa-prefix' in sys.argv:
            prefix=Path(sys.argv[sys.argv.index('--qa-prefix')+1])
            for i,(pcm,meta) in enumerate(generate(text)):
                prefix.with_name(prefix.name+f'-{i}.wav').write_bytes(wav(pcm))
                prefix.with_name(prefix.name+f'-{i}.json').write_text(json.dumps(meta,ensure_ascii=False,indent=2))
        elif '--sample' in sys.argv:out.write(wav(b''.join(pcm for pcm,_ in generate(text))))
        else:
            for pcm,meta in generate(text):send(timed_packet(pcm,meta) if '--visemes' in sys.argv else wav(pcm))
