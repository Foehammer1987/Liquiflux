# Media3's FFmpeg audio decoder JNI (androidx/media 1.11.1, libraries/decoder_ffmpeg, Apache 2.0),
# built without an FFmpeg of its own: it calls the one inside libmpv.so (see ffmpeg_jni.cc).
cmake_minimum_required(VERSION 3.18.1)
project(ffmpegJNI CXX)
set(CMAKE_CXX_STANDARD 11)
add_library(ffmpegJNI SHARED ffmpeg_jni.cc)
target_include_directories(ffmpegJNI PRIVATE include)
set_target_properties(ffmpegJNI PROPERTIES CXX_VISIBILITY_PRESET hidden VISIBILITY_INLINES_HIDDEN ON)
find_library(log_lib log)
target_link_libraries(ffmpegJNI PRIVATE ${log_lib} dl)
target_link_options(ffmpegJNI PRIVATE "-Wl,-z,max-page-size=16384")
