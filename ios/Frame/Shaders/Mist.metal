#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// A work's tile blown away like mist (Szukaj, a changed filter: Mateusz
// 2026-12-01, "rozwiać jak mgła", "na boki i ku górze", "płynniej i
// delikatniej"), or condensing out of it. The tile is first blurred, then
// it thins out, its parts drifting outward (away from the screen's middle)
// and up, unevenly, in large soft wisps. Applied to the tile's layer padded
// by `pad` on every side, so what drifts has room to go.
//
// Lengths are in points. `progress`: 0 the tile as it is, 1 gone.
// `outward`: the tile's middle from the screen's (-1 left edge, 1 right).
// `drift`: how far the parts go, as (sideways, up) at the end; the tiles
// that condense come in from a shorter way, the opposite direction.
// `halfWidth`: half the grid's width; `below`: the tile's top below the grid's.
// What drifts thins out towards the screen's edges (the grid's reach plus
// its margin) and above the grid, so it is never cut straight there nor
// lies over the button above.

namespace haze {

float hash(float2 cell, float seed) {
    float3 p = fract(float3(cell.xyx) * 0.1031 + seed * 0.0173);
    p += dot(p, p.yzx + 33.33);
    return fract((p.x + p.y) * p.z);
}

float noise(float2 at, float seed) {
    float2 cell = floor(at);
    float2 f = at - cell;
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = hash(cell, seed);
    float b = hash(cell + float2(1, 0), seed);
    float c = hash(cell + float2(0, 1), seed);
    float d = hash(cell + float2(1, 1), seed);
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

/// Soft, large wisps: three octaves, 0…1.
float wisps(float2 at, float seed) {
    return 0.57 * noise(at / 70.0, seed) + 0.29 * noise(at / 35.0, seed + 1.0) + 0.14 * noise(at / 17.0, seed + 2.0);
}

float ease(float x) {
    x = clamp(x, 0.0, 1.0);
    return x * x * (3.0 - 2.0 * x);
}

}  // namespace haze

[[ stitchable ]] half4 mist(float2 position, SwiftUI::Layer layer, float2 size, float pad, float progress,
                            float seed, float outward, float2 drift, float halfWidth, float below) {
    using namespace haze;
    float2 inner = max(size - 2.0 * pad, float2(1.0));
    float2 n = (position - pad) / inner;  // 0…1 over the tile itself
    // Where this part is on the screen, across: outward from the middle.
    float across = clamp(outward + (n.x - 0.5) * 0.9, -1.5, 1.5);

    // The wisps slide outward and up as it goes, so the edge moves.
    float2 slide = float2(across * 30.0, -24.0) * progress;
    float w = wisps(position - slide, seed);

    // When this part goes: uneven, a little earlier at the top and near
    // the middle of the screen.
    float start = 0.5 * w + 0.15 * n.y + 0.1 * (1.0 - abs(across));
    float here = ease((progress * 1.8 - start) / 0.9);
    if (here <= 0.0) { return layer.sample(position); }
    if (here >= 1.0) { return half4(0); }

    // Moved outward and up, more or less by the wisps.
    float e = pow(here, 1.3);
    float2 moved = float2(across * drift.x, -drift.y) * e * (0.6 + 0.8 * w);
    float2 at = position - moved;

    // Blurred first (a disc of taps), thinned out after.
    float radius = 17.0 * clamp(here * 1.4, 0.0, 1.0);
    half4 sum = layer.sample(at);
    float weight = 1.0;
    if (radius > 0.5) {
        // Three rings of twelve, turned and spread anew at every point: a
        // few fixed taps drew the tile as copies, in steps at the edges.
        const int rings = 3;
        const int perRing = 12;
        float turn = 6.2831853 * hash(floor(position), seed + 5.0);
        float spread = hash(floor(position) + 17.0, seed + 6.0);
        for (int r = 1; r <= rings; r++) {
            float rr = radius * (float(r) - spread) / float(rings);
            float spin = turn + float(r) * 0.39;
            for (int k = 0; k < perRing; k++) {
                float angle = spin + 6.2831853 * float(k) / float(perRing);
                float wt = 1.0 / float(r);
                sum += layer.sample(at + rr * float2(cos(angle), sin(angle))) * wt;
                weight += wt;
            }
        }
    }
    half4 colour = sum / half(weight);
    float seen = 1.0 - ease((here - 0.2) / 0.8);
    // Where this point is drawn, in the grid: across from its middle in
    // halves, and down from its top in points.
    // Only as far as it has drifted: the tile as it stands is all there.
    float x = outward + (position.x - 0.5 * size.x) / max(halfWidth, 1.0);
    float y = below + position.y - pad;
    float margin = 1.0 + 16.0 / max(halfWidth, 1.0);
    float edges = (1.0 - ease((abs(x) - 0.97) / (margin - 0.97))) * ease((y + 6.0) / 30.0);
    seen *= mix(1.0, edges, e);
    return colour * half(seen);
}
