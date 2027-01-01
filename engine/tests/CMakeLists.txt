include(FetchContent)
FetchContent_Declare(googletest
  URL https://github.com/google/googletest/archive/refs/tags/v1.18.0.tar.gz
  DOWNLOAD_EXTRACT_TIMESTAMP TRUE)
set(gtest_force_shared_crt ON CACHE BOOL "" FORCE)
set(INSTALL_GTEST OFF CACHE BOOL "" FORCE)
FetchContent_MakeAvailable(googletest)

add_executable(playvs_engine_tests
  abi_test.cpp
  loopback_test.cpp
  manifest_test.cpp
  measurement_test.cpp
  device_test.cpp
  event_log_test.cpp
  exit_safe_thread_test.cpp
  jump_test.cpp
  pad_test.cpp
  playlist_test.cpp
  render_offline_test.cpp
  spsc_queue_test.cpp
  levels_test.cpp
  stem_gain_test.cpp
  stem_ring_test.cpp
  wav_reader_test.cpp
  c_header_check.c
)
target_link_libraries(playvs_engine_tests PRIVATE playvs_engine playvs_stemgen GTest::gtest_main)
target_include_directories(playvs_engine_tests PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/../src)
playvs_set_compile_options(playvs_engine_tests)

include(GoogleTest)
gtest_discover_tests(playvs_engine_tests)

# A7 (spec 0002): renderiza 30 s do conjunto de teste com blocos de 64, 128 e 256, confere que
# são idênticos e grava a saída; o modelo independente em Python refaz a conta e compara.
add_executable(playvs_a7_render a7_render.cpp)
target_link_libraries(playvs_a7_render PRIVATE playvs_engine playvs_stemgen)
playvs_set_compile_options(playvs_a7_render)
add_test(NAME A7_render_blocos_identicos COMMAND playvs_a7_render ${CMAKE_CURRENT_BINARY_DIR}/a7)
set_tests_properties(A7_render_blocos_identicos PROPERTIES FIXTURES_SETUP a7)

find_package(Python3 COMPONENTS Interpreter)
if(Python3_Interpreter_FOUND)
  add_test(NAME A7_modelo_de_referencia_python
           COMMAND Python3::Interpreter ${PROJECT_SOURCE_DIR}/tools/reference-model/playvs_model.py
                   ${CMAKE_CURRENT_BINARY_DIR}/a7)
  set_tests_properties(A7_modelo_de_referencia_python PROPERTIES FIXTURES_REQUIRED a7 TIMEOUT 300)
else()
  message(WARNING "Python 3 não encontrado: o teste do modelo de referência de A7 não roda")
endif()
