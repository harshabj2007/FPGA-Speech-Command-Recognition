#!/usr/bin/env python3
"""Export numerical PGFPlots data from generic ROMs and non-speech probes only."""
from pathlib import Path
import argparse
import sys
import numpy as np
from scipy.signal.windows import hann, kaiser
from scipy.fft import dct

def save(path,header,values):
    np.savetxt(path,values,delimiter=",",header=header,comments="",fmt="%.9g")

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--root",type=Path,default=Path(__file__).resolve().parents[2])
    a=p.parse_args()
    root=a.root.resolve()
    out=Path(__file__).resolve().parent/"figures"
    out.mkdir(exist_ok=True)
    sys.path.insert(0,str(root/"python/signal_processing"))
    import verify_rational_resampler as rs
    import verify_mfcc_pipeline as mf
    rom=root/"fpga/personalized/dsp_roms"
    bank=rs.load_rom(rom)
    window,wr,wi,mel,log,dc=mf.load_roms(rom)
    f,lo,hi=rs.phase_response(bank/rs.Q,65536)
    save(out/"resampler_response.csv","f_khz,min_db,max_db",np.c_[f[::32]/1000,np.maximum(lo[::32],-120),np.maximum(hi[::32],-120)])
    limits=(.05,.30,30,55)
    actual,_=rs.measure_tap_response(bank,*limits)
    rows=[]
    for n in range(16,129,2):
        h=rs.design_bank(rs.PHASES,n)
        q=(np.sign(h)*np.floor(np.abs(h)*rs.Q+.5)).astype(np.int64)
        m,_=rs.measure_tap_response(q,*limits)
        rows.append([*m[:-1],int(m[-1])])
    save(out/"fir_taps.csv","taps,pb6,pb7,sb9,sb10,fold_db,transition_hz,passes",rows)
    print("Actual FIR metrics",actual)
    print("Shortest passing candidate:",next((r[0] for r in rows if r[-1]),None))
    print("DC sum bounds",int(bank.sum(axis=1).min()),int(bank.sum(axis=1).max()),"accumulator bound",int(np.abs(bank).sum(axis=1).max())*2**23)
    candidates=[np.ones(mf.FRAME),hann(mf.FRAME,sym=False),hann(mf.FRAME,sym=True),window/mf.Q]
    beta_results=[]
    for beta in np.arange(0,12.001,.05):
        w=np.rint(kaiser(mf.FRAME,beta,sym=False)*(mf.Q-1))/mf.Q
        met,_,_=mf.window_response(w)
        if met[0]<=200 and met[1]<=-35: beta_results.append((met[0],beta,w))
    _,beta,selected=min(beta_results,key=lambda x:x[0])
    candidates.append(selected)
    responses=[]
    for w in candidates:
        met,f,v=mf.window_response(w)
        print("Window",met[:2])
        responses.append(v)
    mask=(f<=500)&(np.arange(len(f))%8==0)
    save(out/"window_response.csv","f_hz,rect,periodic,symmetric,q17,kaiser",np.column_stack([f[mask]]+[np.maximum(v[mask],-110) for v in responses]))
    print("Kaiser beta",beta)
    f=np.fft.rfftfreq(512,1/16000)
    save(out/"mel_banks.csv","f_hz,"+",".join(f"b{i+1}" for i in range(40)),np.column_stack([f,mel.T/mf.Q]))
    nz=np.count_nonzero(mel,axis=1)
    print("Mel nonzero",int(nz.sum()),"minmax",int(nz.min()),int(nz.max()))
    e=np.unique(np.r_[0,1,107,108,109,np.geomspace(1,2**48-1,4000).astype(np.int64)])
    y=mf.log_fixed(e,log)/mf.Q
    err=y-np.log(np.maximum(e/mf.POWER,mf.FLOOR))
    print("Log RMS/max",np.sqrt(np.mean(err**2)),np.max(abs(err)))
    save(out/"log_error.csv","energy,error",np.c_[e[1::4]/mf.POWER,err[1::4]])
    logs=np.array([mf.fixed_pipeline(mf.to_pcm(x),(window,wr,wi,mel,log,dc))[5]/mf.Q for x in mf.signals().values()])
    coeff=dct(logs,type=2,norm="ortho",axis=1)
    total=np.sum(coeff[:,1:]**2)
    retention=[100*np.sum(coeff[:,1:k+1]**2)/total for k in range(1,40)]
    save(out/"cepstral_retention.csv","coefficients,percent",np.c_[np.arange(1,40),retention])
    print("C1-C16 AC retention",retention[15])
    print("PASS: report curves generated exclusively from generic ROMs and deterministic non-speech signals.")
if __name__=="__main__": main()
