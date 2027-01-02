#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// Bóc lớp mờ trắng (sương, bụi, chụp ngược sáng). level: 0 không, 1 tự động theo độ mờ, 2 nhẹ, 3 vừa, 4 mạnh.
// Trả về độ mạnh đã dùng, 0 nếu ảnh được để yên.
float HTPNDehaze(uint8_t *rgba, int w, int h, int stride, int level);
#ifdef __cplusplus
}
#endif
