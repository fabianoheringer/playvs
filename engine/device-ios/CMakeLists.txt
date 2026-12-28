# Aparelho do iPad (ADR-008): AVAudioSession + RemoteIO. Sem JUCE. Só com CMAKE_SYSTEM_NAME=iOS.
add_library(playvs_device_ios STATIC ios_device.mm)
target_include_directories(playvs_device_ios
  PUBLIC  ${CMAKE_CURRENT_SOURCE_DIR}
  PRIVATE ${PROJECT_SOURCE_DIR}/engine/src)
target_compile_options(playvs_device_ios PRIVATE -fobjc-arc -Wall -Wextra -ffp-contract=off)
target_link_libraries(playvs_device_ios PUBLIC playvs_engine "-framework AVFoundation" "-framework AudioToolbox")
