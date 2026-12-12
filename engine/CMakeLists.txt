# Núcleo do motor: C++20 puro, sem JUCE (spec 0002, Design).
add_library(playvs_engine STATIC
  src/device.cpp
  src/engine.cpp
  src/loopback.cpp
  src/loopback_checker.cpp
  src/manifest.cpp
  src/playlist.cpp
  src/process_memory.cpp
  src/wav_reader.cpp
)
target_include_directories(playvs_engine
  PUBLIC  ${CMAKE_CURRENT_SOURCE_DIR}/include
  PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/src)
# A linha de disco usa std::thread.
find_package(Threads REQUIRED)
target_link_libraries(playvs_engine PUBLIC Threads::Threads)
playvs_set_compile_options(playvs_engine)

if(PLAYVS_BUILD_TESTS)
  add_subdirectory(tests)
endif()
