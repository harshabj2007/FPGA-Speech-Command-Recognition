"""Temporal factorized and hierarchical CNNs; same deployed tensor layout."""
import torch
from torch import nn
import numpy as np
TYPES=np.array([0,0,0,1,1,2]); NUMBERS=np.array([0,1,2,0,1,-1])
class CompactCNN(nn.Module):
    def __init__(self):
        super().__init__()
        self.features=nn.Sequential(nn.Conv1d(16,16,5,padding=2),nn.ReLU(),nn.MaxPool1d(2),
            nn.Conv1d(16,24,3,padding=1),nn.ReLU(),nn.MaxPool1d(2),
            nn.Conv1d(24,24,3,padding=1),nn.ReLU(),nn.MaxPool1d(2))
        self.head=nn.Linear(24*6,12)
    def forward(self,x):
        return self.head(self.features(x.transpose(1,2)).flatten(1))
def tensor(f):return torch.tensor(f,dtype=torch.float32)/32
def predict(model,x):
    model.eval()
    with torch.no_grad(): return torch.cat([model(v).argmax(1) for v in x.split(256)]).numpy()

def augment(x,rng):
    # Small temporal shift, edge replicated (no wraparound), small feature jitter.
    n=len(x); off=torch.randint(-2,3,(n,1),generator=rng)
    ix=(torch.arange(48)[None,:]+off).clamp(0,47)
    z=x.gather(1,ix[:,:,None].expand(-1,-1,16))
    return z+torch.randn(z.shape,generator=rng)*(.8/32)
class FactorCNN(nn.Module):
    def __init__(self,mode):
        super().__init__()
        self.features=CompactCNN().features
        self.mode=mode
        size=24*4 if mode=="temporal" else 24*6
        self.device=nn.Linear(size,6)
        self.action=nn.Linear(size,2)
        self.head=nn.Linear(24*6,12) if mode=="multi" else None
    def parts(self,x):
        h=self.features(x.transpose(1,2))
        if self.mode=="temporal":
            a=self.action(h[:,:,:4].flatten(1));d=self.device(h[:,:,2:].flatten(1))
        else:
            a=self.action(h.flatten(1));d=self.device(h.flatten(1))
        pair=(d[:,:,None]+a[:,None,:]).flatten(1)
        return (pair if self.head is None else self.head(h.flatten(1))+.5*pair),d,a
    def forward(self,x):return self.parts(x)[0]
    def loss(self,x,y):
        joint,d,a=self.parts(x)
        if self.mode=="multi":
            return nn.functional.cross_entropy(joint,y)+.5*nn.functional.cross_entropy(d,y//2)+.5*nn.functional.cross_entropy(a,y%2)
        return nn.functional.cross_entropy(d,y//2)+nn.functional.cross_entropy(a,y%2)
class HierCNN(nn.Module):
    def __init__(self,mode):
        super().__init__()
        self.features=CompactCNN().features
        self.mode=mode
        self.action=nn.Linear(96,2)
        self.appliance=nn.Linear(96 if mode=="joint_window" else 72,3)
        self.number=nn.Linear(96 if mode=="joint_window" else 72,3)
        self.direct=nn.Linear(96,6) if mode=="hybrid" else None
        self.register_buffer("type_index",torch.tensor(TYPES))
        self.register_buffer("number_index",torch.tensor(NUMBERS))
    def parts(self,x):
        h=self.features(x.transpose(1,2))
        a=self.action(h[:,:,:4].flatten(1))
        t=self.appliance((h[:,:,2:] if self.mode=="joint_window" else h[:,:,2:5]).flatten(1))
        n=self.number((h[:,:,2:] if self.mode=="joint_window" else h[:,:,3:]).flatten(1))
        # Conditional distribution: LIGHT allows 1/2/3, FAN allows 1/2, TV requires no number.
        lt=nn.functional.log_softmax(t,dim=1)
        l3=nn.functional.log_softmax(n,dim=1)
        l2=nn.functional.log_softmax(n[:,:2],dim=1)
        d=torch.cat((lt[:,0:1]+l3,lt[:,1:2]+l2,lt[:,2:3]),dim=1)
        direct=self.direct(h[:,:,2:].flatten(1)) if self.direct is not None else None
        if direct is not None:
            d=d+nn.functional.log_softmax(direct,dim=1)
        return (d[:,:,None]+a[:,None,:]).flatten(1),t,n,a,direct
    def forward(self,x):return self.parts(x)[0]
    def loss(self,x,y):
        out,t,n,a,direct=self.parts(x)
        dev=y//2;typ=self.type_index[dev];num=self.number_index[dev]
        # Share ordinal information across LIGHT/FAN; exclude TV.
        ix=num>=0
        loss=nn.functional.cross_entropy(t,typ)+nn.functional.cross_entropy(a,y%2)
        if ix.any():loss=loss+nn.functional.cross_entropy(n[ix],num[ix])
        # Joint device loss trains conditional decoding without invalid pairs.
        loss=loss+.5*nn.functional.cross_entropy(out,y)
        if direct is not None:loss=loss+.5*nn.functional.cross_entropy(direct,dev)
        return loss
def quant_export(net,calibrate,prefix,arrays):
    # Same per-layer symmetric calibration as prior fake INT8 study.
    peaks={};handles=[]
    def hook(name):
        def collect(_mod,args):peaks[name]=max(peaks.get(name,0.),float(args[0].abs().max()))
        return collect
    for name,mod in net.named_modules():
        if isinstance(mod,(nn.Conv1d,nn.Linear)):handles.append(mod.register_forward_pre_hook(hook(name)))
    net.eval()
    with torch.no_grad():
        for x in calibrate.split(256):net(x)
    for h in handles:h.remove()
    for name,v in net.state_dict().items():arrays[prefix+".fp."+name]=v.cpu().numpy().copy()
    for name,mod in net.named_modules():
        if not isinstance(mod,(nn.Conv1d,nn.Linear)):continue
        ws=max(float(mod.weight.detach().abs().max())/127,1e-12);xs=max(peaks[name]/127,1e-12)
        key=prefix+".quant."+name
        arrays[key+".weight_i8"]=(mod.weight.detach()/ws).round().clamp(-127,127).to(torch.int8).numpy()
        arrays[key+".weight_scale"]=np.array(ws,np.float64);arrays[key+".input_scale"]=np.array(xs,np.float64)
        arrays[key+".bias_fp32"]=mod.bias.detach().numpy().copy()
