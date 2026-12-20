"""Process-local, framed float audio. No sockets, files or OS commands from the transcript."""
import sys,os,time,struct,json,re,wave
from collections import deque
from dataclasses import dataclass
from pathlib import Path
root=Path(__file__).resolve().parent
if not (root/'fast').is_dir():  # offline candidate under QA/continuous
    root=root.parent.parent/'ASR'
sys.path[:0]=[str(root/'lib'),str(root.parent/'Voice/lib'),str(root.parent.parent/'Voice/lib')]
import numpy as np
import sherpa_onnx as sh

def emit(**payload):
    print(json.dumps(payload,ensure_ascii=False),flush=True)
def file(folder,pattern):
    return str(next((root/folder).glob(pattern)))

def streaming():
    return sh.OnlineRecognizer.from_transducer(tokens=file('fast','tokens.txt'),encoder=file('fast','encoder*.onnx'),decoder=file('fast','decoder*.onnx'),joiner=file('fast','joiner*.onnx'),num_threads=2,model_type="zipformer2",enable_endpoint_detection=False)
def offline():
    return sh.OfflineRecognizer.from_sense_voice(model=file('final','model*.onnx'),tokens=file('final','tokens.txt'),num_threads=3,language="auto",use_itn=False)
def complete(r,wav,sr):
    stream=r.create_stream()
    stream.accept_waveform(sr,wav)
    r.decode_stream(stream)
    return re.sub(r'<\|[^|]*\|>','',stream.result.text).strip()
def feed(r,stream,x,sr):
    stream.accept_waveform(sr,x)
    while r.is_ready(stream):r.decode_stream(stream)
    return r.get_result(stream).strip()
def test(which):
    start=time.perf_counter()
    r=streaming() if which=="fast" else offline()
    emit(cold=round(time.perf_counter()-start,3))
    for i,line in enumerate(Path('QA/prompts.txt').read_text().splitlines()):
        with wave.open('QA/%02d.wav'%i) as f:
            sr=f.getframerate()
            x=np.frombuffer(f.readframes(f.getnframes()),dtype='<i2').astype(np.float32)/32768
        t=time.perf_counter();first=0;final=0;before=""
        if which=='fast':
            s=r.create_stream()
            size=int(sr*0.04)
            for j in range(0,len(x),size):
                result=feed(r,s,x[j:j+size],sr)
                if result and not first:first=(j+size)/sr
            before=result
            t2=time.perf_counter()
            result=feed(r,s,np.zeros(int(sr*1.15),dtype=np.float32),sr)
            final=time.perf_counter()-t2
        else:
            result=complete(r,x,sr)
        emit(ref=line,out=result,pre=before,dur=round(len(x)/sr,3),first=round(first,3),ms=round(1000*(time.perf_counter()-t)),flush=round(1000*final))


@dataclass(frozen=True)
class EndpointPolicy:
    # 20 ms frames; defaults deliberately never finish earlier than production.
    endpoint:int=30
    connector:int=50
    speculate:int=12
    max_spec_frames:int=400
    fast_tail:float=.7

BASELINE=EndpointPolicy(30,30,0)
SAFE=EndpointPolicy()
CONSERVATIVE=EndpointPolicy(37,50,12)
AGGRESSIVE=EndpointPolicy(19,19,9)
RECOMMENDED=CONSERVATIVE

_unfinished=re.compile(r'(?:然后|接着|随后|并且|同时|以及|接下来|之后|还要|再|\b(?:and(?:\s+then)?|then|while|with|using|to|your|the))$',re.I)
def unfinished(text):
    return bool(_unfinished.search(text.rstrip('，。！？,.!?;；:： ')))
def compare_text(text):
    return re.sub(r'[\s.,!?;:，。！？；：]','',text).lower()

