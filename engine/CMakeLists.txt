# Núcleo do motor: C++20 puro, sem JUCE (spec 0002, Design).
add_library(playvs_engine STATIC
  src/device.cpp
  src/engine.cpp
  src/event_log.cpp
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

# Commit do motor para o log e o relatório (spec 0002, Métricas). Lido ao configurar o CMake.
find_package(Git QUIET)
set(PLAYVS_COMMIT "desconhecido")
if(GIT_FOUND)
  execute_process(COMMAND ${GIT_EXECUTABLE} rev-parse --short=12 HEAD
    WORKING_DIRECTORY ${CMAKE_CURRENT_SOURCE_DIR}
    OUTPUT_VARIABLE PLAYVS_GIT_COMMIT OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET
    RESULT_VARIABLE PLAYVS_GIT_RESULT)
  if(PLAYVS_GIT_RESULT EQUAL 0 AND PLAYVS_GIT_COMMIT)
    set(PLAYVS_COMMIT "${PLAYVS_GIT_COMMIT}")
  endif()
endif()
set_source_files_properties(src/engine.cpp PROPERTIES COMPILE_DEFINITIONS "PLAYVS_COMMIT=\"${PLAYVS_COMMIT}\"")

if(PLAYVS_BUILD_TESTS)
  add_subdirectory(tests)
endif()
