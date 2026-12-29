import struct, numpy as np
N=['ent','planes','tex','verts','vis','nodes','texinfo','faces','light','clip','leaves','marks','edges','sedges','models']
class B:
  def __init__(s,p):
    d=open(p,'rb').read(); v=struct.unpack('<31i',d[:124]); s.ver=v[0]
    s.L={N[i]:d[v[1+2*i]:v[1+2*i]+v[2+2*i]] for i in range(15)}
    s.planes=np.frombuffer(s.L['planes'],dtype=[('n','<f4',3),('d','<f4'),('t','<i4')]).copy()
    s.verts=np.frombuffer(s.L['verts'],'<f4').reshape(-1,3).copy()
    s.texinfo=np.frombuffer(s.L['texinfo'],dtype=[('s','<f4',4),('t','<f4',4),('m','<i4'),('f','<i4')]).copy()
    s.faces=np.frombuffer(s.L['faces'],dtype=[('p','<u2'),('side','<u2'),('fe','<i4'),('ne','<u2'),('ti','<u2'),('st','u1',4),('lo','<i4')]).copy()
    s.edges=np.frombuffer(s.L['edges'],'<u2').reshape(-1,2).copy()
    s.sedges=np.frombuffer(s.L['sedges'],'<i4').copy()
    s.models=np.frombuffer(s.L['models'],dtype=[('mn','<f4',3),('mx','<f4',3),('o','<f4',3),('h','<i4',4),('vl','<i4'),('ff','<i4'),('nf','<i4')]).copy()
    s.nodes=np.frombuffer(s.L['nodes'],dtype=[('p','<i4'),('c','<i2',2),('mn','<i2',3),('mx','<i2',3),('ff','<u2'),('nf','<u2')]).copy()
    s.leaves=np.frombuffer(s.L['leaves'],dtype=[('c','<i4'),('v','<i4'),('mn','<i2',3),('mx','<i2',3),('fm','<u2'),('nm','<u2'),('a','u1',4)]).copy()
    s.marks=np.frombuffer(s.L['marks'],'<u2').copy()
    t=s.L['tex']; n=struct.unpack('<i',t[:4])[0]; off=struct.unpack('<%di'%n,t[4:4+4*n]); s.tex=[]
    for i,o in enumerate(off):
      if o<0: s.tex.append(('',0,0,b'')); continue
      nm,w,h,a,b,c,e=struct.unpack('<16s6I',t[o:o+40]); nm=nm.split(b'\0')[0].decode('latin1')
      size=40+(w*h*85//64+2+768+2 if a else 0)
      s.tex.append((nm,w,h,t[o:o+size]))
  def poly(s,f):
    f=s.faces[f]; r=[]
    for k in range(f['ne']):
      e=s.sedges[f['fe']+k]; r.append(s.verts[s.edges[e][0] if e>=0 else s.edges[-e][1]])
    return np.array(r)
  def tn(s,f): return s.tex[s.texinfo[s.faces[f]['ti']]['m']][0]