class ContinuousGate:
    """20 ms bounded-memory near-end VAD; no recognizer while idle.

    All timing uses sample counts. Playback frames are ignored unless the host
    explicitly attests that the capture and renderer share a working AEC path.
    A barge-in may stop playback; only continued near-end speech after that
    stop can commit a transcript.
    """
    def __init__(self, sr, event,policy=RECOMMENDED):
        self.sr=sr
        self.block=max(1,round(sr*.02))
        self.event=event
        self.policy=policy
        self.end_frames=policy.endpoint
        self.extended=False
        self.pre=deque(maxlen=12)
        self.barge_buffer=deque(maxlen=40)
        self.remainder=np.empty(0,dtype=np.float32)
        self.floor=.002
        self.speaking=False
        self.aec=False
        self.tail=0
        self.turn=0
        self.active=False
        self.pending=False
        self.pending_age=0
        self.suppressed=False
        self.onset=0
        self.quiet=0
        self.voiced=0
        self.frames=0
        self.barge=False
        self.post_voice=0
        self.post_guard=0

    def clear_turn(self):
        self.active=False
        self.barge=False
        self.frames=self.voiced=self.quiet=self.post_voice=self.post_guard=0
        self.pre.clear()
        self.onset=0
        self.end_frames=self.policy.endpoint
        self.extended=False

    def begin(self, frames, barge=False):
        self.turn+=1
        self.active=True
        self.barge=barge
        self.frames=len(frames)
        self.voiced=self.onset
        self.quiet=0
        self.post_voice=0
        self.post_guard=5 if barge else 0 # 100 ms device/room decay
        self.end_frames=self.policy.endpoint
        self.extended=False
        self.event('begin',self.turn,barge)
        if frames:
            self.event('audio',np.concatenate(frames),not barge)
        self.pre.clear()
        self.onset=0

    def finish(self, accepted):
        self.event('end',self.turn,bool(accepted))
        self.clear_turn()
        self.event('status','listening')

    def playback(self, active, aec):
        active=bool(active)
        aec=bool(aec)
        if active==self.speaking and aec==self.aec:
            return
        was=self.speaking
        self.speaking=active
        self.aec=aec
        # Frame remainders may belong to the previous playback state.
        self.remainder=np.empty(0,dtype=np.float32)
        if active:
            if self.active:
                self.finish(False)
            self.pre.clear()
            self.barge_buffer.clear()
            self.pending=self.suppressed=False
            self.pending_age=0
            self.onset=0
            self.event('status','barge-listening' if aec else 'playback-muted')
        elif was:
            if self.pending and aec:
                self.begin(list(self.barge_buffer),barge=True)
                self.event('status','speech')
            else:
                self.tail=13 # 260 ms acoustic tail; do not seed a new turn
                self.onset=0
                self.event('status','playback-tail')
            self.barge_buffer.clear()
            self.pending=self.suppressed=False
            self.pending_age=0
            self.pre.clear()
        else:
            self.event('status','listening')

    def process_frame(self, frame):
        power=float(np.mean(frame*frame))-float(np.mean(frame))**2
        rms=max(0,power)**.5
        voiced=rms>=max(.0065,self.floor*3.0)
        if not self.speaking and not self.active and not voiced and self.tail==0:
            self.floor=min(.02,max(.0008,self.floor*.98+rms*.02))
        if self.speaking:
            if not self.aec or self.suppressed:
                return
            loud=rms>=max(.018,self.floor*5)
            self.barge_buffer.append(frame.copy())
            if self.pending:
                # Only one request until the host confirms it has stopped output.
                self.pending_age+=1
                if self.pending_age>=25:
                    self.pending=False
                    self.suppressed=True
                    self.barge_buffer.clear()
                    self.event('status','barge-timeout')
                return
            self.onset=self.onset+1 if loud else 0
            if self.onset>=10:
                self.pending=True
                self.pending_age=0
                # Avoid retaining old far-end playback before the local voice.
                # Weak initial syllables can precede the sustained interruption
                # threshold. Keep 520ms of the AEC-filtered near-end history.
                self.barge_buffer=deque(list(self.barge_buffer)[-26:],maxlen=40)
                self.event('interrupt',self.turn+1)
                self.event('status','interrupting')
            return
        if self.tail:
            self.tail-=1
            if not self.tail:self.event('status','listening')
            return
        if not self.active:
            self.pre.append(frame.copy())
            self.onset=self.onset+1 if voiced else 0
            if self.onset>=3:
                self.begin(list(self.pre))
                self.event('status','speech')
            return
        self.frames+=1
        self.quiet=0 if voiced else self.quiet+1
        if voiced:
            self.voiced+=1
            self.extended=False
        if self.barge:
            if self.post_guard:
                self.post_guard-=1
                # Preserve the user's ongoing words; only disable provisional
                # messages while waiting for the acoustic tail. A final still
                # requires post-guard near-end voicing.
                self.event('audio',frame,False)
                return
            if voiced:self.post_voice+=1
        self.event('audio',frame,(not self.barge or self.post_voice>=4))
        if self.quiet>=self.end_frames or self.frames>=700:
            accepted=self.voiced>=5 and (not self.barge or self.post_voice>=4)
            if accepted and self.frames<700 and self.quiet<self.policy.connector and self.event('defer-end'):
                self.extended=True
                self.end_frames=self.policy.connector
            else:
                self.finish(accepted)

    def feed(self,x):
        # Avoid accumulating unrelated packets and guard against non-finite PCM.
        samples=np.nan_to_num(x,copy=False,nan=0.0,posinf=0.0,neginf=0.0) if x.flags.writeable else np.nan_to_num(x,nan=0.0,posinf=0.0,neginf=0.0)
        if self.remainder.size:
            samples=np.concatenate((self.remainder,samples))
        size=len(samples)//self.block*self.block
        for i in range(0,size,self.block):
            self.process_frame(samples[i:i+self.block])
        self.remainder=samples[size:].copy()


