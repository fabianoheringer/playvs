cmake_minimum_required(VERSION 3.22)
project(playvs VERSION 0.0.1 LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_C_STANDARD 11)

option(PLAYVS_BUILD_TESTS "Compila os testes do motor" ON)
option(PLAYVS_WITH_JUCE "Baixa a JUCE e compila a camada de dispositivo e o playvs-poc" OFF)
option(PLAYVS_RTSAN "Compila com o RealtimeSanitizer (LLVM 20+)" OFF)
option(PLAYVS_TSAN "Compila com o ThreadSanitizer" OFF)

include(cmake/PlayvsWarnings.cmake)

if(PLAYVS_BUILD_TESTS)
  enable_testing()
endif()

add_subdirectory(engine)
add_subdirectory(tools/stem-gen)

if(PLAYVS_WITH_JUCE)
  add_subdirectory(tools/poc-cli)
endif()
