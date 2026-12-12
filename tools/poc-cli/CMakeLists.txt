# playvs-poc: programa de linha de comando da prova de conceito (spec 0002).
# Só compila com -DPLAYVS_WITH_JUCE=ON. A JUCE entra só pelos módulos de áudio.
include(FetchContent)
FetchContent_Declare(JUCE
  GIT_REPOSITORY https://github.com/juce-framework/JUCE.git
  GIT_TAG 9.0.7
  GIT_SHALLOW TRUE)
FetchContent_MakeAvailable(JUCE)

juce_add_console_app(playvs_poc PRODUCT_NAME "playvs-poc")

target_sources(playvs_poc PRIVATE main.cpp)

target_compile_definitions(playvs_poc PRIVATE
  JUCE_WEB_BROWSER=0
  JUCE_USE_CURL=0
  JUCE_DISPLAY_SPLASH_SCREEN=0
  $<$<PLATFORM_ID:Windows>:JUCE_ASIO=1>
  $<$<PLATFORM_ID:Linux>:JUCE_ALSA=0>
  $<$<PLATFORM_ID:Linux>:JUCE_JACK=0>)

target_link_libraries(playvs_poc PRIVATE
  playvs_engine
  playvs_stemgen
  juce::juce_audio_devices
  juce::juce_recommended_config_flags
  juce::juce_recommended_warning_flags)
