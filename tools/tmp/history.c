// 一時(マージしない): 同じ文の点が，それまでの使い方(区切り方・KV の置き場所)で変わるかを見る
#include "llama.h"
#include "ggml-backend.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <time.h>
static double now(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec*1e3+t.tv_nsec/1e6;}
static int cmp(const void*a,const void*b){double x=*(double*)a,y=*(double*)b;return (x>y)-(x<y);}
static void quiet(enum ggml_log_level l,const char*t,void*u){(void)l;(void)t;(void)u;}
static struct llama_context*x; static llama_batch B; static llama_token T[512]; static int N,V;
static void put(const llama_token*t,int from,int to,int seq){ // from から to までを 1 回で評価する(64 個ごとに区切られる)
  if(to<=from) return; B.n_tokens=0; for(int i=from;i<to;i++){int k=B.n_tokens++; B.token[k]=t[i];B.pos[k]=i;B.n_seq_id[k]=1;B.seq_id[k][0]=seq;B.logits[k]=i==to-1;}
  if(llama_decode(x,B)){puts("評価できない");exit(3);} }
static void clear(void){llama_memory_clear(llama_get_memory(x),true);}
static double *P0,*P1; static int top;
static void read_(double*p){ float*l=llama_get_logits_ith(x,-1); double m=l[0],s=0; for(int i=1;i<V;i++) if(l[i]>m) m=l[i]; for(int i=0;i<V;i++) s+=exp(l[i]-m); s=log(s)+m; for(int i=0;i<V;i++) p[i]=l[i]-s; }
static void show(const char*name){ read_(P1); int same=1; double d=0; for(int i=0;i<V;i++) if(P1[i]!=P0[i]) same=0; double q=fabs(P1[top]-P0[top]);
  // 上位 20 の文字の対数確率の，いちばん大きい差
  double lim=P0[top]-6; for(int i=0;i<V;i++) if(P0[i]>lim&&fabs(P1[i]-P0[i])>d) d=fabs(P1[i]-P0[i]);
  printf("  %-44s %s 1 番目の字の差 %.5f 見込みのある字の最大の差 %.5f\n",name,same?"全桁同じ":"違う",q,d); }
int main(int c,char**v){ (void)c; llama_log_set(quiet,NULL); if(getenv("LIBS")) ggml_backend_load_all_from_path(getenv("LIBS")); llama_backend_init();
  struct llama_model*m=llama_model_load_from_file(v[1],llama_model_default_params()); if(!m) return 1; const struct llama_vocab*o=llama_model_get_vocab(m); V=llama_vocab_n_tokens(o);
  struct llama_context_params p=llama_context_default_params(); p.n_ctx=512;p.n_batch=512;p.n_ubatch=getenv("UBATCH")?atoi(getenv("UBATCH")):64;p.n_seq_max=4;p.kv_unified=true;p.n_threads=p.n_threads_batch=atoi(v[2]);p.flash_attn_type=LLAMA_FLASH_ATTN_TYPE_ENABLED;p.no_perf=true;
  x=llama_init_from_model(m,p); B=llama_batch_init(512,0,1); P0=malloc(V*8);P1=malloc(V*8);
  const char*K[]={"キノウハトモダチトエイガヲミテカラニホンリョウリヲタベマシタ昨日は友達と映画を","電車が遅れたせいで授業に間に合わなかった。来週の出張を大阪から名古屋に変更しました。アメガフッテキタノデイソイデイエニカエルコトニシマシタ雨が降ってきたので急いで家に"};
  llama_token other[512]; for(int i=0;i<512;i++) other[i]=(i*131+7)%V;
  for(int k=0;k<2;k++){ N=llama_tokenize(o,K[k],(int)strlen(K[k]),T,512,true,true); printf("%s 文 %d トークン %d\n",getenv("NAME"),k,N);
    clear(); put(T,0,N,0); read_(P0); top=0; for(int i=0;i<V;i++) if(P0[i]>P0[top]) top=i;
    clear(); put(T,0,N,0); show("もう一度(前と同じ手順)");
    clear(); put(T,0,N/2,0); put(T,N/2,N,0); show("半分で区切る");
    clear(); put(T,0,N-1,0); put(T,N-1,N,0); show("最後の 1 個だけ分ける");
    clear(); for(int i=0;i<N;i++) put(T,i,i+1,0); show("1 個ずつ");
    if(N>70){ clear(); put(T,0,63,0); put(T,63,N,0); show("63 個で区切る(まとまりが 64 個にならない)"); clear(); put(T,0,3,0); put(T,3,N,0); show("3 個のあとに残り(64 個の区切りがずれる)"); }
    // 置き場所: 別の系列を先に置いてから，同じ区切りで置く．順は同じで，場所だけがずれる
    clear(); put(other,0,50,1); put(T,0,N,0); show("場所がずれる(順は同じ)");
    // 別の系列 → 前半 → 別の系列を消す → 後半が前の空きに入り，足す順が入れ替わる．比べる相手は「半分で区切る」
    clear(); put(T,0,N/2,0); put(T,N/2,N,0); double*keep=malloc(V*8); memcpy(keep,P0,V*8); read_(P0);
    clear(); put(other,0,200,1); put(T,0,N/2,0); llama_memory_seq_rm(llama_get_memory(x),1,-1,-1); put(T,N/2,N,0); show("置き場所の順が入れ替わる(半分で区切るとの差)");
    memcpy(P0,keep,V*8); free(keep); }
  { uint64_t h=1469598103934665603ULL; for(int i=0;i<V;i++){uint64_t u;memcpy(&u,P0+i,8);h=(h^u)*1099511628211ULL;} printf("%s 文 1 の値 %016llx\n",getenv("NAME"),(unsigned long long)h); }
  int Z[]={20,63,92,128,192}; for(int z=0;z<5;z++){ double t[41]; for(int k=0;k<41;k++){ clear(); double b=now(); put(other,0,Z[z],0); llama_get_logits_ith(x,-1); t[k]=now()-b; } qsort(t,41,8,cmp); printf("%s 時間 %d 個 中央 %.2f ms\n",getenv("NAME"),Z[z],t[20]); }
  fflush(NULL); _Exit(0); }
