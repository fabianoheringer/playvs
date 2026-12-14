/* Garante que o cabeçalho público compila como C11 puro, como o FFI do Dart e o app vão usar. */
#include <stddef.h>
#include "playvs/engine.h"

_Static_assert(offsetof(pv_config, device_name) == 24, "layout de pv_config mudou");
_Static_assert(sizeof(pv_event) == 160, "layout de pv_event mudou");
_Static_assert(sizeof(pv_levels) == 544, "layout de pv_levels mudou");

int playvs_c_header_check(void) { return PV_API_VERSION; }
