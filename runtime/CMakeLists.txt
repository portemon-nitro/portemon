cmake_minimum_required(VERSION 3.20)
project(portemon_runtime LANGUAGES C CXX)

find_package(ZLIB REQUIRED)

option(PORTEMON_RUNTIME_SANITIZERS "Instrument owned runtime code with ASan and UBSan" OFF)
option(PORTEMON_RUNTIME_THREAD_SANITIZERS "Instrument owned runtime code with TSan" OFF)
option(PORTEMON_RUNTIME_FUZZ "Build libFuzzer targets (requires the sanitizer profile)" OFF)

set(PORTEMON_LOVE_SOURCE_DIR "" CACHE PATH "Pinned LÖVE source tree")
set(PORTEMON_LUA_INCLUDE_DIR "" CACHE PATH "Lua headers from the configured LÖVE build")
set(PORTEMON_MBEDTLS_SOURCE_DIR "" CACHE PATH "Verified Mbed TLS source with digest subset")
set(PORTEMON_JSON_INCLUDE_DIR "" CACHE PATH "Verified nlohmann/json include directory")
foreach(identity PORTEMON_RUNTIME_INPUT_DIGEST PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST PORTEMON_RUNTIME_TARGET PORTEMON_LOVE_COMMIT)
    if(NOT DEFINED ${identity} OR "${${identity}}" STREQUAL "")
        message(FATAL_ERROR "${identity} must be supplied by the runtime build command")
    endif()
endforeach()
string(LENGTH "${PORTEMON_RUNTIME_INPUT_DIGEST}" _portemon_input_length)
if(NOT PORTEMON_RUNTIME_INPUT_DIGEST MATCHES "^[0-9a-f]+$" OR NOT _portemon_input_length EQUAL 64)
    message(FATAL_ERROR "PORTEMON_RUNTIME_INPUT_DIGEST must be lowercase SHA-256")
endif()
string(LENGTH "${PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST}" _portemon_asset_length)
if(NOT PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST MATCHES "^[0-9a-f]+$" OR NOT _portemon_asset_length EQUAL 64)
    message(FATAL_ERROR "PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST must be lowercase SHA-256")
endif()
string(LENGTH "${PORTEMON_LOVE_COMMIT}" _portemon_love_length)
if(NOT PORTEMON_LOVE_COMMIT MATCHES "^[0-9a-f]+$" OR NOT _portemon_love_length EQUAL 40)
    message(FATAL_ERROR "PORTEMON_LOVE_COMMIT must be a lowercase 40-hex engine commit")
endif()
set(PORTEMON_RUNTIME_TARGETS
    linux-x86_64 windows-x86_64 macos-universal
    ios-arm64 ios-simulator-arm64 ios-simulator-x86_64
    android-armeabi-v7a android-arm64-v8a android-x86_64)
if(NOT PORTEMON_RUNTIME_TARGET IN_LIST PORTEMON_RUNTIME_TARGETS)
    message(FATAL_ERROR "PORTEMON_RUNTIME_TARGET is not a known runtime target: ${PORTEMON_RUNTIME_TARGET}")
endif()
configure_file(
    "${PROJECT_SOURCE_DIR}/src/runtime_identity.cpp.in"
    "${CMAKE_CURRENT_BINARY_DIR}/runtime_identity.cpp"
    @ONLY)
