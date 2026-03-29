cmake_minimum_required(VERSION 3.22)
project(z80_plugin LANGUAGES CXX C)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

# ── godot-cpp ─────────────────────────────────────────────────────────────────
set(GODOT_CPP_DIR "${CMAKE_SOURCE_DIR}/thirdparty/godot-cpp")

# Tell godot-cpp where to find the Godot-generated API files
set(GODOT_GDEXTENSION_DIR "${GODOT_CPP_DIR}" CACHE PATH "Path to gdextension files")

add_subdirectory(${GODOT_CPP_DIR} godot-cpp)

# ── Plugin shared library ─────────────────────────────────────────────────────
add_library(z80_plugin SHARED
    src/register_types.cpp
    src/z80_node.cpp
    src/doc_data.cpp
)

target_include_directories(z80_plugin PRIVATE
    ${CMAKE_SOURCE_DIR}/src
    ${CMAKE_SOURCE_DIR}/thirdparty/chips
    ${GODOT_CPP_DIR}/include
    ${GODOT_CPP_DIR}/gdextension
)

target_link_libraries(z80_plugin PRIVATE godot-cpp)

# ── Compiler flags ────────────────────────────────────────────────────────────
target_compile_options(z80_plugin PRIVATE
    -O2
    -Wall
    -Wno-unused-parameter
)

# ── Output to bin/ ────────────────────────────────────────────────────────────
set_target_properties(z80_plugin PROPERTIES
    LIBRARY_OUTPUT_DIRECTORY "${CMAKE_SOURCE_DIR}/bin"
    RUNTIME_OUTPUT_DIRECTORY "${CMAKE_SOURCE_DIR}/bin"
)

message(STATUS "z80_plugin will be output to: ${CMAKE_SOURCE_DIR}/bin")
