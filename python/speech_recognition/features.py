"""Hardware-matched segment-to-INT8 MFCC extraction."""
import numpy as np

N,C=48,16
FLOOR=560
CEILING=51440

def mfcc_batch(frames,roms,mfcc):
    """Vectorize independent frames, preserving the existing integer operations."""
    window,wr,wi,mel,lut,dc=roms
    x=np.pad(mfcc.rounded(frames*window,17),((0,0),(0,112)))
    rev=np.array([int(f"{i:09b}"[::-1],2) for i in range(512)])
    re=x[:,rev].copy();im=np.zeros_like(re)
    for span in (2,4,8,16,32,64,128,256,512):
        half=span//2
        i=(np.arange(0,512,span)[:,None]+np.arange(half)).ravel()
        j=i+half
        w=(i%span)*(512//span)
        tr=mfcc.rounded(re[:,j]*wr[w]-im[:,j]*wi[w],17)
        ti=mfcc.rounded(re[:,j]*wi[w]+im[:,j]*wr[w],17)
        ar,ai=re[:,i].copy(),im[:,i].copy()
        re[:,i]=np.clip((ar+tr)>>1,-mfcc.PCM,mfcc.PCM-1)
        im[:,i]=np.clip((ai+ti)>>1,-mfcc.PCM,mfcc.PCM-1)
        re[:,j]=np.clip((ar-tr)>>1,-mfcc.PCM,mfcc.PCM-1)
        im[:,j]=np.clip((ai-ti)>>1,-mfcc.PCM,mfcc.PCM-1)
    power=mfcc.power_fixed(re[:,:257],im[:,:257])
    energy=np.minimum((power@mel.T+65536)>>17,2**48-1)
    logs=mfcc.log_fixed(energy,lut)
    return mfcc.rounded(logs@dc.T,17)


def extract(pcm,bank,roms,resampler,mfcc,normalizer):
    out,_=resampler.rtl_resample((pcm>>8)<<8,bank)
    assert len(out)==resampler.output_count(len(pcm))
    assert FLOOR<=len(out)<=CEILING
    frames=np.lib.stride_tricks.sliding_window_view(out,400)[::160]
    cep=np.concatenate([mfcc_batch(frames[i:i+64],roms,mfcc) for i in range(0,len(frames),64)])
    codes,means,sigmas,raw=normalizer.normalize_fixed(cep)
    assert codes.shape==(N,C) and np.all((codes>=-126)&(codes<=126))
    return codes.astype(np.int8)
