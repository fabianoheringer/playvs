include(FetchContent)
FetchContent_Declare(googletest
  URL https://github.com/google/googletest/archive/refs/tags/v1.18.0.tar.gz
  DOWNLOAD_EXTRACT_TIMESTAMP TRUE)
set(gtest_force_shared_crt ON CACHE BOOL "" FORCE)
set(INSTALL_GTEST OFF CACHE BOOL "" FORCE)
FetchContent_MakeAvailable(googletest)

add_executable(playvs_engine_tests
  abi_test.cpp
  manifest_test.cpp
  playlist_test.cpp
  render_offline_test.cpp
  spsc_queue_test.cpp
  stem_ring_test.cpp
  wav_reader_test.cpp
  c_header_check.c
)
target_link_libraries(playvs_engine_tests PRIVATE playvs_engine GTest::gtest_main)
target_include_directories(playvs_engine_tests PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/../src)
playvs_set_compile_options(playvs_engine_tests)

include(GoogleTest)
gtest_discover_tests(playvs_engine_tests)
