import asyncio,sys,json,base64,subprocess,math
from playwright.async_api import async_playwright
F=json.load(open('/home/claude/preview/gs/meta.json'))['frames']; S={}
for k,f in enumerate(F): S.setdefault(f[4],[]).append(k)
def side(p,fov=52): return (p[0]-158,p[1]+18,46,62,p[1]+20,44,fov)
def chase(p): return (p[0]*0.4+6,p[1]-175,98,p[0]*0.5+31,p[1]+70,40,62)
def at(fi):
    a=F[int(fi)]; b=F[min(int(fi)+1,len(F)-1)]; f=fi-int(fi); return [a[j]*(1-f)+b[j]*f for j in range(4)]
J=[]  # (frame index, camera, title, sub, tag)
for c,cam,t,u,a,b in ((0,side,'Normal CS:GO','Tapping duck does nothing',6,90),(1,side,'Gstrafe','Duck taps on the ground, 18 units up each time',6,111),(2,side,'SGS','Land crouched, stand up, tap again',6,111),(3,chase,'Gstrafe + strafing','Speed goes up instead of down',6,111)):
    J.append([(S[c][i],cam,t,u) for i in range(a,min(b,len(S[c])))])
J.insert(2,[(S[1][10]+i*0.3,side,'Gstrafe, slow motion','30% speed',) for i in range(100)])
async def main(still):
    async with async_playwright() as p:
        b=await p.chromium.launch(executable_path='/usr/bin/google-chrome',args=['--use-gl=angle','--use-angle=swiftshader','--enable-unsafe-swiftshader','--ignore-gpu-blocklist'])
        pg=await b.new_page(viewport={'width':1280,'height':720}); pg.on('pageerror',lambda e:print('err',e)); await pg.goto('http://127.0.0.1:8765/gs.html'); await pg.wait_for_function('window.__ready===true',timeout=60000)
        await pg.evaluate("Promise.all([document.fonts.load('700 50px Rajdhani'),document.fonts.load('500 20px Rajdhani')])"); print(await pg.evaluate("document.fonts.check(\"700 50px Rajdhani\")+\" \"+document.fonts.size")); await pg.wait_for_timeout(500)
        async def fr(j):
            fi,cam,t,u=j; q=at(fi); s=await pg.evaluate('a=>film(...a)',[[fi,*cam(q)],t,u,q[3],'']); return base64.b64decode(s.split(',')[1])
        if still:
            for k,(c,i) in enumerate(((0,40),(1,50),(3,40),(4,60))): open(f'/tmp/st{k}.jpg','wb').write(await fr(J[c][i]))
        else:
            for k,c in enumerate(J):
                pr=subprocess.Popen(['ffmpeg','-v','error','-y','-f','image2pipe','-framerate','30','-c:v','mjpeg','-i','-','-c:v','libx264','-crf','18','-preset','veryfast','-pix_fmt','yuv420p',f'/tmp/gs{k}.tmp.mp4'],stdin=subprocess.PIPE)
                for j in c: pr.stdin.write(await fr(j))
                pr.stdin.close(); assert pr.wait()==0; subprocess.run(['mv',f'/tmp/gs{k}.tmp.mp4',f'/tmp/gs{k}.mp4']); print(k,len(c),flush=True)
        await b.close()
asyncio.run(main(len(sys.argv)>1))
