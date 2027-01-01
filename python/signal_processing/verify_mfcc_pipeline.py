"""Numerical MFCC investigation for the FPGA (Stage 7C through 7F).

Run from python/signal_processing/ or provide the ROM directory explicitly.
No recordings, generated ROMs, saved plots or result files. plt.show() only.
The integer model reproduces arithmetic, not the RTL clock/handshake protocol.
"""
import argparse
from pathlib import Path

import numpy as np
import matplotlib.pyplot as plt
from scipy.signal import find_peaks
from scipy.signal.windows import hann, kaiser
from scipy.fft import dct, idct

FS, FRAME, HOP, NFFT = 16000, 400, 160, 512
Q, PCM, POWER = 2**17, 2**23, 2**30
LN2_Q17, FLOOR_LOG_Q17 = 90852, -2112631
FLOOR = 1e-7
RNG = np.random.default_rng(2026)


def heading(title):
    print("\n" + "="*80 + "\n" + title + "\n" + "="*80)


def signed(x, bits):
    x = np.asarray(x, dtype=np.int64)
    return ((x + 2**(bits-1)) % 2**bits) - 2**(bits-1)


def rounded(x, bits):
    x = np.asarray(x, dtype=np.int64)
    return (x + 2**(bits-1) - (x < 0)) >> bits


def rms(x):
    return np.sqrt(np.mean(np.abs(x)**2))


def db(x):
    return 20*np.log10(np.maximum(np.abs(x), 1e-15))


def read_rom(path, name, count):
    words = np.array([int(v,16) for v in (path/name).read_text().split()], dtype=np.int64)
    assert len(words) == count, name
    return words


def load_roms(path):
    window = read_rom(path,"hann_periodic_400_q17.mem",400)
    tw = read_rom(path,"twiddle_q17_512.mem",256)
    wr, wi = signed(tw >> 18,18), signed(tw & (Q*2-1),18)
    m = read_rom(path,"mel_taps_q17_40x32.mem",1280).reshape(40,32)
    idx, w = m >> 18, m & (2*Q-1)
    assert np.all(idx<=256)
    mel = np.zeros((40,257),dtype=np.int64)
    for b in range(40):
        np.add.at(mel[b],idx[b],w[b])
    log = signed(read_rom(path,"log_mantissa_q17_257.mem",257),25)
    dc = signed(read_rom(path,"dct_16x40_q17.mem",640),18).reshape(16,40)
    return window, wr, wi, mel, log, dc


def to_pcm(x):
    return np.clip(np.rint(x*PCM),-PCM,PCM-1).astype(np.int64)


def window_pcm(frame, window):
    return np.pad(rounded(frame*window,17),(0,NFFT-FRAME))


