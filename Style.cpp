#include "Style.h"
#include <algorithm>
#include <cmath>
using std::min; using std::max;

struct Style {
    const char *name;
    float ex, co, sa, vi; // sáng, tương phản, bão hoà, độ tươi (màu nhạt tăng nhiều hơn màu đậm)
    float wa, ti;         // ấm(+)/mát(-), hồng(+)/xanh lá(-)
    float sh, hi, fa;     // nâng vùng tối, hạ vùng sáng, bạc màu
    float gr, bl;         // đậm thêm riêng xanh lá, xanh dương
    float ss[4], sl[4];   // màu phủ vùng tối, vùng sáng: r, g, b, độ phủ
};
static const Style kStyles[HTPNStyleCount] = {
    { "Phòng sáng", 0.16f, 0.06f, 0.f, 0.18f, 0.f, 0.f, 0.35f, 0.f, 0.f, 0.f, 0.f, { 0.f, 0.f, 0.f, 0.f }, { 0.f, 0.f, 0.f, 0.f } },
    { "Tường trắng", 0.13f, 0.1f, 0.f, 0.1f, -0.45f, 0.f, 0.25f, 0.f, 0.f, 0.f, 0.f, { 0.f, 0.f, 0.f, 0.f }, { 0.f, 0.f, 0.f, 0.f } },
    { "Sàn gỗ ấm", 0.07f, 0.16f, 0.f, 0.32f, 0.45f, 0.f, 0.2f, 0.f, 0.f, 0.f, 0.f, { 0.f, 0.f, 0.f, 0.f }, { 0.f, 0.f, 0.f, 0.f } },
    { "Nắng sớm", 0.13f, 0.f, 0.f, 0.22f, 0.75f, 0.f, 0.28f, 0.f, 0.f, 0.f, 0.f, { 0.f, 0.f, 0.f, 0.f }, { 1.f, 0.9f, 0.68f, 0.16f } },
    { "Căn hộ sang", 0.02f, 0.34f, -0.1f, 0.15f, -0.12f, 0.f, 0.f, 0.2f, 0.f, 0.f, 0.f, { 0.f, 0.f, 0.f, 0.f }, { 0.f, 0.f, 0.f, 0.f } },
    { "Trong veo", 0.11f, 0.24f, 0.f, 0.35f, -0.3f, 0.f, 0.f, 0.f, 0.f, 0.f, 0.25f, { 0.f, 0.f, 0.f, 0.f }, { 0.f, 0.f, 0.f, 0.f } },
    { "Tự nhiên", 0.05f, 0.1f, 0.f, 0.16f, 0.f, 0.f, 0.15f, 0.f, 0.f, 0.f, 0.f, { 0.f, 0.f, 0.f, 0.f }, { 0.f, 0.f, 0.f, 0.f } },
    { "Bếp sạch", 0.17f, 0.2f, 0.f, 0.28f, -0.35f, 0.06f, 0.22f, 0.f, 0.f, 0.f, 0.f, { 0.f, 0.f, 0.f, 0.f }, { 0.f, 0.f, 0.f, 0.f } },
    { "Tươi", 0.f, 0.24f, 0.07f, 0.62f, 0.f, 0.f, 0.f, 0.f, 0.f, 0.f, 0.f, { 0.f, 0.f, 0.f, 0.f }, { 0.f, 0.f, 0.f, 0.f } },
    { "Tươi ấm", 0.f, 0.22f, 0.07f, 0.6f, 0.75f, 0.f, 0.f, 0.f, 0.f, 0.f, 0.f, { 0.f, 0.f, 0.f, 0.f }, { 0.f, 0.f, 0.f, 0.f } },
    { "Tươi mát", 0.f, 0.24f, 0.07f, 0.6f, -0.75f, 0.f, 0.f, 0.f, 0.f, 0.f, 0.f, { 0.f, 0.f, 0.f, 0.f }, { 0.f, 0.f, 0.f, 0.f } },
    { "Rực rỡ", 0.04f, 0.36f, 0.26f, 0.85f, 0.f, 0.f, 0.f, 0.f, 0.f, 0.f, 0.f, { 0.f, 0.f, 0.f, 0.f }, { 0.f, 0.f, 0.f, 0.f } },
    { "Hoàng hôn", 0.f, 0.18f, 0.f, 0.4f, 1.25f, 0.22f, 0.f, 0.f, 0.f, 0.f, 0.f, { 0.f, 0.f, 0.f, 0.f }, { 1.f, 0.72f, 0.42f, 0.14f } },
    { "Kem sữa", 0.13f, -0.1f, -0.2f, 0.f, 0.4f, 0.f, 0.25f, 0.f, 0.07f, 0.f, 0.f, { 0.f, 0.f, 0.f, 0.f }, { 0.f, 0.f, 0.f, 0.f } },
    { "Xanh cây", 0.05f, 0.18f, 0.f, 0.3f, -0.1f, 0.f, 0.f, 0.f, 0.f, 0.65f, 0.f, { 0.f, 0.f, 0.f, 0.f }, { 0.f, 0.f, 0.f, 0.f } },
    { "Trời xanh", 0.05f, 0.2f, 0.f, 0.25f, -0.3f, 0.f, 0.f, 0.f, 0.f, 0.f, 0.75f, { 0.f, 0.f, 0.f, 0.f }, { 0.f, 0.f, 0.f, 0.f } },
    { "Điện ảnh", 0.f, 0.3f, -0.06f, 0.2f, 0.f, 0.f, 0.f, 0.15f, 0.f, 0.f, 0.f, { 0.05f, 0.34f, 0.42f, 0.2f }, { 1.f, 0.72f, 0.45f, 0.13f } },
    { "Phim cũ", 0.f, 0.06f, -0.24f, 0.f, 0.6f, 0.f, 0.f, 0.f, 0.12f, 0.f, 0.f, { 0.28f, 0.2f, 0.36f, 0.12f }, { 0.f, 0.f, 0.f, 0.f } },
    { "Gắt mạnh", 0.f, 0.68f, -0.05f, 0.22f, 0.f, 0.f, -0.1f, 0.f, 0.f, 0.f, 0.f, { 0.f, 0.f, 0.f, 0.f }, { 0.f, 0.f, 0.f, 0.f } },
    { "Đen trắng", 0.f, 0.38f, -1.f, 0.f, 0.f, 0.f, 0.1f, 0.f, 0.f, 0.f, 0.f, { 0.f, 0.f, 0.f, 0.f }, { 0.f, 0.f, 0.f, 0.f } },
};

