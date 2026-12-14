cmake_minimum_required(VERSION 3.25)
project(DreadRuntime LANGUAGES CXX)
if(NOT MSVC)
    message(FATAL_ERROR "Use the x64 MSVC environment matching the Crimson libraries")
endif()
set(CRIMSON_ROOT "" CACHE PATH "Crimson engine with its Release libraries")
set(r "${CRIMSON_ROOT}/build/Release")
set(v "${CRIMSON_ROOT}/build/vcpkg_installed/x64-windows")
set(c "${CRIMSON_ROOT}/third_party/crimson-renderer")
set(bin "${CMAKE_CURRENT_SOURCE_DIR}/../bin")
set(CMAKE_RUNTIME_OUTPUT_DIRECTORY "${bin}")
add_library(DreadRuntime SHARED Runtime.cpp
    "${CRIMSON_ROOT}/src/crimson-renderer/Environment.cpp")
target_compile_features(DreadRuntime PRIVATE cxx_std_20)
target_compile_options(DreadRuntime PRIVATE /utf-8 /permissive- /Zc:__cplusplus /Zc:preprocessor)
target_include_directories(DreadRuntime PRIVATE "${CRIMSON_ROOT}/src" "${r}/crimson-renderer/forward-generated"
    "${r}/generated" "${c}/include" "${c}/include/crimson/renderer/forward" "${c}/src/modeling/include"
    "${r}/crimson-renderer/identity-generated" "${v}/include" "${v}/include/bx/compat/msvc" "${v}/include/tracy")
target_compile_definitions(DreadRuntime PRIVATE WIN32_LEAN_AND_MEAN NOMINMAX BGFX_CONFIG_MAX_VIEWS=512
    BGFX_CONFIG_MULTITHREADED=1 BGFX_CONFIG_PROFILER=1 BGFX_CRIMSON_PROFILING_VERSION=1
    BGFX_CONFIG_DEBUG_ANNOTATION=0 BX_CONFIG_DEBUG=0 CRIMSON_ENABLE_PROFILING=1
    TRACY_ENABLE TRACY_NO_BROADCAST TRACY_NO_CRASH_HANDLER TRACY_ONLY_LOCALHOST TRACY_ON_DEMAND)
target_link_directories(DreadRuntime PRIVATE "${r}" "${r}/crimson-renderer" "${r}/crimson-renderer/src/modeling" "${v}/lib")
target_link_libraries(DreadRuntime PRIVATE crimson-navigation Recast Detour crimson-physics crimson-scene crimson-gameplay Jolt
    crimson-renderer-shared crimson-renderer-forward crimson-renderer-support crimson-renderer-profiler
    crimson-gpu-resources crimson-material-gpu crimson-material-shaders crimson-resources crimson-materials
    crimson-storage bgfx bx bimg bimg_decode lodepng tinyexr meshoptimizer glm miniz TracyClient
    d3d11 d3d12 dxgi d3dcompiler dxguid psapi bcrypt ole32 SDL3)
foreach(dep meshoptimizer miniz z SDL3)
    add_custom_command(TARGET DreadRuntime POST_BUILD COMMAND ${CMAKE_COMMAND} -E copy_if_different
        "${r}/bin/${dep}.dll" "${bin}")
endforeach()
add_executable(DreadRuntimeCheck Check.cpp)
target_link_libraries(DreadRuntimeCheck PRIVATE DreadRuntime)
add_executable(DreadPlayer WIN32 Player.cpp)
target_compile_features(DreadPlayer PRIVATE cxx_std_20)
target_compile_definitions(DreadPlayer PRIVATE NOMINMAX)
target_link_libraries(DreadPlayer PRIVATE DreadRuntime shell32)
install(TARGETS DreadPlayer DreadRuntime RUNTIME DESTINATION .)
install(FILES "${bin}/test.dworld" DESTINATION .)
foreach(dep meshoptimizer miniz z SDL3)
    install(FILES "${bin}/${dep}.dll" DESTINATION .)
endforeach()
