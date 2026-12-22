# exitcheck.py <アプリのフォルダ> <回数> [切り替えの回数]: 裏の計算の最中にエンジンを終わらせる．Linux は SIGTERM，Windows は --stop-running
import sys,os,socket,json,struct,time,random,subprocess,shutil,collections,signal
WIN=os.name=='nt'; app,rounds=os.path.abspath(sys.argv[1]),int(sys.argv[2]); toggles=int(sys.argv[3]) if len(sys.argv)>3 else 0
random.seed(7); root=os.path.abspath(os.environ.get('RUNNER_TEMP','/tmp')+'/exitcheck'); host=os.path.join(app,'hajime-engine-host'+('.exe' if WIN else ''))
env=dict(os.environ); shutil.rmtree(root,ignore_errors=True); os.makedirs(root)
if WIN: env.update(APPDATA=root+'\\roaming',LOCALAPPDATA=root+'\\local'); data=root+'\\local\\haji.men\\IME'; config=root+'\\roaming\\haji.men\\IME'
else: env.update(HOME=root,XDG_RUNTIME_DIR=root+'/run',XDG_CONFIG_HOME=root+'/config',XDG_DATA_HOME=root+'/data',LD_LIBRARY_PATH=app); data=root+'/data/haji.men/IME'; config=root+'/config/haji.men/IME'
if WIN:
    sid=subprocess.run(['whoami','/user','/fo','csv','/nh'],capture_output=True,text=True).stdout.strip().split(',')[-1].strip('"')
    import ctypes; s=ctypes.c_ulong(); ctypes.windll.kernel32.ProcessIdToSessionId(os.getpid(),ctypes.byref(s)); PIPE=rf'\\.\pipe\hajime.{sid}.{s.value}.engine'
class Link:
    def __init__(self,p):
        end=time.time()+180; self.n=0
        while True:
            try:
                if WIN: self.f=open(PIPE,'r+b',buffering=0)
                else: self.s=socket.socket(socket.AF_UNIX); self.s.settimeout(120); self.s.connect(root+'/run/haji.men/engine.sock')
                break
            except OSError:
                if time.time()>end or p.poll() is not None: raise SystemExit(f'つながらない {p.poll()}')
                time.sleep(.05)
        self.ask({'type':'hello','protocolVersion':4}); self.sid=self.ask({'type':'openSession'})['session']
    def rx(self,k):
        b=b''
        while len(b)<k:
            c=self.f.read(k-len(b)) if WIN else self.s.recv(k-len(b))
            if not c: raise OSError('閉じた')
            b+=c
        return b
    def ask(self,body):
        self.n+=1; m=json.dumps({'id':self.n,'body':body}).encode(); m=struct.pack('<I',len(m))+m; self.f.write(m) if WIN else self.s.sendall(m)
        while True:
            r=json.loads(self.rx(struct.unpack('<I',self.rx(4))[0]))
            if r['id']==self.n: return r['body']
    ctx={'applicationId':'org.example.editor','isSecure':False}
    def key(self,k): return self.ask({'type':'key','session':self.sid,'input':{'key':k,'modifiers':{'shift':False,'control':False,'alt':False},'isKeypad':False},'context':self.ctx})
    def type(self,t):
        for c in t: self.key({'kind':'character','text':c})
    def wake(self,seconds):
        end=time.time()+seconds
        while time.time()<end:
            self.ask({'type':'wake','session':self.sid,'context':self.ctx}); time.sleep(.02)
    def close(self): (self.f if WIN else self.s).close()
def start():
    if not WIN: shutil.rmtree(root+'/run',ignore_errors=True); os.makedirs(root+'/run',mode=0o700)
    p=subprocess.Popen([host],env=env,stdout=subprocess.DEVNULL,stderr=open(root+'/err','w')); return p,Link(p)
def stop(p):
    if WIN: return subprocess.run([host,'--stop-running'],env=env).returncode
    p.send_signal(signal.SIGTERM); return None
def threads(p):
    if WIN: return int(subprocess.run(['powershell','-NoProfile','-Command',f'(Get-Process -Id {p.pid}).Threads.Count'],capture_output=True,text=True).stdout)
    return len(os.listdir(f'/proc/{p.pid}/task'))
S=['asitahaamegafurusoudesu','kaisyanitukaretekaerimasita','watasihanihongowobenkyousiteimasu']
tally=collections.Counter(); times=[]
for i in range(rounds):
    shutil.rmtree(data+'/memory',ignore_errors=True)
    if os.path.exists(data+'/usage.json'): os.remove(data+'/usage.json')
    p,l=start(); l.type('kyouhaiitenkidesu'); l.key({'kind':'space'}); l.key({'kind':'enter'}); l.type(random.choice(S)); l.wake(random.random()*1.5)
    t=time.time(); answer=stop(p)
    try: code=p.wait(20)
    except subprocess.TimeoutExpired: code='20秒で終わらない'; p.kill(); p.wait()
    times.append(time.time()-t); l.close()
    learned=any(f=='memory0.loudstxt3' and os.path.getsize(os.path.join(d,f))>100 for d,_,fs in os.walk(data) for f in fs)
    tally[f'終わりの値 {code} 頼んだ答え {answer}']+=1; tally[f'学習が残った {learned}']+=1; tally[f'書きかけの印 {any(".pause" in fs for _,_,fs in os.walk(data))}']+=1
if rounds:
    times.sort(); print(json.dumps(tally,ensure_ascii=False),f'終わるまで 中央値 {times[len(times)//2]:.2f} 最大 {times[-1]:.2f} 秒',flush=True)
if toggles:
    def setting(v):
        os.makedirs(config,exist_ok=True); path=config+'/settings.json'; old=json.load(open(path,encoding='utf-8')) if os.path.exists(path) else {}
        old['jinenModel']=v; open(path+'.new','w',encoding='utf-8').write(json.dumps(old,ensure_ascii=False)); os.replace(path+'.new',path)
    setting('small'); p,l=start(); rows=[]; slowest=0
    for i in range(toggles):
        for v in ('small','off'):
            setting(v); l.wake(2.6); t=time.time(); l.type(random.choice(S)); slowest=max(slowest,time.time()-t); l.wake(2.5); rows.append((v,threads(p))); l.key({'kind':'enter'})
    print('Jinen の切り替えとスレッドの数',rows,f'打ち終えるまで最大 {slowest:.1f} 秒 終わりの値 {p.poll()}',flush=True); stop(p); print('終わり',p.wait(20)); l.close()
