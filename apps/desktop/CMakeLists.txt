cmake_minimum_required(VERSION 3.21)
project(ScepterDesktop VERSION 0.0.1 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)
set(CMAKE_AUTOUIC ON)

# Homebrew Qt (Apple Silicon): CMAKE_PREFIX_PATH=$(brew --prefix qtbase)
# qmake / qtpaths: $(brew --prefix qtbase)/bin/{qmake,qtpaths} (also linked into /opt/homebrew/bin)
option(SCEPTER_ENABLE_QT "Build with Qt6 Widgets" ON)
option(SCEPTER_ENABLE_NE_BRIDGE "Compile macOS NETunnelProviderManager ObjC++ bridge" ON)

if(NOT SCEPTER_ENABLE_QT)
  message(FATAL_ERROR
    "SCEPTER_ENABLE_QT is OFF. Enable it (default ON) after installing Qt6:\n"
    "  brew install cmake ninja pkg-config qtbase qttools\n"
    "  cmake -S apps/desktop -B build/desktop -G Ninja "
    "-DCMAKE_PREFIX_PATH=\"$(brew --prefix qtbase)\"")
endif()

find_package(Qt6 REQUIRED COMPONENTS Widgets Network)

set(SCEPTER_DESKTOP_SOURCES
  src/main.cpp
  src/MainWindow.cpp
  src/MainWindow.h
)

if(APPLE AND SCEPTER_ENABLE_NE_BRIDGE)
  enable_language(OBJCXX)
  list(APPEND SCEPTER_DESKTOP_SOURCES
    src/macos/ScepterNEBridge.mm
    src/macos/ScepterNEBridge.h
  )
endif()

add_executable(scepter_desktop ${SCEPTER_DESKTOP_SOURCES})

target_include_directories(scepter_desktop PRIVATE src)
target_link_libraries(scepter_desktop PRIVATE Qt6::Widgets Qt6::Network)
target_compile_definitions(scepter_desktop PRIVATE SCEPTER_HAS_QT=1)

if(APPLE AND SCEPTER_ENABLE_NE_BRIDGE)
  target_include_directories(scepter_desktop PRIVATE src/macos)
  target_link_libraries(scepter_desktop PRIVATE
    "-framework Foundation"
    "-framework NetworkExtension"
  )
  target_compile_definitions(scepter_desktop PRIVATE SCEPTER_HAS_NE_BRIDGE=1)
  # Entitlements / App Group must match the signed host that embeds this binary.
  message(STATUS "NE bridge enabled — runtime needs signed host with group.com.time2map.vpn")
endif()

message(STATUS "Qt6 enabled (Widgets + Network)")
install(TARGETS scepter_desktop RUNTIME DESTINATION bin)
