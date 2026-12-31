//
//  MatteKernels.swift
//  Greenroom
//
//  The Metal source of `MatteGPU`'s kernels.
//

enum MatteKernels {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    constexpr sampler bilinear(filter::linear, address::clamp_to_edge, coord::normalized);

    static float2 uvOf(uint2 p, texture2d<float, access::write> out) {
        return (float2(p) + 0.5) / float2(out.get_width(), out.get_height());
    }

    // The average of the source's pixels under one pixel of the smaller picture (16 taps, each a bilinear one).
    static float4 average(texture2d<float> source, float2 uv, float2 step) {
        float4 sum = 0;
        for (int y = 0; y < 4; y++)
            for (int x = 0; x < 4; x++)
                sum += source.sample(bilinear, uv + (float2(x, y) - 1.5) * step / 4);
        return sum / 16;
    }

    kernel void shrink(texture2d<float> source [[texture(0)]], texture2d<float, access::write> out [[texture(1)]],
                       uint2 p [[thread_position_in_grid]]) {
        out.write(average(source, uvOf(p, out), 1.0 / float2(out.get_width(), out.get_height())), p);
    }

    // guide: the picture small. rough: r the coarse mask (steadied where nothing moved), g brightness, b the mask's
    // lowest and a its highest close by (the fit may not leave them).
    kernel void prepare(texture2d<float> source [[texture(0)]], texture2d<float> coarse [[texture(1)]],
                        texture2d<float> before [[texture(2)]], texture2d<float, access::write> guide [[texture(3)]],
                        texture2d<float, access::write> rough [[texture(4)]], constant float &steady [[buffer(0)]],
                        uint2 p [[thread_position_in_grid]]) {
        float2 texel = 1.0 / float2(guide.get_width(), guide.get_height());
        float2 uv = uvOf(p, guide);
        float3 colour = average(source, uv, texel).rgb;
        float m = coarse.sample(bilinear, uv).r, low = m, high = m;
        float2 reach = 1.5 / float2(max(2u, coarse.get_width()), max(2u, coarse.get_height()));
        for (int y = -1; y <= 1; y++)
            for (int x = -1; x <= 1; x++) {
                float v = coarse.sample(bilinear, uv + float2(x, y) * reach).r;
                low = min(low, v); high = max(high, v);
            }
        float luma = dot(colour, float3(0.299, 0.587, 0.114));
        float holding = 0;
        if (steady > 0) {
            float moved = 0;
            for (int y = -1; y <= 1; y++)
                for (int x = -1; x <= 1; x++) {
                    int2 q = clamp(int2(p) + int2(x, y) * 3, int2(0), int2(before.get_width() - 1, before.get_height() - 1));
                    float then = before.read(uint2(q)).g;
                    float now = dot(source.sample(bilinear, uv + float2(x, y) * 3 * texel).rgb, float3(0.299, 0.587, 0.114));
                    if (x == 0 && y == 0) now = luma;
                    moved = max(moved, abs(now - then));
                }
            float still = 1 - smoothstep(0.03, 0.08, moved);
            float was = before.read(p).r;
            if (abs(was - m) < 0.6) { holding = steady * still; m = mix(m, was, holding); }
        }
        guide.write(float4(colour, holding), p);
        rough.write(float4(m, luma, min(low, m), max(high, m)), p);
    }

    // The sums a colour guided filter needs: I, p, I*p and I*I.
    kernel void moments(texture2d<float> guide [[texture(0)]], texture2d<float> rough [[texture(1)]],
                        texture2d<float, access::write> m1 [[texture(2)]], texture2d<float, access::write> m2 [[texture(3)]],
                        texture2d<float, access::write> m3 [[texture(4)]], uint2 p [[thread_position_in_grid]]) {
        float3 i = guide.read(p).rgb;
        float m = rough.read(p).r;
        m1.write(float4(i, m), p);
        m2.write(float4(i * m, i.r * i.r), p);
        m3.write(float4(i.r * i.g, i.r * i.b, i.g * i.g, i.g * i.b), p);
        // b*b does not fit: it is taken as the green's (g and b move together closely enough for an edge).
    }

    kernel void solve(texture2d<float> b1 [[texture(0)]], texture2d<float> b2 [[texture(1)]], texture2d<float> b3 [[texture(2)]],
                      texture2d<float, access::write> ab [[texture(3)]], constant float &epsilon [[buffer(0)]],
                      uint2 p [[thread_position_in_grid]]) {
        float4 one = b1.read(p), two = b2.read(p), three = b3.read(p);
        float3 i = one.rgb;
        float m = one.a;
        float3 cov = two.rgb - i * m;
        float rr = two.a - i.r * i.r + epsilon, rg = three.x - i.r * i.g, rb = three.y - i.r * i.b;
        float gg = three.z - i.g * i.g + epsilon, gb = three.w - i.g * i.b;
        float bb = max(gb * gb / max(gg, 1e-6), three.z - i.g * i.g) + epsilon;
        float3x3 s = float3x3(float3(rr, rg, rb), float3(rg, gg, gb), float3(rb, gb, bb));
        float d = determinant(s);
        float3 a = 0;
        if (abs(d) > 1e-18) {
            float3x3 inv = float3x3(cross(s[1], s[2]), cross(s[2], s[0]), cross(s[0], s[1]));
            a = (transpose(inv) * cov) / d;
        }
        ab.write(float4(a, m - dot(a, i)), p);
    }

