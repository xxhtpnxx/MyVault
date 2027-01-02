#include "Dehaze.h"
#include <stddef.h>
#include <vector>
#include <algorithm>
#include <cmath>
using std::vector; using std::min; using std::max;
typedef vector<float> F;

static float unit(float v) { return min(max(v, 0.f), 1.f); }

static F mean(const F &a, int w, int h, int r) {
    vector<double> s((size_t)(w + 1) * (h + 1), 0);
    for (int y = 0; y < h; y++) { double row = 0; for (int x = 0; x < w; x++) { row += a[(size_t)y * w + x]; s[(size_t)(y + 1) * (w + 1) + x + 1] = s[(size_t)y * (w + 1) + x + 1] + row; } }
    F o((size_t)w * h);
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        int x0 = max(0, x - r), x1 = min(w, x + r + 1), y0 = max(0, y - r), y1 = min(h, y + r + 1);
        o[(size_t)y * w + x] = (float)((s[(size_t)y1 * (w + 1) + x1] - s[(size_t)y0 * (w + 1) + x1] - s[(size_t)y1 * (w + 1) + x0] + s[(size_t)y0 * (w + 1) + x0]) / ((double)(x1 - x0) * (y1 - y0)));
    }
    return o;
}
// Giá trị nhỏ nhất trong ô vuông bán kính r.
static F lowest(const F &a, int w, int h, int r) {
    F t((size_t)w * h), o((size_t)w * h);
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) { float m = 9; for (int i = max(0, x - r); i <= min(w - 1, x + r); i++) m = min(m, a[(size_t)y * w + i]); t[(size_t)y * w + x] = m; }
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) { float m = 9; for (int j = max(0, y - r); j <= min(h - 1, y + r); j++) m = min(m, t[(size_t)j * w + x]); o[(size_t)y * w + x] = m; }
    return o;
}

