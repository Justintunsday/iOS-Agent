#include "Portrait.h"
#include <math.h>
#include <string.h>
#include <stdlib.h>

// Bounded orthographic renderer. No file access, scene scripting or GPU dependency.
enum { S = 256, N = S*S, MaxV = 10000 };
typedef struct { float x,y,z; } V;
typedef struct { V pos, normal; } Vertex;
typedef struct { float depth[N]; Vertex v[MaxV]; } Scratch;
_Static_assert(sizeof(V) == 12, "packed float3 required");
static float sat(float x) { return fmaxf(0, fminf(x,1)); }
static int clip(float x) { return (int)fmaxf(0,fminf(S-1,x)); }
static float noise(unsigned k) {
    k ^= k >> 16; k *= 0x7feb352du; k ^= k >> 15; k *= 0x846ca68bu;
    return (float)(k ^ (k >> 16)) * (1.f / 4294967296.f);
}
static V turn(V p, float c, float s, float cr, float sr) {
    float x = c*p.x + s*p.z;
    return (V){cr*x-sr*p.y, sr*x+cr*p.y, c*p.z-s*p.x};
}
static void paint(uint8_t *p, float r, float g, float b) {
    p[0]=(uint8_t)(sat(r)*255); p[1]=(uint8_t)(sat(g)*255);
    p[2]=(uint8_t)(sat(b)*255); p[3]=255;
}
static float shade(V n, float rough, float reflect) {
    float key = sat(-.39f*n.x + .56f*n.y + .73f*n.z);
    float rim = 1-sat(n.z);
    float half = sat(-.21f*n.x + .30f*n.y + .93f*n.z);
    float spec = half*half; spec *= spec; spec *= spec;
    return .77f + .195f*key + .12f*reflect*rim*rim + reflect*(1-rough)*spec;
}

// Short deterministic fibers grown from actual vertex normals. The material
// parameters come from the file; fiber length and lighting are local styling.
static void fibers(Scratch *sc, uint8_t *out, unsigned n, float rough, float reflect) {
    for (unsigned i=0;i<n;i++) {
        Vertex v=sc->v[i];
        if (v.normal.z < -.24f) continue;
        for (unsigned strand=0;strand<9;strand++) {
            unsigned seed = i*1237+strand*11;
            float a=noise(seed)-.5f, b=noise(seed+1)-.5f;
            float len=2+rough*6*noise(seed+2);
            float l=shade(v.normal,rough,reflect) + .13f*(noise(seed+3)-.35f);
            for (int step=0;step<9;step++) {
                float t=step/8.f;
                int x=(int)(v.pos.x+a*6+t*len*(v.normal.x+b*t));
                int y=(int)(v.pos.y+b*6-t*len*(v.normal.y+a*t));
                if (x<0 || y<0 || x>=S || y>=S) continue;
                int j=y*S+x;
                if (sc->depth[j] > v.pos.z+.025f) continue;
                uint8_t *p=out+j*4;
                float alpha=(1-.75f*t)*.68f;
                if (!p[3]) {
                    paint(p,l,l,l+.018f);
                    p[3]=(uint8_t)(255*alpha);
                } else {
                    for (int ch=0;ch<3;ch++) {
                        float value = l + (ch==2 ? .018f : 0);
                        p[ch]=(uint8_t)((1-alpha)*p[ch]+alpha*255*sat(value));
                    }
                }
            }
        }
    }
}

