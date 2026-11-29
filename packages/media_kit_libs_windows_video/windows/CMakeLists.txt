# This file is a part of media_kit (https://github.com/media-kit/media-kit).
#
# Copyright © 2021 & onwards, Hitesh Kumar Saini <saini123hitesh@gmail.com>.
# All rights reserved.
# Use of this source code is governed by MIT license that can be found in the LICENSE file.

cmake_minimum_required(VERSION 3.14)

# This option is read by the other packages which are part of package:media_kit.
option(MEDIA_KIT_LIBS_AVAILABLE "package:media_kit libraries are available." ON)

set(PROJECT_NAME "media_kit_libs_windows_video")
project(${PROJECT_NAME} LANGUAGES CXX)

# Deal with MSVC incompatiblity
add_compile_definitions(_DISABLE_CONSTEXPR_MUTEX_CONSTRUCTOR)

# ------------------------------------------------------------------------------
function(download_and_verify url md5 locationForArchive)
  # Check if the archive exists.
  if(EXISTS "${locationForArchive}")
    file(MD5 "${locationForArchive}" ARCHIVE_MD5)

    # If MD5 doesn't match, delete the archive to download again.
    if(NOT md5 STREQUAL ARCHIVE_MD5)
      file(REMOVE "${locationForArchive}")
      message(STATUS "MD5 mismatch. File deleted.")
    endif()
  endif()

  # Download the archive if it doesn't exist.
  if(NOT EXISTS "${locationForArchive}")
    message(STATUS "Downloading archive from ${url}...")
    # Liquiflux: while the Forgejo repository is private, FORGEJO_TOKEN (from the environment
    # only) is sent to the Forgejo server and nowhere else.
    if(DEFINED ENV{FORGEJO_TOKEN} AND DEFINED LIBMPV_FORGEJO AND url MATCHES "^${LIBMPV_FORGEJO}/")
      file(DOWNLOAD "${url}" "${locationForArchive}" HTTPHEADER "Authorization: token $ENV{FORGEJO_TOKEN}")
    else()
      file(DOWNLOAD "${url}" "${locationForArchive}")
    endif()
    message(STATUS "Downloaded archive to ${locationForArchive}.")

    # Verify MD5 of the newly downloaded file.
    file(MD5 "${locationForArchive}" ARCHIVE_MD5)

    if(md5 STREQUAL ARCHIVE_MD5)
      message(STATUS "${locationForArchive} Verification successful.")
    else()
      message(FATAL_ERROR "${locationForArchive} Integrity check failed, please try to re-build project again.")
    endif()
  endif()
endfunction()

function(check_directory_exists_and_not_empty dir result_var)
  # Check if the directory exists
  if(EXISTS "${dir}")
    # Check if the directory is not empty
    file(GLOB dir_contents "${dir}/*")

    if(dir_contents)
      set(${result_var} TRUE PARENT_SCOPE)
    else()
      set(${result_var} FALSE PARENT_SCOPE)
      message(STATUS "Directory ${dir} exists but is empty!")
    endif()
  else()
    set(${result_var} FALSE PARENT_SCOPE)
    message(STATUS "Directory ${dir} does not exist!")
  endif()
endfunction()

# libmpv archive containing the pre-built shared libraries & headers.
# Liquiflux: our own build (forgeadmin/libmpv-win32-video-cmake, branch liquiflux), media_kit's
# 2024-10-21 recipe with FFmpeg's TrueHD/MLP decoders and spdif muxer added (see LIQUIFLUX.md).
set(LIBMPV_TAG "20241021-liquiflux1")
set(LIBMPV "mpv-dev-x86_64-20261129-git-0f78584.7z")
set(LIBMPV_MD5 "ee71ca56cb4450a445124da9b1210fc8")

# Where the release lives: -DLIQUIFLUX_LIBMPV_WINDOWS_URL=<folder>, else the Forgejo server the
# build runs on (FORGEJO_URL, or GITHUB_SERVER_URL inside Forgejo Actions), else the GitHub copy.
set(LIBMPV_REPO "libmpv-win32-video-cmake/releases/download/${LIBMPV_TAG}")
if(DEFINED ENV{LIQUIFLUX_LIBMPV_WINDOWS_URL})
  set(LIBMPV_BASE "$ENV{LIQUIFLUX_LIBMPV_WINDOWS_URL}")
elseif(DEFINED ENV{FORGEJO_URL})
  string(REGEX REPLACE "/+$" "" LIBMPV_FORGEJO "$ENV{FORGEJO_URL}")
  set(LIBMPV_BASE "${LIBMPV_FORGEJO}/forgeadmin/${LIBMPV_REPO}")
elseif(DEFINED ENV{GITHUB_SERVER_URL} AND NOT "$ENV{GITHUB_SERVER_URL}" MATCHES "github\\.com")
  string(REGEX REPLACE "/+$" "" LIBMPV_FORGEJO "$ENV{GITHUB_SERVER_URL}")
  set(LIBMPV_BASE "${LIBMPV_FORGEJO}/forgeadmin/${LIBMPV_REPO}")
else()
  set(LIBMPV_BASE "https://github.com/foehammer1987/${LIBMPV_REPO}")
