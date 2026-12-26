S=[("perfect",0,0,0,2),("sgs",0,0,0,1)]
S+=[(f"perfect_strafe#{p}",1,0,p,2) for p in range(0,40,4)]+[(f"sgs_strafe#{p}",1,0,p,1) for p in range(0,40,4)]
for st in (0,1):
    for per in (27,33,41):
        for ph in range(0,40,4): S.append((f"scroll{per}{'_strafe' if st else ''}#{ph}",st,per,ph,0))
S+=[("hold200",0,200,0,3),("hold300",0,300,0,3),("nothing",0,1,-5,3)]