const char *HTPNStyleName(int s) { return s >= 1 && s <= HTPNStyleCount ? kStyles[s - 1].name : "Gốc"; }

static inline float clamp01(float v) { return min(max(v, 0.f), 1.f); }

void HTPNApplyStyle(uint8_t *px, int w, int h, int st, int style, float amount) {
    if (!px || style < 1 || style > HTPNStyleCount || amount <= 0) return;
    const Style &p = kStyles[style - 1];
    amount = min(amount, 1.f);
    const int N = 2048;
    static thread_local float tone[N + 1], vib[N + 1];
    for (int i = 0; i <= N; i++) {
        float t = (float)i / N, n = powf(t, 1 / (1 + 1.3f * max(p.ex, 0.f)));
        n += p.sh * 1.1f * n * powf(1 - n, 3);
        n -= p.hi * n * n * n * (1 - n);
        float s = n * n * (3 - 2 * n);
        n += p.co >= 0 ? p.co * (s - n) * 1.15f : p.co * (n - 0.5f) * 0.9f;
        tone[i] = clamp01(n);
        vib[i] = powf(1 - t, 1.2f) * clamp01((t - 0.05f) / 0.12f);
    }
    const float m[3] = { 1 + 0.075f * p.wa + 0.03f * p.ti, 1 - 0.045f * p.ti, 1 - 0.105f * p.wa + 0.02f * p.ti };
    for (int y = 0; y < h; y++) {
        uint8_t *q = px + (size_t)y * st;
        for (int x = 0; x < w; x++, q += 4) {
            float c[3], o[3] = { q[0] / 255.f, q[1] / 255.f, q[2] / 255.f };
            for (int i = 0; i < 3; i++) c[i] = o[i] * m[i];
            float L = 0.299f * c[0] + 0.587f * c[1] + 0.114f * c[2], f = clamp01(L) * N; int k = min((int)f, N - 1); f -= k;
            float r = (tone[k] * (1 - f) + tone[k + 1] * f) / max(L, 0.02f);
            for (int i = 0; i < 3; i++) c[i] *= r;
            L = 0.299f * c[0] + 0.587f * c[1] + 0.114f * c[2];
            float mx = max(c[0], max(c[1], c[2])), mn = min(c[0], min(c[1], c[2])), S = (mx - mn) / max(mx, 0.02f), d = max(mx - mn, 1e-4f);
            float s = 1 + p.sa + p.vi * vib[(int)(clamp01(S) * N)];
            if (p.gr > 0) s += p.gr * clamp01((c[1] - max(c[0] * 0.97f, c[2])) / d * 1.6f + (c[1] > c[2] ? 0.25f : 0)) * clamp01(S * 3);
            if (p.bl > 0 && c[2] >= c[1] * 0.9f) s += p.bl * clamp01((c[2] - c[0]) / d) * clamp01(S * 3);
            s = max(s, 0.f);
            float l = clamp01(L), a = (1 - l) * (1 - l) * p.ss[3], b = l * l * p.sl[3];
            for (int i = 0; i < 3; i++) {
                float z = L + (c[i] - L) * s;
                if (a > 0) z = z * (1 - a) + (p.ss[i] * 0.55f + z * 0.45f) * a;
                if (b > 0) z = z * (1 - b) + p.sl[i] * (0.35f + 0.9f * L) * b;
                z = p.fa + z * (1 - 1.25f * p.fa);
                if (z > 0.9f) z = 0.9f + 0.1f * tanhf((z - 0.9f) / 0.1f); // không để cháy
                q[i] = (uint8_t)(clamp01(o[i] + (clamp01(z) - o[i]) * amount) * 255 + 0.5f);
            }
        }
    }
}
