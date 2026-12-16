# Hajime IME の IBus のエンジン(docs/dev/adr/0012-linux.md)．GNOME など，IBus を入力の枠組みにしているデスクトップで使う．
# IBus が起動する小さなプロセス(src/)で，エンジン(hajime-engine-host)とは Fcitx 5 のアドオンと同じ Rust のブリッジ(../fcitx5/bridge)で話す．
#   cmake -S apps/linux/ibus -B build && cmake --build build && cmake --install build
cmake_minimum_required(VERSION 3.16)
project(hajime-ibus VERSION 0.0.1 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
include(GNUInstallDirs)

find_package(PkgConfig REQUIRED)
pkg_check_modules(IBUS REQUIRED IMPORTED_TARGET ibus-1.0 glib-2.0 gobject-2.0 gio-unix-2.0)

# 配布物では，エンジン・候補ウィンドウ・モデル・辞書と同じ /usr/lib/hajime-ime に置く(tools/linux/package.sh)
set(HAJIME_PREFIX "${CMAKE_INSTALL_PREFIX}/lib/hajime-ime" CACHE PATH "Hajime IME の実行ファイルを置く場所")
set(HAJIME_ENGINE_PATH "${HAJIME_PREFIX}/hajime-engine-host" CACHE FILEPATH "エンジンの実行ファイル")
set(HAJIME_VERSION "0.0.0" CACHE STRING "エンジンのバージョン")
set(VERSION "${HAJIME_VERSION}")
set(EXEC "${HAJIME_PREFIX}/ibus-engine-hajime")
configure_file(conf/hajime.xml "${CMAKE_CURRENT_BINARY_DIR}/hajime.xml" @ONLY)

# GNOME の Wayland では，GNOME Shell の拡張(../gnome-shell)に候補ウィンドウと同じ画像を出してもらう(src/shellpopup.cpp)．
# 画像はブリッジの popup が cairo・pango・fontconfig で描く．どれかが無ければ，この機能を外してビルドする(IBus の候補の一覧に出す)
option(HAJIME_SHELL_POPUP "GNOME Shell の拡張に，候補ウィンドウと同じ絵を出してもらう(要るものが無ければ外す)" ON)
set(HAJIME_SHELL_POPUP_ENABLED OFF)
if(HAJIME_SHELL_POPUP)
    pkg_check_modules(HAJIME_DRAWING QUIET IMPORTED_TARGET cairo pangocairo fontconfig)
    if(HAJIME_DRAWING_FOUND)
        set(HAJIME_SHELL_POPUP_ENABLED ON)
    endif()
endif()
if(HAJIME_SHELL_POPUP_ENABLED)
    message(STATUS "Hajime IME: GNOME Shell の拡張に絵を渡す機能を入れる")
    set(HAJIME_BRIDGE_FEATURES "")
else()
    message(STATUS "Hajime IME: GNOME Shell の拡張に絵を渡す機能を入れない(cairo・pango・fontconfig のどれかが無い)")
    set(HAJIME_BRIDGE_FEATURES "--no-default-features")
endif()

# Rust のブリッジ(Fcitx 5 のアドオンと同じ crate)．版は rust-toolchain.toml，依存は Cargo.lock で固定する
set(HAJIME_BRIDGE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../fcitx5/bridge")
set(HAJIME_BRIDGE_TARGET_DIR "${CMAKE_CURRENT_BINARY_DIR}/bridge")
set(HAJIME_BRIDGE_LIBRARY "${HAJIME_BRIDGE_TARGET_DIR}/release/libhajime_fcitx5_bridge.a")
file(GLOB_RECURSE HAJIME_BRIDGE_SOURCES CONFIGURE_DEPENDS
    "${HAJIME_BRIDGE_DIR}/src/*.rs"
    "${CMAKE_CURRENT_SOURCE_DIR}/../../windows/crates/ipc/src/*.rs"
    "${CMAKE_CURRENT_SOURCE_DIR}/../../windows/crates/tsf/src/*.rs"
    "${CMAKE_CURRENT_SOURCE_DIR}/../../windows/crates/candidate-ui/src/*.rs"
    "${CMAKE_CURRENT_SOURCE_DIR}/../../windows/crates/linux-ui/src/*.rs"
    "${CMAKE_CURRENT_SOURCE_DIR}/../../windows/crates/tokens/src/*.rs")
add_custom_command(
    OUTPUT "${HAJIME_BRIDGE_LIBRARY}"
    COMMAND cargo build --release --locked ${HAJIME_BRIDGE_FEATURES} --manifest-path "${HAJIME_BRIDGE_DIR}/Cargo.toml" --target-dir "${HAJIME_BRIDGE_TARGET_DIR}"
    WORKING_DIRECTORY "${HAJIME_BRIDGE_DIR}"
    DEPENDS ${HAJIME_BRIDGE_SOURCES} "${HAJIME_BRIDGE_DIR}/Cargo.toml" "${HAJIME_BRIDGE_DIR}/Cargo.lock"
    COMMENT "Rust の橋渡しをビルドする"
    USES_TERMINAL)
add_custom_target(hajime-bridge-build DEPENDS "${HAJIME_BRIDGE_LIBRARY}")
add_library(hajime-bridge STATIC IMPORTED)
set_target_properties(hajime-bridge PROPERTIES IMPORTED_LOCATION "${HAJIME_BRIDGE_LIBRARY}")
add_dependencies(hajime-bridge hajime-bridge-build)

find_package(Threads REQUIRED)
add_executable(ibus-engine-hajime src/engine.cpp)
target_include_directories(ibus-engine-hajime PRIVATE "${HAJIME_BRIDGE_DIR}/include")
target_compile_definitions(ibus-engine-hajime PRIVATE HAJIME_ENGINE_PATH="${HAJIME_ENGINE_PATH}")
target_compile_options(ibus-engine-hajime PRIVATE -Wall -Wextra)
target_link_libraries(ibus-engine-hajime PRIVATE PkgConfig::IBUS hajime-bridge Threads::Threads ${CMAKE_DL_LIBS} m)

if(HAJIME_SHELL_POPUP_ENABLED)
    target_sources(ibus-engine-hajime PRIVATE src/shellpopup.cpp)
    target_compile_definitions(ibus-engine-hajime PRIVATE HAJIME_SHELL_POPUP=1)
    target_link_libraries(ibus-engine-hajime PRIVATE PkgConfig::HAJIME_DRAWING)
endif()

install(TARGETS ibus-engine-hajime DESTINATION "${HAJIME_PREFIX}")
# GNOME Shell の拡張．どの利用者でも有効にできる場所に置く(有効にするのは利用者: gnome-extensions enable hajime-ime@haji.men)
install(DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/../gnome-shell/hajime-ime@haji.men"
    DESTINATION "${CMAKE_INSTALL_DATADIR}/gnome-shell/extensions")
install(FILES "${CMAKE_CURRENT_BINARY_DIR}/hajime.xml" DESTINATION "${CMAKE_INSTALL_DATADIR}/ibus/component")
