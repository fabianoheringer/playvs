# Compila o app playvs para Windows com a ponte do motor (spec 0004).
# Uso, na raiz do repositório:  powershell -ExecutionPolicy Bypass -File app\build-windows.ps1
# Precisa de: Visual Studio 2022/2026 com C++, CMake e Flutter no PATH.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

cmake -S $root -B "$root\build-app" -DPLAYVS_WITH_JUCE=ON -DPLAYVS_WITH_WHISPER=ON -DPLAYVS_BUILD_TESTS=OFF
cmake --build "$root\build-app" --config Release --target playvs_bridge playvs_speech --parallel

Push-Location "$root\app\playvs"
flutter pub get
flutter build windows --release
Pop-Location

$out = "$root\app\playvs\build\windows\x64\runner\Release"
Write-Host "Pronto: $out\playvs.exe"