    kernel void fit(texture2d<float> source [[texture(0)]], texture2d<float> ab [[texture(1)]], texture2d<float> rough [[texture(2)]],
                    texture2d<float, access::write> out [[texture(3)]], texture2d<float> guide [[texture(4)]], texture2d<float> last [[texture(5)]],
                    uint2 p [[thread_position_in_grid]]) {
        float2 uv = uvOf(p, out);
        float4 k = ab.sample(bilinear, uv);
        float4 r = rough.sample(bilinear, uv);
        float q = clamp(dot(k.rgb, source.read(p).rgb) + k.a, r.b, r.a);
        // The fit leaves a wide soft rim: drawn in to the width of a real edge, hair's included.
        float a = smoothstep(0.08, 0.92, q);
        // Held where nothing moved, so a still edge does not shimmer.
        float was = last.read(p).r;
        if (abs(was - a) < 0.6) a = mix(a, was, guide.sample(bilinear, uv).a);
        out.write(float4(a, 0, 0, 1), p);
    }

    static float2 chroma(float3 c) { return float2(c.r, c.b) / max(c.r + c.g + c.b, 0.03); }

    // With a screen: inside its reach the key alone, against the screen's colour at this place; outside it, the person.
    // k: the tolerance, and how far to plain removal (R67.9: at 1 the reach is the whole frame and no person is read).
    kernel void key(texture2d<float> source [[texture(0)]], texture2d<float> colours [[texture(1)]], texture2d<float> flags [[texture(2)]],
                    texture2d<float> fitted [[texture(3)]], texture2d<float, access::write> out [[texture(4)]],
                    constant float2 &k [[buffer(0)]], uint2 p [[thread_position_in_grid]]) {
        float2 uv = uvOf(p, out);
        float3 c = source.read(p).rgb;
        float3 screen = colours.sample(bilinear, uv).rgb;
        float4 f = flags.sample(bilinear, uv);
        // How much greener than anything else, against the screen's own: the share of the screen in this pixel.
        float excess = c.g - max(c.r, c.b);
        float whole = max(screen.g - max(screen.r, screen.b), 0.04);
        // The same as a share of the pixel's own brightness, so a shadow on the screen is still screen.
        float q = excess / max(c.g, 0.04), qs = whole / max(screen.g, 0.04);
        float away = distance(chroma(c), chroma(screen));
        float share = excess / whole;
        // Against the colour at this very place the screen strays little, so clothes of a near green still differ.
        float near = min(k.x, 0.042);
        if (away < near) share = max(share, q / qs);
        float alpha = 1 - smoothstep(0.12, 0.88, share);
        if (c.g < 0.06) alpha = 1;                                    // too dark to say
        // Another green, well inside the person, is clothes.
        alpha = max(alpha, smoothstep(0.4, 0.8, f.b) * smoothstep(near, near * 1.5, away) * (1 - k.y));
        alpha = max(alpha, f.g * (1 - k.y));                          // a hole closed in by the person
        float person = fitted.read(p).r;
        // At the screen's own edge, and beyond it, nothing but the person is ever kept.
        out.write(float4(mix(min(person, alpha), alpha, max(smoothstep(0.9, 0.99, f.r), k.y)), 0, 0, 1), p);
    }

    static float undone(constant float *curve, float a) {
        float at = clamp(a, 0.0, 1.0) * 255;
        int i = int(at);
        return mix(curve[i], curve[min(i + 1, 255)], at - i);
    }

    // The mask as it is stored, and the picture with the screen's light taken off the person's edge. Away from the edge
    // the picture is the camera's own.
    kernel void finish(texture2d<float> source [[texture(0)]], texture2d<float> colours [[texture(1)]], texture2d<float> alpha [[texture(2)]],
                       texture2d<float, access::write> picture [[texture(3)]], texture2d<float, access::write> mask [[texture(4)]],
                       constant float *curve [[buffer(0)]], uint2 p [[thread_position_in_grid]]) {
        float a = alpha.read(p).r;
        float4 c = source.read(p);
        int2 last = int2(alpha.get_width() - 1, alpha.get_height() - 1);
        float around = a;
        for (int ring = 3; ring <= 7; ring += 4)
            for (int y = -1; y <= 1; y++)
                for (int x = -1; x <= 1; x++)
                    around = min(around, alpha.read(uint2(clamp(int2(p) + int2(x, y) * ring, int2(0), last))).r);
        if (around < 0.9 && a > 0.01) {
            float3 screen = colours.sample(bilinear, uvOf(p, picture)).rgb;
            float3 own = a < 0.98 ? clamp((c.rgb - (1 - a) * screen) / max(a, 0.3), 0.0, 1.0) : c.rgb;
            float limit = max(own.r, own.b) + 0.01;
            if (own.g > limit) own.g = mix(own.g, limit, 1 - smoothstep(0.7, 0.9, around));
            c.rgb = own;
        }
        picture.write(c, p);
        mask.write(float4(undone(curve, a), 0, 0, 1), p);
    }

    kernel void write(texture2d<float> alpha [[texture(0)]], texture2d<float, access::write> mask [[texture(1)]],
                      constant float *curve [[buffer(0)]], uint2 p [[thread_position_in_grid]]) {
        mask.write(float4(undone(curve, alpha.read(p).r), 0, 0, 1), p);
    }
    """
}
