set(PORTEMON_RUNTIME_TEST_SOURCES
    test_main.cpp
    buffer_test.cpp
    host_test.cpp
    value_test.cpp
)
add_executable(portemon_runtime_tests ${PORTEMON_RUNTIME_TEST_SOURCES})
target_link_libraries(portemon_runtime_tests PRIVATE portemon_runtime)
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
