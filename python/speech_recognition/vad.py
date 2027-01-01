"""Fixed, tested VAD segmentation for raw 48.828 kHz PCM24."""
import numpy as np
import sys

FS=100_000_000/2048
FRAME=1024
HOP=512
CAL=128
PCM24=2**23
PRE=8192
TAIL=2048
MIN_PCM=560
MAX_PCM=51440
# attack shift, decay shift, onset frames, release frames, raw onset gate, raw noise, noise shift
CONFIGS={
    "RTL baseline": (5,5,5,25,False,False,7),
    "symmetric 1/8": (3,3,5,25,False,False,7),
    "symmetric 1/4": (2,2,5,25,False,False,7),
    "asymmetric R25": (2,1,5,25,False,False,7),
    "asymmetric R18": (2,1,5,18,False,False,7),
    "asymmetric R12": (2,1,5,12,False,False,7),
    "raw gate R25": (2,1,5,25,True,False,7),
    "raw gate sym 1/4": (2,2,5,25,True,False,7),
    "raw gate 2.5/1.5": (2,1,5,25,True,False,7,10,6),
    "raw gate 2/1.5": (2,1,5,25,True,False,7,8,6),
    "raw gate 2/1.25": (2,1,5,25,True,False,7,8,5),
    "raw gate R18": (2,1,5,18,True,False,7),
    "raw gate R12": (2,1,5,12,True,False,7),
    "raw noise R18": (2,1,5,18,True,True,7),
    "raw noise R12": (2,1,5,12,True,True,7),
    "faster noise R18": (2,1,5,18,True,True,5),
}
def frame_mad(pcm):
    # Same mean subtraction and signed floor shift as RTL. Chunked view.
    frames=np.lib.stride_tricks.sliding_window_view(pcm,FRAME)[::HOP]
    out=[]
    for start in range(0,len(frames),128):
        f=frames[start:start+128]
        mean=f.sum(axis=-1,dtype=np.int64)>>10
        out.append(np.abs(f-mean[:,None]).sum(axis=-1,dtype=np.int64)>>10)
    return np.concatenate(out) if out else np.empty(0,dtype=np.int64)