class ContinuousSession:
    """The same resident fast/final recognizers are reused for every utterance."""
    def __init__(self,live,final,session,policy=RECOMMENDED):
        self.live=live
        self.final=final
        self.session=session
        self.policy=policy
        self.gate=None
        self.s=None
        self.pieces=[]
        self.last=''
        self.turn=0
        self.playing=False
        self.aec=False
        self.estimate=''
        self.estimate_fast=''
        self.speculated=False
        self.spec_uses=0
        self.spec_discards=0
        self.commit_candidate=None
        emit(session=session,status='listening')

    def final_audio(self):
        x=np.concatenate(self.pieces)
        # Longer endpoint protection should not change recognition merely by
        # appending additional digital zeros. Do not trim a single nonzero
        # sample (even if it fell below the voice threshold).
        extra=max(0,self.gate.quiet-30)*self.gate.block
        if extra and extra<len(x) and not np.any(x[-extra:]):
            return x[:-extra],extra/self.gate.sr
        return x,0.0

    def write(self,kind,*args):
        if kind=='status':
            emit(session=self.session,turn=self.turn,status=args[0])
        elif kind=='interrupt':
            emit(session=self.session,turn=args[0],interrupt=True)
        elif kind=='begin':
            self.turn,barge=args
            self.s=self.live.create_stream()
            self.pieces=[]
            self.last=''
            self.estimate=''
            self.estimate_fast=''
            self.speculated=False
            self.commit_candidate=None
            emit(session=self.session,turn=self.turn,status='speech',barge=barge)
        elif kind=='audio' and self.s is not None:
            x,preview=args
            self.pieces.append(x.copy())
            result=feed(self.live,self.s,x,self.gate.sr)
            self.commit_candidate=None
            # A hypothesis recorded during silence is provisional. Soft audio
            # below VAD threshold or a changed stream result also invalidates it.
            if self.estimate:
                rms=float(np.sqrt(np.mean(x*x)))
                hypothesis=compare_text(result)
                expected=compare_text(self.estimate)
                contradicted=bool(hypothesis and hypothesis!=compare_text(self.estimate_fast) and not expected.startswith(hypothesis))
                if not self.gate.quiet or rms>=max(.0015,self.gate.floor*1.5) or contradicted:
                    self.estimate=''
                    self.spec_discards+=1
            if preview and result and result!=self.last:
                self.last=result
                emit(session=self.session,turn=self.turn,partial=result)
            # Speculation never causes a final event or executes the transcript.
            # Each turn gets at most one speculative offline decode.
            if self.policy.speculate and self.gate.quiet==self.policy.speculate and not self.speculated and self.gate.frames<=self.policy.max_spec_frames and self.gate.voiced>=5 and self.final and (not self.gate.barge or self.gate.post_voice>=4):
                self.speculated=True
                self.estimate=complete(self.final,np.concatenate(self.pieces),self.gate.sr)
                self.estimate_fast=result or self.last
            if self.policy.connector>self.policy.endpoint:
                self.gate.end_frames=self.policy.connector if self.gate.quiet and (self.gate.extended or unfinished(self.last) or unfinished(self.estimate)) else self.policy.endpoint
        elif kind=='defer-end':
            # The streaming hypothesis may lag the last connector. Before an
            # endpoint with no valid speculative result, decode the same
            # accumulated audio we were about to commit; do not flush the
            # online stream with fake silence in case the speaker continues.
            if unfinished(self.last) or unfinished(self.estimate):
                return True
            if not self.estimate and self.final and self.pieces:
                audio,_=self.final_audio()
                b=complete(self.final,audio,self.gate.sr)
                if unfinished(b):
                    self.estimate=b
                    self.estimate_fast=self.last
                    return True
                self.commit_candidate=b
            return False
        elif kind=='end':
            turn,accepted=args
            if accepted and self.s is not None and self.pieces:
                sr=self.gate.sr
                audio,extra_zero=self.final_audio()
                padding=max(.16,self.policy.fast_tail-extra_zero)
                if not self.policy.speculate:
                    b=complete(self.final,audio,sr) if self.final else ''
                    a=feed(self.live,self.s,np.zeros(int(sr*padding),dtype=np.float32),sr) or self.last
                else:
                    a=feed(self.live,self.s,np.zeros(int(sr*padding),dtype=np.float32),sr) or self.last
                    # If the final stream flush adds words absent from the early
                    # hypotheses, run the normal full-waveform final decode.
                    if self.commit_candidate is not None:
                        b=self.commit_candidate
                    elif self.estimate and compare_text(a) in (compare_text(self.estimate_fast),compare_text(self.estimate)):
                        b=self.estimate
                        self.spec_uses+=1
                    else:
                        if self.estimate:self.spec_discards+=1
                        b=complete(self.final,audio,sr) if self.final else ''
                if b or a:emit(session=self.session,turn=turn,final=b or a,fast=a,native_final=bool(b))
            self.s=None
            self.pieces=[]
            self.last=''
            self.estimate=''
            self.estimate_fast=''
            self.speculated=False
            self.commit_candidate=None

    def configure_playback(self,flags):
        self.playing=bool(flags&1)
        self.aec=bool(flags&2)
        if self.gate:self.gate.playback(self.playing,self.aec)
        else:emit(session=self.session,status='barge-listening' if self.playing and self.aec else 'playback-muted' if self.playing else 'listening')

    def accept(self,x,sr):
        if not self.gate or self.gate.sr!=sr:
            previous=self.gate.turn if self.gate else 0
            self.s=None;self.pieces=[];self.last=''
            self.gate=ContinuousGate(sr,self.write,self.policy)
            self.gate.turn=previous
            self.gate.playback(self.playing,self.aec)
        self.gate.feed(x)

    def close(self):
        # The gate callback refers to this session, so break the cycle on
        # explicit cancellation and wipe pending audio before GC runs.
        self.s=None
        self.pieces=[]
        self.last=''
        self.estimate=''
        self.estimate_fast=''
        self.commit_candidate=None
        if self.gate:
            self.gate.pre.clear()
            self.gate.barge_buffer.clear()
            self.gate.remainder=np.empty(0,dtype=np.float32)
            self.gate=None


