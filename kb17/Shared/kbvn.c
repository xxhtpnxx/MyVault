// Bộ gõ tiếng Việt Telex / VNI
// Mỗi chữ cái được tách thành: chữ gốc (a–z), dấu phụ (mũ / trăng / móc / gạch đ), thanh (sắc huyền hỏi ngã nặng), hoa/thường.
// Mỗi phím: phân tích âm tiết (phụ âm đầu + nguyên âm + phụ âm cuối), chỉ biến đổi khi âm tiết hợp lệ
// (gõ tiếng Anh như "facebook", "class" không bị thêm dấu), rồi đặt lại thanh đúng vị trí.
#include "kbvn.h"
#include <string.h>

enum { M_NONE = 0, M_HAT = 1, M_BREVE = 2, M_HORN = 3, M_STROKE = 4 };

typedef struct { char base; char mod; char tone; char upper; uint32_t raw; } VC;   // raw ≠ 0: ký tự không phải chữ

// 12 nhóm nguyên âm × 6 thanh (không, sắc, huyền, hỏi, ngã, nặng)
static const char *kGroups[12][2] = {
    { "aáàảãạ", "AÁÀẢÃẠ" }, { "ăắằẳẵặ", "ĂẮẰẲẴẶ" }, { "âấầẩẫậ", "ÂẤẦẨẪẬ" },
    { "eéèẻẽẹ", "EÉÈẺẼẸ" }, { "êếềểễệ", "ÊẾỀỂỄỆ" }, { "iíìỉĩị", "IÍÌỈĨỊ" },
    { "oóòỏõọ", "OÓÒỎÕỌ" }, { "ôốồổỗộ", "ÔỐỒỔỖỘ" }, { "ơớờởỡợ", "ƠỚỜỞỠỢ" },
    { "uúùủũụ", "UÚÙỦŨỤ" }, { "ưứừửữự", "ƯỨỪỬỮỰ" }, { "yýỳỷỹỵ", "YÝỲỶỸỴ" },
};
static const char kGBase[12] = { 'a', 'a', 'a', 'e', 'e', 'i', 'o', 'o', 'o', 'u', 'u', 'y' };
static const char kGMod[12]  = { M_NONE, M_BREVE, M_HAT, M_NONE, M_HAT, M_NONE, M_NONE, M_HAT, M_HORN, M_NONE, M_HORN, M_NONE };

static uint32_t gTab[12][2][6];
static int gInit = 0;

static int utf8_decode(const char *s, uint32_t *out, int max) {
    const unsigned char *p = (const unsigned char *)s;
    int n = 0;
    while (*p && n < max) {
        uint32_t c;
        if (*p < 0x80) c = *p++;
        else if ((*p & 0xE0) == 0xC0) { c = (uint32_t)(*p & 0x1F) << 6 | (p[1] & 0x3F); p += 2; }
        else if ((*p & 0xF0) == 0xE0) { c = (uint32_t)(*p & 0x0F) << 12 | (uint32_t)(p[1] & 0x3F) << 6 | (p[2] & 0x3F); p += 3; }
        else { c = (uint32_t)(*p & 0x07) << 18 | (uint32_t)(p[1] & 0x3F) << 12 | (uint32_t)(p[2] & 0x3F) << 6 | (p[3] & 0x3F); p += 4; }
        out[n++] = c;
    }
    return n;
}

static void init_tables(void) {
    if (gInit) return;
    for (int g = 0; g < 12; g++)
        for (int u = 0; u < 2; u++) utf8_decode(kGroups[g][u], gTab[g][u], 6);
    gInit = 1;
}

static int is_vowel_base(char b) { return b == 'a' || b == 'e' || b == 'i' || b == 'o' || b == 'u' || b == 'y'; }

static VC decode(uint32_t c) {
    VC v; memset(&v, 0, sizeof v);
    init_tables();
    if (c < 128 && ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'))) {
        v.upper = c >= 'A' && c <= 'Z';
        v.base = (char)(v.upper ? c + 32 : c);
        return v;
    }
    if (c == 0x0111 || c == 0x0110) { v.base = 'd'; v.mod = M_STROKE; v.upper = c == 0x0110; return v; }
    for (int g = 0; g < 12; g++)
        for (int u = 0; u < 2; u++)
            for (int t = 0; t < 6; t++)
                if (gTab[g][u][t] == c) { v.base = kGBase[g]; v.mod = kGMod[g]; v.tone = (char)t; v.upper = (char)u; return v; }
    v.raw = c;
    return v;
}

