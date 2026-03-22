cmake_minimum_required(VERSION 3.16)

# Enable OBJCXX only on macOS
if(APPLE)
    project(Pulpy VERSION 0.1.0 LANGUAGES CXX OBJCXX)
else()
    project(Pulpy VERSION 0.1.0 LANGUAGES CXX)
endif()

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# Fetch nlohmann/json
include(FetchContent)
FetchContent_Declare(json
    GIT_REPOSITORY https://github.com/nlohmann/json.git
    GIT_TAG v3.11.3
)
FetchContent_MakeAvailable(json)

# Generate version header
configure_file(
    ${CMAKE_SOURCE_DIR}/include/pulpy/version.h.in
    ${CMAKE_SOURCE_DIR}/include/pulpy/version.h
)

# Common sources
set(PULPY_SOURCES
    src/cli/main.cpp
    src/cli/wizard.cpp
    src/core/app.cpp
    src/core/config.cpp
    src/core/detector.cpp
    src/core/node_manager.cpp
    src/bridge/bridge.cpp
)

# Platform-specific sources
if(APPLE)
    list(APPEND PULPY_SOURCES
        src/platform/macos/macos_window.mm
        src/platform/macos/macos_packager.mm
        src/bridge/native_modules.mm
    )
elseif(WIN32)
    list(APPEND PULPY_SOURCES
        src/platform/windows/windows_window.cpp
        src/platform/windows/windows_packager.cpp
    )
elseif(UNIX)
    list(APPEND PULPY_SOURCES
        src/platform/linux/linux_window.cpp
        src/platform/linux/linux_packager.cpp
    )
endif()

# Executable
add_executable(pulpy ${PULPY_SOURCES})

# Include directories
target_include_directories(pulpy PRIVATE
    ${CMAKE_SOURCE_DIR}/include
    ${CMAKE_SOURCE_DIR}/src
)

# Common dependencies
target_link_libraries(pulpy PRIVATE nlohmann_json::nlohmann_json)

# Platform-specific linking
if(APPLE)
    target_link_libraries(pulpy PRIVATE
        "-framework Cocoa"
        "-framework WebKit"
        "-framework UserNotifications"
    )
# Copy assets to build directory
    file(COPY ${CMAKE_SOURCE_DIR}/assets/icons DESTINATION ${CMAKE_BINARY_DIR}/assets)
elseif(WIN32)
    target_link_libraries(pulpy PRIVATE
        user32 ole32 oleaut32
    )
    message(STATUS "Windows build: WebView2 SDK must be installed via NuGet or vcpkg")
elseif(UNIX)
    find_package(PkgConfig REQUIRED)
    pkg_check_modules(GTK3 REQUIRED gtk+-3.0)
    pkg_check_modules(WEBKIT2 REQUIRED webkit2gtk-4.0)

    target_include_directories(pulpy PRIVATE
        ${GTK3_INCLUDE_DIRS}
        ${WEBKIT2_INCLUDE_DIRS}
    )
    target_link_libraries(pulpy PRIVATE
        ${GTK3_LIBRARIES}
        ${WEBKIT2_LIBRARIES}
    )
endif()
