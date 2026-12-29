# Ponte do app (spec 0004, Design): API em C para o Dart, por FFI.
# - playvs_bridge_core: o núcleo da ponte, sem JUCE (compila e testa no CI comum).
# - playvs_bridge: a DLL do app, com a linha de mensagens e os aparelhos da JUCE
#   (só com -DPLAYVS_WITH_JUCE=ON; a JUCE entra só pela engine/device-juce).
# - dr_mp3 (domínio público ou MIT-0, um só .h): decodifica MP3 na importação (R33). Fixo num
#   commit; sem rede, passar -DFETCHCONTENT_SOURCE_DIR_DR_LIBS=<clone>.
include(FetchContent)
FetchContent_Declare(dr_libs
  GIT_REPOSITORY https://github.com/mackron/dr_libs.git
  GIT_TAG dfbebc36e7a17a0f9511798c1bd77d96f0e74413
  SOURCE_SUBDIR sem-cmake)  # só o cabeçalho: não entra o CMakeLists dos testes deles
FetchContent_MakeAvailable(dr_libs)

# Código de terceiros: compilado à parte, sem os avisos-como-erro do playvs.
# dr_flac (mesmo repositório): decodifica o FLAC baixado da nuvem (spec 0016).
add_library(playvs_drmp3 OBJECT src/dr_mp3_impl.c src/dr_flac_impl.c)
target_include_directories(playvs_drmp3 PUBLIC ${dr_libs_SOURCE_DIR})
if(PLAYVS_TSAN)
  target_compile_options(playvs_drmp3 PRIVATE -fsanitize=thread -g)
endif()

add_library(playvs_bridge_core OBJECT
  src/bridge.cpp
  src/mp3_reader.cpp
  src/flac_reader.cpp
  src/flac_writer.cpp
  src/resampler.cpp
  src/thread_executor.cpp)
target_include_directories(playvs_bridge_core
  PUBLIC  ${CMAKE_CURRENT_SOURCE_DIR}/include
  PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/src ${PROJECT_SOURCE_DIR}/engine/src ${dr_libs_SOURCE_DIR})
target_compile_definitions(playvs_bridge_core PUBLIC PLAYVS_BRIDGE_BUILD)
target_link_libraries(playvs_bridge_core PUBLIC playvs_engine playvs_stemgen)
playvs_set_compile_options(playvs_bridge_core)

if(PLAYVS_BUILD_TESTS)
  add_executable(playvs_bridge_tests tests/bridge_test.cpp tests/resampler_test.cpp tests/mp3_test.cpp tests/flac_test.cpp
    $<TARGET_OBJECTS:playvs_bridge_core> $<TARGET_OBJECTS:playvs_drmp3>)
  target_include_directories(playvs_bridge_tests PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/src ${PROJECT_SOURCE_DIR}/engine/src)
  target_link_libraries(playvs_bridge_tests PRIVATE playvs_bridge_core GTest::gtest_main)
  playvs_set_compile_options(playvs_bridge_tests)
  include(GoogleTest)
  gtest_discover_tests(playvs_bridge_tests DISCOVERY_TIMEOUT 60)
endif()

if(TARGET playvs_device_juce)
  add_library(playvs_bridge SHARED src/bridge_juce.cpp $<TARGET_OBJECTS:playvs_bridge_core> $<TARGET_OBJECTS:playvs_drmp3>)
  target_include_directories(playvs_bridge PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/src)
  target_link_libraries(playvs_bridge PRIVATE
    playvs_bridge_core
    playvs_device_juce
    juce::juce_audio_devices
    juce::juce_recommended_config_flags)
  target_compile_definitions(playvs_bridge PRIVATE
    JUCE_STANDALONE_APPLICATION=0
    JUCE_WEB_BROWSER=0
    JUCE_USE_CURL=0
    JUCE_DISPLAY_SPLASH_SCREEN=0
    $<$<PLATFORM_ID:Windows>:JUCE_ASIO=1>
    $<$<PLATFORM_ID:Linux>:JUCE_ALSA=0>
    $<$<PLATFORM_ID:Linux>:JUCE_JACK=0>)
  set_target_properties(playvs_bridge PROPERTIES
    OUTPUT_NAME playvs_bridge
    CXX_VISIBILITY_PRESET hidden
    VISIBILITY_INLINES_HIDDEN ON)
endif()

if(TARGET playvs_device_ios)
  # iPad: biblioteca estática, ligada ao app com -force_load (app/native/build-ios.sh junta o
  # motor e o gerador de stems nela). O Dart acha os pvb_* por DynamicLibrary.process().
  add_library(playvs_bridge STATIC src/bridge_ios.mm $<TARGET_OBJECTS:playvs_bridge_core> $<TARGET_OBJECTS:playvs_drmp3>)
  target_include_directories(playvs_bridge PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/src)
  target_link_libraries(playvs_bridge PRIVATE playvs_bridge_core playvs_device_ios)
  target_compile_options(playvs_bridge PRIVATE -fobjc-arc -Wall)
endif()