endif()
string(REGEX REPLACE "/+$" "" LIBMPV_BASE "${LIBMPV_BASE}")
set(LIBMPV_URL "${LIBMPV_BASE}/${LIBMPV}")

# Download location of the libmpv archive.
set(LIBMPV_ARCHIVE "${CMAKE_BINARY_DIR}/${LIBMPV}")
set(LIBMPV_SRC "${CMAKE_BINARY_DIR}/libmpv-${LIBMPV_TAG}")
# media_kit_video reads this to find the headers and import library (it defaults to
# upstream's "libmpv" folder). A tagged folder keeps an old build dir from reusing a
# stale upstream libmpv.
set(LIQUIFLUX_LIBMPV_SRC "${LIBMPV_SRC}" CACHE INTERNAL "libmpv SDK folder from media_kit_libs_windows_video")

download_and_verify(
  ${LIBMPV_URL}
  ${LIBMPV_MD5}
  ${LIBMPV_ARCHIVE}
)

check_directory_exists_and_not_empty(${LIBMPV_SRC} LIBMPV_SRC_VALID)

# Extract the libmpv archive.
if(NOT LIBMPV_SRC_VALID)
  message(STATUS "Extracting ${LIBMPV}...")
  make_directory("${LIBMPV_SRC}")
  add_custom_target("${PROJECT_NAME}_LIBMPV_EXTRACT" ALL)
  add_custom_command(
    TARGET "${PROJECT_NAME}_LIBMPV_EXTRACT"
    COMMAND "${CMAKE_COMMAND}" -E tar xzf "\"${LIBMPV_ARCHIVE}\""
    COMMAND xcopy "\"${LIBMPV_SRC}/include/mpv\"" "\"${LIBMPV_SRC}/mpv\"" /E /H /C /I
    COMMAND rmdir "\"${LIBMPV_SRC}/include\"" /S /Q
    COMMAND ren "\"${LIBMPV_SRC}/mpv\"" "\"include\""
    WORKING_DIRECTORY "${LIBMPV_SRC}"
  )
endif()

# ------------------------------------------------------------------------------

# ANGLE archive containing the pre-built shared libraries & headers.
set(ANGLE "ANGLE.7z")

# Download URL & MD5 hash of the ANGLE archive.
set(ANGLE_URL "https://github.com/alexmercerind/flutter-windows-ANGLE-OpenGL-ES/releases/download/v1.0.1/ANGLE.7z")
set(ANGLE_MD5 "e866f13e8d552348058afaafe869b1ed")

# Download location of the ANGLE archive.
set(ANGLE_ARCHIVE "${CMAKE_BINARY_DIR}/${ANGLE}")
set(ANGLE_SRC "${CMAKE_BINARY_DIR}/ANGLE")

download_and_verify(
  ${ANGLE_URL}
  ${ANGLE_MD5}
  ${ANGLE_ARCHIVE}
)

check_directory_exists_and_not_empty(${ANGLE_SRC} ANGLE_SRC_VALID)

# Extract the ANGLE archive.
if(NOT ANGLE_SRC_VALID)
  message(STATUS "Extracting ${ANGLE}...")
  make_directory("${ANGLE_SRC}")
  add_custom_target("${PROJECT_NAME}_ANGLE_EXTRACT" ALL)
  add_custom_command(
    TARGET "${PROJECT_NAME}_ANGLE_EXTRACT"
    COMMAND "${CMAKE_COMMAND}" -E tar xzf "\"${ANGLE_ARCHIVE}\""
    WORKING_DIRECTORY "${ANGLE_SRC}"
  )
endif()

# ------------------------------------------------------------------------------
set(PLUGIN_NAME "media_kit_libs_windows_video_plugin")

add_library(
  ${PLUGIN_NAME} SHARED
  "include/media_kit_libs_windows_video/media_kit_libs_windows_video_plugin_c_api.h"
  "media_kit_libs_windows_video_plugin_c_api.cpp"
)

apply_standard_settings(${PLUGIN_NAME})

set_target_properties(
  ${PLUGIN_NAME}
  PROPERTIES
  CXX_VISIBILITY_PRESET
  hidden
)
target_compile_definitions(
  ${PLUGIN_NAME}
  PRIVATE
  FLUTTER_PLUGIN_IMPL
)

target_include_directories(
  ${PLUGIN_NAME} INTERFACE
  "${CMAKE_CURRENT_SOURCE_DIR}/include"
)
target_link_libraries(
  ${PLUGIN_NAME}
  PRIVATE
  flutter
  flutter_wrapper_plugin
)

set(
  media_kit_libs_windows_video_bundled_libraries
  "${LIBMPV_SRC}/libmpv-2.dll"
  "${ANGLE_SRC}/d3dcompiler_47.dll"
  "${ANGLE_SRC}/libEGL.dll"
  "${ANGLE_SRC}/libGLESv2.dll"
  "${ANGLE_SRC}/vk_swiftshader.dll"
  "${ANGLE_SRC}/vulkan-1.dll"
  "${ANGLE_SRC}/zlib.dll"
  PARENT_SCOPE
)
