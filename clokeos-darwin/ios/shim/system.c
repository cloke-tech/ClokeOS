// libSystem.I.dylib: PureDarwins libSystem plus Abweichungen für iOS-Programme
#include <stdbool.h>
#include <stdint.h>
// @available(iOS …) fragt hierüber (compiler-rt): eine feste iOS-Version, passend zu dem, was ios/UIKit kennt und UIDevice meldet
typedef struct { uint32_t platform, version; } cloke_ver;
bool _availability_version_check(uint32_t n, const cloke_ver *v);
bool _availability_version_check(uint32_t n, const cloke_ver *v) {
    for (uint32_t i = 0; i < n; i++) if ((v[i].platform == 2 || v[i].platform == 6) && v[i].version > 0x110000) return false;
    return true;
}
