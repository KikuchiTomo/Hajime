// llama-bench <モデル> <スレッド> <秒>: 変換と同じくらいの大きさの推論(22 トークンをまとめて 1 回 + 1 トークンずつ 6 回)を繰り返し，
// 1 回ごとの時間の分布と，点数の全桁から作った値(同じなら出力が 1 ビットも違わない)を出す
#include "llama.h"
#include "ggml-backend.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <stdint.h>
#ifdef _WIN32
#include <windows.h>
#include <tlhelp32.h>
#define CLOCK_MONOTONIC 0
#define CLOCK_PROCESS_CPUTIME_ID 1
static double now(int c){ if(c==0){LARGE_INTEGER f,t;QueryPerformanceFrequency(&f);QueryPerformanceCounter(&t);return t.QuadPart*1e3/f.QuadPart;}
 FILETIME a,b,k,u;GetProcessTimes(GetCurrentProcess(),&a,&b,&k,&u);return (((double)k.dwHighDateTime+u.dwHighDateTime)*4294967296.0+k.dwLowDateTime+(double)u.dwLowDateTime)/1e4;}
static void rest(int s){Sleep(s*1000);}
static int threads(void){HANDLE h=CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD,0);THREADENTRY32 e={sizeof e};int n=0;if(Thread32First(h,&e))do{n+=e.th32OwnerProcessID==GetCurrentProcessId();}while(Thread32Next(h,&e));CloseHandle(h);return n;}
#else
#include <unistd.h>
#include <dirent.h>
static double now(clockid_t c){struct timespec t;clock_gettime(c,&t);return t.tv_sec*1e3+t.tv_nsec/1e6;}
static void rest(int s){sleep(s);}
static int threads(void){DIR*d=opendir("/proc/self/task");int n=-2;while(readdir(d))n++;closedir(d);return n;}
#endif
static int cmp(const void*a,const void*b){double x=*(double*)a,y=*(double*)b;return (x>y)-(x<y);}
static void quiet(enum ggml_log_level l,const char*t,void*u){(void)l;(void)t;(void)u;}
int main(int c,char**v){
  if(c==3&&!strcmp(v[1],"hog")){volatile unsigned long q=0;double e=now(CLOCK_MONOTONIC)+atof(v[2])*1e3;while(now(CLOCK_MONOTONIC)<e)for(int i=0;i<100000;i++)q++;return 0;}
  llama_log_set(quiet,NULL); if(getenv("LIBS")) ggml_backend_load_all_from_path(getenv("LIBS")); llama_backend_init();
  struct llama_model_params mp=llama_model_default_params(); struct llama_model*m=llama_model_load_from_file(v[1],mp); if(!m) return 1;
  struct llama_context_params p=llama_context_default_params(); int n=atoi(v[2]); p.n_ctx=512;p.n_batch=512;p.n_ubatch=64;p.n_threads=p.n_threads_batch=n;p.flash_attn_type=LLAMA_FLASH_ATTN_TYPE_ENABLED;p.no_perf=true;
  struct llama_context*x=llama_init_from_model(m,p); int nv=llama_vocab_n_tokens(llama_model_get_vocab(m));
  static double T[200000]; int k=0; uint64_t h0=0; int bad=0; double end=now(CLOCK_MONOTONIC)+atof(v[3])*1e3,c0=now(CLOCK_PROCESS_CPUTIME_ID),w0=now(CLOCK_MONOTONIC);
  while(now(CLOCK_MONOTONIC)<end&&k<200000){
    uint64_t h=1469598103934665603ULL; double t=now(CLOCK_MONOTONIC);
    llama_memory_clear(llama_get_memory(x),true);
    int L=c>4?atoi(v[4]):22; llama_token a[256]; for(int i=0;i<L;i++) a[i]=(i*131+7)%nv;
    if(llama_decode(x,llama_batch_get_one(a,L))) return 2;
    for(int s=0;s<7;s++){ float*l=llama_get_logits_ith(x,-1); int b=0; for(int i=0;i<nv;i++){ uint32_t u; memcpy(&u,l+i,4); h=(h^u)*1099511628211ULL; if(l[i]>l[b]) b=i; }
      if(s==6) break; llama_token q=b; if(llama_decode(x,llama_batch_get_one(&q,1))) return 2; }
    T[k++]=now(CLOCK_MONOTONIC)-t; if(k==1) h0=h; else if(h!=h0) bad++;
  }
  double cpu=now(CLOCK_PROCESS_CPUTIME_ID)-c0,w=now(CLOCK_MONOTONIC)-w0; qsort(T,k,sizeof*T,cmp);
  printf("%s 長さ %s スレッド %d 回数 %d 最小 %.2f 5%% %.2f 中央 %.2f 95%% %.2f 最大 %.2f ms CPU %.2f 値 %016llx 食い違い %d\n",getenv("NAME"),c>4?v[4]:"22",n,k,T[0],T[k/20],T[k/2],T[k*95/100],T[k-1],cpu/w,(unsigned long long)h0,bad);
  if(getenv("REST")){ int alive=threads(); double c1=now(CLOCK_PROCESS_CPUTIME_ID); rest(3); double idle=now(CLOCK_PROCESS_CPUTIME_ID)-c1; llama_free(x); int freed=threads();
    printf("%s スレッド %d 休み 3 秒の CPU %.1f ms 生きているスレッド %d 文脈を捨てたあと %d\n",getenv("NAME"),n,idle,alive,freed); }
  fflush(NULL); _Exit(0);
}