set(PORTEMON_RUNTIME_IDENTITY_SOURCE "${CMAKE_CURRENT_BINARY_DIR}/runtime_identity.cpp")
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
    "${PROJECT_SOURCE_DIR}/src/bridge/lua_producer_metadata_raster.cpp"
    "${PROJECT_SOURCE_DIR}/src/bridge/lua_producer_metadata_g2d.cpp"
    "${PROJECT_SOURCE_DIR}/src/bridge/lua_producer_metadata_audio.cpp"
    "${PROJECT_SOURCE_DIR}/src/bridge/lua_producer_metadata_follower.cpp"
    "${PROJECT_SOURCE_DIR}/src/bridge/lua_producer_metadata_catalog.cpp"
    "${PROJECT_SOURCE_DIR}/src/bridge/lua_producer_metadata_scene.cpp"
    "${PROJECT_SOURCE_DIR}/src/bridge/lua_producer_metadata_effect.cpp"
    "${PROJECT_SOURCE_DIR}/src/bridge/lua_producer_metadata_actors.cpp"
    "${PROJECT_SOURCE_DIR}/src/bridge/lua_producer_metadata_items.cpp"
    "${PROJECT_SOURCE_DIR}/src/bridge/lua_producer_metadata_mons.cpp"
    "${PROJECT_SOURCE_DIR}/src/bridge/lua_producer_metadata_ui_data.cpp"
    "${PROJECT_SOURCE_DIR}/src/bridge/lua_producer_metadata_script.cpp"
    "${PROJECT_SOURCE_DIR}/src/bridge/lua_producer_metadata_model.cpp"
    "${PROJECT_SOURCE_DIR}/src/bridge/lua_call.cpp"
    "${PROJECT_SOURCE_DIR}/src/bridge/lua_value.cpp"
    "${PROJECT_SOURCE_DIR}/src/bridge/host_io.cpp"
    "${PROJECT_SOURCE_DIR}/src/bridge/runtime_data.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/host.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/selector.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/request_decode.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/profile.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/operation.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/operation_support.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/map/cells.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/map/scene.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/map/terrain.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/map/terrain_conformer.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/map/map_operation.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/map/map_operation_profile.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/field/cameras.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/field/data.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/field/effects.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/field/field_operation.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/field/field_operation_profile.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/model/model.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/model/model_operation.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/model/model_operation_profile.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/model/building.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/model/catalog.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/audio/swar.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/audio/audio_operation.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/audio/audio_operation_profile.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/audio/sbnk.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/audio/sseq.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/ui/messages.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/ui/raster.cpp"
"${PROJECT_SOURCE_DIR}/src/producer/ui/raster_operation.cpp"
"${PROJECT_SOURCE_DIR}/src/producer/ui/raster_operation_profile.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/ui/g2d_operation.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/ui/g2d_operation_profile.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/ui/g2d_render.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/ui/fonts.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/ui/picture_tracks.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/ui/follower_model_textures.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/ui/easy_chat_data.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/ui/pokedex_data.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/ui/mon_indexed_portrait.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/ui/footprint_atlas.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/ui/ui_data_operation.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/script/script_operation.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/script/script_operation_profile.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/ui/ui_data_operation_profile.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/job.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/items/catalog.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/field/follower_operation.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/field/actors_operation.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/field/actors_operation_profile.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/field/follower_operation_profile.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/items/items_operation.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/items/items_operation_profile.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/mons/care.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/mons/mons_operation.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/mons/mons_operation_profile.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/battle/data.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/battle/encounters.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/battle/battle_operation.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/battle/battle_operation_profile.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/battle/catalog_operation.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/battle/scene_operation.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/battle/effect_operation.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/battle/effect_lowering.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/battle/effect_sources.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/battle/catalog_operation_profile.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/battle/scene_operation_profile.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/battle/effect_operation_profile.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/particle.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/battle/trainers.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/producer.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/session.cpp"
    "${PROJECT_SOURCE_DIR}/src/rom/source.cpp"
    "${PROJECT_SOURCE_DIR}/src/rom/inspect.cpp"
    "${PROJECT_SOURCE_DIR}/src/rom/overlay.cpp"
    "${PROJECT_SOURCE_DIR}/src/producer/scheduler.cpp"
    "${PROJECT_SOURCE_DIR}/src/codec/value.cpp"
    "${PROJECT_SOURCE_DIR}/src/codec/lua.cpp"
    "${PROJECT_SOURCE_DIR}/src/codec/deflate.cpp"
    "${PROJECT_SOURCE_DIR}/src/codec/lz.cpp"
    "${PROJECT_SOURCE_DIR}/src/codec/hash.cpp"
    "${PROJECT_SOURCE_DIR}/src/codec/reader.cpp"
    "${PROJECT_SOURCE_DIR}/src/nitro/spl.cpp"
    "${PROJECT_SOURCE_DIR}/src/nitro/g3d.cpp"
    "${PROJECT_SOURCE_DIR}/src/nitro/g2d.cpp"
    "${PROJECT_SOURCE_DIR}/src/nitro/gx/gx.cpp"
    "${PROJECT_SOURCE_DIR}/src/codec/zip.cpp"
    "${PROJECT_SOURCE_DIR}/src/storage/blob.cpp"
    "${PROJECT_SOURCE_DIR}/src/storage/store.cpp"
    "${PROJECT_SOURCE_DIR}/src/storage/snapshot.cpp"
    "${PROJECT_SOURCE_DIR}/src/storage/snapshot_result_binary.cpp"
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

