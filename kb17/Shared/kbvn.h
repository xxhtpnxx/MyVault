// Bộ gõ tiếng Việt (Telex / VNI) — C thuần, chạy trên chuỗi mã Unicode (UTF-32)
#ifndef KBVN_H
#define KBVN_H
#include <stdint.h>

#define KBVN_MAX 48

enum { KBVN_TELEX = 0, KBVN_VNI = 1 };

// word: chữ đang gõ ngay trước con trỏ (n ký tự), key: phím vừa bấm (ASCII).
// Kết quả ghi vào out (outn ký tự). Trả 1 nếu phím đã biến đổi chữ (thêm dấu / mũ…), 0 nếu chỉ nối thêm.
// oldStyle = 1: đặt dấu kiểu cũ (hòa, thủy), 0: kiểu mới (hoà, thuỷ)
int kbvn_apply(const uint32_t *word, int n, uint32_t key, int method, int oldStyle, uint32_t *out, int *outn);

// 1 nếu là chữ cái tiếng Việt / Latin (dùng để cắt từ đang gõ)
int kbvn_is_letter(uint32_t c);

// bỏ dấu (tìm kiếm không dấu): trả chữ thường không dấu, đ → d
uint32_t kbvn_fold(uint32_t c);

#endif
