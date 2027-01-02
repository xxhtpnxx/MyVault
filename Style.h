#pragma once
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// Kiểu màu có sẵn. style 0: giữ nguyên, 1..HTPNStyleCount. amount 0..1: độ đậm.
enum { HTPNStyleCount = 20 };
const char *HTPNStyleName(int style); // UTF-8
void HTPNApplyStyle(uint8_t *rgba, int w, int h, int stride, int style, float amount);
#ifdef __cplusplus
}
#endif
