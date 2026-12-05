cmake_minimum_required(VERSION 3.20)
project(portemon_runtime LANGUAGES C CXX)

find_package(ZLIB REQUIRED)

option(PORTEMON_RUNTIME_SANITIZERS "Instrument owned runtime code with ASan and UBSan" OFF)

set(PORTEMON_LOVE_SOURCE_DIR "" CACHE PATH "Pinned LÖVE source tree")
set(PORTEMON_LUA_INCLUDE_DIR "" CACHE PATH "Lua headers from the configured LÖVE build")
set(PORTEMON_MBEDTLS_SOURCE_DIR "" CACHE PATH "Verified Mbed TLS source with digest subset")
set(PORTEMON_JSON_INCLUDE_DIR "" CACHE PATH "Verified nlohmann/json include directory")
foreach(identity PORTEMON_RUNTIME_INPUT_DIGEST PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST PORTEMON_RUNTIME_TARGET)
    if(NOT DEFINED ${identity} OR "${${identity}}" STREQUAL "")
        message(FATAL_ERROR "${identity} must be supplied by scripts/runtime.py build")
    endif()
endforeach()
if(NOT EXISTS "${PORTEMON_LOVE_SOURCE_DIR}/src/common/Data.h")
    message(FATAL_ERROR "PORTEMON_LOVE_SOURCE_DIR must identify the pinned LÖVE source tree")
endif()
if(NOT EXISTS "${PORTEMON_LUA_INCLUDE_DIR}/lua.h")
    message(FATAL_ERROR "PORTEMON_LUA_INCLUDE_DIR must contain the configured LÖVE lua.h")
endif()
if(NOT EXISTS "${PORTEMON_MBEDTLS_SOURCE_DIR}/library/sha1.c" OR
   NOT EXISTS "${PORTEMON_MBEDTLS_SOURCE_DIR}/library/sha256.c" OR
   NOT EXISTS "${PORTEMON_MBEDTLS_SOURCE_DIR}/library/platform_util.c")
    message(FATAL_ERROR "PORTEMON_MBEDTLS_SOURCE_DIR must contain the pinned digest source subset")
endif()
if(NOT EXISTS "${PORTEMON_JSON_INCLUDE_DIR}/json.hpp")
    message(FATAL_ERROR "PORTEMON_JSON_INCLUDE_DIR must contain the pinned json.hpp")
endif()

set(PORTEMON_RUNTIME_SOURCES
    "${PROJECT_SOURCE_DIR}/src/bridge/lua_module.cpp"
    "${PROJECT_SOURCE_DIR}/src/bridge/lua_producer.cpp"
    "${PROJECT_SOURCE_DIR}/src/bridge/lua_call.cpp"
    "${PROJECT_SOURCE_DIR}/src/bridge/lua_value.cpp"
    "${PROJECT_SOURCE_DIR}/src/bridge/host_io.cpp"
    "${PROJECT_SOURCE_DIR}/src/bridge/runtime_data.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/host.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/profile.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/operation.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/job.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/producer.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/session.cpp"
    "${PROJECT_SOURCE_DIR}/src/rom/source.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/scheduler.cpp"
    "${PROJECT_SOURCE_DIR}/src/codec/value.cpp"
    "${PROJECT_SOURCE_DIR}/src/codec/lua.cpp"
    "${PROJECT_SOURCE_DIR}/src/codec/deflate.cpp"
    "${PROJECT_SOURCE_DIR}/src/codec/hash.cpp"
    "${PROJECT_SOURCE_DIR}/src/codec/zip.cpp"
    "${PROJECT_SOURCE_DIR}/src/storage/blob.cpp"
    "${PROJECT_SOURCE_DIR}/src/storage/store.cpp"
    "${PROJECT_SOURCE_DIR}/src/storage/snapshot.cpp"
    "${PROJECT_SOURCE_DIR}/src/storage/buffer.cpp"
)

add_library(portemon_runtime_digest OBJECT
    "${PORTEMON_MBEDTLS_SOURCE_DIR}/library/sha1.c"
    "${PORTEMON_MBEDTLS_SOURCE_DIR}/library/sha256.c"
    "${PORTEMON_MBEDTLS_SOURCE_DIR}/library/platform_util.c"
)
set_target_properties(portemon_runtime_digest PROPERTIES POSITION_INDEPENDENT_CODE YES)
target_include_directories(portemon_runtime_digest SYSTEM PRIVATE
    "${PORTEMON_MBEDTLS_SOURCE_DIR}/include"
    "${PORTEMON_MBEDTLS_SOURCE_DIR}/library"
)
target_include_directories(portemon_runtime_digest PRIVATE "${PROJECT_SOURCE_DIR}")
target_compile_definitions(portemon_runtime_digest PRIVATE MBEDTLS_CONFIG_FILE="digest_config.h")

add_library(portemon_runtime STATIC ${PORTEMON_RUNTIME_SOURCES})
target_link_libraries(portemon_runtime PRIVATE ZLIB::ZLIB)
target_sources(portemon_runtime PRIVATE $<TARGET_OBJECTS:portemon_runtime_digest>)
set_target_properties(portemon_runtime PROPERTIES
    CXX_STANDARD 20
    CXX_STANDARD_REQUIRED YES
    CXX_EXTENSIONS NO
    POSITION_INDEPENDENT_CODE YES
)
target_include_directories(portemon_runtime PUBLIC "${PROJECT_SOURCE_DIR}/..")
target_include_directories(portemon_runtime SYSTEM PRIVATE
    "${PORTEMON_LOVE_SOURCE_DIR}/src"
    "${PORTEMON_LOVE_SOURCE_DIR}/src/modules"
    "${PORTEMON_LOVE_SOURCE_DIR}/src/modules/data"
    "${PORTEMON_LUA_INCLUDE_DIR}"
    "${PORTEMON_JSON_INCLUDE_DIR}"
    "${PORTEMON_MBEDTLS_SOURCE_DIR}/include"
    "${PORTEMON_MBEDTLS_SOURCE_DIR}/library"
)
target_include_directories(portemon_runtime PRIVATE "${PROJECT_SOURCE_DIR}")
target_compile_definitions(portemon_runtime PRIVATE
    PORTEMON_RUNTIME_INPUT_DIGEST="${PORTEMON_RUNTIME_INPUT_DIGEST}"
    PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST="${PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST}"
    PORTEMON_RUNTIME_TARGET="${PORTEMON_RUNTIME_TARGET}"
    MBEDTLS_CONFIG_FILE="digest_config.h"
)

if(MSVC)
  target_compile_options(portemon_runtime PRIVATE /W4 /WX /permissive- /EHsc /Zc:__cplusplus /fp:strict)
else()
  target_compile_options(portemon_runtime PRIVATE
      -Wall -Wextra -Wpedantic -Wconversion -Wsign-conversion -Wshadow
      -Wold-style-cast -Wcast-align -Wnon-virtual-dtor -Woverloaded-virtual
      -Wformat=2 -Werror -fno-fast-math -ffp-contract=off
  )
endif()

if(PORTEMON_RUNTIME_SANITIZERS)
  if(MSVC)
    message(FATAL_ERROR "The runtime sanitizer profile is supported only with Clang/GCC on Linux")
  endif()
  target_compile_options(portemon_runtime PRIVATE
      -O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=all
  )
  target_link_options(portemon_runtime INTERFACE -fsanitize=address,undefined)
endif()

include(CTest)
if(BUILD_TESTING)
  add_subdirectory(tests)
endif()
