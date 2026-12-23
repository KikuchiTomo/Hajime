# 測定用(main に入れない): enter.py <版=エンジンの場所>... : エンジンに直接キーを送り，Enter とその次のキー(Tab)の返事までの時間を，版を交互に替えて測る
import sys,os,json,struct,time,subprocess,shutil,statistics as st,glob
sys.stdout.reconfigure(encoding='utf-8')
RUNS=int(os.environ.get('RUNS','5')); W=os.environ['RUNNER_TEMP']+'\\enter'; os.makedirs(W,exist_ok=True)
S={'短い':"""kyouhaiitenkidesune
asitahayasumimasu
otukaresamadesita
kaigihasanjikaradesu
denwawokudasai
imaekinitukimasita
hirugohanwotabeta
ashitanoyoteiwookutte
sukosiokuremasu
sonohongaomosiroi""",
'20字':"""kinouhatomodatitoeigawomitekaranihonnryouriwotabemasita
asitanokaiginosiryouwogogonomadeniokuttekudasai
eranndasyouhinnhasyuumatumadenitodokutoiwaremasita
amegahuttekitanodeisoideieniikaerukotonisimasita
atarasiitukuewokattanodeheyanomoyougaewositai
densyagaokuretaseidejugyouninimaniawanakatta
raisyuunosyuttyouwoosakakaranagoyanihennkousimasita
kodomotatigakouendegennkinihasirimawatteiru
kensakunokekkawomitekaradokonisuruka
kaigisitunoyoyakuwotottekudasaimasennka""".replace('dokonisuruka','dokonisurukakimemasu'),
'英語まじり':"""kyouhagoogledekensakusimasu
filewomaildeokurimasu
windowsnosetteiwokaeru
meetinghasanjikarahajimaru
androidnoappwotukatteiru
githubnipushsitekudasai
emailwokakuninnsimasita
serverwosaikidousuru
linuxdeugokukatesutosuru
zoomnolinkwookurimasu"""}
S={k:v.split() for k,v in S.items()}
sid=subprocess.run(['whoami','/user','/fo','csv','/nh'],capture_output=True,text=True).stdout.strip().split('"')[3]
import ctypes; n=ctypes.c_ulong(); ctypes.windll.kernel32.ProcessIdToSessionId(os.getpid(),ctypes.byref(n)); pipe=rf'\\.\pipe\hajime.{sid}.{n.value}.engine'
class PMC(ctypes.Structure): _fields_=[('cb',ctypes.c_ulong),('pf',ctypes.c_ulong)]+[(f'x{i}',ctypes.c_size_t) for i in range(9)]
def memory(p):  # (Private Bytes, Working Set) MB
    m=PMC(); m.cb=ctypes.sizeof(m); f=ctypes.windll.psapi.GetProcessMemoryInfo; f.argtypes=[ctypes.c_void_p,ctypes.c_void_p,ctypes.c_ulong]; f(int(p._handle),ctypes.byref(m),m.cb); return round(m.x8/1048576,1),round(m.x1/1048576,1)