float HTPNDehaze(uint8_t *px, int w, int h, int st, int level) {
    if (!px || level <= 0 || w < 8 || h < 8) return 0;
    double k = min(1.0, 480.0 / max(w, h));
    int sw = max(1, (int)lround(w * k)), sh = max(1, (int)lround(h * k));
    size_t n = (size_t)sw * sh;
    F c[3] = { F(n), F(n), F(n) }, lo(n), g(n), sat(n);
    double before = 0;
    for (int y = 0; y < sh; y++) for (int x = 0; x < sw; x++) {
        int x0 = (int)((int64_t)x * w / sw), x1 = max(x0 + 1, (int)((int64_t)(x + 1) * w / sw)), y0 = (int)((int64_t)y * h / sh), y1 = max(y0 + 1, (int)((int64_t)(y + 1) * h / sh));
        double v[3] = { 0, 0, 0 }, m = 255.0 * (x1 - x0) * (y1 - y0);
        for (int j = y0; j < y1; j++) for (int i = x0; i < x1; i++) for (int q = 0; q < 3; q++) v[q] += px[(size_t)j * st + (size_t)i * 4 + q];
        size_t t = (size_t)y * sw + x;
        for (int q = 0; q < 3; q++) c[q][t] = (float)(v[q] / m);
        float mx = max(c[0][t], max(c[1][t], c[2][t])); lo[t] = min(c[0][t], min(c[1][t], c[2][t]));
        sat[t] = (mx - lo[t]) / max(mx, 0.02f);
        g[t] = 0.299f * c[0][t] + 0.587f * c[1][t] + 0.114f * c[2][t];
        before += (c[0][t] + c[1][t] + c[2][t]) / 3;
    }
    before /= n;

    F D = lowest(lo, sw, sh, 5), sky(n);
    for (size_t t = 0; t < n; t++) sky[t] = unit((D[t] - 0.66f) / 0.16f) * unit((0.22f - sat[t]) / 0.1f); // trời, mảng trắng: không đụng tới
    // Màu của lớp mờ: lấy ở chỗ đục nhất.
    vector<int> id(n); for (size_t t = 0; t < n; t++) id[t] = (int)t;
    size_t top = min(n, max((size_t)20, n / 200));
    std::nth_element(id.begin(), id.begin() + (top - 1), id.end(), [&](int a, int b) { return D[a] > D[b]; });
    float A[3]; for (int q = 0; q < 3; q++) { double s = 0; for (size_t i = 0; i < top; i++) s += c[q][id[i]]; A[q] = min(1.f, max(0.75f, (float)(s / top))); }

    float s = level == 2 ? 0.45f : level == 3 ? 0.65f : level >= 4 ? 0.85f : 0;
    if (level == 1) {
        // Ảnh trong thì vùng có chi tiết nào cũng có chỗ gần đen; bị mờ thì không. Tường trơn không tính, vì vốn không có chỗ đen.
        int q = max(4, min(sw, sh) / 16); F wide = lowest(lo, sw, sh, q), sq(n); double m = 0, run = 0;
        for (size_t t = 0; t < n; t++) sq[t] = g[t] * g[t];
        F m1 = mean(g, sw, sh, q), m2 = mean(sq, sw, sh, q);
        vector<std::pair<float, float>> z;
        for (size_t t = 0; t < n; t++) { float e = unit((sqrtf(max(0.f, m2[t] - m1[t] * m1[t])) - 0.06f) / 0.08f) * (1 - sky[t]); if (e > 0) { z.push_back(std::make_pair(wide[t], e)); m += e; } }
        std::sort(z.begin(), z.end());
        float veil = 0; // mốc 80%: chỉ cần một phần ảnh bị mờ là nhận ra
        if (m > n * 0.03) for (auto &i : z) { run += i.second; veil = i.first; if (run >= 0.8 * m) break; }
        s = min(0.65f, (veil - 0.22f) * 4);
        if (s < 0.13f) s = 0;
    }
    if (s < 0.05f) return 0;

    F r(n), T(n); for (size_t t = 0; t < n; t++) r[t] = min(c[0][t] / A[0], min(c[1][t] / A[1], c[2][t] / A[2]));
    F DA = lowest(r, sw, sh, 5);
    for (size_t t = 0; t < n; t++) T[t] = 1 - s * min(1.f, DA[t]) * (1 - sky[t]);
    int R = max(6, min(sw, sh) * 22 / 360);
    F gg(n), gt(n); for (size_t t = 0; t < n; t++) { gg[t] = g[t] * g[t]; gt[t] = g[t] * T[t]; }
    F mg = mean(g, sw, sh, R), mt = mean(T, sw, sh, R), a = mean(gt, sw, sh, R), b = mean(gg, sw, sh, R);
    for (size_t t = 0; t < n; t++) { float al = (a[t] - mg[t] * mt[t]) / (b[t] - mg[t] * mg[t] + 1e-3f); b[t] = mt[t] - al * mg[t]; a[t] = al; }
    a = mean(a, sw, sh, R); b = mean(b, sw, sh, R);

    // Khử mờ làm ảnh tối đi, nên bù sáng lại một phần.
    double after = 0;
    for (size_t t = 0; t < n; t++) { float tr = min(1.f, max(0.38f, a[t] * g[t] + b[t])); for (int q = 0; q < 3; q++) after += unit((c[q][t] - A[q]) / tr + A[q]) / 3; }
    after = max(after / n, 0.05);
    float gm = before > 0.02 ? (float)min(1.0, max(0.72, log(before * 0.94) / log(min(after, 0.98)))) : 1;
    float lut[1025]; for (int i = 0; i <= 1024; i++) lut[i] = powf(i / 1024.f, gm);

    for (int y = 0; y < h; y++) {
        float v = min(max((y + 0.5f) * sh / h - 0.5f, 0.f), sh - 1.f); int Y = (int)v, Y2 = min(Y + 1, sh - 1); v -= Y;
        uint8_t *p = px + (size_t)y * st;
        for (int x = 0; x < w; x++, p += 4) {
            float u = min(max((x + 0.5f) * sw / w - 0.5f, 0.f), sw - 1.f); int X = (int)u, X2 = min(X + 1, sw - 1); u -= X;
            size_t i0 = (size_t)Y * sw + X, i1 = (size_t)Y * sw + X2, i2 = (size_t)Y2 * sw + X, i3 = (size_t)Y2 * sw + X2;
            float al = (a[i0] * (1 - u) + a[i1] * u) * (1 - v) + (a[i2] * (1 - u) + a[i3] * u) * v, be = (b[i0] * (1 - u) + b[i1] * u) * (1 - v) + (b[i2] * (1 - u) + b[i3] * u) * v;
            float tr = min(1.f, max(0.38f, al * (0.299f * p[0] + 0.587f * p[1] + 0.114f * p[2]) / 255 + be));
            for (int q = 0; q < 3; q++) {
                float z = unit((p[q] / 255.f - A[q]) / tr + A[q]) * 1024; int i = min((int)z, 1023); z -= i;
                p[q] = (uint8_t)((lut[i] * (1 - z) + lut[i + 1] * z) * 255 + 0.5f);
            }
        }
    }
    return s;
}
