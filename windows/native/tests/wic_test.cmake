file(MAKE_DIRECTORY "${TEST_DIR}")
execute_process(COMMAND "${FFMPEG}" -hide_banner -loglevel error -f lavfi
    -i "testsrc=size=16x8:rate=1:duration=1" -frames:v 1 -threads 1 -y "${TEST_DIR}/fixture.jpg"
    RESULT_VARIABLE status ERROR_VARIABLE error)
if(NOT status STREQUAL "0")
    message(FATAL_ERROR "Cannot generate WIC test image: ${error}")
endif()
execute_process(COMMAND "${WIC_TEST}" "${TEST_DIR}/fixture.jpg" "${TEST_DIR}/媒体"
    RESULT_VARIABLE status OUTPUT_VARIABLE output ERROR_VARIABLE error)
if(NOT status STREQUAL "0")
    message(FATAL_ERROR "WIC image test failed (${status}): ${output} ${error}")
endif()
