"""Numerical investigation of the FPGA rational resampler.

Run from the repository with the actual ROM directory:
    python python/signal_processing/verify_rational_resampler.py
Or supply the ROM directory as a positional argument.

Only terminal output and interactive Matplotlib figures are produced.
No ROMs, plots, reports or other experimental results are written to disk.
"""
import argparse
from pathlib import Path

import matplotlib.pyplot as plt
import numpy as np
from scipy.signal import fftconvolve, resample_poly

# Active FPGA configuration (rational_resampler_q16.sv and segment bridge).
CLOCK = 100_000_000
FS_IN = CLOCK / 2048
L, M = 1024, 3125
FS_OUT = FS_IN * L / M
PHASES, TAPS, STRIDE = 128, 62, 64
Q = 2**16
FLUSH = 64
GAP, DRAIN = 200, 512     # clocks in the segment bridge
PCM_MIN, PCM_MAX = -(2**23), 2**23 - 1
CUTOFF = 8000             # candidate filter design, not recovered original
BETA = 5.0                # chosen Kaiser window for candidate comparisons
SEED = 2026


def heading(title):
    print("\n" + "=" * 76)
    print(title)
    print("=" * 76)


def load_rom(directory):
    words = []
    for i in range(4):
        bank = [int(v, 16) for v in
                (directory / f"resample_coeffs_q16_bank{i}.mem").read_text().split()]
        assert len(bank) == 2048 and all(0 <= v <= 65535 for v in bank)
        words.extend(bank)
    words = np.array(words, dtype=np.int64)
    bank = np.where(words >= 32768, words - 65536, words).reshape(PHASES, STRIDE)
    assert np.all(bank[:, TAPS:] == 0), "Nonzero ROM padding"
    return bank[:, :TAPS]