def fft_fixed(x, wr, wi):
    """512-point DIT, bit-reversed input; floor each /2, round twiddle products."""
    rev = np.array([int(f"{i:09b}"[::-1],2) for i in range(NFFT)])
    a = x[rev].copy()
    b = np.zeros(NFFT,dtype=np.int64)
    for span in (2,4,8,16,32,64,128,256,512):
        half = span//2
        i = (np.arange(0,NFFT,span)[:,None]+np.arange(half)).ravel()
        j = i+half
        w = (i % span)*(NFFT//span)
        tr = rounded(a[j]*wr[w]-b[j]*wi[w],17)
        ti = rounded(a[j]*wi[w]+b[j]*wr[w],17)
        ar, ai = a[i].copy(), b[i].copy()
        for dest,re,im in [(i,ar+tr,ai+ti),(j,ar-tr,ai-ti)]:
            a[dest]=np.clip(re>>1,-PCM,PCM-1)
            b[dest]=np.clip(im>>1,-PCM,PCM-1)
    return a[:257], b[:257]


def power_fixed(re,im):
    return np.minimum((re*re+im*im+64)>>7,2**40-1)


def mel_fixed(power,mel):
    return np.minimum((mel @ power + 65536)>>17,2**48-1)


def log_fixed(energy,lut):
    out=[]
    for v in np.asarray(energy,dtype=np.int64).ravel():
        v=int(v)
        if v<108:
            out.append(FLOOR_LOG_Q17)
            continue
        msb=v.bit_length()-1
        frac=((v>>(msb-16)) if msb>=16 else (v<<(16-msb))) & 65535
        i,f=divmod(frac,256)
        val=int(lut[i])+((int(lut[i+1]-lut[i])*f+128)>>8)+(msb-30)*LN2_Q17
        out.append(val)
    return np.array(out,dtype=np.int64).reshape(np.shape(energy))


def dct_fixed(log,weights):
    return rounded(weights @ log,17)


def fixed_pipeline(frame,roms):
    win,wr,wi,mel,lut,dc = roms
    x=window_pcm(frame,win)
    re,im=fft_fixed(x,wr,wi)
    p=power_fixed(re,im)
    m=mel_fixed(p,mel)
    l=log_fixed(m,lut)
    return x,re,im,p,m,l,dct_fixed(l,dc)


def window_response(w):
    size=131072
    f=np.fft.rfftfreq(size,1/FS)
    v=np.abs(np.fft.rfft(w,size))/w.sum()
    minima=find_peaks(-v)[0]
    first=int(minima[0])
    # First local minimum defines main-lobe edge even for nonzero numerical minima.
    peak=db(v[first:]).max()
    energy=np.sum(v[first:]**2)/np.sum(v**2)
    guard=np.sum(v[f>=80]**2)/np.sum(v**2)
    return (2*f[first],peak,10*np.log10(energy),10*np.log10(guard)),f,db(v)


def experiment_window(rom, leakage, width):
    heading("1. Windowing: Hann vs constrained Kaiser search")
    print("Criteria: peak sidelobe <= %.1f dB, first-minimum main-lobe width <= %.1f Hz" % (leakage,width))
    print("Provisional numerical targets, not measured recognition requirements.")
    candidates=[("Rectangular",np.ones(FRAME)),("Periodic Hann",hann(FRAME,sym=False)),
                ("Symmetric Hann",hann(FRAME,sym=True)),("Actual Q17 Hann",rom/Q)]
    print("Window | Width Hz | Peak sidelobe dB | Outside first minimum dB | Outside fixed +/-80 Hz dB")
    fig,ax=plt.subplots(1,2,figsize=(12,4.5),layout="constrained")
    hann_metrics=None
    def report(name,metrics):
        print(f"{name:20s} | {metrics[0]:8.2f} | {metrics[1]:16.2f} | {metrics[2]:24.2f} | {metrics[3]:23.2f}")
    for name,w in candidates:
        metrics,f,y=window_response(w)
        report(name,metrics)
        ax[0].plot(f,y,label=name)
        if name=="Actual Q17 Hann": hann_metrics=metrics
    # Q17 Kaiser candidates at same fixed frame length and storage precision.
    betas=np.arange(0,12.001,.05)
    rows=[]
    for beta in betas:
        w=np.rint(kaiser(FRAME,beta,sym=False)*(Q-1))/Q
        met,_,_=window_response(w)
        rows.append(met)
    rows=np.array(rows)
    ok=(rows[:,1]<=leakage)&(rows[:,0]<=width)
    closest=np.argmin(np.abs(rows[:,1]-leakage))
    selected = None
    if ok.any():
        # Narrowest main lobe among candidates meeting both constraints.
        i=np.flatnonzero(ok)[np.argmin(rows[ok,0])]
        w=np.rint(kaiser(FRAME,betas[i],sym=False)*(Q-1))/Q
        selected=np.rint(w*Q).astype(np.int64)
        met,f,y=window_response(w)
        report(f"Kaiser beta={betas[i]:.2f}",met)
        ax[0].plot(f,y,lw=2,label=f"Selected Kaiser beta={betas[i]:.2f}")
        print(f"Selected beta={betas[i]:.2f}; Hann gap to sidelobe target: {hann_metrics[1]-leakage:+.2f} dB")
        print(f"Compared with actual Hann: peak sidelobe change {met[1]-hann_metrics[1]:+.2f} dB, main-lobe width change {met[0]-hann_metrics[0]:+.2f} Hz.")
    else:
        print(f"No passing Kaiser on beta grid. Closest sidelobe target: beta={betas[closest]:.2f}")
    print("Fixed +/-80 Hz metric avoids rewarding a wider main lobe merely for enclosing more energy.")
    ax[0].set(xlim=(0,500),ylim=(-100,3),xlabel="Offset from tone (Hz)",ylabel="Relative magnitude (dB)")
    ax[0].legend(fontsize=8)
    ax[1].plot(rows[:,0],rows[:,1],label="Q17 Kaiser beta 0–12")
    ax[1].scatter(rows[ok,0],rows[ok,1],s=9,label="Meets both constraints")
    ax[1].scatter(hann_metrics[0],hann_metrics[1],marker="*",s=100,label="Actual Hann")
    ax[1].axvline(width,ls="--");ax[1].axhline(leakage,ls="--")
    ax[1].set(xlabel="First-minimum main-lobe width (Hz)",ylabel="Peak sidelobe (dB)")
    ax[1].legend()
    print(f"Hann ROM max coefficient difference vs ideal periodic Hann: {np.max(abs(rom/Q-hann(FRAME,sym=False))):.6g}")
    return selected


def experiment_fft():
    heading("2. FFT length: zero padding versus physical resolution")
    t=np.arange(FRAME)/FS
    x=(np.sin(2*np.pi*1000*t)+np.sin(2*np.pi*1040*t))*hann(FRAME,sym=False)
    fig,ax=plt.subplots(figsize=(9,4),layout="constrained")
    for n in (512,1024,2048):
        v=np.abs(np.fft.rfft(x,n))
        f=np.fft.rfftfreq(n,1/FS)
        print(f"{n:4d}: bin spacing {FS/n:7.3f} Hz, radix-2 butterflies {n//2*int(np.log2(n)):6d}; observation length unchanged")
        ax.plot(f,db(v/v.max()),".-",label=str(n))
    ax.set(xlim=(850,1200),ylim=(-60,3),xlabel="Frequency (Hz)",ylabel="Relative magnitude (dB)",title="Same 25 ms two-tone frame; different zero padding")
    ax.legend()
    print("Zero padding samples the same windowed DTFT more densely; it does not lengthen the observation.")


def signals():
    t=np.arange(FRAME)/FS
    shaped=sum(np.sin(2*np.pi*f*t)*a for f,a in [(150,.12),(750,.25),(1200,.18),(2500,.08)])
    impulse=np.zeros(FRAME);impulse[200]=.8
    return {"silence":np.zeros(FRAME),"impulse":impulse,"tone":.65*np.sin(2*np.pi*1000*t),
            "off-bin tone":.65*np.sin(2*np.pi*1017*t),"two tones":.3*np.sin(2*np.pi*1000*t)+.3*np.sin(2*np.pi*1400*t),
            "noise":np.clip(RNG.normal(0,.15,FRAME),-.9,.9),"formant-like":shaped,"quiet":shaped*1e-3}


def experiment_fixed(roms,frames):
    heading("3–4. Actual fixed-point FFT and Q30 power")
    win,wr,wi,_,_,_=roms
    print("Signal | FFT complex RMS (FS) | FFT max (FS) | Power RMS | Power relative L2")
    for name,x in frames.items():
        w=window_pcm(to_pcm(x),win)
        re,im=fft_fixed(w,wr,wi)
        ref=np.fft.rfft(w/PCM)/NFFT
        z=(re+1j*im)/PCM
        power=power_fixed(re,im)/POWER
        err=power-NFFT*np.abs(z)**2
        rel=np.linalg.norm(power-NFFT*abs(ref)**2)/max(np.linalg.norm(NFFT*abs(ref)**2),1e-30)
        print(f"{name:15s} | {rms(z-ref):20.7g} | {max(abs(z-ref)):12.7g} | {rms(err):10.4g} | {rel:10.4g}")
        assert max(abs(z-ref))<5e-5, name
        assert max(abs(err))<=0.5/POWER+1e-15
    assert np.all(fft_fixed(np.zeros(NFFT,dtype=np.int64),wr,wi)[0]==0)
    w=window_pcm(to_pcm(frames["off-bin tone"]),win)
    re,im=fft_fixed(w,wr,wi)
    f=np.fft.rfftfreq(NFFT,1/FS)
    fig,ax=plt.subplots(figsize=(9,4),layout="constrained")
    ax.plot(f,db(np.fft.rfft(w/PCM)/NFFT),label="NumPy floating FFT")
    ax.plot(f,db((re+1j*im)/PCM),"--",label="Q17 RTL arithmetic model")
    ax.set(xlabel="Frequency (Hz)",ylabel="Magnitude (dB FS)",ylim=(-145,0));ax.legend()
    print("FFT comparison isolates FFT error after the same integer Hann window.")
    print("Power convention: RTL divides raw re^2+im^2 by 128; decoded Q30 is NFFT*|FFT/NFFT|^2 = |FFT|^2/NFFT. No doubling of interior positive-frequency bins.")


def make_mel(n,mel_scale=True):
    f=np.fft.rfftfreq(NFFT,1/FS)
    edges=np.linspace(0,2595*np.log10(1+FS/2/700),n+2)
    edges=700*(10**(edges/2595)-1) if mel_scale else np.linspace(0,FS/2,n+2)
    return np.maximum(0,np.minimum((f[None,:]-edges[:-2,None])/(edges[1:-1,None]-edges[:-2,None]),
                                    (edges[2:,None]-f[None,:])/(edges[2:,None]-edges[1:-1,None])))


def experiment_mel(roms):
    heading("5. Mel banks: actual sparse ROM and alternative candidate resolutions")
    mel=roms[3]/Q
    f=np.fft.rfftfreq(NFFT,1/FS)
    print("Actual nonzero entries:",np.count_nonzero(mel),"of",mel.size,"dense positions")
    print("Nonzero taps per filter:",np.count_nonzero(mel,axis=1))
    print("Actual total weight min/max:",mel.sum(axis=1).min(),mel.sum(axis=1).max())
    fig,ax=plt.subplots(2,1,figsize=(10,7),layout="constrained")
    ax[0].plot(f,mel.T);ax[0].set(title="Actual 40-filter ROM",xlabel="Frequency (Hz)",ylabel="Weight")
    # Synthetic bank comparisons deliberately use a new HTK-style construction.
    print("Candidate construction | Bands | Nonzero weights | Max slots | Median centre spacing Hz")
    for name,n,mode in [("linear",40,False),("Mel",20,True),("Mel",40,True),("Mel",80,True)]:
        m=make_mel(n,mode); nz=np.count_nonzero(m,axis=1)
        centers=(m@f)/np.maximum(m.sum(axis=1),1e-15)
        print(f"{name:20s} | {n:5d} | {np.count_nonzero(m):15d} | {nz.max():9d} | {np.median(np.diff(centers)):9.2f}")
        if n==40: ax[1].plot(np.arange(n)+1,centers,label=name)
    ax[1].plot(np.arange(40)+1,(mel@f)/mel.sum(axis=1),"--",label="actual ROM")
    ax[1].set(xlabel="Filter index",ylabel="Weighted centre (Hz)");ax[1].legend()
    print("Candidate filters are not a reconstruction of the original float Mel design; no accuracy ranking without speech.")


def experiment_log(roms):
    heading("6. Logarithm: mantissa LUT, interpolation and floor")
    energy=np.unique(np.r_[0,1,107,108,109,np.geomspace(1,2**48-1,4000).astype(np.int64)])
    ref=np.log(np.maximum(energy/POWER,FLOOR))
    y=log_fixed(energy,roms[4])/Q
    print("Actual Q17 log error: RMS %.7g, max %.7g"%(rms(y-ref),max(abs(y-ref))))
    assert max(abs(y-ref))<1e-3
    x=np.linspace(0,1,65537)
    fig,ax=plt.subplots(1,2,figsize=(10,4),layout="constrained")
    for size in (32,64,128,256,512):
        grid=np.linspace(0,1,size+1)
        lut=np.rint(np.log1p(grid)*Q)/Q
        e=np.interp(x,grid,lut)-np.log1p(x)
        print(f"{size+1:4d} entries: mantissa interpolation max error {max(abs(e)):.7g}; {25*(size+1)/8:.1f} logical bytes")
        ax[0].scatter(size+1,max(abs(e)))
    ax[0].set(xscale="log",yscale="log",xlabel="LUT entries",ylabel="Max absolute mantissa log error")
    ax[1].semilogx(energy[1:]/POWER,(y-ref)[1:])
    ax[1].set(xlabel="Mel energy",ylabel="Actual log error")
    print("Candidate LUT comparison isolates mantissa interpolation; whole RTL includes exponent and floor quantization.")


def experiment_dct(roms,frames):
    heading("7. DCT and cepstral compression")
    ideal=dct(np.eye(40),type=2,norm="ortho",axis=0)[1:17]
    print("Actual DCT ROM max coefficient error:",np.max(abs(roms[5]/Q-ideal)))
    assert np.max(abs(roms[5]/Q-ideal))<2/Q
    logs=np.array([fixed_pipeline(to_pcm(x),roms)[5]/Q for x in frames.values()])
    coeff=dct(logs,type=2,norm="ortho",axis=1)
    total=np.sum(coeff[:,1:]**2)
    fig,ax=plt.subplots(1,2,figsize=(11,4),layout="constrained")
    count=np.arange(1,40)
    retention=np.array([np.sum(coeff[:,1:k+1]**2)/max(total,1e-30) for k in count])
    for k in (8,12,16,20,24,39):
        print(f"C1–C{k:2d}: AC cepstral energy retained {100*retention[k-1]:7.3f}%")
    ax[0].plot(count,100*retention);ax[0].axvline(16,ls="--")
    ax[0].set(xlabel="Retained nonzero-index coefficients",ylabel="Synthetic-set AC energy (%)")
    l=logs[list(frames).index("formant-like")]; c=dct(l,type=2,norm="ortho")
    ax[1].plot(l,label="Original log-Mel")
    for k in (8,16,24):
        z=c.copy();z[k+1:]=0
        ax[1].plot(idct(z,type=2,norm="ortho"),label=f"C0 + C1–C{k}")
    ax[1].set(xlabel="Mel band",ylabel="Log energy");ax[1].legend()
    print("C0 included only in reconstruction to restore mean; RTL intentionally discards it.")
    print("Energy retention is not recognition accuracy.")


def experiment_pipeline(roms,frames,kaiser_window):
    heading("8. Complete pipeline: accumulated numerical error")
    win,wr,wi,mel,lut,dc=roms
    print("Signal | Hann RMS FS | FFT RMS FS | Mel RMS (Q30 decoded) | Log RMS | MFCC RMS | Max MFCC")
    fig,axs=plt.subplots(2,2,figsize=(11,7),layout="constrained")
    for name,x in frames.items():
        pcm=to_pcm(x)
        w,re,im,p,m,l,c=fixed_pipeline(pcm,roms)
        # Ideal Hann/FFT/log/DCT, actual decoded Mel weights: the original
        # unquantized Mel design is unavailable, so keep it identical.
        wf=np.pad(pcm/PCM*hann(FRAME,sym=False),(0,NFFT-FRAME))
        z=np.fft.rfft(wf)/NFFT
        mf=mel/Q@(NFFT*abs(z)**2)
        lf=np.log(np.maximum(mf,FLOOR))
        cf=dct(lf,type=2,norm="ortho")[1:17]
        diff=c/Q-cf
        print(f"{name:15s} | {rms(w/PCM-wf):11.5g} | {rms((re+1j*im)/PCM-z):10.5g} | {rms(m/POWER-mf):20.5g} | {rms(l/Q-lf):7.4g} | {rms(diff):8.4g} | {max(abs(diff)):9.4g}")
        assert np.all(np.isfinite(diff))
        if name=="formant-like":
            axs[0,0].plot(wf,label="float");axs[0,0].plot(w/PCM,"--",label="integer");axs[0,0].set(title="Windowed frame")
            axs[0,1].plot(mf,label="float");axs[0,1].plot(m/POWER,"--",label="integer");axs[0,1].set(title="Mel energies")
            axs[1,0].plot(lf,label="float");axs[1,0].plot(l/Q,"--",label="integer");axs[1,0].set(title="Log Mel")
            axs[1,1].plot(np.arange(1,17),cf,label="float");axs[1,1].plot(np.arange(1,17),c/Q,"--",label="integer");axs[1,1].set(title="MFCC C1–C16")
    for ax in axs.flat: ax.legend()
    print("Float reference shares decoded actual Mel weights; errors are accumulated, not solely one stage.")
    print("No feature-error tolerance claimed for speech; inspect quiet inputs near log floor.")
    if kaiser_window is not None:
        print("\nHann versus selected Kaiser: same fixed pipeline, only window ROM values changed in memory.")
        other=(kaiser_window,*roms[1:])
        print("Signal | MFCC RMS change | Max coefficient change")
        for name,x in frames.items():
            pcm=to_pcm(x)
            before=fixed_pipeline(pcm,roms)[-1]/Q
            after=fixed_pipeline(pcm,other)[-1]/Q
            print(f"{name:15s} | {rms(after-before):15.6g} | {max(abs(after-before)):22.6g}")
        print("This is sensitivity to changing the window, not evidence that 4-bit DTW recognition improves.")


def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("rom_dir",nargs="?",type=Path,default=Path(__file__).resolve().parents[2]/"fpga/personalized/rom")
    p.add_argument("--leakage-db",type=float,default=-35,help="Kaiser peak sidelobe target dB")
    p.add_argument("--mainlobe-hz",type=float,default=200,help="maximum total first-minimum main-lobe width")
    a=p.parse_args()
    roms=load_roms(a.rom_dir)
    print("25 ms frame, 10 ms hop, 512 FFT, 40 Mel bands, 16 MFCCs (C1–C16)")
    frames=signals()
    candidate=experiment_window(roms[0],a.leakage_db,a.mainlobe_hz)
    experiment_fft()
    experiment_fixed(roms,frames)
    experiment_mel(roms)
    experiment_log(roms)
    experiment_dct(roms,frames)
    experiment_pipeline(roms,frames,candidate)
    for num in plt.get_fignums():
        for ax in plt.figure(num).axes: ax.grid(alpha=.22)
    heading("COMPLETE: numerical experiments, no saved results or ROM changes")
    print("Only deterministic synthetic signals; no classification claim or physical latency measurement.")
    plt.show()


if __name__=="__main__":
    main()