add_library(portemon_runtime STATIC ${PORTEMON_RUNTIME_SOURCES} ${PORTEMON_RUNTIME_IDENTITY_SOURCE})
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
    MBEDTLS_CONFIG_FILE="digest_config.h"
)

if(MSVC)
  target_compile_options(portemon_runtime PRIVATE /W4 /WX /permissive- /EHsc /Zc:__cplusplus /fp:strict /GS)
else()
  target_compile_options(portemon_runtime PRIVATE
      -Wall -Wextra -Wpedantic -Wconversion -Wsign-conversion -Wshadow
      -Wold-style-cast -Wcast-align -Wnon-virtual-dtor -Woverloaded-virtual
      -Wformat=2 -Werror -Wmissing-prototypes -fno-fast-math -ffp-contract=off
      -fstack-protector-strong
  )
endif()

# libc++ hardening and stack protection in every profile. The
# sanitizer profiles below define the stronger EXTENSIVE variants
# (including _GLIBCXX_ASSERTIONS, consistently for library and test
# code), so the FAST definition applies only when neither sanitizer
# is active. _GLIBCXX_ASSERTIONS stays out of the release profile:
# libstdc++'s debug-mode basic_string out-of-line instantiations in
# library objects can then satisfy unrelated test-object references
# and pull whole bridge translation units into host test executables
# that do not link LuaJIT or LÖVE object symbols.
if(NOT PORTEMON_RUNTIME_SANITIZERS AND NOT PORTEMON_RUNTIME_THREAD_SANITIZERS)
  target_compile_definitions(portemon_runtime PRIVATE
      _LIBCPP_HARDENING_MODE=_LIBCPP_HARDENING_MODE_FAST)
endif()

if(PORTEMON_RUNTIME_THREAD_SANITIZERS)
  if(MSVC OR PORTEMON_RUNTIME_SANITIZERS)
    message(FATAL_ERROR "The runtime thread sanitizer profile is supported only with Clang/GCC on Linux, without the ASan/UBSan profile")
  endif()
  target_compile_options(portemon_runtime PRIVATE -O1 -g -fsanitize=thread -fno-omit-frame-pointer)
  target_compile_definitions(portemon_runtime PRIVATE _GLIBCXX_ASSERTIONS=1
                                                      _LIBCPP_HARDENING_MODE=_LIBCPP_HARDENING_MODE_EXTENSIVE)
  target_link_options(portemon_runtime INTERFACE -fsanitize=thread)
endif()

if(PORTEMON_RUNTIME_SANITIZERS)
  if(MSVC)
    message(FATAL_ERROR "The runtime sanitizer profile is supported only with Clang/GCC on Linux")
  endif()
  target_compile_options(portemon_runtime PRIVATE
      -O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=all
  )
  target_compile_definitions(portemon_runtime PRIVATE _GLIBCXX_ASSERTIONS=1
                                                      _LIBCPP_HARDENING_MODE=_LIBCPP_HARDENING_MODE_EXTENSIVE)
  target_link_options(portemon_runtime INTERFACE -fsanitize=address,undefined)
endif()

include(CTest)
if(BUILD_TESTING)
  add_subdirectory(tests)
endif()