def output_count(n, taps=TAPS, flush=FLUSH):
    # Need the last (positive) support sample: base + taps/2.
    available = n + flush - taps // 2
    return max(0, (available * L + M - 1) // M)


def round_shift_pcm24(acc):
    acc = np.asarray(acc, dtype=np.int64)
    rounded = np.sign(acc) * ((np.abs(acc) + Q // 2) // Q)
    return np.clip(rounded, PCM_MIN, PCM_MAX)


def sample_positions(n, taps, phases, flush=FLUSH):
    m = np.arange(output_count(n, taps, flush), dtype=np.int64)
    base, frac = divmod(m * M, L)
    phase = frac // (L // phases)
    offsets = np.arange(taps) - (taps // 2 - 1)
    return base, phase, base[:, None] + offsets


def polyphase(x, bank, flush=FLUSH, integer=False):
    """Sample-domain model. For actual ROMs integer=True; input is PCM24."""
    phases, taps = bank.shape
    assert L % phases == 0 and taps % 2 == 0
    x = np.pad(np.asarray(x), (0, flush))
    _, p, i = sample_positions(len(x) - flush, taps, phases, flush)
    if not len(p):
        return np.empty(0, dtype=np.int64 if integer else float)
    valid = (i >= 0) & (i < len(x))
    samples = np.where(valid, x[np.clip(i, 0, len(x)-1)], 0)
    return np.sum(samples * bank[p], axis=1,
                  dtype=np.int64 if integer else np.float64)


def rtl_resample(x, bank):
    acc = polyphase(np.asarray(x, dtype=np.int64), bank, integer=True)
    return round_shift_pcm24(acc), acc


def direct_resample(x, bank, count):
    # Expand identical stored phase coefficients to 1024 phases and use
    # conventional zero-insertion/convolution/decimation. Not an independent
    # unquantized filter design or a physical RTL simulation.
    x = np.pad(np.asarray(x, dtype=np.int64), (0, FLUSH))
    h = np.repeat(bank, L // len(bank), axis=0)[:, ::-1].T.ravel()
    u = np.zeros((len(x)-1)*L+1)
    u[::L] = x
    v = fftconvolve(u, h)
    return np.rint(v[np.arange(count)*M + (bank.shape[1]//2)*L]).astype(np.int64)


def interior_mask(n, count, taps=TAPS):
    base = np.arange(count)*M//L
    return (base >= taps//2-1) & (base+taps//2 < n)


def rms(x):
    return np.sqrt(np.mean(np.asarray(x, dtype=float)**2))


def db(x):
    return 20*np.log10(np.maximum(np.abs(x), 1e-15))


def pcm16_to_pcm24(x):
    # Match pcm_history_ring.v and the bridge: truncate then left shift.
    return (np.asarray(x, dtype=np.int64) >> 8) << 8


def tone_pcm(f, seconds=.25, amplitude=.5):
    t = np.arange(int(seconds*FS_IN))/FS_IN
    return np.rint(amplitude*32767*np.cos(2*np.pi*f*t)).astype(np.int64) << 8


def verify_arithmetic(bank):
    heading("1. Actual ROM: reference equivalence and integer boundary tests")
    t = np.arange(int(.025*FS_IN))/FS_IN
    x = np.rint(32767*(.4*np.sin(2*np.pi*1000*t)+
                       .4*np.sin(2*np.pi*10000*t))).astype(np.int64) << 8
    y, acc = rtl_resample(x, bank)
    direct = direct_resample(x, bank, len(y))
    np.testing.assert_array_equal(acc, direct)
    np.testing.assert_array_equal(y, round_shift_pcm24(direct))
    print(f"PASS: conventional convolution vs polyphase, {len(x)} inputs, {len(y)} outputs")
    floating = resample_poly(x/2**23, L, M)
    nominal = y[:len(floating)]/2**23
    mask = interior_mask(len(x), len(floating))
    diff = nominal-floating
    print(f"Independent SciPy RMS difference (interior): {rms(diff[mask]):.6g} FS")
    print(f"Independent SciPy max difference (interior): {np.max(np.abs(diff[mask])):.6g} FS")
    print("SciPy uses a different prototype; this is not solely quantization error.")
    np.testing.assert_array_equal(round_shift_pcm24(
        [-98304,-32768,-32767,0,32767,32768,98304]),
        [-2,-1,0,0,0,1,2])
    np.testing.assert_array_equal(round_shift_pcm24(
        [-(2**40), 2**40]), [PCM_MIN,PCM_MAX])
    np.testing.assert_array_equal(pcm16_to_pcm24(
        [-8388608,-257,-256,-1,0,255,256,8388607]),
        [-8388608,-512,-256,-256,0,0,256,8388352])
    rng = np.random.default_rng(SEED)
    tests = {
        "single sample": np.array([32767]) << 8,
        "impulse": np.r_[32767,np.zeros(31,dtype=int)] << 8,
        "random": rng.integers(-32768,32768,3190) << 8,
        "alternating": np.tile([-32768,32767],129) << 8,
        "zero": np.zeros(129,dtype=np.int64)
    }
    for name, v in tests.items():
        out, acc = rtl_resample(v,bank)
        assert len(out)==output_count(len(v))
        if name=="zero":
            assert not np.any(out)
        print(f"PASS: {name:14} {len(v):5d} inputs -> {len(out):5d} outputs")
    # Exercise actual FIR saturation with a sign-aligned PCM16 stimulus.
    p = int(np.argmax(np.abs(bank).sum(axis=1)))
    m = next(m for m in range(11, 2200)
             if ((m*M)%L)//8 == p and m*M//L >= 30)
    q = m*M//L
    for polarity in (1,-1):
        v = np.zeros(q+32,dtype=np.int64)
        v[q-30:q+32] = np.where(polarity*bank[p]>=0,8388352,-8388608)
        out, ac = rtl_resample(v,bank)
        assert out[m] == (PCM_MAX if polarity==1 else PCM_MIN)
    print("PASS: both saturation rails reached using actual FIR coefficients")
    tm=np.arange(len(floating))/FS_OUT*1000
    fig, ax=plt.subplots(2,1,figsize=(10,6),layout="constrained")
    ax[0].plot(tm,nominal,label="RTL integer model")
    ax[0].plot(tm,floating,"--",label="SciPy reference")
    ax[0].set(xlim=(3,8),ylabel="Amplitude (FS)",title="Resampling reference comparison")
    ax[0].legend()
    ax[1].plot(tm[mask],diff[mask])
    ax[1].set(xlabel="Time (ms)",ylabel="Difference (FS)",title="Interior residual (different filter designs)")


def arithmetic_memory(bank):
    heading("2. Arithmetic, memory and accumulator trade-offs")
    rows=[
        ("Dense at intermediate rate",FS_IN*L*L*TAPS),
        ("Skip inserted zeros only",FS_IN*L*TAPS),
        ("Dense retained outputs only",FS_OUT*L*TAPS),
        ("Skip zeros and discard unused outputs",FS_OUT*TAPS),
        ("Polyphase",FS_OUT*TAPS)
    ]
    for name, value in rows:
        print(f"{name:40} {value:18,.0f} multiplications/s")
    print("Skipping both zeros and discarded outputs is the same arithmetic as polyphase.")
    actual=PHASES*STRIDE*16/8192
    full_active=L*TAPS*16/8192
    full_padded=L*STRIDE*16/8192
    print(f"ROM: {actual:.1f} KiB vs {full_active:.1f} KiB active expanded / {full_padded:.1f} KiB padded")
    print(f"Reduction: {100*(1-actual/full_active):.2f}% active / {100*(1-actual/full_padded):.2f}% equal padding")
    print("Actual coefficient storage uses four banks of 2048 signed 16-bit entries.")
    sums=bank.sum(axis=1)
    bound=int(np.abs(bank).sum(axis=1).max())*2**23
    needed=bound.bit_length()+1
    assert bound < 2**47
    print(f"Actual DC coefficient sum range: {sums.min()} to {sums.max()} (ideal {Q})")
    print(f"Conservative accumulator magnitude bound: {bound:,}")
    print(f"Signed bits required by bound: {needed}; RTL: 48; margin: {48-needed} bits")
    fig,ax=plt.subplots(figsize=(10,4),layout="constrained")
    ax.barh([r[0] for r in rows],[r[1] for r in rows],color="#803e42")
    ax.set(xscale="log",xlabel="Theoretical multiplications/s (log scale)",title="Arithmetic comparisons")


def measure_tone(bank, f):
    x=tone_pcm(f)
    y,_=rtl_resample(x,bank)
    mask=interior_mask(len(x),len(y))
    t=np.arange(len(y))[mask]/FS_OUT
    y=y[mask]/2**23
    alias=abs((f+FS_OUT/2)%FS_OUT-FS_OUT/2)
    # Test frequencies exclude DC and Nyquist, avoiding degenerate bases.
    A=np.column_stack((np.cos(2*np.pi*alias*t),np.sin(2*np.pi*alias*t),np.ones_like(t)))
    coef=np.linalg.lstsq(A,y,rcond=None)[0]
    return alias,float(db(np.hypot(*coef[:2])/.5)),float(db(rms(y-A@coef)/(.5/np.sqrt(2))))


def phase_response(bank, fft_size=8192):
    f=np.fft.rfftfreq(fft_size,1/FS_IN)
    H=db(np.fft.rfft(bank,n=fft_size,axis=1))
    return f,H.min(axis=0),H.max(axis=0)


def actual_filter(bank):
    heading("3. Actual anti-alias filter: response and output alias measurements")
    f, low, high=phase_response(bank/Q,65536)
    for lo,hi in [(0,6000),(0,7000),(8000,FS_IN/2),(9000,FS_IN/2),(10000,FS_IN/2)]:
        mask=(f>=lo)&(f<=hi)
        print(f"Per-phase response {lo:5.0f}–{hi:7.0f} Hz: min {low[mask].min():7.2f}, max {high[mask].max():7.2f} dB")
    tones=np.array([1000,4000,6000,7000,7500,7900,8100,8500,9000,10000,12000,17000,20000])
    vals=np.array([measure_tone(bank,f0) for f0 in tones])
    print("Input Hz | Folded output Hz | Gain (dB) | Residual RMS (dB rel. input)")
    for f0,(alias,g,res) in zip(tones,vals):
        print(f"{f0:8d} | {alias:16.0f} | {g:9.3f} | {res:12.3f}")
    print("Per-phase responses are not the complete time-varying resampler response.")
    print("Tone regression measures its actual principal output component and residual.")
    fig,ax=plt.subplots(2,1,figsize=(10,7),layout="constrained")
    ax[0].fill_between(f/1000,low,high,alpha=.35,label="All 128 ROM phases")
    ax[0].plot(f/1000,high,lw=.8)
    ax[0].axvline(8,color="red",ls="--",label="Output Nyquist")
    ax[0].set(xlabel="Input frequency (kHz)",ylabel="Magnitude (dB)",ylim=(-100,3),
              title="Actual coefficient-bank response");ax[0].legend()
    ax[1].plot(tones/1000,vals[:,1],"o-",label="Principal output component")
    ax[1].plot(tones/1000,vals[:,2],"s--",label="Other residual RMS")
    ax[1].axvline(8,color="red",ls="--")
    ax[1].set(xlabel="Input tone (kHz)",ylabel="Relative level (dB)",title="Measured numerical tone sweep");ax[1].legend()


def design_bank(phases,taps):
    """New, explicitly hypothetical Kaiser-windowed sinc; not the original ROM."""
    offsets=np.arange(taps)-(taps//2-1)
    pos=offsets[None,:]-np.arange(phases)[:,None]/phases
    window=np.i0(BETA*np.sqrt(np.maximum(0,1-(pos/(taps/2))**2)))/np.i0(BETA)
    h=2*CUTOFF/FS_IN*np.sinc(2*CUTOFF/FS_IN*pos)*window
    return h/h.sum(axis=1,keepdims=True)


def design_signal():
    t=np.arange(int(.12*FS_IN))/FS_IN
    return .2*np.sin(2*np.pi*1000*t)+.2*np.sin(2*np.pi*6000*t)+.2*np.sin(2*np.pi*10000*t)


def phase_ablation():
    heading("4. Phase resolution: new, controlled reference design")
    x=design_signal()
    full=design_bank(L,TAPS)
    ref=polyphase(x,full)
    keep=interior_mask(len(x),len(ref))
    counts=[64,128,256,512,1024]; errors=[]; memory=[]
    print("Phases | Padded KiB | Max time error ns | RMS time error ns | RMS output diff FS | Max diff FS")
    for p in counts:
        bank=full[::L//p]
        here=polyphase(x,bank)
        d=(here-ref)[keep]
        dt=(np.arange(L)*M%L%(L//p))/(L*FS_IN)
        e=rms(d); errors.append(e); memory.append(p*STRIDE*16/8192)
        print(f"{p:6d} | {memory[-1]:10.2f} | {dt.max()*1e9:17.2f} | {rms(dt)*1e9:17.2f} | {e:18.6g} | {np.max(np.abs(d)):11.6g}")
    assert errors[-1]==0
    phase=(np.arange(L)*M%L)%8
    dt=phase/(L*FS_IN)
    f=np.linspace(0,FS_OUT/2,401)
    err=2*np.abs(np.sin(np.pi*f[:,None]*dt))
    print(f"Actual scheduler phase-only error at 8 kHz: max {100*err[-1].max():.4f}%, RMS {100*rms(err[-1]):.4f}%")
    fig,ax=plt.subplots(1,2,figsize=(12,4.5),layout="constrained")
    ax[0].plot(memory,errors,"o-")
    for p,mem,e in zip(counts,memory,errors):
        ax[0].annotate(str(p),(mem,e),xytext=(4,5),textcoords="offset points")
    ax[0].set(xlabel="Padded coefficient memory (KiB)",ylabel="RMS difference (FS)",title="Candidate phase count vs full-phase reference")
    ax[1].plot(f/1000,100*err.max(axis=1),label="Worst phase")
    ax[1].plot(f/1000,100*np.sqrt(np.mean(err**2,axis=1)),label="RMS phase")
    ax[1].set(xlabel="Frequency (kHz)",ylabel="Relative phasor error (%)",title="Timing approximation only");ax[1].legend()


def measure_tap_response(q, pb6, pb7, sb9, sb10):
    f = np.fft.rfftfreq(32768,1/FS_IN)
    # Include the exact specification boundaries, not only FFT grid points.
    h = q/Q
    a = np.abs(np.fft.rfft(h,n=32768,axis=1))
    edges = np.array([6000,7000,8000,9000,10000])
    ae = np.abs(h @ np.exp(-2j*np.pi*np.arange(h.shape[1])[:,None]*edges/FS_IN))
    order = np.argsort(np.r_[f,edges])
    f = np.r_[f,edges][order]
    a = np.concatenate((a,ae),axis=1)[:,order]
    db = 20*np.log10(np.maximum(a,1e-15))
    lo,hi = db.min(axis=0),db.max(axis=0)
    p6 = np.max(np.abs(db[:,f<=6000]))
    p7 = np.max(np.abs(db[:,f<=7000]))
    s9 = -hi[f>=9000].max()
    s10 = -hi[f>=10000].max()
    # Stopband energy proxy for a flat input PSD over the folded band,
    # averaged over all 128 equally visited phases; not a speech measurement.
    stop = f >= 8000
    alias = 10*np.log10(np.trapezoid(np.mean(a[:,stop]**2,axis=0),f[stop])/(FS_IN/2-8000))
    # Continuous-from-DC pass edge and continuous-to-Nyquist stop edge
    # under the specified 7 kHz deviation and 9 kHz attenuation limits.
    bad_pb = np.flatnonzero(np.maximum(abs(lo),abs(hi)) > pb7)
    bad_sb = np.flatnonzero(hi > -sb9)
    fp = f[max(0,bad_pb[0]-1)] if bad_pb.size else f[-1]
    fs = f[min(len(f)-1,bad_sb[-1]+1)] if bad_sb.size else f[0]
    width = max(0,fs-fp)
    taps = q.shape[1]
    passed = p6<=pb6 and p7<=pb7 and s9>=sb9 and s10>=sb10
    return (taps,p6,p7,s9,s10,alias,width,passed), (f,hi)



def taps_ablation(bank, limits):
    heading("5. FIR length optimization: actual ROM and Q16 candidates")
    pb6,pb7,sb9,sb10 = limits
    print("Floating-point baseline (same unquantized candidates):")
    print("Taps | PB 0–6 kHz min/max dB | SB >=10 kHz max gain dB")
    for taps in (16,32,48,62,96,128):
        f,lo,hi=phase_response(design_bank(PHASES,taps))
        pb=f<=6000; sb=f>=10000
        print(f"{taps:4d} | {lo[pb].min():8.3f} / {hi[pb].max():6.3f} | {hi[sb].max():9.3f}")
    print("Quantized candidate sweep and actual ROM comparison:")
    rows, curves = [], {}
    print("128 phases, signed Q16, Kaiser beta=5, cutoff=8 kHz; even taps 16..128")
    print("Provisional limits: |gain| <= %.2f / %.2f dB through 6 / 7 kHz; attenuation >= %.1f / %.1f dB from 9 / 10 kHz" % limits)
    print("Taps | PB6 dB | PB7 dB | SB9 dB | SB10 dB | Fold energy dB | Trans Hz | MAC/s | Cycles | Fit64 | Pass")
    def show(r,label=""):
        n,p6,p7,s9,s10,e,w,ok=r
        print(f"{n:4d} | {p6:6.3f} | {p7:6.3f} | {s9:6.2f} | {s10:7.2f} | {e:14.2f} | {w:8.0f} | {n*FS_OUT:9,.0f} | {2*n+2:6d} | {str(n<=64):5s} | {str(ok):5s} {label}")
    actual, actual_curve = measure_tap_response(bank,*limits)
    show(actual,"ACTUAL ROM")
    for n in range(16,129,2):
        h = design_bank(PHASES,n)
        q = np.sign(h)*np.floor(np.abs(h)*Q+.5)
        assert np.all((q >= -32768) & (q <= 32767))
        r,curve=measure_tap_response(q.astype(np.int64),*limits)
        rows.append(r)
        if n in (48,60,62,64): curves[n]=curve
        show(r)
    feasible=[r for r in rows if r[-1]]
    supported=[r for r in feasible if r[0]<=STRIDE]
    if feasible: print(f"Shortest passing fixed-design candidate: {feasible[0][0]} taps")
    else: print("No passing fixed-design candidate.")
    if supported:
        n=supported[0][0]
        print(f"Shortest passing candidate fitting current 64-word stride: {n} taps")
        print(f"Lookahead: {n/2/FS_IN*1e6:.2f} us; padded ROM stays 16 KiB.")
        if n==TAPS: print("Current tap count is the shortest compatible candidate passing these provisional limits.")
    else: print("No passing candidate compatible with current ROM layout.")
    print("Pareto objectives (fixed design family): fewer taps, smaller PB6/PB7 deviations, larger SB9/SB10 attenuation.")
    objectives=np.array([[r[0],r[1],r[2],-r[3],-r[4]] for r in rows])
    pareto=[r[0] for i,r in enumerate(rows)
            if not np.any(np.all(objectives<=objectives[i],axis=1)&np.any(objectives<objectives[i],axis=1))]
    print("Non-dominated lengths:",pareto)
    print("FFT grid estimates, exact band edges included; not a continuous-frequency certificate.")
    print("Limits are provisional engineering choices; classification optimality and Vivado timing remain untested.")
    values=np.array([r[:-1] for r in rows])
    fig,axs=plt.subplots(2,2,figsize=(12,8),layout="constrained")
    n=values[:,0]
    axs[0,0].plot(n,values[:,1],label="0–6 kHz"); axs[0,0].plot(n,values[:,2],label="0–7 kHz")
    axs[0,0].axhline(pb6,ls="--"); axs[0,0].axhline(pb7,ls="--")
    axs[0,0].set(ylabel="Max absolute deviation (dB)",ylim=(0,2)); axs[0,0].legend()
    axs[0,1].plot(n,values[:,3],label="≥9 kHz"); axs[0,1].plot(n,values[:,4],label="≥10 kHz")
    axs[0,1].axhline(sb9,ls="--"); axs[0,1].axhline(sb10,ls="--")
    axs[0,1].set(ylabel="Minimum attenuation (dB)"); axs[0,1].legend()
    axs[1,0].plot(n,values[:,5]); axs[1,0].set(ylabel="Fold-band energy proxy (dB)")
    axs[1,1].plot(n,values[:,6]); axs[1,1].set(ylabel="Transition width (Hz)")
    for ax in axs.flat:
        ax.axvline(TAPS,color="black",ls=":",label="Current RTL")
        ax.axvspan(STRIDE,128,color="red",alpha=.07)
        ax.set(xlabel="FIR taps"); ax.grid(alpha=.25)
    fig.suptitle("Quantized FIR tap-length trade-offs (red: exceeds current ROM stride)")
    fig2,ax=plt.subplots(figsize=(10,5),layout="constrained")
    for n,(f,h) in curves.items(): ax.plot(f/1000,h,label=f"{n} taps")
    ax.plot(actual_curve[0]/1000,actual_curve[1],ls="--",color="black",label="Actual ROM")
    ax.axvline(8,ls=":",color="red"); ax.set(xlabel="Frequency (kHz)",ylabel="Worst phase gain (dB)",ylim=(-100,3))
    ax.legend(); ax.grid(alpha=.25)


def precision_ablation():
    heading("6. Coefficient precision: controlled candidate, same float design")
    x=design_signal()
    b=design_bank(PHASES,TAPS)
    ref=polyphase(x,b); keep=interior_mask(len(x),len(ref))
    bits=[8,12,16,20]; errors=[]
    print("Signed bits (fractional) | Max weight error | RMS output difference FS | Max output difference FS | Clipped weights")
    for n in bits:
        scale=2**n
        raw=np.sign(b)*np.floor(np.abs(b)*scale+.5)
        clipped=np.clip(raw,-scale//2,scale//2-1)
        quant=clipped/scale
        clipped_count=int(np.count_nonzero(raw!=clipped))
        if not clipped_count:
            assert np.max(np.abs(quant-b))<=.5/scale+1e-15
        diff=(polyphase(x,quant)-ref)[keep]
        errors.append(rms(diff))
        print(f"{n:23d} | {np.max(np.abs(quant-b)):16.6g} | {errors[-1]:24.6g} | {np.max(np.abs(diff)):24.6g} | {clipped_count}")
    print("Here Qn means n fractional bits with signed n-bit storage, as for actual Q16.")
    print("This isolates coefficient quantization for the new design, not the unavailable original float bank.")
    fig,ax=plt.subplots(figsize=(8,4),layout="constrained")
    ax.semilogy(bits,errors,"o-",color="#803e42")
    ax.set(xlabel="Coefficient fractional bits",ylabel="RMS difference (FS)",title="Candidate coefficient quantization error",xticks=bits)


def boundaries_latency(bank):
    heading("7. Startup, termination, schedule and processing latency")
    print("Input length | Nominal ceil(N*L/M) | RTL including flush | Extra outputs")
    for n in [1,31,32,160,400,1024,1220,3125,48828]:
        nominal=(n*L+M-1)//M
        actual=output_count(n)
        print(f"{n:12d} | {nominal:19d} | {actual:19d} | {actual-nominal:13d}")
    p=np.arange(L)*M%L
    assert len(np.unique(p))==L
    assert np.all(np.bincount(p//8,minlength=PHASES)==8)
    steps=np.diff(np.arange(L+1)*M//L)
    print("Input index advances per schedule:",dict(zip(*np.unique(steps,return_counts=True))))
    print(f"Nominal 31-input-sample lookahead: {31/FS_IN*1e6:.2f} us")
    core_cycles=2*TAPS+2
    print(f"Core service interval: {core_cycles} clocks ({core_cycles/CLOCK*1e6:.2f} us), including WAIT and OUT")
    print(f"Bridge input acceptance gap: {GAP} clocks; zero flush: {FLUSH} inputs; drain guard: {DRAIN} clocks")
    print("Bridge operates on accepted sample order, not wall-clock sampling cadence.")
    print("These are RTL-derived theoretical cycle counts, not host runtime or physical latency measurements.")
    n=400
    x=tone_pcm(1000,seconds=n/FS_IN)
    x=x[:n]
    y,_=rtl_resample(x,bank)
    nominal=(len(x)*L+M-1)//M
    fig,ax=plt.subplots(figsize=(10,4),layout="constrained")
    t=np.arange(len(y))/FS_OUT*1000
    ax.plot(t,y/2**23,".-",ms=2)
    ax.axvspan(nominal/FS_OUT*1000,(len(y)-1)/FS_OUT*1000,
               alpha=.2,color="#dc9841",label="Additional output indices")
    ax.axvline(len(x)/FS_IN*1000,ls="--",color="black",label="Input duration")
    ax.set(xlabel="Output sample time (ms)",ylabel="PCM (FS)",title="Boundary behaviour: actual ROM, 64-sample zero flush")
    ax.legend()


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("rom_dir",nargs="?",type=Path,
                        default=Path(__file__).resolve().parents[2]/"fpga/personalized/rom")
    parser.add_argument("--pb6",type=float,default=.05,help="max absolute gain deviation dB through 6 kHz")
    parser.add_argument("--pb7",type=float,default=.30,help="max absolute gain deviation dB through 7 kHz")
    parser.add_argument("--sb9",type=float,default=30,help="minimum attenuation dB from 9 kHz")
    parser.add_argument("--sb10",type=float,default=55,help="minimum attenuation dB from 10 kHz")
    args=parser.parse_args()
    bank=load_rom(args.rom_dir)
    print(f"Input {FS_IN:.3f} Hz -> output {FS_OUT:.0f} Hz; L/M={L}/{M}")
    print(f"ROM: {args.rom_dir.resolve()}")
    verify_arithmetic(bank)
    arithmetic_memory(bank)
    actual_filter(bank)
    phase_ablation()
    taps_ablation(bank, (args.pb6,args.pb7,args.sb9,args.sb10))
    precision_ablation()
    boundaries_latency(bank)
    for fig_num in plt.get_fignums():
        for ax in plt.figure(fig_num).axes:
            ax.grid(alpha=.22)
    heading("COMPLETE: numerical experiments and assertions")
    print("No experiment files were written. Candidate designs did not alter the FPGA ROM.")
    print("All results are numerical or RTL-derived; no physical FPGA measurements.")
    plt.show()


if __name__=="__main__":
    main()
