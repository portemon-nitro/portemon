set(PORTEMON_RUNTIME_TEST_SOURCES
    allocation_failure_seam.cpp
    test_main.cpp
    producer_session_test.cpp
    producer_operation_test.cpp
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
  target_compile_options(portemon_runtime_tests PRIVATE /W4 /WX /permissive- /EHsc /Zc:__cplusplus /fp:strict)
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
  target_link_options(portemon_runtime_tests PRIVATE -fsanitize=address,undefined)
endif()
add_test(NAME portemon_runtime_tests COMMAND portemon_runtime_tests)
add_test(NAME portemon_runtime_producer_session
    COMMAND portemon_runtime_tests producer_session
)
add_test(NAME portemon_runtime_producer_operation
    COMMAND portemon_runtime_tests producer_operation
)
add_test(NAME portemon_runtime_codec
    COMMAND portemon_runtime_tests codec
)
add_test(NAME portemon_runtime_nitro_g3d
    COMMAND portemon_runtime_tests nitro_g3d
)
add_test(NAME portemon_runtime_nitro_g2d
    COMMAND portemon_runtime_tests nitro_g2d
)
add_test(NAME portemon_runtime_nitro_spl
    COMMAND portemon_runtime_tests nitro_spl
)
add_test(NAME portemon_runtime_rom_source
    COMMAND portemon_runtime_tests rom_source
)
add_test(NAME portemon_runtime_producer_scheduler
    COMMAND portemon_runtime_tests producer_scheduler
)
add_test(NAME portemon_runtime_storage_store
    COMMAND portemon_runtime_tests storage_store
)
add_test(NAME portemon_runtime_storage_snapshot
    COMMAND portemon_runtime_tests storage_snapshot
)
add_test(NAME portemon_runtime_storage_blob
    COMMAND portemon_runtime_tests storage_blob
)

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
  target_compile_options(portemon_runtime_host_tests PRIVATE /W4 /WX /permissive- /EHsc /Zc:__cplusplus /fp:strict)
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
