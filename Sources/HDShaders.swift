// The full-screen visualizations, written in Apple's shading language. The graphics chip works out every
// single pixel of the display, so nothing is ever stretched. macOS compiles this text when it's needed.
enum HDShaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Now { float width, height, scale, time, low, mid, high, loud, classic, shown, count, step, strength; };
    typedef constant float *Row;
    typedef constant float4 *Colors;
    #define INPUT float4 at [[position]], constant Now &n [[buffer(0)]], Colors colors [[buffer(1)]], \\
                  Row levels [[buffer(2)]], Row waves [[buffer(3)]], Row extra [[buffer(4)]], \\
                  texture2d<float> grain [[texture(1)]]

    vertex float4 whole(uint id [[vertex_id]]) { return float4(id == 1 ? 3 : -1, id == 2 ? 3 : -1, 0, 1); }

    // MARK: Tools

    static float3 shade(Colors colors, float place) {
        float at = fract(place) * 6;
        int first = int(at) % 6;
        return mix(colors[first].rgb, colors[(first + 1) % 6].rgb, smoothstep(0.0, 1.0, fract(at)));
    }
    /// A smooth curve through a row of numbers.
    static float curve(Row row, int count, float place) {
        float at = clamp(place, 0.0, 1.0) * (count - 1), f = fract(at);
        int i = int(at);
        float a = row[max(0, i - 1)], b = row[i], c = row[min(count - 1, i + 1)], d = row[min(count - 1, i + 2)];
        return b + 0.5 * f * (c - a + f * (2 * a - 5 * b + 4 * c - d + f * (3 * (b - c) + d - a)));
    }
    static float hash(float2 p) {
        float3 q = fract(float3(p.xyx) * 0.1031);
        q += dot(q, q.yzx + 33.33);
        return fract((q.x + q.y) * q.z);
    }
    typedef texture2d<float> Grain;
    /// Reads four random numbers at once from a small table, and blends them smoothly.
    static float noise(Grain grain, float2 p) {
        constexpr sampler tiles(filter::nearest, address::repeat);
        float2 i = floor(p), f = p - i;
        f = f * f * (3 - 2 * f);
        float4 four = grain.gather(tiles, (i + 1) / 256);
        return mix(mix(four.w, four.z, f.x), mix(four.x, four.y, f.x), f.y);
    }
    static float clouds(Grain grain, float2 p, int octaves) {
        float sum = 0, part = 0.5;
        for (int i = 0; i < octaves; i++) {
            sum += part * noise(grain, p);
            p = float2x2(1.6, 1.2, -1.2, 1.6) * p + 7.3;
            part *= 0.5;
        }
        return sum;
    }
    static float toSegment(float2 p, float2 a, float2 b) {
        float2 pa = p - a, ba = b - a;
        return length(pa - ba * clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0));
    }
    /// How much of a line of this width covers a pixel, with a soft edge of exactly one pixel.
    static float line(float away, float width, float scale) { return saturate((width * 0.5 - away) * scale + 0.5); }
    /// Bright light turns towards white instead of being cut off, and a trace of grain hides steps in dark colours.
    static float4 finish(float3 light, float2 at, constant Now &n) {
        light = max(light, 0.0) * n.shown;
        float most = max(light.r, max(light.g, light.b));
        if (most > 0.8) {
            float kept = 0.8 + 0.2 * (1 - exp(-(most - 0.8) * 2.2));
            light = mix(light * (kept / most), float3(kept), saturate((most - 1) * 0.42));
        }
        return float4(light + (hash(at + fract(n.time) * 61) - 0.5) / 255, 1);
    }

    // MARK: Live lines

    fragment float4 siri(INPUT) {
        float2 p = at.xy / n.scale;
        float y = abs(p.y - n.height / 2), wide = n.width;
        const float homes[6] = {0.50, 0.33, 0.67, 0.20, 0.80, 0.52}, widths[6] = {0.60, 0.46, 0.46, 0.38, 0.38, 0.30};
        const float turns[6] = {6.1, 7.3, 5.4, 8.2, 6.7, 4.6};
        float3 light = 0;
        for (int i = 0; i < 6; i++) {
            float drift = sin(n.time * 6.283 / turns[i] + i * 2.1) * 0.11;
            float x = (p.x / wide - homes[i] - drift) / (widths[i] * 0.5);
            if (abs(x) >= 1) continue;
            float edge = pow(1 - x * x, 2.4) * extra[i] * n.height * 0.46;
            float depth = y / max(edge, 0.001);
            float3 tone = shade(colors, i / 6.0);
            // A clear outline, a body that gets brighter to the middle, and a bit of light around it.
            float inside = saturate((edge - y) * n.scale * 0.35 + 0.5);
            light += tone * inside * (0.16 + 0.50 * pow(saturate(1 - depth), 1.4));
            light += tone * 0.55 * exp(-abs(edge - y) * 0.55) * smoothstep(0.0, 14.0, edge);
            light += tone * 0.10 * exp(-max(0.0, y - edge) / 34) * smoothstep(0.0, 0.2, 1 - abs(x));
        }
        float ends = smoothstep(0.0, 0.12, p.x / wide) * smoothstep(1.0, 0.88, p.x / wide);
        float3 middle = mix(shade(colors, p.x / wide - n.time * 0.2), float3(1), 0.5);
        light += middle * ends * (line(y, 1.6 + n.loud * 1.4, n.scale) + 0.35 * exp(-y / 7)) * (0.45 + 0.55 * n.loud);
        return finish(light, at.xy, n);
    }

    fragment float4 glow(INPUT) {
        float2 p = (at.xy / n.scale - float2(n.width, n.height) / 2) / n.height;
        float t = n.time * 0.11;
        // The colours are pulled into each other, twice.
        float2 bend = float2(clouds(grain, p * 1.5 + float2(t, -t * 0.7), 4), clouds(grain, p * 1.5 + float2(5.2 - t, 1.3 + t), 4)) - 0.47;
        float2 q = p + bend * (0.9 + n.low * 0.35);
        float folds = clouds(grain, q * 2.1 + bend * 1.7 + float2(-t, t * 0.6), 5);
        float3 tone = mix(shade(colors, q.x * 0.33 + bend.y * 0.8 + t * 0.6), shade(colors, q.y * 0.4 - bend.x + 0.4 - t * 0.4), smoothstep(0.35, 0.65, folds));
        float bright = smoothstep(0.24, 0.82, folds), veins = pow(1 - abs(folds * 2 - 1), 9.0);
        float side = saturate(1.15 - length(p * float2(0.62, 1.0)));
        float beat = mix(0.38, 1.25, extra[0] * 0.5 + extra[1] * 0.3 + extra[2] * 0.2);
        return finish(tone * (bright * 1.15 + veins * (0.25 + 0.9 * n.high)) * side * beat, at.xy, n);
    }

    fragment float4 threads(INPUT) {            // waves
        float2 p = at.xy / n.scale;
        const float lengths[4] = {150, 110, 190, 130}, speeds[4] = {3.4, 2.9, 5.2, 4.1};
        float wide = n.width / 440, unit = n.height / 30;
        float3 light = 0;
        for (int i = 0; i < 4; i++) {
            if (abs(p.y - n.height / 2) > 13 * unit * extra[i] + 160) continue;       // nothing reaches this far
            float3 tone = shade(colors, i / 6.0);
            for (int echo = 0; echo < 5; echo++) {
                // Fine lines follow behind each wave.
                float k = 6.283 / (lengths[i] * wide), turn = p.x * k + (n.time - echo * 0.055) * 6.283 / speeds[i] + i;
                float tall = 9.5 * unit * extra[i] * (1 - echo * 0.09);
                float y = n.height / 2 + (sin(turn) + 0.35 * sin(turn * 2 + i)) * tall;
                float slope = (cos(turn) + 0.7 * cos(turn * 2 + i)) * tall * k;
                float away = abs(p.y - y) / sqrt(1 + slope * slope);
                if (echo == 0) light += tone * (line(away, 4.2, n.scale) + 0.33 * exp(-away / 9) + 0.10 * exp(-away / 40));
                else light += tone * line(away, 1.2, n.scale) * (0.55 - echo * 0.11);
            }
        }
        return finish(light, at.xy, n);
    }

    fragment float4 strings(INPUT) {
        float2 p = at.xy / n.scale;
        float3 light = 0;
        for (int i = 0; i < 4; i++) {
            float size = extra[i * 3], place = extra[i * 3 + 1], swing = extra[i * 3 + 2];
            float home = n.height * (0.2 + 0.2 * i), u = p.x / n.width;
            float left = saturate(u / place), right = saturate((1 - u) / (1 - place)), reach = u < place ? left : right;
            float shape = reach * reach * (3 - 2 * reach), slope = size * swing * 6 * reach * (1 - reach) / (n.width * (u < place ? place : 1 - place));
            float ripple = sin(u * 25.13 + n.time * 40) * 0.10 * sin(u * 3.1416);
            float away = abs(p.y - home - size * (swing * shape + ripple * swing)) / sqrt(1 + slope * slope);
            float3 tone = shade(colors, i / 6.0);
            light += tone * (line(away, 3.2, n.scale) + (0.25 + 0.4 * saturate(size / 60)) * exp(-away / 8));
            // Where it swings too fast for the eye, a veil.
            float room = abs(size) * shape;
            light += tone * 0.20 * saturate(size / 40) * saturate((room - abs(p.y - home)) * n.scale * 0.5) * (0.35 + 0.65 * abs(p.y - home) / max(room, 1.0));
        }
        return finish(light, at.xy, n);
    }

    fragment float4 pulse(INPUT) {
        float2 p = at.xy / n.scale;
        const float2 beat[9] = {{-15, 0}, {-10, 3}, {-6, 0}, {-3, -4}, {0, 13}, {4, -11}, {7, 0}, {12, 4}, {17, 0}};
        float wide = n.width / 440, unit = n.height / 30, middle = n.height / 2;
        float3 light = 0;
        // Fine squares, as on the paper.
        float2 square = abs(fract((p - float2(0, middle)) / 45 + 0.5) - 0.5) * 45;
        light += shade(colors, 0.1) * 0.075 * line(min(square.x, square.y), 0.8, n.scale);
        float flat = 1, trail = 0;
        for (int i = 0; i < int(n.count); i++) {
            float x = extra[i * 3], tall = extra[i * 3 + 1];
            float3 tone = shade(colors, extra[i * 3 + 2]);
            float behind = x - p.x;
            trail += behind > 0 ? exp(-behind / (90 * wide)) * tall : 0;
            if (abs(p.x - x) > 22 * wide) continue;
            float away = 1e5;
            for (int s = 0; s < 8; s++)
                away = min(away, toSegment(p, float2(x + beat[s].x * wide, middle - beat[s].y * unit * tall),
                                           float2(x + beat[s + 1].x * wide, middle - beat[s + 1].y * unit * tall)));
            float edge = smoothstep(22 * wide, 17 * wide, abs(p.x - x));
            light += tone * (line(away, 4, n.scale) * 1.2 + (0.5 * exp(-away / 8) + 0.14 * exp(-away / 45)) * edge);
            flat *= 1 - step(abs(p.x - x + wide * -1), 16 * wide);
        }
        float away = abs(p.y - middle);
        light += shade(colors, p.x / n.width * 0.6 + n.time * 0.03) * (line(away, 2.4, n.scale) * flat + 0.3 * exp(-away / 7)) * (0.32 + saturate(trail));
        return finish(light, at.xy, n);
    }

    // MARK: Player classics

    fragment float4 bars(INPUT) {
        float2 p = at.xy / n.scale;
        float count = n.count, pitch = n.width / count, floorLine = n.height * 0.86;
        int bar = clamp(int(p.x / pitch), 0, int(count) - 1);
        float up = floorLine - p.y, dim = 1;
        if (up < 0) { up = -up * 1.15 + 1; dim = 0.26 * saturate(1 - up / (n.height * 0.15)); }      // the reflection
        float room = floorLine * 0.92, tall = max(3.0, extra[bar] * room), cap = extra[128 + bar] * room + 9;
        float half_ = pitch * 0.36, x = p.x - (bar + 0.5) * pitch, round_ = min(half_ * 0.5, 7.0);
        // The outline of the bar, with round corners at the top.
        float2 q = float2(abs(x) - half_ + round_, up - tall + round_);
        float away = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - round_;
        float3 own = shade(colors, (bar + 0.5) / count * 0.98);
        if (n.classic > 0.5) {
            float h = saturate(up / room / 0.95 - 0.25) / 0.75 * 2;
            own = h < 1 ? mix(colors[0].rgb, colors[1].rgb, saturate(h)) : mix(colors[1].rgb, colors[2].rgb, saturate(h - 1));
        }
        float inside = saturate(0.5 - away * n.scale), shine = 0.55 + 0.45 * saturate(up / max(tall, 1.0));
        shine += 0.18 * smoothstep(half_, 0.0, abs(x + half_ * 0.4));
        float3 light = own * inside * shine;
        light += own * 0.22 * exp(-max(away, 0.0) / 9) * (1 - inside) * extra[bar];
        float2 c = abs(float2(x, up - cap)) - float2(half_, 1.6);
        light += float3(0.92) * saturate(0.5 - max(c.x, c.y) * n.scale);
        return finish(light * dim, at.xy, n);
    }

    static float beam(Row wave, float2 p, constant Now &n, float tall) {
        float u0 = p.x / n.width, y0 = curve(wave, 256, u0) * tall, rise = (curve(wave, 256, u0 + 3 / n.width) * tall - y0) / 3;
        float rough = abs(n.height / 2 - y0 - p.y) / sqrt(1 + rise * rise);
        if (rough > 45) return rough;
        // Close by, the nearest of a few short pieces, so steep parts stay as thick as flat ones.
        float best = 1e5, step_ = 1.6;
        float2 before = 0;
        for (int i = -4; i <= 4; i++) {
            float x = p.x + i * step_, u = x / n.width;
            float2 here = float2(x, n.height / 2 - curve(wave, 256, u) * tall * min(1.0, min(u, 1 - u) * 12));
            if (i > -4) best = min(best, toSegment(p, before, here));
            before = here;
        }
        return best;
    }

    fragment float4 scope(INPUT) {
        float2 p = at.xy / n.scale;
        float tall = n.height * 0.40 * (0.12 + n.loud * 0.88);
        float3 tone = n.classic > 0.5 ? colors[0].rgb : shade(colors, p.x / n.width * 0.8 + n.time * 0.06);
        float2 grid = abs(fract((p - float2(n.width, n.height) / 2) / (n.height / 10) + 0.5) - 0.5) * (n.height / 10);
        float3 light = tone * 0.07 * line(min(grid.x, grid.y), 0.8, n.scale);
        float away = beam(waves, p, n, tall);
        light += tone * (0.45 * exp(-away / 7) + 0.12 * exp(-away / 38)) + mix(tone, float3(1), 0.55) * line(away, 3.4, n.scale);
        // What the tube still shows of the moments before.
        for (int past = 1; past < 5; past++) {
            Row wave = waves + past * 256;
            float u = p.x / n.width, e = 2 / n.width, ends = min(1.0, min(u, 1 - u) * 12) * tall;
            float y = curve(wave, 256, u) * ends, slope = (curve(wave, 256, u + e) * ends - y) / 2;
            float d = abs(n.height / 2 - y - p.y) / sqrt(1 + slope * slope);
            light += tone * line(d, 1.8, n.scale) * 0.42 * pow(0.68, float(past));
        }
        return finish(light, at.xy, n);
    }

    fragment float4 ocean(INPUT) {
        float2 p = at.xy / n.scale;
        float u = p.x / n.width, y = abs(p.y - n.height / 2), room = n.height * 0.46;
        float3 light = 0;
        for (int layer = 3; layer >= 0; layer--) {
            Row row = extra + layer * 64;
            float top = max(0.0, curve(row, 64, u)) * room + 1;
            if (y > top + 70) continue;
            float near = max(0.0, curve(row, 64, u + 2 / n.width)) * room + 1;
            float slope = (near - top) / 2, away = (top - y) / sqrt(1 + slope * slope);
            float3 tone = shade(colors, layer / 6.0 + n.time * 0.02);
            float inside = saturate(away * n.scale + 0.5), depth = saturate(y / top);
            light += tone * inside * (0.10 + 0.34 * pow(depth, 2.2)) * (1 - layer * 0.13);
            // Rings of the same shape, further and further in.
            float ring = abs(fract(depth * 5 - n.time * 0.35) - 0.5) / 5 * top;
            light += tone * inside * 0.16 * line(ring, 1.3, n.scale) * smoothstep(0.1, 0.9, depth);
            light += tone * (line(abs(away), 2.4, n.scale) * 0.95 + 0.25 * exp(-abs(away) / 10)) * (1 - layer * 0.18);
        }
        // Mist above and below.
        float mist = clouds(grain, float2(u * 5 - n.time * 0.12, p.y / n.height * 4 + n.time * 0.05), 3);
        light += shade(colors, u * 0.5 + n.time * 0.02) * 0.16 * smoothstep(0.35, 0.8, mist) * (0.3 + n.low);
        return finish(light, at.xy, n);
    }

    fragment float4 fire(INPUT) {
        float2 p = at.xy / n.scale;
        float u = p.x / n.width, x = (p.x - n.width / 2) / n.height, y = 1 - p.y / n.height, t = n.time;
        // Deep notes burn in the middle, high ones at both sides.
        float fuel = curve(extra, 64, u), tall = 0.16 + 0.95 * fuel;
        float2 q = float2(x * 6.5, y * 2.7 - t * 1.9);
        float bend = clouds(grain, q * 0.8 + float2(0, -t * 0.4), 3) - 0.44;
        q.x += bend * (0.8 + y * 3.0);
        float body = clouds(grain, q * float2(1.3, 0.9) + float2(bend, t * -0.35), 6);
        float high = y / tall;
        float heat = 0.70 - high * 0.56 + (body - 0.47) * (1.7 + 1.9 * smoothstep(0.0, 0.7, high));
        heat = saturate(heat) * smoothstep(1.5, 0.7, high);
        heat = mix(heat, heat * heat * (3 - 2 * heat), 0.6);
        float3 a = n.classic > 0.5 ? float3(0.45, 0.04, 0) : colors[0].rgb * 0.45, b = n.classic > 0.5 ? float3(1, 0.30, 0) : colors[1].rgb,
               c = n.classic > 0.5 ? float3(1, 0.78, 0.12) : colors[2].rgb, d = float3(1, 0.97, 0.88);
        float3 light = heat < 0.28 ? a * (heat / 0.28) : heat < 0.55 ? mix(a, b, (heat - 0.28) / 0.27)
            : heat < 0.82 ? mix(b, c, (heat - 0.55) / 0.27) : mix(c, d, saturate((heat - 0.82) / 0.2));
        light += b * 0.16 * exp(-max(0.0, high - 0.4) * 1.9) * (0.4 + n.low);
        // Sparks
        for (int i = 0; i < 2; i++) {
            float size = 26 - i * 9;
            float2 s = float2(x * size + sin(y * 9 + t * 1.3 + i * 4) * 0.6, y * size * 0.62 - t * (3.6 + i * 1.7)), cell = floor(s);
            float luck = hash(cell + i * 71);
            if (luck < 0.90 - n.low * 0.06) continue;
            float2 spot = fract(s) - 0.5 - (float2(hash(cell + 3.1), hash(cell + 8.7)) - 0.5) * 0.6;
            float away = length(spot * float2(1, 1.6)) * n.height / size;
            light += mix(c, d, 0.4) * (saturate(1.9 - away) + 0.3 * exp(-away / 4)) * smoothstep(1.05, 0.2, y / (tall + 0.35)) * smoothstep(0.02, 0.1, y);
        }
        return finish(light, at.xy, n);
    }

    fragment float4 battery(INPUT) {
        float2 p = (at.xy / n.scale - float2(n.width, n.height) / 2) / n.height;
        float t = n.time, far = length(p), angle = atan2(p.y, p.x);
        float petals = cos(angle * 5 + t * 0.9 + sin(far * 5 - t * 1.4) * 2.2);
        float finer = cos(angle * 10 - t * 0.7 + sin(far * 9 + t) * 1.8);
        float ripple = sin(far * (17 - n.low * 4) - t * 3.2 + petals * 0.8);
        float value = max(0.0, petals * 0.50 + ripple * 0.50 + finer * 0.22);
        float3 tone = shade(colors, far * 0.55 - t * 0.12 + petals * 0.07), light = tone * value * value * (0.16 + n.loud * 1.25);
        // A crisp line along the edge of every petal.
        float field = petals * 0.50 + ripple * 0.50 + finer * 0.22 - 0.34, slope = max(length(float2(dfdx(field), dfdy(field))) * n.scale, 1e-5);
        light += mix(tone, float3(1), 0.35) * line(abs(field) / slope, 1.7, n.scale) * (0.16 + 0.75 * n.loud) * smoothstep(0.03, 0.12, far);
        light *= smoothstep(1.25, 0.35, far);
        light += mix(tone, float3(1), 0.7) * (exp(-far * (20 - n.low * 11)) * (0.25 + 1.2 * n.low));
        return finish(light, at.xy, n);
    }

    // MARK: Alchemy

    // First the light of before is stirred, and new light is added. Then it's shown with sharp lines on top.
    // The loop in the middle is a ribbon of small triangles, bright along its centre.
    struct Ribbon { float4 at [[position]]; float across, place; };
    static float2 knot(float a, constant Now &n) {
        float reach = n.height * (0.09 + 0.30 * n.low);
        return float2(cos(a * 3 + n.time * 2) * 1.7, sin(a * 2 - n.time * 1.5)) * reach;
    }
    vertex Ribbon ribbon(uint id [[vertex_id]], constant Now &n [[buffer(0)]]) {
        float a = (id / 2) / 480.0 * 6.2831853, side = id % 2 == 0 ? -1 : 1, room = 26;
        float2 here = knot(a, n), ahead = knot(a + 0.004, n) - knot(a - 0.004, n);
        float2 off = float2(-ahead.y, ahead.x) / max(length(ahead), 1e-4) * side * room;
        float2 p = (here + off) / float2(n.width, n.height) * 2;
        return { float4(p, 0, 1), side * room, a / 6.2831853 };
    }
    fragment float4 loop(Ribbon in [[stage_in]], constant Now &n [[buffer(0)]], Colors colors [[buffer(1)]]) {
        float d = abs(in.across);
        float3 light = shade(colors, in.place * 2 + n.time * 0.2) * (line(d, 2.4, n.scale) + 0.16 * exp(-d / 6) * smoothstep(26.0, 16.0, d));
        return float4(light * saturate(n.low * 1.6) * (0.12 + n.loud * 0.88) * n.shown * n.strength, 0);
    }
    static float3 fresh(float2 p, constant Now &n, Colors colors, Row waves, float width, float spread) {
        float u = p.x / n.width, tall = n.height * 0.34 * n.loud, e = 2 / n.width;
        float y = curve(waves, 256, u) * tall, slope = (curve(waves, 256, u + e) * tall - y) / 2, flat = sqrt(1 + slope * slope);
        float a = abs(p.y - n.height / 2 - y) / flat, b = abs(p.y - n.height / 2 + y) / flat;
        float3 light = shade(colors, u + n.time * 0.11) * (line(a, width, n.scale) + spread * exp(-a / 6));
        light += shade(colors, u + 0.5 - n.time * 0.07) * (line(b, width, n.scale) + spread * exp(-b / 6));
        return light * (0.12 + n.loud * 0.88);
    }
    fragment float4 stir(INPUT, texture2d<float> trail [[texture(0)]]) {
        constexpr sampler soft(filter::linear, address::clamp_to_edge);
        float2 p = at.xy / n.scale, size = float2(n.width, n.height), c = (p - size / 2) / n.height;
        float turn = 0.010 * n.step * sin(n.time * 0.31);
        float2 from = float2x2(cos(turn), sin(turn), -sin(turn), cos(turn)) * c * (1 - 0.011 * n.step);
        from += 0.0030 * n.step * (0.7 + n.low) * float2(sin(c.y * 9 + n.time * 1.3) + 0.5 * sin(c.y * 21 - n.time), sin(c.x * 8 + n.time * 1.7) + 0.5 * cos(c.x * 19 + n.time * 0.8));
        float3 old = trail.sample(soft, (from * n.height + size / 2) / size).rgb;
        return float4(min(old * pow(0.962, n.step) + fresh(p, n, colors, waves, 2.2, 0.05) * 0.36 * n.step, 3.0), 1);
    }
    fragment float4 alchemy(INPUT, texture2d<float> trail [[texture(0)]]) {
        constexpr sampler soft(filter::linear, address::clamp_to_edge);
        float2 p = at.xy / n.scale;
        float3 light = trail.sample(soft, p / float2(n.width, n.height)).rgb;
        return finish(light * 1.25 + fresh(p, n, colors, waves, 2.2, 0.16), at.xy, n);
    }
    """
}
