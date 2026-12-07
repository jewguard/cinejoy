cmake_minimum_required(VERSION 3.24)
project(CineJoy LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

set(CINEJOY_VERSION "1.0.9" CACHE STRING "Application semantic version")
set(WEBVIEW2_DIR "" CACHE PATH "Path to extracted Microsoft.Web.WebView2 NuGet package")

if(NOT WEBVIEW2_DIR)
    message(FATAL_ERROR "WEBVIEW2_DIR must point to the extracted Microsoft.Web.WebView2 NuGet directory.")
endif()

add_executable(cinejoy-windows WIN32
    src/main.cpp
    src/app.rc
)

target_compile_definitions(cinejoy-windows PRIVATE
    UNICODE
    _UNICODE
    NOMINMAX
    WIN32_LEAN_AND_MEAN
    CINEJOY_VERSION="${CINEJOY_VERSION}"
)

target_include_directories(cinejoy-windows PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/src"
    "${WEBVIEW2_DIR}/build/native/include"
)

if(MSVC)
    set_property(TARGET cinejoy-windows PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
    target_compile_options(cinejoy-windows PRIVATE
        /W4
        /permissive-
        /EHsc
        $<$<CONFIG:Release>:/O2>
        $<$<CONFIG:Release>:/GL>
        $<$<CONFIG:Release>:/Gy>
    )
    target_link_options(cinejoy-windows PRIVATE
        /MANIFEST:NO
        $<$<CONFIG:Release>:/LTCG>
        $<$<CONFIG:Release>:/OPT:REF>
        $<$<CONFIG:Release>:/OPT:ICF>
    )
endif()

target_link_libraries(cinejoy-windows PRIVATE
    "${WEBVIEW2_DIR}/build/native/x64/WebView2LoaderStatic.lib"
    winhttp
    bcrypt
    ole32
    oleaut32
    shell32
    shlwapi
    user32
    gdi32
    dwmapi
    advapi32
    version
    windowscodecs
    msimg32
)

add_executable(cinejoy-win-tests
    tests/test_core.cpp
)
target_compile_definitions(cinejoy-win-tests PRIVATE
    UNICODE
    _UNICODE
    NOMINMAX
    WIN32_LEAN_AND_MEAN
)
target_include_directories(cinejoy-win-tests PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/src"
)
target_link_libraries(cinejoy-win-tests PRIVATE
    winhttp
    bcrypt
    ole32
    shell32
)
if(MSVC)
    target_compile_options(cinejoy-win-tests PRIVATE /W4 /WX /permissive- /EHsc)
endif()
