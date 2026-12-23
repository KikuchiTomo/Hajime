# 測定用(main に入れない): ws.py <版=エンジンの場所>... : 場面ごとに，載っているページをファイル別に数える(QueryWorkingSetEx)
import ctypes as C,ctypes.wintypes as WT,sys,os,json,time,shutil,collections
src=open(os.path.join(os.path.dirname(os.path.abspath(__file__)),'enter.py'),encoding='utf-8').read().split("V=dict(a.split")[0]; exec(src)
k=C.WinDLL('kernel32',use_last_error=True); ps=C.WinDLL('psapi',use_last_error=True)
class MBI(C.Structure): _fields_=[('Base',C.c_void_p),('Alloc',C.c_void_p),('AP',WT.DWORD),('Part',WT.WORD),('Size',C.c_size_t),('State',WT.DWORD),('Protect',WT.DWORD),('Type',WT.DWORD)]
class WSX(C.Structure): _fields_=[('VA',C.c_void_p),('Flags',C.c_size_t)]
k.VirtualQueryEx.argtypes=[WT.HANDLE,C.c_void_p,C.POINTER(MBI),C.c_size_t]; k.VirtualQueryEx.restype=C.c_size_t
k.OpenProcess.argtypes=[WT.DWORD,WT.BOOL,WT.DWORD]; k.OpenProcess.restype=WT.HANDLE; ps.QueryWorkingSetEx.argtypes=[WT.HANDLE,C.c_void_p,WT.DWORD]; ps.GetMappedFileNameW.argtypes=[WT.HANDLE,C.c_void_p,WT.LPWSTR,WT.DWORD]; ps.EmptyWorkingSet.argtypes=[WT.HANDLE]
BIG=collections.Counter(); CPUS=set()
def pages(pid):
    BIG.clear(); CPUS.clear()
    h=k.OpenProcess(0x0400|0x0010,False,pid); a=0; m=MBI(); by=collections.Counter(); size=collections.Counter()
    while k.VirtualQueryEx(h,C.c_void_p(a),C.byref(m),C.sizeof(m)):
        base=m.Base or 0; n=m.Size//4096
        if m.State==0x1000 and not m.Protect&0x101:
            if m.Type==0x20000: name='専用のメモリ'
            else:
                b=C.create_unicode_buffer(600); ps.GetMappedFileNameW(h,C.c_void_p(base),b,600); name=os.path.basename(b.value) or 'ファイルでない共有'
            got=0
            for s in range(0,n,65536):
                q=min(65536,n-s); arr=(WSX*q)()
                for i in range(q): arr[i].VA=base+(s+i)*4096
                ps.QueryWorkingSetEx(h,arr,C.sizeof(arr)); got+=sum(x.Flags&1 for x in arr)
            by[name]+=got; size[name]+=n
            if m.Type==0x20000: BIG[m.Alloc]+=got
            elif 'ggml-cpu' in name: CPUS.add(name)
        a=base+m.Size
        if a>=1<<47: break
    k.CloseHandle(h); return by,size
class PE(C.Structure): _fields_=[('Size',WT.DWORD),('Usage',WT.DWORD),('Id',WT.DWORD),('Heap',C.c_size_t),('Module',WT.DWORD),('Threads',WT.DWORD),('Parent',WT.DWORD),('Pri',C.c_long),('Flags',WT.DWORD),('Exe',WT.WCHAR*260)]
k.CreateToolhelp32Snapshot.restype=WT.HANDLE; k.Process32FirstW.argtypes=k.Process32NextW.argtypes=[WT.HANDLE,C.POINTER(PE)]; k.CloseHandle.argtypes=[WT.HANDLE]
def children(pid):  # エンジンが起動した候補ウィンドウ
    h=k.CreateToolhelp32Snapshot(2,0); e=PE(); e.Size=C.sizeof(e); r=[]; ok=k.Process32FirstW(h,C.byref(e))
    while ok:
        if e.Exe.startswith('hajime-cand'): r.append((e.Id,e.Exe))
        ok=k.Process32NextW(h,C.byref(e))
    k.CloseHandle(h); return r
V=dict(a.split('=',1) for a in sys.argv[1:]); print('CPU',os.environ.get('PROCESSOR_IDENTIFIER'),subprocess.run(['powershell','-c','(Get-CimInstance Win32_Processor).Name'],capture_output=True,text=True).stdout.strip(),flush=True)

