cmake_minimum_required(VERSION 3.21)
project(FaceMagicDesktop LANGUAGES CXX)

include(CTest)
include(GNUInstallDirs)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)

find_package(Qt6 6.7 REQUIRED COMPONENTS Core Gui Qml Quick QuickControls2 Multimedia)
find_package(KF6Kirigami 6.14 REQUIRED)
find_package(PkgConfig REQUIRED)
pkg_check_modules(FFMPEG REQUIRED IMPORTED_TARGET
    libavformat>=60.16 libavcodec>=60.31 libavutil>=58.29 libswscale>=7.5)

add_subdirectory(../engine engine)

add_executable(facemagic
    main.cpp
    controller.cpp
    controller.h
    image_processing.h
    video_processor.cpp
    video_processor.h
    resources.qrc)
target_link_libraries(facemagic PRIVATE
    facemagic_engine Qt6::Core Qt6::Gui Qt6::Qml Qt6::Quick
    Qt6::QuickControls2 Qt6::Multimedia PkgConfig::FFMPEG)
install(TARGETS facemagic RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})
install(FILES com.facemagic.app.desktop DESTINATION ${CMAKE_INSTALL_DATADIR}/applications)
install(FILES ../ios/Assets.xcassets/AppIcon.appiconset/AppIcon.png
    DESTINATION ${CMAKE_INSTALL_DATADIR}/icons/hicolor/1024x1024/apps
    RENAME com.facemagic.app.png)

if(BUILD_TESTING)
    find_package(Qt6 REQUIRED COMPONENTS Test)
    add_executable(linux_video_test tests/video_test.cpp video_processor.cpp video_processor.h)
    target_include_directories(linux_video_test PRIVATE ${CMAKE_CURRENT_SOURCE_DIR})
    target_link_libraries(linux_video_test PRIVATE
        facemagic_engine Qt6::Core Qt6::Gui Qt6::Test PkgConfig::FFMPEG)
    add_test(NAME linux_video_test COMMAND linux_video_test)

    add_executable(linux_controller_test tests/controller_test.cpp controller.cpp controller.h image_processing.h
        video_processor.cpp video_processor.h)
    target_include_directories(linux_controller_test PRIVATE ${CMAKE_CURRENT_SOURCE_DIR})
    target_link_libraries(linux_controller_test PRIVATE facemagic_engine
        Qt6::Core Qt6::Gui Qt6::Quick Qt6::Test PkgConfig::FFMPEG)
    add_test(NAME linux_controller_test COMMAND linux_controller_test)
endif()
