# playvs-poc: programa de linha de comando da prova de conceito (spec 0002).
# Só compila com -DPLAYVS_WITH_JUCE=ON (a JUCE é baixada no CMakeLists.txt da raiz).

juce_add_console_app(playvs_poc PRODUCT_NAME "playvs-poc")

target_sources(playvs_poc PRIVATE main.cpp)

target_compile_definitions(playvs_poc PRIVATE
  JUCE_WEB_BROWSER=0
  JUCE_USE_CURL=0
  JUCE_DISPLAY_SPLASH_SCREEN=0
  JUCE_MODAL_LOOPS_PERMITTED=1  # play roda a linha de mensagens da JUCE entre um passo e outro
  $<$<PLATFORM_ID:Windows>:JUCE_ASIO=1>
  $<$<PLATFORM_ID:Linux>:JUCE_ALSA=0>
  $<$<PLATFORM_ID:Linux>:JUCE_JACK=0>)

target_link_libraries(playvs_poc PRIVATE
  playvs_engine
  playvs_device_juce
  playvs_stemgen
  juce::juce_audio_devices
  juce::juce_recommended_config_flags
  juce::juce_recommended_warning_flags)
