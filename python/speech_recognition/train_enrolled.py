"""Train brand-new per-speaker CNNs and pack the deployed 8-bit RTL ROM layout."""
import argparse,copy,json,hashlib,os,sys,subprocess,tempfile
from pathlib import Path
import numpy as np
import torch
import enrollment as en
import networks as nets
import integer_model as integer

MKEYS=["action.input_mult","device.input_mult","action.features.0.out_mult","action.features.3.out_mult","device.features.0.out_mult","device.features.3.out_mult","action.action.in_mult","action.action.logit_mult","device.appliance.in_mult","device.appliance.logit_mult","device.number.in_mult","device.number.logit_mult"]
ORDER=[f"{b}.{l}" for b in ("action","device") for l in ("features.0","features.3","features.6")]+["action.action","device.appliance","device.number"]
SHAPES=[(16,16,5),(24,16,3),(24,24,3)]*2+[(2,96),(3,72),(3,72)]
def require(ok,msg):
    if not ok:raise ValueError(msg)
def fit(net,x,y,v,vy,epochs,seed,kind):
    rng=torch.Generator().manual_seed(seed);op=torch.optim.AdamW(net.parameters(),lr=.002,weight_decay=.001)
    best=-1;state=None
    for epoch in range(1,epochs+1):
        net.train()
        for ix in torch.randperm(len(x),generator=rng).split(96):
            op.zero_grad();loss=net.loss(nets.augment(x[ix],rng),y[ix]);loss.backward();op.step()
        pred=nets.predict(net,v)
        score=int(np.sum((pred%2==vy%2) if kind=="action" else (pred//2==vy//2)))
        if score>best:best=score;state=copy.deepcopy(net.state_dict());bestep=epoch
    net.load_state_dict(state);print(kind,"selected epoch",bestep,"validation factor",best,"/",len(vy),flush=True)
    return net
def adapt(net,tx,ty,px,py,seed):
    rng=torch.Generator().manual_seed(seed);op=torch.optim.AdamW(net.parameters(),lr=.0006,weight_decay=.001)
    for _ in range(240):
        net.train();i=torch.randint(len(px),(48,),generator=rng);j=torch.randint(len(tx),(48,),generator=rng)
        op.zero_grad();loss=.75*net.loss(nets.augment(px[i],rng),py[i])+.25*net.loss(nets.augment(tx[j],rng),ty[j]);loss.backward();op.step()
    return net
def synthetic(path):
    with np.load(path,allow_pickle=False) as f:
        pair=[]
        for split in ("train","validation"):
            mask=f[split+"_single"];x=f[split+"_features"][mask]
            y=np.broadcast_to(f[split+"_class_id"][:,None],mask.shape)[mask]
            require(x.ndim==3 and x.shape[1:]==(48,16) and x.dtype==np.int8 and len(x)==len(y) and set(y.tolist())==set(range(12)),"Invalid synthetic feature cache")
            pair.append((nets.tensor(x),torch.tensor(y.astype(np.int64))))
        return pair
def mem(path,values,width):
    path.write_text("".join(f"{int(x)&((1<<width)-1):0{width//4}x}\n" for x in np.ravel(values)))
def pack(params,out,x):
    rom=out/"rom";ver=out/"verification";rom.mkdir();ver.mkdir()
    w=[];b=[];layers={}
    for k,shape in zip(ORDER,SHAPES):
        require(params[k+".w"].shape==shape and params[k+".b"].shape==(shape[0],),f"RTL shape mismatch {k}")
        layers[k]=dict(weight_base=len(w),bias_base=len(b),shape=list(shape))
        w.extend(params[k+".w"].ravel());b.extend(params[k+".b"].ravel())
    require(len(w)==8944 and len(b)==136,"ROM sizes")
    mem(rom/"weights.mem",w,8);mem(rom/"bias.mem",b,32)
    mem(rom/"multipliers.mem",[params[k].item() for k in MKEYS],32)
    mem(rom/"logadd_lut.mem",params["logadd_lut"],16)
    (rom/"layout.json").write_text(json.dumps(dict(layers=layers,multipliers=MKEYS),indent=2))
    p,d,a=integer.infer(x,params)
    for name,values,width in (("features",x,8),("expected",p,8),("action_logits",a,32),("device_scores",d,32)):
        mem(ver/(name+".mem"),values,width)
    return p
def main():
    p=argparse.ArgumentParser(description=__doc__);p.add_argument("speaker");p.add_argument("output",type=Path)
    p.add_argument("--synthetic-cache",type=Path,help="Optional independently licensed non-personal synthetic features; no existing personal weights.")
    p.add_argument("--seed",type=int,default=2027);p.add_argument("--epochs",type=int,default=160)
    a=p.parse_args();out=a.output.resolve()
    require(not out.exists(),"Choose fresh run directory.")
    require(a.epochs>=1,"Epochs must be positive.")
    with tempfile.TemporaryDirectory(prefix="enrollment-features-") as td:
        cache=Path(td)/"features.npz"
        subprocess.run([os.environ.get("FEATURE_PYTHON",sys.executable),str(Path(en.__file__)),"verify",a.speaker,"--output",str(cache)],check=True)
        with np.load(cache,allow_pickle=False) as f:
            x,y,blocks=f["x"],f["y"],f["blocks"];mhash=str(f["manifest_hash"].item());cfg=json.loads(f["config"].item())
    v=blocks==blocks.max();t=~v;px=nets.tensor(x[t]);py=torch.tensor(y[t])
    vx=nets.tensor(x[v]);vy=y[v]
    torch.set_num_threads(4);torch.use_deterministic_algorithms(True)
    synth=synthetic(a.synthetic_cache) if a.synthetic_cache else None
    arrays={}
    for prefix,constructor in (("action",lambda:nets.FactorCNN("temporal")),("device",lambda:nets.HierCNN("split_window"))):
        torch.manual_seed(a.seed);net=constructor()
        if synth:
            (sx,sy),(sv,svy)=synth
            net=fit(net,sx,sy,sv,svy.numpy(),28,a.seed,prefix)
            net=adapt(net,sx,sy,px,py,a.seed)
            cal=torch.cat((sx,px))
        else:
            net=fit(net,px,py,vx,vy,a.epochs,a.seed,prefix);cal=px
        nets.quant_export(net,cal,prefix,arrays)
    params,layout=integer.export_model(arrays)
    pred,_,_=integer.infer(x[v],params)
    val=float(np.mean(pred==vy));print("Enrollment holdout integer accuracy:",int(sum(pred==vy)),"/",len(vy),"— not independent physical accuracy.")
    require(np.isfinite(val),"Invalid prediction result")
    out.mkdir(parents=True)
    np.savez_compressed(out/"trained_checkpoint.npz",**arrays)
    np.savez_compressed(out/"integer_parameters.npz",**params)
    np.testing.assert_array_equal(pack(params,out,x[v]),pred)
    report=dict(schema=1,speaker=a.speaker,enrollment_manifest_sha256=mhash,plan_sha256=en.hash_file(en.session(a.speaker)/"plan.json"),
                train_count=int(t.sum()),holdout_count=int(v.sum()),per_class=cfg["blocks"],holdout_correct=int(sum(pred==vy)),holdout_accuracy=val,
                seed=a.seed,synthetic_cache_sha256=en.hash_file(a.synthetic_cache) if a.synthetic_cache else None,
                independent_test="not used",diagnostic_only=True,
                parameter_sha256={name:en.hash_file(out/name) for name in ("integer_parameters.npz","trained_checkpoint.npz")},
                rom_sha256={f.name:en.hash_file(f) for f in (out/"rom").iterdir()},
                generic_dsp_sha256={f.name:en.hash_file(f) for f in en.DSP.glob("*.mem")},
                vector_sha256={f.name:en.hash_file(f) for f in (out/"verification").iterdir()})
    (out/"enrollment_receipt.json").write_text(json.dumps(report,indent=2))
    print("PASS: newly trained parameters and ROMs saved to",out)
if __name__=="__main__":main()