static uint32_t encode(VC v) {
    if (v.raw) return v.raw;
    if (v.base == 'd' && v.mod == M_STROKE) return v.upper ? 0x0110 : 0x0111;
    if (is_vowel_base(v.base)) {
        for (int g = 0; g < 12; g++)
            if (kGBase[g] == v.base && kGMod[g] == v.mod) return gTab[g][v.upper ? 1 : 0][(int)v.tone];
        // dấu phụ không hợp với chữ gốc (không xảy ra nếu logic đúng): bỏ dấu phụ
        for (int g = 0; g < 12; g++)
            if (kGBase[g] == v.base && kGMod[g] == M_NONE) return gTab[g][v.upper ? 1 : 0][(int)v.tone];
    }
    return (uint32_t)(v.upper ? v.base - 32 : v.base);
}

int kbvn_is_letter(uint32_t c) {
    VC v = decode(c);
    return v.raw == 0;
}

uint32_t kbvn_fold(uint32_t c) {
    VC v = decode(c);
    if (v.raw) return (c >= 'A' && c <= 'Z') ? c + 32 : c;
    return (uint32_t)v.base;
}

// ---- Phân tích âm tiết ----
typedef struct { int ok; int vs, ve; } Syl;   // nguyên âm [vs, ve)

static int match_list(const VC *w, int from, int len, const char *const *list) {
    for (int i = 0; list[i]; i++) {
        int L = (int)strlen(list[i]);
        if (L != len) continue;
        int ok = 1;
        for (int k = 0; k < L && ok; k++) ok = w[from + k].base == list[i][k] && (w[from + k].mod == M_NONE || w[from + k].mod == M_STROKE);
        if (ok) return 1;
    }
    return 0;
}

static Syl parse(const VC *w, int n) {
    static const char *const kInit[] = { "b", "c", "ch", "d", "g", "gh", "gi", "h", "k", "kh", "l", "m", "n", "ng", "ngh", "nh",
                                         "p", "ph", "q", "qu", "r", "s", "t", "th", "tr", "v", "x", NULL };
    static const char *const kFinal[] = { "c", "ch", "m", "n", "ng", "nh", "p", "t", "i", "o", "u", "y", NULL };   // i o u y: xem dưới
    Syl s = { 0, 0, 0 };
    for (int i = 0; i < n; i++) if (w[i].raw) return s;
    int i = 0;
    while (i < n && !is_vowel_base(w[i].base)) i++;
    int initLen = i;
    // "qu" / "gi" (+ nguyên âm): u / i thuộc phụ âm đầu
    if (initLen == 1 && i < n && w[0].base == 'q' && w[i].base == 'u' && w[i].mod == M_NONE) { i++; initLen = 2; }
    else if (initLen == 1 && i + 1 < n && w[0].base == 'g' && w[i].base == 'i' && is_vowel_base(w[i + 1].base)) { i++; initLen = 2; }
    if (initLen > 0) {
        if (w[0].base == 'd' && w[0].mod == M_STROKE && initLen == 1) { /* đ */ }
        else if (!match_list(w, 0, initLen, kInit)) return s;
    }
    int vs = i;
    while (i < n && is_vowel_base(w[i].base)) i++;
    int ve = i;
    if (ve - vs > 3) return s;
    int fl = n - ve;
    for (int k = ve; k < n; k++) if (is_vowel_base(w[k].base)) return s;
    if (fl > 0 && !match_list(w, ve, fl, kFinal)) return s;
    if (fl > 2) return s;
    s.ok = 1; s.vs = vs; s.ve = ve;
    // chỉ có phụ âm đầu (chưa có nguyên âm): vẫn hợp lệ để gõ tiếp
    return s;
}

static int current_tone(const VC *w, int n, int *at) {
    for (int i = 0; i < n; i++) if (w[i].tone) { if (at) *at = i; return w[i].tone; }
    return 0;
}

