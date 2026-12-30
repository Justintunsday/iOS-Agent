#include "Portrait.h"
#include <math.h>
#include <string.h>
#include <stdlib.h>

enum { side = 384, pixels = side * side };
typedef struct { float x, y, z; } Point;
_Static_assert(sizeof(Point) == 12, "packed float3 required");

static unsigned number(const uint8_t *p) {
    uint32_t value;
    memcpy(&value, p, 4);
    return value;
}

static int bound(float a) { return (int)fminf(side-1, fmaxf(a, 0)); }
static uint8_t channel(float a) { return (uint8_t)fminf(255, fmaxf(0, a)); }

static int project(const uint8_t *p, size_t left, uint8_t *out, float *depth, Point *points) {
    if (left < 16 || memcmp(p, "TUTUM01\0", 8)) return 0;
    unsigned layers = number(p + 8);
    float rough;
    memcpy(&rough, p+12, 4);
    if ((layers != 3 && layers != 4) || !(rough >= 0 && rough <= 1)) return 0;
    p += 16;
    left -= 16;
    int budget = 12000000;
    memset(out, 0, pixels * 4);
    for (unsigned layer = 0; layer < layers; layer++) {
        if (left < 8) return 0;
        unsigned n = number(p), count = number(p+4);
        if (n < 3 || n > 10000 || count < 3 || count > 60000 || count % 3) return 0;
        size_t size = 8 + 12*n + 2*count;
        if (left < size) return 0;
        memcpy(points, p+8, n*sizeof(Point));
        for (unsigned i = 0; i < n; i++) {
            Point v = points[i];
            if (!(fabsf(v.x) <= 2 && fabsf(v.y) <= 2 && fabsf(v.z) <= 2)) return 0;
            points[i] = (Point){192 + 157*v.x, 181 - 157*v.y, v.z};
        }
        for (int i = 0; i < pixels; i++) depth[i] = -3;
        int drawn = 0;
        for (unsigned i = 0; i < count; i += 3) {
            uint16_t t[3];
            memcpy(t, p+8+12*n+2*i, sizeof(t));
            if (t[0] >= n || t[1] >= n || t[2] >= n) return 0;
            Point a = points[t[0]], b = points[t[1]], c = points[t[2]];
            float det = (b.y-c.y)*(a.x-c.x) + (c.x-b.x)*(a.y-c.y);
            if (fabsf(det) < 0.00001f) continue;
            int x0 = bound(fminf(a.x,fminf(b.x,c.x))), x1 = bound(fmaxf(a.x,fmaxf(b.x,c.x)));
            int y0 = bound(fminf(a.y,fminf(b.y,c.y))), y1 = bound(fmaxf(a.y,fmaxf(b.y,c.y)));
            budget -= (x1-x0+1)*(y1-y0+1);
            if (budget < 0) return 0;
            for (int y = y0; y <= y1; y++) for (int x = x0; x <= x1; x++) {
                float u = ((b.y-c.y)*(x-c.x)+(c.x-b.x)*(y-c.y))/det;
                float v = ((c.y-a.y)*(x-c.x)+(a.x-c.x)*(y-c.y))/det;
                if (u < -1e-5f || v < -1e-5f || u+v > 1.00001f) continue;
                float z = u*a.z + v*b.z + (1-u-v)*c.z;
                int k = y*side+x;
                if (z <= depth[k]) continue;
                depth[k] = z;
                drawn++;
                // Independent matte preview lighting. No proprietary fur shader.
                float light = (181-y)*0.07f + (192-x)*0.04f;
                float tone = 206 + (130-20*rough)*z + light;
                uint8_t *rgb = out+4*k;
                if (layer == 0) {
                    rgb[0]=channel(tone); rgb[1]=channel(tone); rgb[2]=channel(tone+5);
                } else if (layer == 3) {
                    rgb[0]=channel(237+300*z); rgb[1]=channel(111+1050*z);
                    rgb[2]=channel(159+790*z);
                } else {
                    rgb[0]=channel(34+light); rgb[1]=channel(30+light); rgb[2]=channel(44+light);
                }
                rgb[3]=255;
            }
        }
        if (!drawn) return 0;
        p += size;
        left -= size;
    }
    return left == 0;
}

int tutu_project(const uint8_t *input, size_t length, uint8_t *rgba, size_t capacity) {
    if (!input || length > 1000000 || !rgba || capacity < 4*pixels) return 0;
    float *depth = malloc(pixels*sizeof(float));
    Point *points = malloc(10000*sizeof(Point));
    int ok = depth && points && project(input, length, rgba, depth, points);
    free(points);
    free(depth);
    return ok;
}