def vad(mads,config):
    attack,decay,onset,release,raw_gate,raw_noise,noise_shift=config[:7]
    on4,off4=config[7:] if len(config)>7 else (12,8)
    energy=0;noise=1;state=0;cal_sum=0;oncount=offcount=0
    n=len(mads)
    result={k:np.empty(n,dtype=np.int64) for k in ("energy","noise","on","off","state","onset_count","release_count")}
    result.update(start=np.zeros(n,dtype=bool),end=np.zeros(n,dtype=bool),active=np.zeros(n,dtype=bool))
    for i,m in enumerate(mads):
        m=int(m)
        delta=m-energy
        energy=m if i==0 else max(0,energy+(delta>>(attack if delta>=0 else decay)))
        on=max((on4*noise)>>2,300);off=max((off4*noise)>>2,150)
        if state==0:
            cal_sum+=m
            if i==CAL-1:
                noise=max(1,cal_sum//CAL);state=1
        elif state==1:
            above=energy>=on and (not raw_gate or m>=on)
            oncount=oncount+1 if above else 0
            if not above:
                source=m if raw_noise else energy
                noise=max(1,noise+((source-noise)>>noise_shift))
            if oncount>=onset:
                state=2;oncount=offcount=0;result["start"][i]=True
        else:
            offcount=offcount+1 if energy<off else 0
            if offcount>=release:
                state=1;offcount=0;result["end"][i]=True
        result["energy"][i]=energy;result["noise"][i]=noise
        result["on"][i]=max((on4*noise)>>2,300);result["off"][i]=max((off4*noise)>>2,150)
        result["state"][i]=state;result["active"][i]=state==2
        result["onset_count"][i]=oncount;result["release_count"][i]=offcount
    return result


def bounds(ev,length):
    markers=sorted([(FRAME+HOP*i,1) for i in np.flatnonzero(ev["start"])]+
                   [(FRAME+HOP*i,-1) for i in np.flatnonzero(ev["end"])])
    segments=[];begin=stop=None
    for pos,kind in markers:
        if stop is not None and pos>=stop:
            segments.append((begin,stop));begin=stop=None
        if kind==1:
            if begin is None:
                begin=max(0,pos-PRE)
            stop=None
        elif begin is not None:
            stop=pos+TAIL
    if stop is not None and stop<=length:
        segments.append((begin,stop));begin=None
    return segments,begin is not None
def dc_block(x):
    # shift-only y[n] = x[n]-x[n-1]+y[n-1]-(ceil(y[n-1]/64)).
    old_x=old_y=0; result=[]
    for sample in x.tolist():
        old_y=sample-old_x+((63*old_y)>>6)
        result.append(old_y); old_x=sample
    return np.asarray(result,np.int64)
def trim_segments(vad, mads, ev, length, policy):
    """Keep baseline event grouping and close deadline, change delivered ranges.

    Model a streaming reader that can catch up instantaneously to an exclusive
    monotone watermark last_active_frame_end + margin, capped by available PCM.
    Before event closure, no PCM beyond that watermark is delivered. At the
    original close deadline the crop is finalized (never emit END early).
    Report ideal required history age, not actual RTL ready/valid simulation.
    """
    legacy, unfinished = vad.bounds(ev, length)
    _, kind, pre, tail = policy
    if kind == 'legacy':
        return legacy, unfinished, vad.PRE if legacy else 0
    starts = np.flatnonzero(ev['start'])
    ends = np.flatnonzero(ev['end'])
    pos = vad.FRAME + vad.HOP * np.arange(len(mads))
    active = ev['active'] & ((mads if kind == 'raw' else ev['energy']) >= ev['off'])
    segments, max_age = [], 0
    for old_a, old_b in legacy:
        first = int(np.flatnonzero(pos[starts] == old_a + vad.PRE)[0])
        start = int(starts[first])
        end = int(ends[np.flatnonzero(pos[ends] == old_b - vad.TAIL)[0]])
        lo = max(0, int(pos[start]) - pre * vad.HOP)
        ix = np.flatnonzero(active[start:end+1]) + start
        assert len(ix) and ix[0] == start, 'Onset should satisfy activity threshold'
        anchor = int(pos[ix[-1]])
        hi = min(old_b, anchor + tail * vad.HOP)
        assert lo < hi <= old_b
        # At each processed frame, update the watermark. Just before the next
        # activity frame, age may be one hop worse than after it. Final legacy
        # tail/merge waiting is also counted, even if no further PCM is needed.
        end_tick = np.arange(start, end+1)
        last = np.maximum.accumulate(np.where(active[end_tick], pos[end_tick], pos[start]))
        safe = np.minimum(pos[end_tick], last + tail * vad.HOP)
        assert np.all(np.diff(safe) >= 0)
        assert int(safe[-1]) <= hi
        age = max(int(pos[start])-lo, int(np.max(pos[end_tick]-safe))+vad.HOP,
                  old_b-hi)
        max_age = max(max_age, age)
        segments.append((lo, hi))
    return segments, unfinished, max_age

FIXED=(0,4,8,12)
POLICY=('16/64 T4 F1',16,64,4,1)
def choose_tail(peak, noise, policy):
    _,lo,hi,short,floor=policy
    noise=max(floor,noise)
    if not lo or peak < lo*noise: return 0  # legacy, not zero trailing samples
    if peak < hi*noise: return 12
    return short


def scene(vad, bound, mads, ev, length):
    """Fixed candidate bounds computed once. Onset peak is known at START.
    For merged bursts, use legacy range conservatively; no future info needed
    to switch to legacy when a second START arrives before old close deadline.
    """
    raw,unfinished=vad.bounds(ev,length)
    table={0:raw}; ages={0:vad.PRE if raw else 0}
    for tail in FIXED[1:]:
        seg,inc,age=bound.trim_segments(vad,mads,ev,length,(f'raw T{tail}','raw',16,tail))
        assert inc==unfinished and len(seg)==len(raw)
        table[tail]=seg;ages[tail]=age
    starts=np.flatnonzero(ev['start']); pos=vad.FRAME+vad.HOP*starts
    quality=[]
    for a,b in raw:
        within=starts[(pos>=a+vad.PRE)&(pos<b)]
        assert len(within)>=1 and vad.FRAME+vad.HOP*within[0]==a+vad.PRE
        i=int(within[0]); peak=int(mads[max(0,i-4):i+1].max());noise=max(1,int(ev['noise'][i]))
        quality.append((peak,noise,len(within)>1))
    return table,ages,quality,unfinished


def adaptive(scene_data,policy):
    table,ages,quality,unfinished=scene_data
    tails=[0 if merged else choose_tail(peak,noise,policy) for peak,noise,merged in quality]
    seg=[table[t][i] for i,t in enumerate(tails)]
    # For merges that switch to legacy, the initial short-tail read limit can
    # still have caused a backlog. Conservatively count all fixed-policy ages.
    age=max([ages[t] for t in tails]+([max(ages.values())] if any(q[2] for q in quality) else [0]))
    return seg,unfinished,age,tails
def legal_status(seg,inc,rs,evr):
    # No reference transcript, true active span or ground truth enters this.
    if inc:return 'INCOMPLETE'
    if not seg:return 'NO_SEGMENT'
    if len(seg)!=1:return 'MULTIPLE'
    a,b=seg[0]
    count=rs.output_count(b-a)
    if count>evr.CEILING:return 'LONG'
    if count<evr.FLOOR:return 'SHORT'
    return 'SINGLE'

def segment(pcm,rs,features):
    global CAL
    old=CAL
    try:
        CAL=64
        mad=frame_mad(dc_block(pcm))
        events=vad(mad,CONFIGS["raw gate 2/1.25"])
    finally:
        CAL=old
    module=sys.modules[__name__]
    seg,inc,_,_=adaptive(scene(module,module,mad,events,len(pcm)),POLICY)
    status=legal_status(seg,inc,rs,features)
    return status,seg