static int tone_pos(const VC *w, int n, Syl s, int oldStyle) {
    int len = s.ve - s.vs;
    if (len <= 0) return -1;
    if (len == 1) return s.vs;
    int pick = -1;
    for (int i = s.vs; i < s.ve; i++) if (w[i].mod == M_HAT || w[i].mod == M_BREVE || w[i].mod == M_HORN) pick = i;   // ươ → ơ
    if (pick >= 0) return pick;
    if (len == 3) return s.vs + 1;
    if (s.ve < n) return s.vs + 1;                                    // có phụ âm cuối: nguyên âm thứ hai
    char a = w[s.vs].base, b = w[s.vs + 1].base;
    int newPair = (a == 'o' && (b == 'a' || b == 'e')) || (a == 'u' && b == 'y');
    return (newPair && !oldStyle) ? s.vs + 1 : s.vs;
}

// đặt lại thanh đúng chỗ (sau khi thêm chữ / đổi dấu phụ)
static void replace_tone(VC *w, int n, int oldStyle) {
    int at = -1, t = current_tone(w, n, &at);
    if (!t) return;
    Syl s = parse(w, n);
    if (!s.ok) return;
    int p = tone_pos(w, n, s, oldStyle);
    if (p < 0 || p == at) return;
    w[at].tone = 0;
    w[p].tone = (char)t;
}

static VC plain(uint32_t key) {
    VC v; memset(&v, 0, sizeof v);
    if ((key >= 'a' && key <= 'z') || (key >= 'A' && key <= 'Z')) { v.upper = key <= 'Z'; v.base = (char)(v.upper ? key + 32 : key); }
    else v.raw = key;
    return v;
}

static void emit(const VC *w, int n, uint32_t *out, int *outn) {
    for (int i = 0; i < n; i++) out[i] = encode(w[i]);
    *outn = n;
}

