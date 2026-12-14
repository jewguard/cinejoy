cmake_minimum_required(VERSION 3.24)
project(CineJoy LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

set(CINEJOY_VERSION "1.0.9" CACHE STRING "Application semantic version")
set(WEBVIEW2_DIR "" CACHE PATH "Path to extracted Microsoft.Web.WebView2 NuGet package")
set(CINEJOY_EXPECTED_PUBLISHER_CN "" CACHE STRING "Expected Authenticode publisher CN")
set(CINEJOY_EXPECTED_CERT_THUMBPRINT "" CACHE STRING "Expected Authenticode leaf certificate SHA-256 thumbprint")

set(CINEJOY_VER_MAJOR 1)
set(CINEJOY_VER_MINOR 0)
set(CINEJOY_VER_PATCH 9)
if(CINEJOY_VERSION MATCHES "^([0-9]+)\\.([0-9]+)\\.([0-9]+)")
    set(CINEJOY_VER_MAJOR "${CMAKE_MATCH_1}")
    set(CINEJOY_VER_MINOR "${CMAKE_MATCH_2}")
    set(CINEJOY_VER_PATCH "${CMAKE_MATCH_3}")
endif()

set(WEBVIEW2_ARCH "x64")
if(CMAKE_VS_PLATFORM_NAME STREQUAL "ARM64" OR CMAKE_SYSTEM_PROCESSOR MATCHES "ARM64|aarch64")
    set(WEBVIEW2_ARCH "arm64")
elseif(CMAKE_VS_PLATFORM_NAME STREQUAL "Win32" OR CMAKE_SYSTEM_PROCESSOR MATCHES "^(x86|X86|i686)$")
    set(WEBVIEW2_ARCH "x86")
endif()

if(WEBVIEW2_DIR)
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
        CINEJOY_VER_MAJOR=${CINEJOY_VER_MAJOR}
        CINEJOY_VER_MINOR=${CINEJOY_VER_MINOR}
        CINEJOY_VER_PATCH=${CINEJOY_VER_PATCH}
        CINEJOY_EXPECTED_PUBLISHER_CN="${CINEJOY_EXPECTED_PUBLISHER_CN}"
        CINEJOY_EXPECTED_CERT_THUMBPRINT="${CINEJOY_EXPECTED_CERT_THUMBPRINT}"
    )

    target_include_directories(cinejoy-windows PRIVATE
        "${CMAKE_CURRENT_SOURCE_DIR}/src"
        "${WEBVIEW2_DIR}/build/native/include"
    )

    if(MSVC)
        set_property(TARGET cinejoy-windows PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
        target_compile_options(cinejoy-windows PRIVATE
            /W4
            /WX
            /SDL
            /guard:cf
            /utf-8
            /permissive-
            /EHsc
            $<$<CONFIG:Release>:/O2>
            $<$<CONFIG:Release>:/GL>
            $<$<CONFIG:Release>:/Gy>
        )
        set(CINEJOY_WIN_LINK_OPTS
            /MANIFEST:NO
            /GUARD:CF
            $<$<CONFIG:Release>:/LTCG>
            $<$<CONFIG:Release>:/OPT:REF>
            $<$<CONFIG:Release>:/OPT:ICF>
        )
        if(NOT WEBVIEW2_ARCH STREQUAL "arm64")
            list(APPEND CINEJOY_WIN_LINK_OPTS /CETCOMPAT)
        endif()
        target_link_options(cinejoy-windows PRIVATE ${CINEJOY_WIN_LINK_OPTS})
    endif()

    target_link_libraries(cinejoy-windows PRIVATE
        "${WEBVIEW2_DIR}/build/native/${WEBVIEW2_ARCH}/WebView2LoaderStatic.lib"
        winhttp
        ws2_32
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
        wintrust
        crypt32
    )
endif()

add_executable(cinejoy-win-tests
    tests/test_core.cpp
)
target_compile_definitions(cinejoy-win-tests PRIVATE
    UNICODE
    _UNICODE
    NOMINMAX
    WIN32_LEAN_AND_MEAN
    CINEJOY_EXPECTED_PUBLISHER_CN="${CINEJOY_EXPECTED_PUBLISHER_CN}"
    CINEJOY_EXPECTED_CERT_THUMBPRINT="${CINEJOY_EXPECTED_CERT_THUMBPRINT}"
)
target_include_directories(cinejoy-win-tests PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/src"
)
target_link_libraries(cinejoy-win-tests PRIVATE
    winhttp
    bcrypt
    ole32
    shell32
    wintrust
    crypt32
)
if(MSVC)
    target_compile_options(cinejoy-win-tests PRIVATE /W4 /WX /SDL /guard:cf /utf-8 /permissive- /EHsc)
    target_link_options(cinejoy-win-tests PRIVATE /GUARD:CF)
endif()
