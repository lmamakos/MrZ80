// fpp_check.cpp - checks Components/FPP/fpu_port.sv against arithmetic that is not ours, for
// sim/run_fpp.sh.  It shares nothing with the model in Components/FPP:
//   fp32 and int32   this computer's own IEEE hardware.  Subnormals, which the unit takes and
//                    returns as zero, are corrected for here
//   FPB-A decimal    exact 128-bit integers
//   conversions      strtof and printf of the C library, which are exact
// Usage: Vfpu_port [COUNT [SEED]]
#include "Vfpu_port.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cmath>
#include <random>
#include <vector>
#include <string>
#include <cfenv>
typedef unsigned __int128 u128; typedef uint32_t u32; typedef uint8_t u8;
static Vfpu_port* d; static long errs=0, n=0; static int maxclk=0;
static void tick(){ d->clk=0; d->eval(); d->clk=1; d->eval(); }
static void wr(u8 b){ d->wr_en=1; d->wr_data=b; tick(); d->wr_en=0; }
static u8 rd(){ d->rd_en=1; tick(); d->rd_en=0; return d->rd_data; }
static std::vector<u8> run(u8 cmd,const std::vector<u8>&in,int nout,u8&st){
  d->restart=1; tick(); d->restart=0; wr(cmd); for(u8 b:in) wr(b);
  int c=0; while(!d->done && c<500){ tick(); c++; } if(c>maxclk) maxclk=c;
  if(c>=500){ printf("HANG cmd %02x\n",cmd); errs++; exit(1);} 
  st=rd(); std::vector<u8> o; for(int i=0;i<nout;i++) o.push_back(rd()); return o; }
static u32 le(const std::vector<u8>&v){ return v[0]|v[1]<<8|v[2]<<16|(u32)v[3]<<24; }
static void put(std::vector<u8>&v,u32 x){ for(int i=0;i<4;i++) v.push_back(x>>(8*i)); }
static float f(u32 u){ float r; memcpy(&r,&u,4); return r; } static u32 u(float x){ u32 r; memcpy(&r,&x,4); return r; }
static u32 daz(u32 x){ return (x&0x7f800000)?x:(x&0x80000000); }
static bool nan_(u32 x){ return (x&0x7fffffff)>0x7f800000; } static bool snan(u32 x){ return nan_(x)&&!(x&0x400000); }
static void bad(const char*w,u8 c,u32 a,u32 b,u32 g,u8 gs,u32 e,u8 es){ if(errs++<20) printf("%s cmd %02x a %08x b %08x got %08x/%02x want %08x/%02x\n",w,c,a,b,g,gs,e,es); }
// ---- fp32
static void fp(int op,u32 a,u32 b){ u8 st; std::vector<u8> in; put(in,b); put(in,a); n++;
  auto o=run(op,in,op==5?1:4,st); u32 A=daz(a),B=daz(b); float x=f(A),y=f(B);
  if(op==5){ u8 e=(nan_(a)||nan_(b))?2: x==y?0: x>y?1:0xff; u8 es=0x80|((snan(a)||snan(b))?16:0); if(o[0]!=e||st!=es) bad("cmp",op,a,b,o[0],st,e,es); return; }
  volatile float vx=x,vy=y; feclearexcept(FE_ALL_EXCEPT); volatile float r=op==1?vx+vy:op==2?vx-vy:op==3?vx*vy:vx/vy; int fe=fetestexcept(FE_ALL_EXCEPT);
  u32 e=u(r); u8 es=0x80;
  if(nan_(e)) e=0x7fc00000;
  if((fe&FE_INVALID)||snan(a)||snan(b)) es|=16; if(fe&FE_OVERFLOW) es|=8; if(fe&FE_DIVBYZERO) es|=2; if(fe&FE_INEXACT) es|=1;
  // tiny: subnormal host result (or zero from non-zero) -> flushed.
  if(!nan_(e)&&!(e&0x7f800000)){ double X=x,Y=y; bool nz = op==1? X+Y!=0: op==2? X-Y!=0: op==3?(X!=0&&Y!=0):(X!=0&&!std::isinf(Y));
     if(nz){ e&=0x80000000; es=0x80|4|1; } }
  else if((e&0x7fffffff)==0x00800000 && (op==3||op==4)){ // rounded up to the smallest normal at subnormal spacing?
     // value rounded with unbounded exponent: scale left operand up by 2^64 (exact)
     volatile float s=(op==3?(fabs(x)<fabs(y)?x:y):x); volatile float t=(op==3?(fabs(x)<fabs(y)?y:x):y); volatile float sc=s*18446744073709551616.0f; volatile float q=op==3?sc*t:sc/t; 
     if(fabsf(q)<ldexpf(1.0f,-62)){ e&=0x80000000; es=0x80|4|1; } }
  if(le(o)!=e||st!=es) bad("fp",op,a,b,le(o),st,e,es); }
