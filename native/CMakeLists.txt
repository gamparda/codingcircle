cmake_minimum_required(VERSION 3.17)
project(battle_native LANGUAGES CXX)
## Native battle engine (GDExtension). godot-cpp is fetched by tools/build_native.sh / CI at GODOT_CPP_DIR.
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
if(NOT GODOT_CPP_DIR)
	set(GODOT_CPP_DIR ${CMAKE_SOURCE_DIR}/godot-cpp)
endif()
# template_release, never the default template_debug: a template_debug godot-cpp leaves the allocation header of
# its containers to the engine, which only debug engines (editor, debug exports) add. In a release export that
# header lands outside the block and corrupts the heap (glibc aborts on Linux; other platforms may run on). A
# template_release godot-cpp adds the header itself, which is right under both engine kinds.
set(GODOTCPP_TARGET template_release CACHE STRING "godot-cpp target (see above)" FORCE)
# Bind only the engine classes the battle engine uses (BattleCore extends RefCounted; godot-cpp adds the few it
# always needs). Without it godot-cpp compiles a wrapper for every one of the ~1000 engine classes.
set(GODOTCPP_BUILD_PROFILE ${CMAKE_SOURCE_DIR}/build_profile.json CACHE PATH "godot-cpp build profile (see above)" FORCE)
add_subdirectory(${GODOT_CPP_DIR} godot-cpp)
# The rules hash is a fingerprint of this source (tools/update_rules_hash.py). Game data carries the same hash
# (scripts/BattleRulesHash.gd) and runs only on a library that reports it.
find_package(Python3 COMPONENTS Interpreter REQUIRED)
execute_process(
	COMMAND ${Python3_EXECUTABLE} ${CMAKE_SOURCE_DIR}/../tools/update_rules_hash.py --print
	OUTPUT_VARIABLE BATTLE_RULES_HASH
	OUTPUT_STRIP_TRAILING_WHITESPACE
	RESULT_VARIABLE BATTLE_RULES_HASH_RESULT)
if(NOT BATTLE_RULES_HASH_RESULT EQUAL 0 OR NOT BATTLE_RULES_HASH MATCHES "^[0-9a-f]+$")
	message(FATAL_ERROR "tools/update_rules_hash.py --print failed")
endif()
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS
	${CMAKE_SOURCE_DIR}/src/battle_core.cpp ${CMAKE_SOURCE_DIR}/src/battle_core.h ${CMAKE_SOURCE_DIR}/src/register_types.cpp
	${CMAKE_SOURCE_DIR}/src/ai_players.cpp ${CMAKE_SOURCE_DIR}/src/ai_players.h
	${CMAKE_SOURCE_DIR}/../tools/update_rules_hash.py)
add_library(battle_native SHARED src/register_types.cpp src/battle_core.cpp src/ai_players.cpp)
target_compile_definitions(battle_native PRIVATE BATTLE_RULES_HASH="${BATTLE_RULES_HASH}")
target_link_libraries(battle_native PRIVATE godot-cpp)
# Bit-identical doubles with GDScript on every platform: no fused multiply-add, no fast-math reassociation.
if(MSVC)
	target_compile_options(battle_native PRIVATE /fp:precise)
else()
	target_compile_options(battle_native PRIVATE -ffp-contract=off -fno-fast-math)
	# A missing definition is a build error, not a library that fails to load.
	if(NOT APPLE)
		target_link_options(battle_native PRIVATE -Wl,--no-undefined)
	endif()
endif()
set_target_properties(battle_native PROPERTIES PREFIX "lib" OUTPUT_NAME "battle_native.${BATTLE_TARGET_SUFFIX}")