def events():
    live=streaming()
    final=offline() if (root/'final').is_dir() else None
    emit(ready=True,continuous_protocol=1)
    s=None;session=0;pieces=[]
    continuous=None
    manual_endpoint=.38
    while True:
        header=sys.stdin.buffer.read(8)
        if len(header)!=8:break
        sr,n=struct.unpack('<II',header)
        if sr in (0,3):
            # 0 keeps the ordinary manual endpoint; 3 requests a longer
            # feedback turn to preserve hesitation and self-correction.
            # Both still echo a session ticket. No device format uses these rates.
            manual_endpoint=.84 if sr==3 and n else .38
            if continuous:continuous.close()
            session=n;s=None;pieces=[];continuous=None
            continue
        if sr==1:
            if continuous:continuous.close()
            session=n;s=None;pieces=[]
            continuous=ContinuousSession(live,final,n) if n else None
            continue
        if sr==2:
            if continuous:continuous.configure_playback(n)
            continue
        if n>192000 or sr>192000 or sr<8000:break
        if session==0:
            if n and len(sys.stdin.buffer.read(4*n))!=4*n:break
            continue
        if continuous:
            if n:
                raw=sys.stdin.buffer.read(4*n)
                if len(raw)!=4*n:break
                continuous.accept(np.frombuffer(raw,dtype='<f'),sr)
            continue
        if s is None:
            s=live.create_stream();last='';duration=0;voiced=0;quiet=0;done=False;estimate=''
        if n:
            raw=sys.stdin.buffer.read(4*n)
            if len(raw)!=4*n:break
            if done:continue
            x=np.frombuffer(raw,dtype='<f')
            pieces.append(x)
            duration+=n/sr
            # Use 20 ms energy windows even for large audio hardware buffers.
            block=max(1,sr//50)
            for j in range(0,len(x),block):
                frame=x[j:j+block]
                if np.mean(frame*frame)>0.007**2:
                    voiced+=len(frame)/sr;quiet=0;estimate=''
                else:quiet+=len(frame)/sr
            result=feed(live,s,x,sr)
            if result and result!=last and voiced>=0.09 and not estimate:
                # Don't send an ambiguous fragment as an immediate movement.
                if not re.fullmatch(r'(?:抬起?[左右]?|举起?[左右]?|转|向[左右]|(?:move|go|walk|look|raise|turn)(?: [a-z]+){0,3})',result,re.I) or re.search(r'\b(?:left|right|around|forward|back)\b',result,re.I):
                    emit(session=session,partial=result)
                last=result
            if not estimate and voiced>0.12 and quiet>=0.18 and final and duration<5:
                estimate=complete(final,np.concatenate(pieces),sr)
                if estimate:emit(session=session,partial=estimate)
            if duration<14 and not (voiced>0.12 and quiet>=manual_endpoint):continue
        if done:continue
        done=True
        if voiced<0.08 or not pieces:
            emit(session=session,final='',fast='',native_final=False)
            pieces=[]
            continue
        # Reuse the endpoint hypothesis if no additional speech arrived.
        b=estimate or (complete(final,np.concatenate(pieces),sr) if final else '')
        pieces=[]
        tail=max(0.16,1.15-quiet)
        a=feed(live,s,np.zeros(int(sr*tail),dtype=np.float32),sr) or last
        if not b and a and a!=last:emit(session=session,partial=a)
        emit(session=session,final=b or a,fast=a,native_final=bool(b))
if __name__=='__main__':
    if len(sys.argv)>1:test(sys.argv[1])
    else:events()
