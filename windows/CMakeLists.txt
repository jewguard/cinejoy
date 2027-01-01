cmake_minimum_required(VERSION 3.24)
project(GuruStream LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

set(GURUSTREAM_VERSION "1.0.0" CACHE STRING "Application semantic version")
set(WEBVIEW2_DIR "" CACHE PATH "Path to the extracted Microsoft.Web.WebView2 NuGet package")

if(NOT GURUSTREAM_VERSION MATCHES "^([0-9]+)\\.([0-9]+)\\.([0-9]+)$")
    message(FATAL_ERROR "GURUSTREAM_VERSION must look like 1.2.3")
endif()
set(GURUSTREAM_VER_MAJOR "${CMAKE_MATCH_1}")
set(GURUSTREAM_VER_MINOR "${CMAKE_MATCH_2}")
set(GURUSTREAM_VER_PATCH "${CMAKE_MATCH_3}")

# Only 64-bit Windows is supported.
if(NOT CMAKE_VS_PLATFORM_NAME STREQUAL "" AND NOT CMAKE_VS_PLATFORM_NAME STREQUAL "x64")
    message(FATAL_ERROR "GuruStream for Windows is built for x64 only")
endif()

if(NOT WEBVIEW2_DIR)
    message(FATAL_ERROR "Set -DWEBVIEW2_DIR to the extracted Microsoft.Web.WebView2 package")
endif()

set(WEBVIEW2_INCLUDE "${WEBVIEW2_DIR}/build/native/include")
set(WEBVIEW2_LIB "${WEBVIEW2_DIR}/build/native/x64/WebView2LoaderStatic.lib")

configure_file(
    "${CMAKE_CURRENT_SOURCE_DIR}/src/app.manifest.in"
    "${CMAKE_CURRENT_BINARY_DIR}/generated/app.manifest"
    @ONLY
)

set(GURUSTREAM_DEFINITIONS
    UNICODE
    _UNICODE
    NOMINMAX
    WIN32_LEAN_AND_MEAN
    GURUSTREAM_VERSION="${GURUSTREAM_VERSION}"
    GURUSTREAM_VER_MAJOR=${GURUSTREAM_VER_MAJOR}
    GURUSTREAM_VER_MINOR=${GURUSTREAM_VER_MINOR}
    GURUSTREAM_VER_PATCH=${GURUSTREAM_VER_PATCH}
)

add_executable(gurustreams-windows WIN32
    src/main.cpp
    src/app.rc
)
set_target_properties(gurustreams-windows PROPERTIES OUTPUT_NAME "gurustreams-windows")
target_compile_definitions(gurustreams-windows PRIVATE ${GURUSTREAM_DEFINITIONS})
target_include_directories(gurustreams-windows PRIVATE
    "${CMAKE_CURRENT_BINARY_DIR}/generated"
    "${CMAKE_CURRENT_SOURCE_DIR}/src"
    "${WEBVIEW2_INCLUDE}"
)
target_link_libraries(gurustreams-windows PRIVATE
    "${WEBVIEW2_LIB}"
    ole32 oleaut32 user32 gdi32 shell32 advapi32 winhttp
)
if(MSVC)
    target_compile_options(gurustreams-windows PRIVATE /W4 /SDL /permissive- /utf-8 /EHsc /guard:cf)
    target_link_options(gurustreams-windows PRIVATE /GUARD:CF /DEPENDENTLOADFLAG:0x800 /MANIFEST:EMBED)
    set_property(TARGET gurustreams-windows PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreaded")
endif()

# Portable unit tests for the pure parsing and navigation rules.
add_executable(gurustream-win-tests tests/test_core.cpp)
target_include_directories(gurustream-win-tests PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src")
if(MSVC)
    target_compile_options(gurustream-win-tests PRIVATE /W4 /utf-8 /permissive- /EHsc)
    set_property(TARGET gurustream-win-tests PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreaded")
endif()
