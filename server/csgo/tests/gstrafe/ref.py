import subprocess,collections
from scen import S
def ref(fps=100,aa=100):
    inp="".join(f"{n} {fps} {aa} 300 1 {st} 0 {per} {ph} {m} 0\n" for n,st,per,ph,m in S)
    out=subprocess.run(["./pm16"],input=inp,capture_output=True,text=True).stdout
    d=collections.OrderedDict()
    for l in out.splitlines():
        p=l.split(); d.setdefault(p[0].split('#')[0],[]).append([float(p[2]),float(p[4]),float(p[6]),float(p[8]),float(p[10])])
    return {k:[round(sum(c)/len(c),1) for c in zip(*v)] for k,v in d.items()}
if __name__=="__main__":
    print("name: end speed, hops, air%, peak, dist")
    for k,v in ref().items(): print(k,v)
