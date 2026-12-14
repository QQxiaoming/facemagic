cmake_minimum_required(VERSION 3.16)
project(FaceMagicEngine LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

if(CMAKE_SYSTEM_NAME STREQUAL "iOS")
    set(OPENCV_FRAMEWORK "" CACHE PATH "Path to opencv2.framework")
    if(NOT EXISTS "${OPENCV_FRAMEWORK}/Headers/opencv.hpp")
        message(FATAL_ERROR "Set OPENCV_FRAMEWORK to the iOS opencv2.framework")
    endif()
    get_filename_component(OPENCV_FRAMEWORK_DIR "${OPENCV_FRAMEWORK}" DIRECTORY)
    set(OpenCV_LIBS "${OPENCV_FRAMEWORK}")
else()
    find_package(OpenCV REQUIRED COMPONENTS core imgproc imgcodecs calib3d)
endif()
set(ONNXRUNTIME_ROOT "" CACHE PATH "ONNX Runtime installation directory")
find_path(ONNXRUNTIME_INCLUDE_DIR onnxruntime_cxx_api.h
    HINTS "${ONNXRUNTIME_ROOT}/include" REQUIRED)
find_library(ONNXRUNTIME_LIBRARY onnxruntime
    HINTS "${ONNXRUNTIME_ROOT}/lib" REQUIRED)

set(VENDOR_DIR "${CMAKE_CURRENT_SOURCE_DIR}/vendor/QFacefusion")
add_library(facemagic_engine STATIC
    ${VENDOR_DIR}/face68landmarks.cpp
    ${VENDOR_DIR}/faceclassifier.cpp
    ${VENDOR_DIR}/faceenhancer.cpp
    ${VENDOR_DIR}/facerecognizer.cpp
    ${VENDOR_DIR}/faceswap.cpp
    ${VENDOR_DIR}/onnxbase.cpp
    ${VENDOR_DIR}/qfacefusion_api.cpp
    ${VENDOR_DIR}/styleganexage.cpp
    ${VENDOR_DIR}/utils.cpp
    ${VENDOR_DIR}/yolov8face.cpp)
target_include_directories(facemagic_engine PUBLIC
    "${VENDOR_DIR}" "${ONNXRUNTIME_INCLUDE_DIR}" ${OpenCV_INCLUDE_DIRS})
target_link_libraries(facemagic_engine PUBLIC ${OpenCV_LIBS} "${ONNXRUNTIME_LIBRARY}")
target_compile_definitions(facemagic_engine PRIVATE
    MODEL_PATH="."
    INSWAPPER_NAME="inswapper_128_fp16.onnx")

if(CMAKE_SYSTEM_NAME STREQUAL "iOS")
    target_compile_definitions(facemagic_engine PRIVATE IOS_FACEFUSION_BUILD)
    target_compile_options(facemagic_engine PRIVATE "-F${OPENCV_FRAMEWORK_DIR}")
elseif(APPLE)
    target_compile_definitions(facemagic_engine PRIVATE MACOS_FACEFUSION_BUILD)
elseif(UNIX)
    target_compile_definitions(facemagic_engine PRIVATE LINUX_FACEFUSION_BUILD)
else()
    message(FATAL_ERROR "Unsupported platform")
endif()

include(CTest)
if(BUILD_TESTING)
    find_package(Threads REQUIRED)
    add_executable(video_audio_pacing_test ../ios/tests/VideoAudioPacingTests.cpp)
    target_include_directories(video_audio_pacing_test PRIVATE ../ios)
    target_link_libraries(video_audio_pacing_test PRIVATE Threads::Threads)
    add_test(NAME video_audio_pacing_test COMMAND video_audio_pacing_test)
    add_executable(engine_smoke_test tests/smoke_test.cpp)
    target_link_libraries(engine_smoke_test PRIVATE facemagic_engine)
    add_test(NAME engine_smoke_test COMMAND engine_smoke_test)
endif()

if(CMAKE_SYSTEM_NAME STREQUAL "iOS" AND FACEMAGIC_BUILD_APP)
    enable_language(OBJCXX)
    set(IOS_FRAMEWORKS
        "-framework UIKit" "-framework Foundation" "-framework CoreGraphics"
        "-framework QuartzCore" "-framework Photos" "-framework PhotosUI"
        "-framework UniformTypeIdentifiers" "-framework Accelerate"
        "-framework AVFoundation" "-framework AVKit" "-framework CoreMedia" "-framework CoreVideo"
        "-framework CoreImage" "-framework ImageIO" "-framework CoreML")
    add_executable(FaceMagic MACOSX_BUNDLE
        ../ios/main.mm
        ../ios/FaceProcessor.mm
        ../ios/TemplateStore.mm
        ../ios/Assets.xcassets)
    set_source_files_properties(../ios/Assets.xcassets PROPERTIES MACOSX_PACKAGE_LOCATION Resources)
    target_link_libraries(FaceMagic PRIVATE facemagic_engine ${IOS_FRAMEWORKS})
    target_compile_options(FaceMagic PRIVATE "-F${OPENCV_FRAMEWORK_DIR}" "-fobjc-arc")
    set_target_properties(FaceMagic PROPERTIES
        OBJCXX_STANDARD 17
        MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/../ios/Info.plist"
        XCODE_ATTRIBUTE_ASSETCATALOG_COMPILER_APPICON_NAME "AppIcon"
        XCODE_ATTRIBUTE_PRODUCT_BUNDLE_IDENTIFIER "com.facemagic.app"
        XCODE_ATTRIBUTE_TARGETED_DEVICE_FAMILY "1,2")
    if(CMAKE_OSX_SYSROOT STREQUAL "maccatalyst")
        set_target_properties(FaceMagic PROPERTIES
            XCODE_ATTRIBUTE_SUPPORTS_MACCATALYST "YES"
            XCODE_ATTRIBUTE_TARGETED_DEVICE_FAMILY "2")
    endif()
    if(BUILD_TESTING)
        target_link_libraries(engine_smoke_test PRIVATE ${IOS_FRAMEWORKS})
        target_link_libraries(video_audio_pacing_test PRIVATE ${IOS_FRAMEWORKS})
        add_executable(face_processor_test ../ios/tests/FaceProcessorTests.mm ../ios/FaceProcessor.mm ../ios/TemplateStore.mm)
        target_include_directories(face_processor_test PRIVATE ../ios)
        target_compile_options(face_processor_test PRIVATE "-F${OPENCV_FRAMEWORK_DIR}" "-fobjc-arc")
        target_link_libraries(face_processor_test PRIVATE facemagic_engine ${IOS_FRAMEWORKS})
        set_target_properties(face_processor_test PROPERTIES OBJCXX_STANDARD 17)
    endif()
endif()
