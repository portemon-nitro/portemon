set(PORTEMON_RUNTIME_TEST_SOURCES
    test_main.cpp
    producer_session_test.cpp
    producer_operation_battle_test.cpp
    producer_operation_bundle_test.cpp
    producer_operation_model_test.cpp
    producer_operation_mon_test.cpp
    producer_operation_raster_g2d_test.cpp
    producer_operation_script_test.cpp
    producer_operation_field_test.cpp
    producer_operation_audio_test.cpp
    producer_operation_misc_test.cpp
    g2d_palette_bank_test.cpp
    mon_catalog_test.cpp
    audio_sbnk_test.cpp
    codec_test.cpp
    nitro_g3d_test.cpp
    nitro_g2d_test.cpp
    nitro_spl_test.cpp
    rom_source_test.cpp
    producer_scheduler_test.cpp
    storage_store_test.cpp
    storage_snapshot_test.cpp
    buffer_test.cpp
    host_test.cpp
    value_test.cpp
)
add_executable(portemon_runtime_tests ${PORTEMON_RUNTIME_TEST_SOURCES})
target_link_libraries(portemon_runtime_tests PRIVATE portemon_runtime)
target_compile_definitions(portemon_runtime_tests PRIVATE
    PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST="${PORTEMON_ASSET_CONTRACT_SOURCE_DIGEST}"
)
set_target_properties(portemon_runtime_tests PROPERTIES
    CXX_STANDARD 20
    CXX_STANDARD_REQUIRED YES
    CXX_EXTENSIONS NO
)
if(MSVC)
  target_compile_options(portemon_runtime_tests PRIVATE /W4 /WX /permissive- /EHsc /Zc:__cplusplus /fp:strict /Zc:preprocessor)
else()
  target_compile_options(portemon_runtime_tests PRIVATE
      -Wall -Wextra -Wpedantic -Wconversion -Wsign-conversion -Wshadow
      -Wold-style-cast -Wcast-align -Wnon-virtual-dtor -Woverloaded-virtual
      -Wformat=2 -Werror -fno-fast-math -ffp-contract=off
  )
endif()
if(PORTEMON_RUNTIME_SANITIZERS)
  target_compile_options(portemon_runtime_tests PRIVATE
      -O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=all
  )
  target_compile_definitions(portemon_runtime_tests PRIVATE _GLIBCXX_ASSERTIONS=1
                                                      _LIBCPP_HARDENING_MODE=_LIBCPP_HARDENING_MODE_EXTENSIVE)
  target_link_options(portemon_runtime_tests PRIVATE -fsanitize=address,undefined)
endif()
if(PORTEMON_RUNTIME_THREAD_SANITIZERS)
  target_compile_options(portemon_runtime_tests PRIVATE -O1 -g -fsanitize=thread -fno-omit-frame-pointer)
  target_compile_definitions(portemon_runtime_tests PRIVATE _GLIBCXX_ASSERTIONS=1
                                                      _LIBCPP_HARDENING_MODE=_LIBCPP_HARDENING_MODE_EXTENSIVE)
  target_link_options(portemon_runtime_tests PRIVATE -fsanitize=thread)
endif()
foreach(suite IN ITEMS
    nitro_spl audio_sbnk nitro_g3d nitro_g2d mon_catalog buffer host value codec
    rom_source g2d_palette_bank producer_operation_battle producer_operation_bundle
    producer_operation_model producer_operation_mon producer_operation_raster_g2d
    producer_operation_script producer_operation_field producer_operation_audio
    producer_operation_misc producer_session producer_scheduler
    storage_store storage_snapshot storage_blob)
  add_test(NAME portemon_runtime_${suite} COMMAND portemon_runtime_tests ${suite})
  set_tests_properties(portemon_runtime_${suite} PROPERTIES TIMEOUT 120)
endforeach()

# libFuzzer smoke targets over untrusted-input decoders. Off by
# default; when on, they require the ASan/UBSan profile and link
# -fsanitize=fuzzer. Run each briefly against its corpus directory:
#   <exe> -max_total_time=10 runtime/tests/fuzz/corpus/<name>
if(PORTEMON_RUNTIME_FUZZ)
  if(NOT PORTEMON_RUNTIME_SANITIZERS)
    message(FATAL_ERROR "PORTEMON_RUNTIME_FUZZ requires PORTEMON_RUNTIME_SANITIZERS=ON")
  endif()
  if(NOT MSVC)
    target_compile_options(portemon_runtime PRIVATE -fsanitize=fuzzer-no-link)
  endif()
  foreach(fuzz_target IN ITEMS lz nitro snapshot)
    add_executable(portemon_runtime_fuzz_${fuzz_target} fuzz/fuzz_${fuzz_target}.cpp)
    target_link_libraries(portemon_runtime_fuzz_${fuzz_target} PRIVATE portemon_runtime)
    set_target_properties(portemon_runtime_fuzz_${fuzz_target} PROPERTIES
        CXX_STANDARD 20 CXX_STANDARD_REQUIRED YES CXX_EXTENSIONS NO)
    if(NOT MSVC)
      target_compile_options(portemon_runtime_fuzz_${fuzz_target} PRIVATE
          -O1 -g -fsanitize=fuzzer,address,undefined -fno-omit-frame-pointer
          -fno-sanitize-recover=all)
      target_link_options(portemon_runtime_fuzz_${fuzz_target} PRIVATE
          -fsanitize=fuzzer,address,undefined)
    endif()
  endforeach()
endif()

add_library(portemon_runtime_host_tests OBJECT host_bridge_test.cpp)
target_link_libraries(portemon_runtime_host_tests PRIVATE portemon_runtime)
target_include_directories(portemon_runtime_host_tests SYSTEM PRIVATE
    "${PORTEMON_LOVE_SOURCE_DIR}/src"
    "${PORTEMON_LOVE_SOURCE_DIR}/src/modules"
    "${PORTEMON_LOVE_SOURCE_DIR}/src/modules/data"
    "${PORTEMON_LOVE_SOURCE_DIR}/src/modules/filesystem"
    "${PORTEMON_LOVE_SOURCE_DIR}/src/modules/image"
    "${PORTEMON_LUA_INCLUDE_DIR}"
)
set_target_properties(portemon_runtime_host_tests PROPERTIES
    CXX_STANDARD 20
    CXX_STANDARD_REQUIRED YES
    CXX_EXTENSIONS NO
)
if(MSVC)
  target_compile_options(portemon_runtime_host_tests PRIVATE /W4 /WX /permissive- /EHsc /Zc:__cplusplus /fp:strict /Zc:preprocessor)
else()
  target_compile_options(portemon_runtime_host_tests PRIVATE
      -Wall -Wextra -Wpedantic -Wconversion -Wsign-conversion -Wshadow
      -Wold-style-cast -Wcast-align -Wnon-virtual-dtor -Woverloaded-virtual
      -Wformat=2 -Werror -fno-fast-math -ffp-contract=off
  )
endif()
if(PORTEMON_RUNTIME_SANITIZERS)
  target_compile_options(portemon_runtime_host_tests PRIVATE
      -O1 -g -fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=all
  )
endif()
if(PORTEMON_RUNTIME_THREAD_SANITIZERS)
  target_compile_options(portemon_runtime_host_tests PRIVATE
      -O1 -g -fsanitize=thread -fno-omit-frame-pointer
  )
endif()
