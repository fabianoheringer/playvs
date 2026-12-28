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
option(PLAYVS_BUILD_BRIDGE "Compila a ponte do app (spec 0004); a DLL só com PLAYVS_WITH_JUCE" ON)
option(PLAYVS_WITH_WHISPER "Baixa o whisper.cpp e compila a playvs_speech (seções pela guia, spec 0006)" OFF)

include(cmake/PlayvsWarnings.cmake)

# A ponte do app é uma biblioteca compartilhada que leva o motor dentro.
if(PLAYVS_BUILD_BRIDGE)
  set(CMAKE_POSITION_INDEPENDENT_CODE ON)
endif()

if(PLAYVS_BUILD_TESTS)
  enable_testing()
endif()

add_subdirectory(engine)
add_subdirectory(tools/stem-gen)

if(CMAKE_SYSTEM_NAME STREQUAL "iOS")
  # iPad (ADR-008): aparelho RemoteIO, sem JUCE; a ponte vira biblioteca estática.
  enable_language(OBJCXX)
  add_subdirectory(engine/device-ios)
endif()

if(PLAYVS_WITH_JUCE)
  # A JUCE entra só pelos módulos de áudio, na camada de dispositivo e no playvs-poc.
  include(FetchContent)
  FetchContent_Declare(JUCE
    GIT_REPOSITORY https://github.com/juce-framework/JUCE.git
    GIT_TAG 9.0.7
    GIT_SHALLOW TRUE)
  FetchContent_MakeAvailable(JUCE)
  add_subdirectory(engine/device-juce)
  add_subdirectory(tools/poc-cli)
endif()

if(PLAYVS_BUILD_BRIDGE)
  add_subdirectory(app/native)
endif()

if(PLAYVS_WITH_WHISPER)
  add_subdirectory(app/speech)
endif()