static void i2f(u32 a){ u8 st; std::vector<u8> in; put(in,a); auto o=run(6,in,4,st); n++; float r=(float)(int32_t)a; u32 e=u(r); u8 es=0x80|((double)r!=(double)(int32_t)a); if(le(o)!=e||st!=es) bad("i2f",6,a,0,le(o),st,e,es); }
static void f2i(int op,u32 a){ u8 st; std::vector<u8> in; put(in,a); auto o=run(op,in,4,st); n++; u32 e; u8 es=0x80; if(nan_(a)){e=0x7fffffff;es|=16;} else { double x=f(daz(a)); double r=op==7?nearbyint(x):trunc(x); if(r>2147483647.0){e=0x7fffffff;es|=16;} else if(r<-2147483648.0){e=0x80000000;es|=16;} else { e=(u32)(int32_t)r; if(r!=x) es|=1; } } if(le(o)!=e||st!=es) bad("f2i",op,a,0,le(o),st,e,es); }
// ---- FPB-A decimal
struct B{ int s,e; uint64_t m; };
static uint64_t p10(int k){ uint64_t r=1; while(k-->0) r*=10; return r; }
static void bput(std::vector<u8>&v,B b,int P){ v.push_back(b.s<<7|b.e); uint64_t m=b.m; for(int i=0;i<P/2;i++){ int t=m%100; m/=100; v.push_back(t/10*16+t%10);} }
// value = num/den*10^(ex) ; produce P digits half-up
static void fin(int P,int s,u128 num,u128 den,int ex,B&r,u8&st){ st=0x80; r={0,0,0}; if(!num) return; u128 lim=p10(P);
  // want m in [10^(P-1),10^P) plus one rounding digit truncated
  while(num/den>=lim*10){ den*=10; ex++; } while(num/den<lim){ num*=10; ex--; }
  u128 q=num/den; uint64_t m=(uint64_t)(q/10); if(q%10>=5) m++; ex++; if(m==(uint64_t)lim){ m/=10; ex++; }
  int E=ex+P+64; if(E>127){st|=8;return;} if(E<1){st|=4;return;} r={s,E,m}; }
static void bcd(int P,int op,B a,B b){ u8 st,es=0x80; std::vector<u8> in,ex; bput(in,b,P); bput(in,a,P); auto o=run(P<<4|op,in,1+P/2,st); n++; B r={0,0,0};
  if(op==2) b.s^=1;
  if(op<=2){ if(!a.e&&!b.e); else if(!a.e) r=b; else if(!b.e) r=a; else { if(b.e>a.e||(b.e==a.e&&b.m>a.m)) std::swap(a,b); int df=a.e-b.e; if(df>P) r=a; else { uint64_t A=a.m*10; u128 t=(u128)b.m*10; for(int i=0;i<df;i++) t/=10; u128 v=a.s==b.s?(u128)A+t:(u128)A-t; fin(P,a.s,v,1,a.e-64-P-1,r,es);} } }
  else if(op==3){ if(a.e&&b.e){ fin(P,a.s^b.s,(u128)a.m*b.m,1,a.e-64-P+b.e-64-P,r,es);} }
  else { if(!b.e) es=0x82; else if(a.e) fin(P,a.s^b.s,(u128)a.m*p10(P+2),b.m,a.e-b.e-P-2,r,es); }
  bput(ex,r,P); if(o!=ex||st!=es){ if(errs++<20){ printf("bcd P%d op%d a %d/%d/%lu b %d/%d/%lu st %02x want %02x:",P,op,a.s,a.e,a.m,b.s,b.e,b.m,st,es); for(auto c:o)printf(" %02x",c); printf(" want"); for(auto c:ex)printf(" %02x",c); puts(""); } } }

#include <algorithm>
static void b2f(int P,B a){ u8 st; std::vector<u8> in; bput(in,a,P); auto o=run(P<<4|5,in,4,st); n++; char t[64]; sprintf(t,"%s0.%0*lue%d",a.s?"-":"",P,(unsigned long)a.m,a.e-64); float r=a.e?strtof(t,0):0.0f; u32 e=u(r); u8 es=0x80;
  char full[300]; sprintf(full,"%.170e",(double)r); if(a.e){ // digits of full after P must be 0 and first P equal
    std::string dg; const char*q=full; if(*q=='-')q++; for(;*q&&*q!='e';q++) if(*q!='.') dg+=*q; char md[32]; sprintf(md,"%0*lu",P,(unsigned long)a.m); bool eq=dg.substr(0,P)==md && dg.find_first_not_of('0',P)==std::string::npos; if(!eq) es|=1; 
    if((e&0x7f800000)==0){ e&=0x80000000; es=0x85; } else if((e&0x7fffffff)==0x7f800000) es=0x89;
    else if((e&0x7fffffff)==0x800000){ double x=strtod(t,0); if(fabs(x)<ldexp(1.0-ldexp(1.0,-25),-126)){ e&=0x80000000; es=0x85; } } }
  else e=0;
  if(le(o)!=e||st!=es) bad("b2f",P<<4|5,a.e|a.s<<7,(u32)a.m,le(o),st,e,es); }