int kbvn_apply(const uint32_t *word, int n, uint32_t key, int method, int oldStyle, uint32_t *out, int *outn) {
    init_tables();
    if (n > KBVN_MAX - 2) n = KBVN_MAX - 2;
    VC w[KBVN_MAX];
    for (int i = 0; i < n; i++) w[i] = decode(word[i]);
    uint32_t lk = (key >= 'A' && key <= 'Z') ? key + 32 : key;
    int kUpper = key >= 'A' && key <= 'Z';

    // hành động của phím
    enum { A_NONE, A_TONE, A_HAT, A_HORNBREVE, A_HORN, A_BREVE, A_STROKE } act = A_NONE;
    int tone = 0; char hatBase = 0;
    if (method == KBVN_TELEX) {
        switch (lk) {
            case 's': act = A_TONE; tone = 1; break;
            case 'f': act = A_TONE; tone = 2; break;
            case 'r': act = A_TONE; tone = 3; break;
            case 'x': act = A_TONE; tone = 4; break;
            case 'j': act = A_TONE; tone = 5; break;
            case 'z': act = A_TONE; tone = 0; break;
            case 'a': case 'e': case 'o': act = A_HAT; hatBase = (char)lk; break;
            case 'w': act = A_HORNBREVE; break;
            case 'd': act = A_STROKE; break;
        }
    } else {
        switch (lk) {
            case '1': act = A_TONE; tone = 1; break;
            case '2': act = A_TONE; tone = 2; break;
            case '3': act = A_TONE; tone = 3; break;
            case '4': act = A_TONE; tone = 4; break;
            case '5': act = A_TONE; tone = 5; break;
            case '0': act = A_TONE; tone = 0; break;
            case '6': act = A_HAT; hatBase = 0; break;
            case '7': act = A_HORN; break;
            case '8': act = A_BREVE; break;
            case '9': act = A_STROKE; break;
        }
    }

    Syl s = parse(w, n);
    int changed = 0;

    if (act != A_NONE && n > 0 && s.ok) {
        int vlen = s.ve - s.vs;
        if (act == A_TONE) {
            int at = -1, cur = current_tone(w, n, &at);
            if (vlen > 0) {
                if (tone == 0) {
                    if (cur) { w[at].tone = 0; changed = 1; }
                } else if (cur == tone) {
                    w[at].tone = 0;                                   // gõ lại = bỏ dấu, ra chữ thường
                    w[n++] = plain(key);
                    emit(w, n, out, outn);
                    return 1;
                } else {
                    if (at >= 0) w[at].tone = 0;
                    int p = tone_pos(w, n, s, oldStyle);
                    if (p >= 0) { w[p].tone = (char)tone; changed = 1; }
                }
            }
        } else if (act == A_HAT) {
            int t = -1;
            for (int i = s.ve - 1; i >= s.vs; i--) {
                char b = w[i].base;
                if (hatBase ? b == hatBase : (b == 'a' || b == 'e' || b == 'o')) { t = i; break; }
            }
            if (t >= 0) {
                if (w[t].mod == M_HAT) {                              // aaa → aa
                    w[t].mod = M_NONE;
                    w[n++] = plain(key);
                    replace_tone(w, n, oldStyle);
                    emit(w, n, out, outn);
                    return 1;
                }
                // Telex: chỉ thành mũ khi chữ cùng gốc nằm cuối cụm nguyên âm hoặc liền trước (aa, ana → ân)
                w[t].mod = M_HAT; changed = 1;
            }
        } else if (act == A_HORNBREVE || act == A_HORN || act == A_BREVE) {
            int uo = -1;
            if (act != A_BREVE)
                for (int i = s.vs; i + 1 < s.ve; i++) if (w[i].base == 'u' && w[i + 1].base == 'o') uo = i;
            if (uo >= 0) {
                if (w[uo].mod == M_HORN && w[uo + 1].mod == M_HORN) {
                    w[uo].mod = M_NONE; w[uo + 1].mod = M_NONE;
                    w[n++] = plain(key);
                    replace_tone(w, n, oldStyle);
                    emit(w, n, out, outn);
                    return 1;
                }
                w[uo].mod = M_HORN; w[uo + 1].mod = M_HORN; changed = 1;
            } else {
                int t = -1; char m = 0;
                if (act != A_BREVE) for (int i = s.ve - 1; i >= s.vs; i--) if (w[i].base == 'u' || w[i].base == 'o') { t = i; m = M_HORN; break; }
                if (t < 0 && act != A_HORN) for (int i = s.ve - 1; i >= s.vs; i--) if (w[i].base == 'a') { t = i; m = M_BREVE; break; }
                if (t >= 0) {
                    if (w[t].mod == m) {
                        w[t].mod = M_NONE;
                        w[n++] = plain(key);
                        replace_tone(w, n, oldStyle);
                        emit(w, n, out, outn);
                        return 1;
                    }
                    w[t].mod = m; changed = 1;
                } else if (act == A_HORNBREVE && vlen == 0 && s.ve == n) {
                    // Telex: w đứng sau phụ âm đầu = ư (tw → tư)
                    VC u = plain(kUpper ? 'U' : 'u'); u.mod = M_HORN;
                    w[n++] = u;
                    Syl s2 = parse(w, n);
                    if (s2.ok) { emit(w, n, out, outn); return 1; }
                    n--;
                }
            }
        } else if (act == A_STROKE) {
            if (w[0].base == 'd' && (method == KBVN_VNI || n >= 1)) {
                if (w[0].mod == M_STROKE) {
                    w[0].mod = M_NONE;
                    w[n++] = plain(key);
                    emit(w, n, out, outn);
                    return 1;
                }
                if (method == KBVN_VNI || n == 1 || s.ok) { w[0].mod = M_STROKE; changed = 1; }
            }
        }
        if (changed) {
            replace_tone(w, n, oldStyle);
            emit(w, n, out, outn);
            return 1;
        }
    } else if (act == A_HORNBREVE && n == 0) {
        // Telex: w đầu từ = ư
        VC u = plain(kUpper ? 'U' : 'u'); u.mod = M_HORN;
        w[n++] = u;
        emit(w, n, out, outn);
        return 1;
    }

    // nối thêm phím như chữ thường, rồi đặt lại thanh (hoà + n → hoàn: thanh chuyển đúng chỗ)
    w[n++] = plain(key);
    Syl s3 = parse(w, n);
    if (s3.ok) replace_tone(w, n, oldStyle);
    emit(w, n, out, outn);
    return 0;
}
