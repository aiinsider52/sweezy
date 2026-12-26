#include <metal_stdlib>
using namespace metal;

// For every point of the result: where in the flat picture it comes from.
// Head and neck turn around `pivot`, the shoulders below `bend.y` stay on the chair.
[[ stitchable ]] float2 trainerBend(float2 p, float2 size, float2 pivot, float2 bend,
                                    float2 shift, float angle, float breath) {
    float y = p.y / size.y;
    float head = 1 - smoothstep(bend.x, bend.y, y);
    float2 middle = pivot * size;
    float2 d = p - shift * head - middle;
    float a = -angle * head;
    float2 q = middle + float2(d.x * cos(a) - d.y * sin(a), d.x * sin(a) + d.y * cos(a));
    q.y += breath * smoothstep(bend.x, bend.y, y) * (1 - smoothstep(bend.y, 1.0, y));
    return q;
}