os.makedirs(os.environ['RUNNER_TEMP']+'\\enter',exist_ok=True); out=open(os.environ['RUNNER_TEMP']+'\\enter\\ws.jsonl','w',encoding='utf-8')
A='kinou kyou asita senngetu raisyuu kesa sakuya kotosi'.split(); B='tomodatito eigakannde kaisyade gakkoude kazokuto tosyokannde kouennde ekimaede hitoride ryokousakide'.split(); D='bennkyousimasita hirugohannwotabemasita atarasiihonnwoyomimasita kaigiwosimasu syasinnwotorimasita sigotowotetudaimasu ronnbunnwokakimasu onngakuwokikimasita ryouriwotukurimasu kennkyuunituitehanasimasita'.split()
extra=[f"{A[i%8]}ha{B[(i*3)%10]}{D[(i*7+i//10)%10]}" for i in range(200)]
def snap(e,v,name):
    whole=snap1(e.p.pid,memory(e.p),v,name+' エンジン'); found=children(e.p.pid)
    for pid,exe in found:
        class P: _handle=k.OpenProcess(0x1000|0x0010,False,pid)
        whole+=snap1(pid,memory(P),v,name+' '+exe); k.CloseHandle(P._handle)
    print(v,name,'合計',round(whole,1),'MB' if found else 'MB 候補ウィンドウは動いていない',flush=True)
def snap1(pid,used,v,name):
    by,size=pages(pid); t=sum(by.values())/256; mb=lambda x:round(x/256,1)
    pr,ws=used; row={'v':v,'name':name,'total':round(t,1),'private_bytes':pr,'ws':ws,'cpu':sorted(CPUS),'big_private':[round(x/256,1) for _,x in BIG.most_common(12)],'files':{a:[mb(b),mb(size[a])] for a,b in by.most_common(40) if b>=128}}
    out.write(json.dumps(row,ensure_ascii=False)+'\n'); out.flush(); print(v,name,row['total'],'MB コミット',pr,' '.join(f"{a}:{b[0]:.0f}/{b[1]:.0f}" for a,b in list(row['files'].items())[:24]),'| 部品',*row['cpu'],'| 専用の大きい順',*row['big_private'],flush=True); return t
TMP=os.environ['RUNNER_TEMP']+'\\enter'
for v,exe in V.items():
    e=Engine(exe,TMP+'\\t-'+v); time.sleep(50); e.close(); [subprocess.run(['taskkill','/F','/PID',str(i)],capture_output=True) for i,_ in children(0)]
    e=Engine(exe,TMP+'\\t-'+v); time.sleep(30); snap(e,v,'起動の直後')
    for n,x in enumerate(extra,1):
        t=time.perf_counter()+.05
        for ch in x: e.key({'kind':'character','text':ch},t); t+=.07
        e.until(time.perf_counter()+1.0)
        if n%2: e.key({'kind':'space'},time.perf_counter()); e.until(time.perf_counter()+.4)
        if n==int(os.environ.get('COUNT','200')): snap(e,v,f'{n}文目の候補を出したまま') if n%2 else (e.key({'kind':'space'},time.perf_counter()),e.until(time.perf_counter()+.6),snap(e,v,f'{n}文目の候補を出したまま'))
        e.key({'kind':'enter'},time.perf_counter()); e.until(time.perf_counter()+.2)
        if n in(1,5,20,60,int(os.environ.get('COUNT','200'))): snap(e,v,f'{n}文')
        if n==int(os.environ.get('COUNT','200')): break
    end=time.perf_counter()+200; last=0
    while time.perf_counter()<end:
        e.until(time.perf_counter()+5); last+=5
        if e.p.poll() is not None: print(v,'終わった',last,'秒後 終了コード',hex(e.p.returncode&0xffffffff),open(TMP+'\\t-'+v+'\\err.txt',encoding='utf-8',errors='replace').read()[-1500:],flush=True); break
    else: print(v,'200 秒後も動いている',flush=True); snap(e,v,'200 秒置いたあと')
    e.close(); [subprocess.run(['taskkill','/F','/PID',str(i)],capture_output=True) for i,_ in children(0)]