static void f2b(int P,u32 x){ u8 st,es=0x80; std::vector<u8> in,ex; put(in,x); auto o=run(P<<4|6,in,1+P/2,st); n++; B r={0,0,0};
  if(nan_(x)) es|=16; else if((x&0x7fffffff)==0x7f800000) es|=8; else if(x&0x7f800000){ char t[300]; sprintf(t,"%.170e",(double)f(x&0x7fffffff)); std::string dg; const char*q=t; for(;*q!='e';q++) if(*q!='.') dg+=*q; int e10=atoi(q+1); uint64_t m=strtoull(dg.substr(0,P).c_str(),0,10); if(dg[P]>='5') m++; if(dg.find_first_not_of('0',P)!=std::string::npos) es|=1; int E=e10+1+64; if(m==p10(P)){ m/=10; E++; } r={(int)(x>>31),E,m}; }
  bput(ex,r,P); if(o!=ex||st!=es) bad("f2b",P<<4|6,x,0,o[0]|o[1]<<8,st,ex[0]|ex[1]<<8,es); }
int main(int c,char**v){ Verilated::commandArgs(c,v); d=new Vfpu_port; long N=c>1?atol(v[1]):1000000; std::mt19937_64 g(c>2?atol(v[2]):12345);
  d->rst_n=0; d->restart=d->wr_en=d->rd_en=0; tick(); tick(); d->rst_n=1; tick(); if(d->rd_data) errs++;
  u32 sp[]={0,0x80000000,1,0x80000001,0x7fffff,0x800000,0x80800000,0x800001,0x7f7fffff,0xff7fffff,0x7f800000,0xff800000,0x7fc00000,0x7f800001,0xffc12345,0x3f800000,0xbf800000,0x3f7fffff,0x3f800001,0x4effffff,0x4f000000,0xcf000000,0xcf000001,0x3f000000,0x3effffff,0x3f000001,0x4b7fffff,0x4b800001,0x34000000,0x33800000,0x33800001,0x33000000};
  int ns=sizeof sp/4; for(int i=0;i<ns;i++){ i2f(sp[i]); f2i(7,sp[i]); f2i(8,sp[i]); for(int j=0;j<ns;j++) for(int op=1;op<=5;op++) fp(op,sp[i],sp[j]); }
  auto fr=[&](u32 near)->u32{ u32 r=g(); switch(g()%8){ case 0: return r; case 1: return sp[g()%ns]; case 2: { u32 e=((near>>23)&255)+(int)(g()%60)-30; return (r&0x807fffff)|(e&255)<<23; } case 3: return near^(1u<<(g()%32)); case 4: return near+(g()%5)-2; case 5: return (r&0x80000000)|((g()%255)<<23)|(r&0x7e0000); default: return (r&0x807fffff)|((100+g()%60)<<23);} };
  for(long i=0;i<N;i++){ u32 a=fr(g()),b=fr(a); fp(1+i%5,a,b); if(i%4==0){ i2f(g()>>(g()%32)); u32 q=(g()&0x807fffff)|((120+g()%42)<<23); f2i(7,q); f2i(8,q);} 
    if(i%2==0){ int P=2*(1+g()%7); auto br=[&]()->B{ uint64_t lo=p10(P-1),m=lo+g()%(9*lo); if(g()%8==0) m=lo*(1+g()%9); if(g()%8==0) m=10*lo-1-g()%3; int e=g()%4?50+g()%28:1+g()%127; if(g()%30==0) return {0,0,0}; return {(int)(g()&1),e,m}; }; B a=br(),b=br(); if(g()%3==0&&a.e) b.e=std::min(127,std::max(1,a.e+(int)(g()%7)-3)); if(b.e==0||b.m==0) b={0,0,0}; bcd(P,1+g()%4,a,b); } }
  long mc=maxclk; maxclk=0;
  for(long i=0;i<N/4;i++){ int P=2*(1+g()%7); uint64_t lo=p10(P-1),m=lo+g()%(9*lo); if(g()%8==0) m=lo*(1+g()%9); int e=g()%3?26+g()%78:1+g()%127; b2f(P,{(int)(g()&1),e,m}); u32 x=fr(g()); f2b(P,x); f2b(P,(u32)g()); }
  for(int i=0;i<ns;i++) for(int P=2;P<=14;P+=2) f2b(P,sp[i]);
  printf("arithmetic %ld clocks, conversion %d clocks\n",mc,maxclk);
  printf("%s: fpp_check, %ld operations, %ld errors\n",errs?"FAIL":"PASS",n,errs); return errs!=0; }
