# Ponte do app (spec 0004, Design): API em C para o Dart, por FFI.
# - playvs_bridge_core: o núcleo da ponte, sem JUCE (compila e testa no CI comum).
# - playvs_bridge: a DLL do app, com a linha de mensagens e os aparelhos da JUCE
#   (só com -DPLAYVS_WITH_JUCE=ON; a JUCE entra só pela engine/device-juce).
add_library(playvs_bridge_core OBJECT
  src/bridge.cpp
  src/resampler.cpp
  src/thread_executor.cpp)
target_include_directories(playvs_bridge_core
  PUBLIC  ${CMAKE_CURRENT_SOURCE_DIR}/include
  PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/src ${PROJECT_SOURCE_DIR}/engine/src)
target_compile_definitions(playvs_bridge_core PUBLIC PLAYVS_BRIDGE_BUILD)
target_link_libraries(playvs_bridge_core PUBLIC playvs_engine playvs_stemgen)
playvs_set_compile_options(playvs_bridge_core)

if(PLAYVS_BUILD_TESTS)
  add_executable(playvs_bridge_tests tests/bridge_test.cpp tests/resampler_test.cpp $<TARGET_OBJECTS:playvs_bridge_core>)
  target_include_directories(playvs_bridge_tests PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/src ${PROJECT_SOURCE_DIR}/engine/src)
  target_link_libraries(playvs_bridge_tests PRIVATE playvs_bridge_core GTest::gtest_main)
  playvs_set_compile_options(playvs_bridge_tests)
  include(GoogleTest)
  gtest_discover_tests(playvs_bridge_tests DISCOVERY_TIMEOUT 60)
endif()

if(TARGET playvs_device_juce)
  add_library(playvs_bridge SHARED src/bridge_juce.cpp $<TARGET_OBJECTS:playvs_bridge_core>)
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
