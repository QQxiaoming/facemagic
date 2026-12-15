cmake_minimum_required(VERSION 3.21)
project(FaceMagicWindowsBackend LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
include(CTest)

find_path(FFMPEG_INCLUDE_DIR libavformat/avformat.h REQUIRED)
foreach(component avformat avcodec avutil swscale)
    find_library(FFMPEG_${component}_LIBRARY NAMES ${component} REQUIRED)
    list(APPEND FFMPEG_LIBRARIES "${FFMPEG_${component}_LIBRARY}")
endforeach()

add_subdirectory(../../engine engine)

add_library(facemagic_windows_media STATIC image_io.cpp video_processor.cpp)
target_include_directories(facemagic_windows_media PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}" PRIVATE "${FFMPEG_INCLUDE_DIR}")
target_link_libraries(facemagic_windows_media PUBLIC facemagic_engine ${FFMPEG_LIBRARIES})
if(WIN32)
    target_sources(facemagic_windows_media PRIVATE wic_image.cpp)
    target_link_libraries(facemagic_windows_media PRIVATE windowscodecs ole32 uuid)
endif()
if(MSVC)
    target_compile_options(facemagic_windows_media PRIVATE /utf-8)
endif()

add_executable(FaceMagicBackend main.cpp)
target_link_libraries(FaceMagicBackend PRIVATE facemagic_windows_media)
if(MSVC)
    target_compile_options(FaceMagicBackend PRIVATE /utf-8)
endif()

if(BUILD_TESTING)
    find_program(FFMPEG_EXECUTABLE ffmpeg REQUIRED)
    find_program(FFPROBE_EXECUTABLE ffprobe REQUIRED)
    add_executable(windows_video_test tests/video_test.cpp)
    target_link_libraries(windows_video_test PRIVATE facemagic_windows_media)
    if(MSVC)
        target_compile_options(windows_video_test PRIVATE /utf-8)
    endif()
    add_test(NAME windows_video_test COMMAND "${CMAKE_COMMAND}"
        "-DFFMPEG=${FFMPEG_EXECUTABLE}" "-DFFPROBE=${FFPROBE_EXECUTABLE}"
        "-DVIDEO_TEST=$<TARGET_FILE:windows_video_test>"
        "-DTEST_DIR=${CMAKE_CURRENT_BINARY_DIR}/video-test-data"
        -P "${CMAKE_CURRENT_SOURCE_DIR}/tests/video_test.cmake")
    add_test(NAME windows_backend_test COMMAND "${CMAKE_COMMAND}"
        "-DFFMPEG=${FFMPEG_EXECUTABLE}" "-DBACKEND=$<TARGET_FILE:FaceMagicBackend>"
        "-DTEST_DIR=${CMAKE_CURRENT_BINARY_DIR}/backend-test-data"
        -P "${CMAKE_CURRENT_SOURCE_DIR}/tests/backend_test.cmake")
    add_executable(windows_image_test tests/image_test.cpp)
    target_link_libraries(windows_image_test PRIVATE facemagic_windows_media)
    if(MSVC)
        target_compile_options(windows_image_test PRIVATE /utf-8)
    endif()
    add_test(NAME windows_image_test COMMAND windows_image_test "${CMAKE_CURRENT_BINARY_DIR}/图像.png")
    if(WIN32)
        add_executable(windows_wic_test tests/wic_test.cpp wic_image.cpp)
        target_include_directories(windows_wic_test PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
        target_link_libraries(windows_wic_test PRIVATE windowscodecs ole32 uuid)
        if(MSVC)
            target_compile_options(windows_wic_test PRIVATE /utf-8)
        endif()
        add_test(NAME windows_wic_test COMMAND "${CMAKE_COMMAND}"
            "-DFFMPEG=${FFMPEG_EXECUTABLE}" "-DWIC_TEST=$<TARGET_FILE:windows_wic_test>"
            "-DTEST_DIR=${CMAKE_CURRENT_BINARY_DIR}/wic-test-data"
            -P "${CMAKE_CURRENT_SOURCE_DIR}/tests/wic_test.cmake")
    endif()
endif()
