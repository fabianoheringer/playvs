// Layout da API em C: o FFI do Dart depende destes tamanhos e posições (spec 0002, Regras de uso).
#include <cstddef>
#include <gtest/gtest.h>

#include "playvs/engine.h"

static_assert(sizeof(int32_t) == 4);
static_assert(offsetof(pv_config, device_type) == 16);
static_assert(offsetof(pv_config, device_name) == 24);
static_assert(offsetof(pv_output_profile, channel_for_bus) == 36);
static_assert(offsetof(pv_stats, clock_sample) % 8 == 0);
static_assert(offsetof(pv_event, clock_sample) == 8);
static_assert(sizeof(pv_event) == 160);

TEST(Abi, VersaoDaBibliotecaIgualAoCabecalho) { EXPECT_EQ(pv_api_version(), static_cast<uint32_t>(PV_API_VERSION)); }

TEST(Abi, NomesDosResultados) {
  EXPECT_STREQ(pv_result_name(PV_OK), "PV_OK");
  EXPECT_STREQ(pv_result_name(PV_ERR_QUEUE_FULL), "PV_ERR_QUEUE_FULL");
}
