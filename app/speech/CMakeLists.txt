# Reconhecimento de fala para as seções da guia (spec 0006): playvs_speech, uma DLL separada da
# ponte do motor, com o whisper.cpp dentro. Só com -DPLAYVS_WITH_WHISPER=ON (o build do app).
include(FetchContent)
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(WHISPER_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_SERVER OFF CACHE BOOL "" FORCE)
# O pacote roda em notebooks diferentes da máquina do CI: nada de -march=native. AVX2/FMA/F16C
# (processadores de 2013 em diante) ficam ligados pelo padrão do ggml sem GGML_NATIVE.
set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
set(GGML_CCACHE OFF CACHE BOOL "" FORCE)
FetchContent_Declare(whisper
  GIT_REPOSITORY https://github.com/ggml-org/whisper.cpp.git
  GIT_TAG v1.9.6
  GIT_SHALLOW TRUE)
FetchContent_MakeAvailable(whisper)
# Avisos dos cabeçalhos do whisper/ggml não viram erro no nosso /WX.
set_target_properties(whisper ggml PROPERTIES SYSTEM ON)

add_library(playvs_speech SHARED src/speech.cpp)
target_include_directories(playvs_speech PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}/include)
target_compile_definitions(playvs_speech PRIVATE PLAYVS_SPEECH_BUILD)
target_link_libraries(playvs_speech PRIVATE whisper)
set_target_properties(playvs_speech PROPERTIES
  OUTPUT_NAME playvs_speech
  CXX_VISIBILITY_PRESET hidden
  VISIBILITY_INLINES_HIDDEN ON)
playvs_set_compile_options(playvs_speech)

add_executable(playvs_speech_smoke tests/speech_smoke.cpp)
target_link_libraries(playvs_speech_smoke PRIVATE playvs_speech)
playvs_set_compile_options(playvs_speech_smoke)
if(PLAYVS_BUILD_TESTS)
  add_test(NAME playvs_speech_smoke COMMAND playvs_speech_smoke)
endif()