class Engine:
    def __init__(s,exe,data):
        e=dict(os.environ,APPDATA=data+'\\r',LOCALAPPDATA=data+'\\l',HAJIME_ENTER_TRACE=data+'\\trace.txt'); [os.makedirs(e[k],exist_ok=True) for k in('APPDATA','LOCALAPPDATA')]
        begin=time.perf_counter(); s.p=subprocess.Popen([exe],env=e,cwd=os.path.dirname(exe),stdout=subprocess.DEVNULL,stderr=open(data+'\\err.txt','ab'),creationflags=0x04000000); end=time.time()+90
        while True:
            try: s.f=open(pipe,'r+b',buffering=0); break
            except OSError as x:
                if time.time()>end or s.p.poll() is not None: raise SystemExit(f'つながらない {exe} {x} {s.p.poll()} '+open(data+'\\err.txt',encoding='utf-8',errors='replace').read()[-500:])
                time.sleep(.1)
        s.n=0; r=s.ask({'type':'hello','protocolVersion':4}); s.sid=s.ask({'type':'openSession'})['session']; s.before=''; s.start=time.perf_counter()-begin
    def rx(s,k):
        b=b''
        while len(b)<k:
            c=s.f.read(k-len(b))
            if not c: raise SystemExit('切れた')
            b+=c
        return b
    def ask(s,body):
        s.n+=1; m=json.dumps({'id':s.n,'body':body}).encode(); s.f.write(struct.pack('<I',len(m))+m)
        while True:
            r=json.loads(s.rx(struct.unpack('<I',s.rx(4))[0]))
            if r['id']==s.n: break
        b=r['body']; s.wake=(b.get('state') or {}).get('wakeAfterMilliseconds'); s.at=time.perf_counter()
        for o in b.get('operations') or []:
            if o.get('type')=='setComposition': s.shown=''.join(g.get('text','') for g in o.get('segments') or [])
            if o.get('type')=='commit': s.before=(s.before+o.get('text',''))[-100:]; s.text+=o.get('text','')
        return b
    text=''; shown=''
    def ctx(s): return {'applicationId':'notepad.exe','isSecure':False,'precedingText':s.before,'caret':{'x':200,'y':200,'width':1,'height':20}}
    def until(s,t):  # t まで待つ．そのあいだ，頼まれた間隔で wake を送る
        while True:
            now=time.perf_counter(); w=s.at+max(s.wake,10)/1000 if s.wake is not None else None
            if w is not None and w<t:
                if w>now: time.sleep(w-now)
                s.ask({'type':'wake','session':s.sid,'context':s.ctx()}); continue
            if t>now: time.sleep(t-now)
            return
    def key(s,k,t):  # 打つ時刻 t → (打った時刻からの返事, 送ってからの返事)
        s.until(t); a=time.perf_counter(); s.ask({'type':'key','session':s.sid,'input':{'key':k,'modifiers':{'shift':False,'control':False,'alt':False},'isKeypad':False},'context':s.ctx()}); z=time.perf_counter(); return (z-t)*1000,(z-a)*1000
    def close(s):
        try: s.f.close()
        except OSError: pass
        s.p.kill(); s.p.wait(); time.sleep(.5)
V=dict(a.split('=',1) for a in sys.argv[1:]); out=open(W+'\\enter.jsonl','w',encoding='utf-8')
print('CPU',os.environ.get('PROCESSOR_IDENTIFIER'),os.cpu_count(),flush=True)
for v,exe in V.items():  # 初めの起動で辞書などのハッシュの確認を済ませ，その状態を毎回の始めに使う
    e=Engine(exe,W+'\\t-'+v); time.sleep(50); e.key({'kind':'character','text':'a'},time.perf_counter()); e.key({'kind':'escape'},time.perf_counter()+.1); time.sleep(3); e.close()
