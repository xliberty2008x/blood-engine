"""Згин та поперечник стрічок. Функція приймає числові масиви.
Стовпці track містять положення опори, нормаль, вихідну опору, зсув,
вологість і стиск (3 + 3 + 3 + 3 + 1 + 1). Розкладку задає споживач.
"""
import numpy as np

def unit(a):
    scale=np.sqrt(np.einsum('...i,...i->...',a,a))
    result=a/np.maximum(1.e-10,scale)[...,None]
    result[scale<1.e-9]=[0.,1.,0.]
    return result

def dot(a,b):
    return np.einsum('...i,...i->...',a,b)

def smooth(x, low=0., high=1.):
    s = np.clip((x-low)/(high-low), 0., 1.)
    return s*s*(3.-2.*s)

def edge_ribbons(rest,track,step,width,pigment,twist,extent,faces):
    n=len(twist)
    def curve(values):return values.reshape(n,-1,3)
    support=curve(track[:,:3])
    normal=unit(curve(track[:,3:6]))
    delta=curve(rest-track[:,6:9])
    lag=curve(track[:,9:12])
    wet=track[:,12].reshape(n,-1)
    press=track[:,13].reshape(n,-1)
    reach=smooth(step,0.,.87)[None,:]
    height=dot(delta,normal)
    height2=np.clip(.62*height,-.44,.38)+reach*.125
    height2*=extent[:,None]*(1.-.57*press)*(1.-.31*wet)
    height2[:,0]=np.minimum(-.019,height2[:,0])
    # Пригинаємо мокрі локони. Сталі нормалі походять зі шкіри,
    # бічна вісь отримує локальний крутильний рух.
    p=support+delta+normal*(height2-height)[:,:,None]
    p+=lag*(.44*reach**1.6)[:,:,None]
    p[:,:,1]-=wet*.063*reach
    tangent=unit(np.gradient(p,axis=1))
    side=unit(np.cross(normal,tangent))
    other=unit(np.cross(tangent,side))
    angle=twist[:,None,None]+.225*np.sin(5.*step)[None,:,None]
    span=(np.cos(angle)*side+np.sin(angle)*other)*width[:,:,None]
    base=unit(.82*normal+.18*other)
    left=unit(base-.13*side)
    right=unit(base+.13*side)
    melanin=(.886+.119*reach-.085*wet-.032*press)
    col=pigment*melanin[:,:,None]
    def ribbons(a,b):
        return np.stack([a,b],axis=2).reshape(n,-1,3)[:,:-1]
    return ribbons(p-span,p+span),ribbons(left,right),faces,ribbons(col*.995,col)
