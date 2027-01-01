"""Fixed-point 48 x 16 INT8 normalization, without legacy four-bit quantization."""
from math import isqrt
import numpy as np

Q = 2**17
COEFFS, TARGET, MAX_FRAMES = 16, 48, 320
SIGMA_FLOOR, SCALE, LIMIT = Q//2, 30, 126

def round_div(n,d):
    """Signed nearest integer, ties to even (RTL divides magnitude)."""
    assert d>0
    q,r=divmod(abs(int(n)),int(d))
    q+= (2*r>d or (2*r==d and q%2==1))
    return -q if n<0 else q


def to_q17(x):
    return np.clip(np.rint(np.asarray(x)*Q),-2**31,2**31-1).astype(np.int64)


def stats_fixed(x):
    """Python integer accumulators preserve RTL range, including extreme PCM features."""
    means=[]; sigmas=[]
    for c in range(COEFFS):
        values=[int(v) for v in x[:,c]]
        mean=round_div(sum(values),len(values))
        variance=round_div(sum((v-mean)**2 for v in values),len(values))
        means.append(mean)
        sigmas.append(max(SIGMA_FLOOR,isqrt(variance)))
    return np.array(means,dtype=np.int64),np.array(sigmas,dtype=np.int64)


def normalize_fixed(x):
    x=np.asarray(x,dtype=np.int64)
    assert x.ndim==2 and x.shape[1]==COEFFS and 2<=len(x)<=MAX_FRAMES
    assert np.all((x>=-2**31)&(x<=2**31-1))
    means,sigmas=stats_fixed(x)
    out=np.empty((TARGET,COEFFS),dtype=np.int64)
    raw=np.empty_like(out)
    for t in range(TARGET):
        base,frac=divmod(t*(len(x)-1),TARGET-1)
        for c in range(COEFFS):
            a=int(x[base,c]);b=int(x[min(base+1,len(x)-1),c])
            weighted=a*(47-frac)+b*frac-47*int(means[c])
            raw[t,c]=round_div(SCALE*weighted,47*int(sigmas[c]))
    out[:]=np.clip(raw,-LIMIT,LIMIT)
    return out,means,sigmas,raw