modes=[('30ms',.075,.03),('75ms',.075,.075),('200ms',.075,.2),('500ms',.075,.5),('1500ms',.075,1.5)]  # 名前, 字の間隔, 最後の字から Enter まで
if os.environ.get('FIRST') in '23' and os.environ.get('FIRST'):
    # 合議のモデルの読み込みが間に合う前・途中・あとの Space と Enter で，見せる文と確定する文が版で変わらないか．1 文ごとに起動し直す
    X=['watasinoyakujanaiyo','itousannharaigetukarakaihatutiimuniidousimasu','kikaiwomitehanasu','atuihiniatuiotyawonomu','kareniawasetekotaewokaeru','kyouhaiitenkidesune']
    P=[(x,k,g) for x in X for k in ('space','enter') for g in (.075,.17,.25,.4,.8)]; bad=0
    if os.environ['FIRST']=='3': P=[]  # 続けて打つ方だけ．同じ版を 2 つ渡し，版の中の揺れと比べる
    for n,(x,k,g) in enumerate(P):
        z={}
        for v in (list(V) if n%2==0 else list(V)[::-1]):
            d=f'{W}\\s-{v}'; shutil.rmtree(d,ignore_errors=True); shutil.copytree(W+'\\t-'+v,d); e=Engine(V[v],d); time.sleep(10); e.shown=e.text=''; t=time.perf_counter()+.05
            for ch in x: e.key({'kind':'character','text':ch},t); t+=.075
            before=e.shown; a=e.key({'kind':k},t+g-.075); z[v]=[before,e.shown,None]
            if k=='space': z[v][1]=e.shown; e.key({'kind':'enter'},time.perf_counter()+.3)
            z[v][2]=e.text; out.write(json.dumps({'v':v,'x':x,'key':k,'gap':g,'ms':a[1],'shown':z[v]},ensure_ascii=False)+'\n'); out.flush(); e.close()
        same=len({json.dumps(y[1:],ensure_ascii=False) for y in z.values()})==1; bad+=not same; print('同じ' if same else '違う',x,k,g,json.dumps(z,ensure_ascii=False),flush=True)
    full={}
    for v in V:
        d=f'{W}\\f-{v}'; shutil.copytree(W+'\\t-'+v,d); e=Engine(V[v],d); time.sleep(20); full[v]=[]
        for i,x in enumerate([x for L in S.values() for x in L]*5):
            m,gap,rest=modes[(i+i//30)%len(modes)]; e.text=''; t=time.perf_counter()+.05
            for ch in x: e.key({'kind':'character','text':ch},t); t+=gap
            if i%2: e.key({'kind':'space'},t+rest-gap); e.key({'kind':'enter'},time.perf_counter()+.2)
            else: e.key({'kind':'enter'},t+rest-gap)
            full[v].append(e.text); out.write(json.dumps({'v':v,'n':i,'text':e.text},ensure_ascii=False)+'\n'); out.flush(); e.until(time.perf_counter()+.5)
        e.close()
    F=list(full.values()); line=f'1 文目 {len(P)} 通りのうち違う {bad}．続けて打った {len(F[0])} 文のうち違う {sum(len({f[i] for f in F})>1 for i in range(len(F[0])))}: '+' / '.join(str([f[i] for f in F]) for i in range(len(F[0])) if len({f[i] for f in F})>1)
    print(line); open(W+'\\summary.txt','w',encoding='utf-8').write(line+'\n'); sys.exit()
for r in range(RUNS):
    names=list(V); names=names[r%len(names):]+names[:r%len(names)]
    for v in names:
        d=f'{W}\\d-{v}-{r}'; shutil.copytree(W+'\\t-'+v,d); e=Engine(V[v],d); time.sleep(20); idle=memory(e.p)
        items=[(k,i,x) for k,L in S.items() for i,x in enumerate(L)]
        if os.environ.get('FIRST')=='1':
            firsts=[('短い',0),('短い',1),('短い',8),('20字',2),('英語まじり',8)]; a=firsts[(r//2)%5]; items=[x for x in items if x[:2]==a]+[x for x in items if x[:2]==('短い',3)]+[x for x in items if x[:2]==('短い',0) and a!=('短い',0)]
        waits=os.environ.get('FIRST')=='1' and r<4
        if waits: items.append(('短い',0,S['短い'][0]))
        for order,(kind,i,x) in enumerate(items):
            rested=waits and order==len(items)-1
            if rested: e.until(time.perf_counter()+135)  # 合議の相手のモデルを手放す時間(120 秒)より長く待つ
            if True:
                m,gap,rest=modes[r%2 if os.environ.get('FIRST')=='1' else (i+r)%len(modes)]; e.text=''; t=time.perf_counter()+.05; c=[]
                for ch in x: c.append(e.key({'kind':'character','text':ch},t)); t+=gap
                t+=rest-gap
                en=e.key({'kind':'enter'},t); got=e.text; tb=e.key({'kind':'tab'},max(t+.03,time.perf_counter()))
                out.write(json.dumps({'v':v,'r':r,'kind':kind,'i':i,'order':order,'rested':rested,'start':e.start,'idle':idle,'mem':memory(e.p),'mode':m,'enter':en,'next':tb,'chars':max(a for a,_ in c),'charsent':max(b for _,b in c),'text':got,'unix':time.time()},ensure_ascii=False)+'\n'); out.flush()
                e.until(time.perf_counter()+.7)
        e.close(); print('済',v,r,flush=True)
out.close(); rows=[json.loads(l) for l in open(W+'\\enter.jsonl',encoding='utf-8')]
q=lambda a,p: sorted(a)[min(len(a)-1,int(len(a)*p))]
with open(W+'\\summary.txt','w',encoding='utf-8') as f:
    for k in list(S)+['全部']:
        for m,_,_ in modes:
            for v in V:
                a=[x for x in rows if x['v']==v and x['mode']==m and k in(x['kind'],'全部')]
                if not a: continue
                w=[x['enter'][0] for x in a]; s=[x['enter'][1] for x in a]; t=[x['next'][1] for x in a]; ch=[x['charsent'] for x in a]
                l=f"{k}\t{m}\t{v}\tn={len(a)}\tEnter(送ってから) {st.median(s):.1f}/{q(s,.95):.1f}/{max(s):.1f}\t(打った時刻から) {st.median(w):.1f}/{q(w,.95):.1f}/{max(w):.1f}\t50ms超 {sum(y>50 for y in s)}\t次のキー {st.median(t):.1f}/{max(t):.1f}\t文字の最大 {st.median(ch):.1f}/{max(ch):.1f}\t空の確定 {sum(not x['text'] for x in a)}"
                print(l); f.write(l+'\n')
