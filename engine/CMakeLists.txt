# Núcleo do motor: C++20 puro, sem JUCE (spec 0002, Design).
add_library(playvs_engine STATIC
  src/engine.cpp
  src/wav_reader.cpp
)
target_include_directories(playvs_engine
  PUBLIC  ${CMAKE_CURRENT_SOURCE_DIR}/include
  PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/src)
playvs_set_compile_options(playvs_engine)

if(PLAYVS_BUILD_TESTS)
  add_subdirectory(tests)
endif()
