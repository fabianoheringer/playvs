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

# Commit do motor para o log e o relatório (spec 0002, Métricas), lido a cada build: com o
# commit do configure, o relatório mostrava um commit velho depois de um git pull.
find_package(Git QUIET)
set(PLAYVS_COMMIT_HEADER ${CMAKE_CURRENT_BINARY_DIR}/generated/playvs_commit.h)
add_custom_target(playvs_commit
  COMMAND ${CMAKE_COMMAND} -DSRC=${CMAKE_CURRENT_SOURCE_DIR} -DOUT=${PLAYVS_COMMIT_HEADER}
          "-DGIT=${GIT_EXECUTABLE}" -P ${CMAKE_CURRENT_SOURCE_DIR}/cmake/write_commit.cmake
  BYPRODUCTS ${PLAYVS_COMMIT_HEADER}
  COMMENT "Lendo o commit do motor"
  VERBATIM)
add_dependencies(playvs_engine playvs_commit)
target_include_directories(playvs_engine PRIVATE ${CMAKE_CURRENT_BINARY_DIR}/generated)

if(PLAYVS_BUILD_TESTS)
  add_subdirectory(tests)
endif()
