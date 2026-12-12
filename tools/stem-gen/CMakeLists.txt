# Gerador de stems sintéticos de teste (spec 0002). Sem JUCE: compila e testa no CI comum,
# e o playvs-poc gen-stems só chama esta biblioteca.
add_library(playvs_stemgen STATIC src/stem_gen.cpp)
target_include_directories(playvs_stemgen PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}/include)
playvs_set_compile_options(playvs_stemgen)

if(PLAYVS_BUILD_TESTS)
  add_executable(playvs_stemgen_tests tests/stem_gen_test.cpp)
  # O teste relê os arquivos com o leitor de WAV do motor, que é interno (engine/src).
  target_include_directories(playvs_stemgen_tests PRIVATE ${PROJECT_SOURCE_DIR}/engine/src)
  target_link_libraries(playvs_stemgen_tests PRIVATE playvs_stemgen playvs_engine GTest::gtest_main)
  playvs_set_compile_options(playvs_stemgen_tests)
  include(GoogleTest)
  gtest_discover_tests(playvs_stemgen_tests DISCOVERY_TIMEOUT 60)
endif()
