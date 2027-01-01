"""Геометрія шарів лісу. Розташування, висоти, джерело випадкових чисел
та приймач сіток передає споживач. Код для звірки вхідної геометрії.
"""
import numpy as np

TAU=2*np.pi
UP=np.array([0.,1.,0.])

def unit(x):
    return x/np.maximum(1e-15,np.linalg.norm(x,axis=-1,keepdims=True))

def rgb(h):
    return np.array(list(bytes.fromhex(h.strip('#'))))/255.

def _fronds(batch,name,p,q,width,colors,count,rng,constant=None):
    n=len(p)
    d=unit(q-p)
    length=np.linalg.norm(q-p,axis=1)
    side=unit(np.cross(d,UP))
    normal=unit(np.cross(side,d))
    roll=rng.uniform(-1.,1.,(n,1))
    side=side*np.cos(roll)+normal*np.sin(roll)
    normal=unit(np.cross(side,d))
    t=np.linspace(0.,1.,count)[None,:,None]
    shape=(n,count,1)
    droop=length[:,None,None]*rng.uniform(.034,.149,(n,1,1))
    spine=(1.-t)*p[:,None]+t*q[:,None]-droop*(4*t*(1.-t))*normal[:,None]

    profile=(.53+.51*np.sin(np.pi*t))*(1.-.43*t)
    profile[:,0]=.11
    profile[:,-1]=.044
    radius=profile*width[:,None,None]
    L=rng.uniform(.63,1.28,shape)
    R=rng.uniform(.63,1.28,shape)
    L[:,2:-1:2]*=.21
    R[:,2:-1:2]*=.28
    bend=-normal[:,None]*radius*np.minimum(L,R)*rng.uniform(.19,.56,(n,1,1))
    rows=np.concatenate([spine,-side[:,None]*radius*L,side[:,None]*radius*R,bend],2)
    tint=colors[:,None,:]*rng.uniform(.75,1.28,shape)
    tint[:,1::2]+=rng.uniform(.0,.094,(n,len(tint[0,1::2]),1))
    if constant is not None:
        tint=np.broadcast_to(rgb(constant),(n,3))
    batch.sheets(name,rows,tint)

def _tufts(batch,start,end,width,colors,rng,count,twigs=True):
    n=len(start)
    axis=unit(end-start)
    tang=unit(np.cross(axis,UP))
    normal=unit(np.cross(tang,axis))
    delta=end-start
    size=np.linalg.norm(delta,axis=1)
    sag=size*rng.uniform(.01,.107,n)
    mid=(start+end)*.5-sag[:,None]*UP
    if twigs:
        wood=np.stack((start,mid,end),axis=1)
        batch.tubes('twigs',wood,[.021,.013,.004],'4e443a',3,False)
    k=np.arange(count)[None]
    t=(k+rng.uniform(.16,.85,(n,count)))/count
    phase=k*2.399963+rng.uniform(0.,TAU,(n,1))
    longitudinal=t[...,None]
    root=np.where(longitudinal<=.5,
                  start[:,None]+longitudinal*(mid-start)[:,None]*2.,
                  mid[:,None]+(2.*longitudinal-1.)*(end-mid)[:,None])
    orbit=(np.cos(phase)[...,None]*tang[:,None]+np.sin(phase)[...,None]*normal[:,None])
    radius=width[:,None]*rng.uniform(.61,1.39,(n,count))*(1.25-.56*t)
    forward=rng.uniform(.37,1.35,(n,count,1))*axis[:,None]
    reach=root+radius[...,None]*(orbit+forward)+rng.normal(0,[.012,.025,.013],root.shape)

    begin=root.reshape(-1,3)
    finish=reach.reshape(-1,3)
    d=unit(finish-begin)
    aux=np.eye(3)[np.argmin(np.abs(d),axis=1)]
    u=unit(np.cross(d,aux));v=unit(np.cross(d,u))
    roll=rng.uniform(0.,TAU/3.,(len(d),1))+TAU*np.arange(3)[None]/3.
    radial=u[:,None]*np.cos(roll)[...,None]+v[:,None]*np.sin(roll)[...,None]
    r=rng.uniform(.012,.033,len(d))*np.clip(width.repeat(count)/.18,.66,1.28)
    r*=1.28 if twigs else 1.08
    points=np.concatenate([begin[:,None]+r[:,None,None]*radial,finish[:,None]],axis=1)
    slope=r/np.maximum(1.e-6,np.linalg.norm(finish-begin,axis=1))
    norm=np.concatenate([unit(radial+slope[:,None,None]*d[:,None]),d[:,None]],axis=1)
    tri=np.array([[0,1,3],[1,2,3],[2,0,3]])[None]+4*np.arange(len(d))[:,None,None]
    base=np.repeat(colors,count,axis=0)*rng.uniform(.61,1.26,(len(d),1))
    col=base[:,None]*rng.uniform(.78,1.20,(len(d),4,1))
    col[:,-1]*=1.21
    batch.add('pines',points,tri,norm,col)

