cmake_minimum_required(VERSION 3.21)
project(Scepter VERSION 0.0.0 LANGUAGES CXX)

# Top-level umbrella. Prefer per-component builds while the skeleton is young:
#   apps/desktop/CMakeLists.txt
#   daemon/core (Go)
#   apps/macos-tunnel (Xcode / SPM stub)

add_subdirectory(apps/desktop)
