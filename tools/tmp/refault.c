// 測定用(main に入れない): 探索のデータを 1 打鍵ぶんずつ引く時間を，ページが載っているときと，手放した(VirtualUnlock)直後で比べる．キーは乱数
#define _CRT_SECURE_NO_WARNINGS
#include <windows.h>
#include <psapi.h>
#include <stdio.h>
#include <stdint.h>
#include <string.h>
static const uint8_t*D; static uint64_t fb,vb,iv,nb,mk,bt,en; static uint64_t w64(uint64_t o){uint64_t x;memcpy(&x,D+o,8);return x;} static uint32_t w32(uint64_t o){uint32_t x;memcpy(&x,D+o,4);return x;}
static uint64_t mix(uint64_t x){x^=x>>33;x*=0xff51afd7ed558ccdULL;x^=x>>33;x*=0xc4ceb9fe1a85ec53ULL;x^=x>>33;return x;}
static double now(void){LARGE_INTEGER f,t;QueryPerformanceFrequency(&f);QueryPerformanceCounter(&t);return t.QuadPart*1e3/f.QuadPart;}
static double ws(void){PROCESS_MEMORY_COUNTERS m={sizeof m};GetProcessMemoryInfo(GetCurrentProcess(),&m,sizeof m);return m.WorkingSetSize/1048576.;}
static int look(uint64_t k){ uint64_t m=mix(k),b=(uint64_t)((unsigned __int128)m*nb>>64),fp=m&((1<<fb)-1),pos=w32(mk+b/iv*4),z=b%iv,i=pos>>6,x=~w64(bt+i*8)>>(pos&63)<<(pos&63); while(z){int c=__builtin_popcountll(x); if(c>=(int)z){while(--z)x&=x-1; pos=i*64+__builtin_ctzll(x)+1; break;} z-=c; i++; x=~w64(bt+i*8);} uint64_t it=pos-b; while(w64(bt+(pos>>6)*8)>>(pos&63)&1){uint64_t q=it*(fb+vb),e=w64(en+q/8)>>(q&7); if((e&((1<<fb)-1))==fp)return 1; pos++;it++;} return 0; }
int main(int c,char**v){ HANDLE f=CreateFileA(v[1],GENERIC_READ,FILE_SHARE_READ|FILE_SHARE_DELETE,0,OPEN_EXISTING,0,0); LARGE_INTEGER s; GetFileSizeEx(f,&s); HANDLE h=CreateFileMappingA(f,0,PAGE_READONLY,0,0,0); D=MapViewOfFile(h,FILE_MAP_READ,0,0,0); if(!D)return 1;
 fb=w32(12);vb=w32(16);iv=w32(20);nb=w64(32);mk=w64(88);bt=w64(96);en=w64(104); int hit=0; uint64_t seed=1; double a0=ws();
 for(int i=0;i<18400;i++) hit+=look(seed+++0x9e3779b97f4a7c15ULL); printf("1 文ぶん引いたあとの使用中の増え方 %.1f MB\n",ws()-a0); for(int i=0;i<900000;i++) hit+=look(seed+++0x9e3779b97f4a7c15ULL); printf("全体に触ったあとの増え方 %.1f MB\n",ws()-a0);
 double warm=0,cold=0,first=0,most=0,rel=0; int R=30; for(int r=0;r<R;r++){ uint64_t k0=seed; double a=now(); for(int j=0;j<18400;j++)hit+=look(k0+j); warm+=now()-a; for(int j=0;j<600000;j++)hit+=look(j*7+r);
  double w=ws(); a=now(); VirtualUnlock((void*)D,(SIZE_T)s.QuadPart); rel+=now()-a; if(!r) printf("手放すと使用中 %.1f → %.1f MB\n",w,ws());
  for(int k=0;k<23;k++){ a=now(); for(int j=0;j<800;j++)hit+=look(k0+k*800+j); double b=now()-a; cold+=b; if(!k)first+=b; if(b>most)most=b; } seed+=18400; }
 printf("1 文ぶん: 載っているとき %.2f ms，手放した直後から %.2f ms ｜ 直後の 1 打鍵 平均 %.2f ms，最大の 1 打鍵 %.2f ms ｜ 手放す時間 %.2f ms (%d)\n",warm/R,cold/R,first/R,most,rel/R,hit); return 0; }
