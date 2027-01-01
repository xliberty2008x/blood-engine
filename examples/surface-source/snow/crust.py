"""Початковий рельєф і колір сипкого покриття до прикладення навантаження."""
import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates

def unit(x):
    return x/np.maximum(1e-15,np.linalg.norm(x,axis=-1,keepdims=True))

def print_delta(vx, vz, angle, sx, sz, depth):
    """Зміна висоти. Координати відносно центру відбитка, у метрах."""
    def ease(t):
        t=t.clip(0.,1.)
        return t*t*(3.-2.*t)
    c,s=np.cos(angle),np.sin(angle)
    u,v=(vx*c+vz*s)/sx,(vz*c-vx*s)/sz
    rad=np.sqrt(u*u+(v*v)*(.8+.2*v*v))
    thick=np.exp(-np.square((rad-1.13)/.24))
    return depth*(.24*thick*(1.+.3*u)-ease((1.15-rad)*2.4))

def windcrust(x, z, shape, x0, z0, rng):
    """Похідні для нормалей і зміна відтінку. Поле розміщене в метрах."""
    dx=.021
    coords=[(z-z0)/dx,(x-x0)/dx]
    def band(width):
        n=rng.standard_normal(shape,dtype=np.float32)
        f=gaussian_filter(n,(width/dx,width/dx*1.34))
        return f/f.std()
    short=band(.027)
    medium=band(.091)
    long=band(.226)

    micro=short*.0021+medium*.0034+long*.0044
    dz,du=np.gradient(micro,dx)
    age=.016*short+.022*medium+.018*long
    def sample(v):
        return map_coordinates(v,coords,order=1,mode='constant',prefilter=False)
    return sample(du),sample(dz),sample(age)

def shade(normals, h, mean, disturbed, crust, gradient, rng):
    """Карта порушення покриття та нормалі надходять від споживача."""
    dx,dz,age=gradient
    fresh=1.-.84*disturbed
    normals=unit(normals-np.stack([dx,np.zeros_like(dx),dz],1)*fresh[:,None])
    albedo=(h*(2.4+disturbed*8.6)+(h-mean)*7.4+crust*1.31+
            rng.standard_normal(len(h))*(.007+.038*disturbed))
    albedo+=age*fresh
    c=np.array([.957,.978,.991])+albedo[:,None]*np.array([1.01,.98,.93])
    return normals,c

def fragments(batch, lod, x, z, snow_y, rng):
    """Координати осередків задає споживач. Функція snow_y повертає рівень опори."""
    n=len(x)
    r=rng.uniform(.003,.023,n)
    y=snow_y(x,z)-r*.25
    centers=np.stack((x,y,z),axis=1)
    radii=r[:,None]*rng.uniform([.6,.4,.9],[1.22,.94,1.51],(n,3))
    albedo=np.array([.93,.957,.98])*rng.uniform(.89,1.05,(n,1))
    batch.balls('powder',centers,radii,albedo,(3,4,5)[lod],2)