static int frame(Scratch *sc, const uint8_t *p, size_t left, uint8_t *out,
                 double seconds, int activity, double tap) {
    if (left<44 || memcmp(p,"TUTUM02\0",8)) return 0;
    uint32_t layers;
    float rough,reflect;
    V eyes[2];
    memcpy(&layers,p+8,4); memcpy(&rough,p+12,4); memcpy(&reflect,p+16,4);
    memcpy(eyes,p+20,24);
    if ((layers!=3 && layers!=4 && layers!=6) || !(rough>=0 && rough<=1 && reflect>=0 && reflect<=1)) return 0;
    for (int i=0;i<2;i++)
        if (!(fabsf(eyes[i].x)<2 && fabsf(eyes[i].y)<2 && fabsf(eyes[i].z)<2)) return 0;
    if (!(eyes[0].x<0 && eyes[1].x>0)) return 0;
    p+=44; left-=44;
    // Independent animation clock. Face records are spatial fits, not a timeline.
    float t=(float)fmod(seconds,120.);
    float pulse = tap>=0 && tap<.6 ? sinf((float)tap*10.472f)*(1-(float)tap/.6f) : 0;
    float gaze = activity==2 ? sinf(t*3.2f) : 0;
    float yaw=.095f*sinf(t*1.55f)+.19f*gaze;
    float roll=.045f*sinf(t*2)+.18f*pulse;
    float c=cosf(yaw),s=sinf(yaw),cr=cosf(roll),sr=sinf(roll);
    float breath=sinf(t*(activity==1 ? 5.f : 2.25f));
    float blink=sat(1-fabsf(fmodf(t,3.6f)-2.4f)/.155f);
    float dy=3*breath + 7*pulse;
    memset(out,0,N*4);
    int budget=3500000;
    for (unsigned layer=0;layer<layers;layer++) {
        if (left<8) return 0;
        uint32_t n,m;
        memcpy(&n,p,4); memcpy(&m,p+4,4);
        if (n<3 || n>MaxV || m<3 || m>60000 || m%3) return 0;
        size_t size=8+24*n+2*m;
        if (size>left) return 0;
        for (unsigned i=0;i<n;i++) {
            V v,normal;
            memcpy(&v,p+8+12*i,12); memcpy(&normal,p+8+12*(n+i),12);
            float norm=normal.x*normal.x+normal.y*normal.y+normal.z*normal.z;
            if (!(fabsf(v.x)<=2 && fabsf(v.y)<=2 && fabsf(v.z)<=2 && norm>.97f && norm<1.03f)) return 0;
            if (layer==1 || layer==2 || layer>=4) {
                V a=eyes[layer>=4 ? layer-4 : layer-1];
                v.y=a.y+(v.y-a.y)*(1-.91f*blink)+(activity==2 ? .052f:0);
                v.x+=.047f*gaze;
                v.z+=a.z;
            } else if (layer==3) {
                v.z+=.29f;
                v.y+=.035f*pulse;
            }
            v=turn(v,c,s,cr,sr);
            v.x=128+102*v.x;
            v.y=120-102*v.y*(1+.025f*breath)-dy;
            sc->v[i]=(Vertex){v,turn(normal,c,s,cr,sr)};
        }
        for (int i=0;i<N;i++) sc->depth[i]=-4;
        int drawn=0;
        for (unsigned i=0;i<m;i+=3) {
            uint16_t idx[3];
            memcpy(idx,p+8+24*n+2*i,6);
            if (idx[0]>=n || idx[1]>=n || idx[2]>=n) return 0;
            Vertex A=sc->v[idx[0]],B=sc->v[idx[1]],C=sc->v[idx[2]];
            V a=A.pos,b=B.pos,d=C.pos;
            float det=(b.y-d.y)*(a.x-d.x)+(d.x-b.x)*(a.y-d.y);
            if (fabsf(det)<1e-6f) continue;
            int x0=clip(fminf(a.x,fminf(b.x,d.x))),x1=clip(fmaxf(a.x,fmaxf(b.x,d.x)));
            int y0=clip(fminf(a.y,fminf(b.y,d.y))),y1=clip(fmaxf(a.y,fmaxf(b.y,d.y)));
            budget-=(x1-x0+1)*(y1-y0+1);
            if (budget<0) return 0;
            for (int y=y0;y<=y1;y++) for (int x=x0;x<=x1;x++) {
                float u=((b.y-d.y)*(x-d.x)+(d.x-b.x)*(y-d.y))/det;
                float v=((d.y-a.y)*(x-d.x)+(a.x-d.x)*(y-d.y))/det;
                float w=1-u-v;
                if (u<-.00001f || v<-.00001f || w<-.00001f) continue;
                float z=u*a.z+v*b.z+w*d.z;
                int k=y*S+x;
                if (sc->depth[k]>=z) continue;
                sc->depth[k]=z; drawn++;
                V normal={u*A.normal.x+v*B.normal.x+w*C.normal.x,
                          u*A.normal.y+v*B.normal.y+w*C.normal.y,
                          u*A.normal.z+v*B.normal.z+w*C.normal.z};
                float l=shade(normal,rough,reflect);
                uint8_t *rgb=out+4*k;
                if (layer==0) {
                    l+=rough*.055f*(noise(i*271u+(unsigned)(sat(u)*16)*19u+(unsigned)(sat(v)*16))-.5f);
                    paint(rgb,l,l,l+.018f);
                } else if (layer==3) {
                    paint(rgb,l*1.08f,l*.58f,l*.76f);
                } else if (layer>=4) {
                    paint(rgb,1,1,1);
                } else {
                    paint(rgb,.09f*l,.08f*l,.13f*l);
                }
            }
        }
        if (!drawn) return 0;
        if (!layer) fibers(sc,out,n,rough,reflect);
        p+=size; left-=size;
    }
    return left==0;
}

int tutu_frame(const uint8_t *input, size_t length, uint8_t *rgba, size_t capacity,
               double seconds, int activity, double tap_age) {
    if (!input || !rgba || length>1000000 || capacity<4*N || !isfinite(seconds)
        || seconds<0 || !isfinite(tap_age) || activity<0 || activity>2) return 0;
    Scratch *sc=malloc(sizeof(*sc));
    if (!sc) return 0;
    int ok=frame(sc,input,length,rgba,seconds,activity,tap_age);
    free(sc);
    return ok;
}
