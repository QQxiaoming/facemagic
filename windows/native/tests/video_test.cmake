file(MAKE_DIRECTORY "${TEST_DIR}")

function(run)
    execute_process(COMMAND ${ARGN} RESULT_VARIABLE status OUTPUT_VARIABLE output ERROR_VARIABLE error)
    if(NOT status STREQUAL "0")
        message(FATAL_ERROR "Command failed (${status}): ${ARGN}\n${output}\n${error}")
    endif()
endfunction()

function(probe file entries output)
    execute_process(COMMAND "${FFPROBE}" -v error -select_streams v:0 -show_entries "${entries}"
        -of csv=p=0 "${file}" RESULT_VARIABLE status OUTPUT_VARIABLE value ERROR_VARIABLE error)
    if(NOT status STREQUAL "0")
        message(FATAL_ERROR "ffprobe failed: ${error}")
    endif()
    string(STRIP "${value}" value)
    set("${output}" "${value}" PARENT_SCOPE)
endfunction()

set(input "${TEST_DIR}/input.mp4")
set(output "${TEST_DIR}/output.mp4")
run("${FFMPEG}" -hide_banner -loglevel error -f lavfi -i "testsrc=size=64x64:rate=5:duration=1"
    -itsoffset 0.25 -f lavfi -i "sine=frequency=440:duration=1"
    -f lavfi -i "sine=frequency=880:duration=1" -map 0:v -map 1:a -map 2:a
    -vf "select=not(eq(n\\,2))" -fps_mode vfr -c:v mpeg4 -c:a aac
    -video_track_timescale 90000 -y "${input}")
run("${VIDEO_TEST}" "${input}" "${output}" mpeg4 64 64)
probe("${input}" "packet=pts_time,duration_time" before)
probe("${output}" "packet=pts_time,duration_time" after)
if(NOT before STREQUAL after)
    message(FATAL_ERROR "Video timestamps changed:\n${before}\n${after}")
endif()
run("${FFMPEG}" -hide_banner -loglevel error -i "${input}" -map 0:a:0 -f s16le -y "${TEST_DIR}/first.pcm")
run("${FFMPEG}" -hide_banner -loglevel error -i "${input}" -map 0:a:1 -f s16le -y "${TEST_DIR}/second.pcm")
run("${FFMPEG}" -hide_banner -loglevel error -i "${output}" -map 0:a:0 -f s16le -y "${TEST_DIR}/output.pcm")
file(SHA256 "${TEST_DIR}/first.pcm" first)
file(SHA256 "${TEST_DIR}/second.pcm" second)
file(SHA256 "${TEST_DIR}/output.pcm" actual)
if(NOT first STREQUAL actual OR first STREQUAL second)
    message(FATAL_ERROR "First audio track was not preserved")
endif()

file(MAKE_DIRECTORY "${TEST_DIR}/媒体")
file(COPY_FILE "${input}" "${TEST_DIR}/媒体/输入.mp4")
run("${VIDEO_TEST}" "${TEST_DIR}/媒体/输入.mp4" "${TEST_DIR}/媒体/输出.mp4" normal 64 64)
run("${VIDEO_TEST}" "${input}" "${TEST_DIR}/cancel.mp4" cancel)
run("${VIDEO_TEST}" "${input}" "${TEST_DIR}/no-face.mp4" no-face)

run("${FFMPEG}" -hide_banner -loglevel error -f lavfi -i "testsrc=size=96x64:rate=1:duration=1"
    -c:v mpeg4 -y "${TEST_DIR}/unrotated.mp4")
run("${FFMPEG}" -hide_banner -loglevel error -display_rotation 90 -i "${TEST_DIR}/unrotated.mp4"
    -c copy -y "${TEST_DIR}/rotated.mp4")
run("${FFMPEG}" -hide_banner -loglevel error -i "${TEST_DIR}/rotated.mp4"
    -frames:v 1 -threads 1 -y "${TEST_DIR}/rotation-reference.png")
run("${VIDEO_TEST}" "${TEST_DIR}/rotated.mp4" "${TEST_DIR}/rotation-output.mp4"
    rotation 64 96 "${TEST_DIR}/rotation-reference.png")
probe("${TEST_DIR}/rotated.mp4" "stream_side_data=rotation" before)
probe("${TEST_DIR}/rotation-output.mp4" "stream_side_data=rotation" after)
if(NOT before STREQUAL after OR before STREQUAL "")
    message(FATAL_ERROR "Video rotation metadata changed: ${before}, ${after}")
endif()

foreach(range tv pc)
    run("${FFMPEG}" -hide_banner -loglevel error -f lavfi -i "color=c=0xF523B9:size=64x64:rate=1:duration=1"
        -vf "scale=out_range=${range}:out_color_matrix=bt709" -c:v libx264 -pix_fmt yuv420p
        -color_range "${range}" -colorspace bt709 -color_primaries bt709 -color_trc bt709
        -y "${TEST_DIR}/color-${range}.mp4")
    run("${VIDEO_TEST}" "${TEST_DIR}/color-${range}.mp4" "${TEST_DIR}/color-out-${range}.mp4" color)
    run("${VIDEO_TEST}" "${TEST_DIR}/color-out-${range}.mp4" "${TEST_DIR}/color-check-${range}.mp4" color)
    probe("${TEST_DIR}/color-${range}.mp4" "stream=color_space,color_range" before)
    probe("${TEST_DIR}/color-out-${range}.mp4" "stream=color_space,color_range" after)
    if(NOT before STREQUAL after)
        message(FATAL_ERROR "Video color metadata changed: ${before}, ${after}")
    endif()
endforeach()

run("${FFMPEG}" -hide_banner -loglevel error -f lavfi -i "color=size=64x64:rate=1:duration=2"
    -c:v libx264 -x264-params "keyint=1:transfer=bt709" -f h264 -y "${TEST_DIR}/sdr.h264")
foreach(transfer smpte2084 arib-std-b67)
    run("${FFMPEG}" -hide_banner -loglevel error -f lavfi -i "color=size=64x64:rate=1:duration=2"
        -c:v libx264 -x264-params "keyint=1:transfer=${transfer}" -f h264 -y "${TEST_DIR}/hdr.h264")
    execute_process(COMMAND "${CMAKE_COMMAND}" -E cat "${TEST_DIR}/sdr.h264" "${TEST_DIR}/hdr.h264"
        OUTPUT_FILE "${TEST_DIR}/combined.h264" RESULT_VARIABLE status)
    if(NOT status STREQUAL "0")
        message(FATAL_ERROR "Cannot concatenate HDR test streams")
    endif()
    run("${FFMPEG}" -hide_banner -loglevel error -r 1 -i "${TEST_DIR}/combined.h264"
        -c copy -y "${TEST_DIR}/hdr.mp4")
    run("${VIDEO_TEST}" "${TEST_DIR}/hdr.mp4" "${TEST_DIR}/hdr-output.mp4" hdr 64 64 2)
endforeach()
