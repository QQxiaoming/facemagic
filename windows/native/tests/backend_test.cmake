file(MAKE_DIRECTORY "${TEST_DIR}")

function(expect_exit expected)
    execute_process(COMMAND ${ARGN} RESULT_VARIABLE status OUTPUT_VARIABLE output ERROR_VARIABLE error)
    if(NOT status STREQUAL "${expected}")
        message(FATAL_ERROR "Unexpected exit ${status}, expected ${expected}: ${error}")
    endif()
endfunction()

execute_process(COMMAND "${BACKEND}" RESULT_VARIABLE status ERROR_VARIABLE error)
if(NOT status STREQUAL "2" OR NOT error MATCHES "Usage:")
    message(FATAL_ERROR "Backend did not report invalid arguments: ${error}")
endif()
file(WRITE "${TEST_DIR}/source.jpg" "original")
expect_exit(1 "${BACKEND}" image "${TEST_DIR}" "${TEST_DIR}/source.jpg"
            "${TEST_DIR}/target.jpg" "${TEST_DIR}/source.jpg")
file(READ "${TEST_DIR}/source.jpg" contents)
if(NOT contents STREQUAL "original")
    message(FATAL_ERROR "Backend overwrote the source image")
endif()
execute_process(COMMAND "${BACKEND}" image "${TEST_DIR}" "${TEST_DIR}/missing.jpg"
    "${TEST_DIR}/target.jpg" "${TEST_DIR}/result.png"
    RESULT_VARIABLE status OUTPUT_VARIABLE output ERROR_VARIABLE error)
if(NOT status STREQUAL "1" OR error STREQUAL "" OR NOT output MATCHES "FM_PROGRESS\t0\t")
    message(FATAL_ERROR "Backend did not report the missing image: ${output} ${error}")
endif()
execute_process(COMMAND "${FFMPEG}" -hide_banner -loglevel error -f lavfi -i
    "color=size=32x32:rate=1:duration=1" -frames:v 1 -threads 1 -y "${TEST_DIR}/source.png"
    RESULT_VARIABLE status ERROR_VARIABLE error)
if(NOT status STREQUAL "0")
    message(FATAL_ERROR "Cannot generate test image: ${error}")
endif()
file(RENAME "${TEST_DIR}/source.png" "${TEST_DIR}/源.png")
expect_exit(1 "${BACKEND}" image "${TEST_DIR}" "${TEST_DIR}/源.png"
            "${TEST_DIR}/源.png" "${TEST_DIR}/result.png")
if(EXISTS "${TEST_DIR}/result.png")
    message(FATAL_ERROR "Backend produced a result with missing models")
endif()
