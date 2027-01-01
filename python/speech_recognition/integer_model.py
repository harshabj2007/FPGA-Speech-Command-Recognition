"""Frozen V2 integer CNN arithmetic, extracted unchanged from the verified reference."""
import numpy as np

SHIFT=24;LOGQ=4096;LUT_STEP=16;LUT_MAX=4096
LAYERS=("features.0","features.3","features.6")
HEADS={"action":("action",),"device":("appliance","number")}

def round_shift(v,s):
    v=np.asarray(v,np.int64);n=np.abs(v);q=n>>s;r=n&((1<<s)-1);half=1<<(s-1)
    return np.where(v<0,-1,1)*(q+((r>half)|((r==half)&((q&1)!=0))))

def mulq(v,m,s=SHIFT):
    return round_shift(np.asarray(v,np.int64)*int(m),s)

def clamp(v):return np.clip(v,-127,127).astype(np.int8)

def export_model(arrays):
    p={};desc={}
    for branch in HEADS:
        def scale(name,k):return float(arrays[f"{branch}.quant.{name}.{k}"])
        def accscale(name):return scale(name,"input_scale")*scale(name,"weight_scale")
        def addmult(key,ratio):
            v=int(np.rint(ratio*(1<<SHIFT)));assert 0<v<2**31
            p[key]=np.array(v,np.int32);desc[key]={"width":32,"fraction_bits":SHIFT}
        addmult(branch+".input_mult",(1/32)/scale(LAYERS[0],"input_scale"))
        for name in (*LAYERS,*HEADS[branch]):
            key=branch+"."+name
            w=arrays[f"{branch}.quant.{name}.weight_i8"].astype(np.int8)
            bias=arrays[f"{branch}.quant.{name}.bias_fp32"].astype(np.float64)
            b=np.rint(bias/accscale(name)).astype(np.int64)
            bound=127*np.abs(w.astype(np.int64)).reshape(len(w),-1).sum(1)+np.abs(b)
            assert int(bound.max())<2**31
            p[key+".w"]=w;p[key+".b"]=b.astype(np.int32)
            desc[key+".w"]={"width":8,"shape":list(w.shape)}
            desc[key+".b"]={"width":32,"shape":list(b.shape),"max_abs_accumulator_bound":int(bound.max())}
            if name in LAYERS[:2]:
                nxt=LAYERS[LAYERS.index(name)+1];addmult(key+".out_mult",accscale(name)/scale(nxt,"input_scale"))
            elif name in HEADS[branch]:
                addmult(key+".in_mult",accscale(LAYERS[-1])/scale(name,"input_scale"))
                addmult(key+".logit_mult",accscale(name)*LOGQ)
        print(branch,"maximum accumulator bound",max(v.get("max_abs_accumulator_bound",0) for k,v in desc.items() if k.startswith(branch)),flush=True)
    p["logadd_lut"]=np.rint(LOGQ*np.log1p(np.exp(-np.arange(LUT_MAX+1)*LUT_STEP/LOGQ))).astype(np.int16)
    desc["logadd_lut"]={"width":16,"q":12,"entries":LUT_MAX+1,"step_q12":LUT_STEP}
    return p,desc

def conv(x,w,b):
    # x: B,C,T; w: O,C,K. Zero padding and cross-correlation, as PyTorch.
    k=w.shape[2];x=np.pad(x.astype(np.int64),((0,0),(0,0),(k//2,k//2)))
    frames=np.lib.stride_tricks.sliding_window_view(x,k,axis=2)
    a=np.einsum("nctk,ock->not",frames,w.astype(np.int64),optimize=True)+b[None,:,None]
    assert np.max(np.abs(a))<2**31
    return a

def pool(a):return np.maximum(a,0).reshape(a.shape[0],a.shape[1],-1,2).max(-1)

def branch(x,p,name):
    a=clamp(mulq(x.transpose(0,2,1),p[name+".input_mult"]))
    for j,layer in enumerate(LAYERS):
        key=name+"."+layer;a=pool(conv(a,p[key+".w"],p[key+".b"]))
        if j<2:a=clamp(mulq(a,p[key+".out_mult"]))
    result={}
    for head in HEADS[name]:
        key=name+"."+head
        if head=="action":h=a[:,:,:4]
        elif head=="appliance":h=a[:,:,2:5]
        else:h=a[:,:,3:]
        q=clamp(mulq(h,p[key+".in_mult"])).reshape(len(a),-1).astype(np.int64)
        v=q@p[key+".w"].astype(np.int64).T+p[key+".b"]
        assert np.max(np.abs(v))<2**31
        result[head]=mulq(v,p[key+".logit_mult"])
    return result

def logadd(a,b,lut):
    delta=np.abs(a-b);i=delta//LUT_STEP;frac=delta%LUT_STEP
    j=np.minimum(i,LUT_MAX);k=np.minimum(j+1,LUT_MAX)
    correction=round_shift(lut[j].astype(np.int64)*(LUT_STEP-frac)+lut[k].astype(np.int64)*frac,4)
    return np.maximum(a,b)+np.where(i>=LUT_MAX,0,correction)

def infer(x,p):
    a=branch(x,p,"action")["action"];d=branch(x,p,"device")
    t,n=d["appliance"],d["number"];lut=p["logadd_lut"]
    l2=logadd(n[:,0],n[:,1],lut);l3=logadd(l2,n[:,2],lut)
    # Cancel common type log-softmax denominator exactly in the argmax.
    scores=np.column_stack((t[:,0:1]+n-l3[:,None],t[:,1:2]+n[:,:2]-l2[:,None],t[:,2]))
    winner=2*scores.argmax(1)+a.argmax(1)
    return winner,scores,a

def selftest():
    np.testing.assert_array_equal(round_shift(np.arange(-7,8),1),np.rint(np.arange(-7,8)/2).astype(int))
    x=np.arange(6,dtype=np.int8).reshape(1,2,3);w=np.arange(6,dtype=np.int8).reshape(1,2,3)-3;b=np.array([4])
    expected=[]
    for t in range(3):
        expected.append(4+sum(int(x[0,c,t+k-1])*int(w[0,c,k]) for c in range(2) for k in range(3) if 0<=t+k-1<3))
    np.testing.assert_array_equal(conv(x,w,b).ravel(),expected)
    print("PASS: signed ties-to-even rounding and padded convolution reference.")
