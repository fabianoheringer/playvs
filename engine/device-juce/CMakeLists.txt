# Camada de dispositivo JUCE do motor (spec 0002, Design). Só com -DPLAYVS_WITH_JUCE=ON.
# A JUCE fica só aqui e em tools/; o núcleo (playvs_engine) não a inclui.
#
# Biblioteca INTERFACE, como os módulos da JUCE: o .cpp compila dentro do programa que a usa
# (playvs-poc, depois o app do iPad), junto com os módulos, sem compilar a JUCE duas vezes.
add_library(playvs_device_juce INTERFACE)
target_sources(playvs_device_juce INTERFACE
  ${CMAKE_CURRENT_SOURCE_DIR}/juce_device.cpp
  ${CMAKE_CURRENT_SOURCE_DIR}/juce_message_thread.cpp)
target_include_directories(playvs_device_juce INTERFACE
  ${CMAKE_CURRENT_SOURCE_DIR}
  ${CMAKE_CURRENT_SOURCE_DIR}/../src)
target_link_libraries(playvs_device_juce INTERFACE playvs_engine juce::juce_audio_devices)
