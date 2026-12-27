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

#include <SwiftUI/SwiftUI_Metal.h>

// The room behind the partner. The mask says what moves: red is the lake, green are the leaves, blue is sunlight on the wall.
[[ stitchable ]] half4 trainerRoom(float2 p, SwiftUI::Layer layer, float2 size, float time, float night, texture2d<half> mask) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float2 uv = p / size;
    float unit = size.y / 322;
    half4 m = mask.sample(smooth, uv);
    float2 q = p;

    // A light wind. Neighbouring leaves are never in step.
    float gust = 0.7 + 0.3 * sin(time * 0.31);
    q.x += float(m.g) * gust * unit * (1.3 * sin(time * 0.95 + uv.x * 13 + uv.y * 7) + 0.6 * sin(time * 1.9 + uv.y * 23));
    q.y += float(m.g) * gust * unit * 0.8 * cos(time * 0.8 + uv.x * 17);

    // The shadows of the leaves on the wall follow the same wind, larger and slower.
    q.x += float(m.b) * gust * unit * 2.2 * sin(time * 0.6 + uv.y * 6);
    q.y += float(m.b) * gust * unit * 1.2 * sin(time * 0.47 + uv.x * 9);

    // Waves come closer: small ones at the far shore, large ones below the window.
    float near = clamp((uv.y - 0.55) * 4, 0.0, 1.0);
    float wave = sin(uv.y * mix(420.0, 190.0, near) - time * 1.7 + 1.6 * sin(uv.x * 34 + time * 0.5));
    q.x += float(m.r) * unit * wave * mix(0.5, 1.7, near);

    half4 color = layer.sample(q);

    // Sparks on the water.
    float grain = sin(uv.x * 390 + time * 1.1 + 3 * sin(uv.y * 90)) * sin(uv.y * 460 - time * 2.3 + 2 * sin(uv.x * 70));
    color.rgb += half3(1.0, 0.97, 0.88) * m.r * half(smoothstep(0.86, 1.0, grain) * mix(0.55, 0.28, night));

    // Thin clouds pass in front of the sun.
    color.rgb *= half(1 + float(m.b) * (1 - night) * 0.035 * sin(time * 0.33));
    return color;
}
