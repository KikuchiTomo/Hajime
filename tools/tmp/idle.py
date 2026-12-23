# 測定用(main に入れない): idle.py <版=エンジンの場所>... : 打って置くのをくり返し，エンジンが終わったら，終了コード・時刻・標準エラー・空きメモリーを書く
import sys,os,ctypes as C,time,json,subprocess
src=open(os.path.join(os.path.dirname(os.path.abspath(__file__)),'enter.py'),encoding='utf-8').read().split("V=dict(a.split")[0]; exec(src)
s_=open(os.path.join(os.path.dirname(os.path.abspath(__file__)),'ws.py'),encoding='utf-8').read(); i=s_.index("A='kinou"); exec(s_[i:s_.index('\n',s_.index('extra=['))])
class MS(C.Structure): _fields_=[('n',C.c_ulong),('load',C.c_ulong)]+[(x,C.c_ulonglong) for x in('tp','ap','tc','ac','tv','av','e')]
def free():
    m=MS(); m.n=C.sizeof(m); C.windll.kernel32.GlobalMemoryStatusEx(C.byref(m)); return f'空き {m.ap>>20} MB，コミットの残り {m.ac>>20}/{m.tc>>20} MB'
V=dict(a.split('=',1) for a in sys.argv[1:]); TMP=os.environ['RUNNER_TEMP']+'\\enter'; os.makedirs(TMP,exist_ok=True)
def crash(pid):  # 記録が取れることを確かめる: 番地 0 をスレッドとして動かす
    k=C.WinDLL('kernel32',use_last_error=True); k.OpenProcess.restype=C.c_void_p; k.OpenProcess.argtypes=[C.c_ulong,C.c_int,C.c_ulong]; k.CreateRemoteThread.argtypes=[C.c_void_p,C.c_void_p,C.c_size_t,C.c_void_p,C.c_void_p,C.c_ulong,C.c_void_p]; k.CreateRemoteThread.restype=C.c_void_p
    h=k.OpenProcess(0x1fffff,0,pid); print('わざと落とす',bool(k.CreateRemoteThread(h,None,0,None,None,0,None)),flush=True)
if os.environ.get('CRASH')=='1':
    v,exe=next(iter(V.items())); e=Engine(exe,TMP+'\\i-crash'); time.sleep(5); crash(e.p.pid); time.sleep(20); print('わざと落とした終了コード',e.p.poll() is not None and hex(e.p.returncode&0xffffffff),'ダンプ',os.listdir(TMP+'\\dumps'),flush=True); sys.exit()
count=int(os.environ.get('COUNT','200')); rounds=int(os.environ.get('RUNS','3')); wait=int(os.environ.get('WAIT') or 170); t0=time.time(); log=lambda *a: print(time.strftime('%H:%M:%S'),*a,flush=True)
for r in range(rounds):
    for v,exe in V.items():
        d=TMP+'\\i-'+v; e=Engine(exe,d); time.sleep(30 if r else 60); log(v,r,'pid',e.p.pid,'打ち始め',free()); stage='打鍵'
        try:
            for n,x in enumerate(extra[:count],1):
                t=time.perf_counter()+.05
                for ch in x: e.key({'kind':'character','text':ch},t); t+=.07
                e.until(time.perf_counter()+1.0)
                if n%2: e.key({'kind':'space'},time.perf_counter()); e.until(time.perf_counter()+.4)
                e.key({'kind':'enter'},time.perf_counter()); e.until(time.perf_counter()+.2)
            stage='置いている'; begin=time.perf_counter(); lines=[]
            log(v,r,'置き始め',free(),'次の wake',e.wake)
            while time.perf_counter()-begin<wait and e.p.poll() is None:
                e.until(time.perf_counter()+1); w=time.perf_counter()-begin
                if int(w)%5==0: lines.append(f'{w:.0f}s {free()} 使用中 {memory(e.p)}')
        except (SystemExit,OSError) as x: log(v,r,stage,'つながりが切れた',repr(x)); time.sleep(3)
        if e.p.poll() is None: log(v,r,'最後まで動いていた',memory(e.p)); e.close(); continue
        log(v,r,'★終わった',stage,'から',f'{time.perf_counter()-begin:.1f} 秒' if stage=='置いている' else '','終了コード',hex(e.p.returncode&0xffffffff)); print('\n'.join(lines[-8:]) if stage=='置いている' else ''); print('標準エラーの終わり:',open(d+'\\err.txt',encoding='utf-8',errors='replace').read()[-2500:],flush=True)