def distant_crowns(batch, lod, p, height, rng):
    """Непрозора крона, тонкі верхівки й кільця гілок. Розмірність p — N×3."""
    n=len(p)
    lean=UP+rng.normal(0,[.046,.018,.051],(n,3))
    s=np.array([0.,.089,.211,.36,.48,.62,.725,.81])
    axis=p[:,None]+lean[:,None]*height[:,None,None]*s[None,:,None]
    axis+=rng.normal(0,[.15,.061,.14],axis.shape)
    size=rng.uniform(1.8,3.17,n)
    r=size[:,None]*np.array([.16,.73,1.,.81,.97,.571,.31,.052])
    sectors=(4,5,6)[lod]
    radial=rng.uniform(.73,1.24,(n,len(s),sectors))
    batch.tubes('airlight',axis,r,'787a7a',sectors,False,radial=radial)
    tips=p+height[:,None]*lean

    stem=axis[:,5]
    batch.segments('airlight',stem,tips,[.156,.039],'787a7a',3,False)
    m=(6,10,14)[lod]
    age=(np.arange(m)[None]+rng.uniform(.05,.97,(n,m)))/m
    base=stem[:,None]+(tips-stem)[:,None]*age[...,None]
    phase=rng.random((n,1))*TAU+np.arange(m)[None]*2.399963
    d=unit(np.stack((np.cos(phase),rng.uniform(-.19,.57,phase.shape),np.sin(phase)),2))
    reach=(1.02-.68*age)*size[:,None]*rng.uniform(.71,1.16,age.shape)
    end=base+d*reach[...,None]
    span=(.33+.37*reach).ravel()
    tone=np.broadcast_to(rgb('70716f'),(len(span),3))
    _fronds(batch,'air_tips',base.reshape(-1,3),end.reshape(-1,3),span,tone,
            (5,5,7)[lod],rng,constant='70716f')

    a=(base+end)*.5
    b=a+d*.42*reach[...,None]+UP*rng.uniform(.18,.79,age.shape)[...,None]
    batch.segments('air_tips',a.reshape(-1,3),b.reshape(-1,3),[.139,.023],'70716f',3,False)

def far_brush(batch, lod, a, rng):
    """Основа кожного куща задана рядком у масиві a."""
    n=len(a)
    b=a+rng.uniform([-.91,1.51,-1.06],[.91,4.96,1.27],a.shape)
    colors=rgb('625959')*rng.uniform(.71,1.38,(n,1))
    radius=rng.uniform(.029,.073,len(a))

    for k in range((2,3,3)[lod]):
        batch.segments('distant',a,b,np.c_[radius,radius*.37],colors,3,False)
        if k==2:break
        sides=2+(k==0)
        d=np.repeat(b-a,sides,axis=0)
        origin=np.repeat(a,sides,axis=0)+d*rng.uniform(.31,.96,(len(d),1))
        a=origin
        b=a+d*rng.uniform(.18,.48,(len(a),1))
        b+=rng.normal(0,[.63,.29,.57],b.shape)*(.54**k)
        colors=np.repeat(colors,sides,axis=0)
        radius=np.repeat(radius,sides,axis=0)*.48
