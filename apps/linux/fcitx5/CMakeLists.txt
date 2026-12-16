# Hajime IME の Fcitx 5 のアドオン(docs/dev/adr/0012-linux.md)．
# C++ の薄いラッパー(src/)と，エンジンと話す Rust のブリッジ(bridge/．静的ライブラリ)を 1 つのモジュールにする．
#   cmake -S apps/linux/fcitx5 -B build && cmake --build build && cmake --install build
cmake_minimum_required(VERSION 3.16)
project(hajime-fcitx5 VERSION 0.0.1 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
include(GNUInstallDirs)

find_package(Fcitx5Core 5.0 REQUIRED)

# エンジン(hajime-engine-host)を置く場所．アドオンは，エンジンが動いていなければここから起こす．
# 配布物では，エンジン・候補ウィンドウ・モデル・辞書を /usr/lib/hajime-ime にまとめて置く(tools/linux/package.sh)
set(HAJIME_ENGINE_PATH "${CMAKE_INSTALL_PREFIX}/lib/hajime-ime/hajime-engine-host" CACHE FILEPATH "エンジンの実行ファイル")
# アドオンの設定に書くバージョン．配布物では tools/release/version.sh linux の値を渡す
set(HAJIME_VERSION "0.0.0" CACHE STRING "アドオンのバージョン")
set(VERSION "${HAJIME_VERSION}")
configure_file(conf/addon.conf "${CMAKE_CURRENT_BINARY_DIR}/addon.conf" @ONLY)

# Fcitx 5 の決まった置き場所．古い Fcitx 5 の CMake の設定に無いときは，distro の標準の場所にする
if(NOT DEFINED FCITX_INSTALL_ADDONDIR)
    set(FCITX_INSTALL_ADDONDIR "${CMAKE_INSTALL_LIBDIR}/fcitx5")
endif()
if(NOT DEFINED FCITX_INSTALL_PKGDATADIR)
    set(FCITX_INSTALL_PKGDATADIR "${CMAKE_INSTALL_DATADIR}/fcitx5")
endif()

# Rust のブリッジ．版は bridge/rust-toolchain.toml，依存は bridge/Cargo.lock で固定する
set(HAJIME_BRIDGE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/bridge")
set(HAJIME_BRIDGE_TARGET_DIR "${CMAKE_CURRENT_BINARY_DIR}/bridge")
set(HAJIME_BRIDGE_LIBRARY "${HAJIME_BRIDGE_TARGET_DIR}/release/libhajime_fcitx5_bridge.a")
file(GLOB_RECURSE HAJIME_BRIDGE_SOURCES CONFIGURE_DEPENDS
    "${HAJIME_BRIDGE_DIR}/src/*.rs"
    "${CMAKE_CURRENT_SOURCE_DIR}/../../windows/crates/ipc/src/*.rs"
    "${CMAKE_CURRENT_SOURCE_DIR}/../../windows/crates/tsf/src/*.rs"
    "${CMAKE_CURRENT_SOURCE_DIR}/../../windows/crates/candidate-ui/src/*.rs"
    "${CMAKE_CURRENT_SOURCE_DIR}/../../windows/crates/linux-ui/src/*.rs"
    "${CMAKE_CURRENT_SOURCE_DIR}/../../windows/crates/tokens/src/*.rs")

# Wayland の入力欄に，候補ウィンドウと同じ画像を描いた入力位置のウィンドウ(zwp_input_popup_surface_v2)を出す(src/waylandpopup.cpp)．
# 要るもの: Fcitx 5 の wayland のモジュールのヘッダー(fcitx5-modules-dev など)，wayland-client と wayland-scanner，
# 画像を描く cairo・pango・fontconfig．どれかが無ければ，この機能を外してビルドする(Wayland の入力欄は Fcitx 5 の候補の一覧に出す)
option(HAJIME_WAYLAND_POPUP "Wayland の入力欄に，候補ウィンドウと同じ絵の入力位置のウィンドウを出す(要るものが無ければ外す)" ON)
set(HAJIME_WAYLAND_POPUP_ENABLED OFF)
if(HAJIME_WAYLAND_POPUP)
    find_package(Fcitx5Module QUIET COMPONENTS Wayland)
    find_package(PkgConfig QUIET)
    if(PkgConfig_FOUND)
        pkg_check_modules(HAJIME_WAYLAND_CLIENT QUIET IMPORTED_TARGET wayland-client)
        pkg_check_modules(HAJIME_DRAWING QUIET IMPORTED_TARGET cairo pangocairo fontconfig)
    endif()
    find_program(HAJIME_WAYLAND_SCANNER wayland-scanner)
    if(TARGET Fcitx5::Module::Wayland AND HAJIME_WAYLAND_CLIENT_FOUND AND HAJIME_DRAWING_FOUND AND HAJIME_WAYLAND_SCANNER)
        set(HAJIME_WAYLAND_POPUP_ENABLED ON)
    endif()
endif()
if(HAJIME_WAYLAND_POPUP_ENABLED)
    message(STATUS "Hajime IME: Wayland の入力位置のウィンドウを入れる")
    set(HAJIME_BRIDGE_FEATURES "")
else()
    message(STATUS "Hajime IME: Wayland の入力位置のウィンドウを入れない(Fcitx 5 の wayland のモジュールのヘッダー・wayland-client・wayland-scanner・cairo・pango・fontconfig のどれかが無い)")
    set(HAJIME_BRIDGE_FEATURES "--no-default-features")
endif()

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
add_library(hajime MODULE src/engine.cpp)
set_target_properties(hajime PROPERTIES PREFIX "")
target_include_directories(hajime PRIVATE "${HAJIME_BRIDGE_DIR}/include")
target_compile_definitions(hajime PRIVATE HAJIME_ENGINE_PATH="${HAJIME_ENGINE_PATH}")
target_compile_options(hajime PRIVATE -Wall -Wextra)
# Rust の静的ライブラリが使う C の標準ライブラリの部品
target_link_libraries(hajime PRIVATE Fcitx5::Core hajime-bridge Threads::Threads ${CMAKE_DL_LIBS} m)

if(HAJIME_WAYLAND_POPUP_ENABLED)
    # 入力メソッドのプロトコルの定義(protocols/input-method-unstable-v2.xml)から，C のコードを作る
    enable_language(C)
    set(HAJIME_PROTOCOL_XML "${CMAKE_CURRENT_SOURCE_DIR}/protocols/input-method-unstable-v2.xml")
    set(HAJIME_PROTOCOL_DIR "${CMAKE_CURRENT_BINARY_DIR}/protocols")
    set(HAJIME_PROTOCOL_HEADER "${HAJIME_PROTOCOL_DIR}/input-method-unstable-v2-client-protocol.h")
    set(HAJIME_PROTOCOL_CODE "${HAJIME_PROTOCOL_DIR}/input-method-unstable-v2-protocol.c")
    file(MAKE_DIRECTORY "${HAJIME_PROTOCOL_DIR}")
    add_custom_command(
        OUTPUT "${HAJIME_PROTOCOL_HEADER}"
        COMMAND "${HAJIME_WAYLAND_SCANNER}" client-header "${HAJIME_PROTOCOL_XML}" "${HAJIME_PROTOCOL_HEADER}"
        DEPENDS "${HAJIME_PROTOCOL_XML}"
        VERBATIM)
    # private-code にして，インターフェースの表を外に見せない(Fcitx 5 が持つ同じ名前の表と混ざらないように)
    add_custom_command(
        OUTPUT "${HAJIME_PROTOCOL_CODE}"
        COMMAND "${HAJIME_WAYLAND_SCANNER}" private-code "${HAJIME_PROTOCOL_XML}" "${HAJIME_PROTOCOL_CODE}"
        DEPENDS "${HAJIME_PROTOCOL_XML}"
        VERBATIM)
    target_sources(hajime PRIVATE src/waylandpopup.cpp "${HAJIME_PROTOCOL_CODE}" "${HAJIME_PROTOCOL_HEADER}")
    target_include_directories(hajime PRIVATE "${HAJIME_PROTOCOL_DIR}")
    target_compile_definitions(hajime PRIVATE HAJIME_WAYLAND_POPUP=1)
    # デスクトップの外観(ライト・ダーク，コントラスト，アニメーション効果)は，Fcitx 5 の D-Bus のモジュールの接続で
    # デスクトップのポータル(xdg-desktop-portal)から読む(src/appearance.cpp)．モジュールのヘッダーが無ければ，既定の外観のまま描く
    find_package(Fcitx5Module QUIET COMPONENTS DBus)
    if(TARGET Fcitx5::Module::DBus)
        target_sources(hajime PRIVATE src/appearance.cpp)
        target_compile_definitions(hajime PRIVATE HAJIME_PORTAL_APPEARANCE=1)
        target_link_libraries(hajime PRIVATE Fcitx5::Module::DBus)
    endif()
    # 候補ウィンドウと同じ画像を描く Rust の静的ライブラリが，cairo・pango・fontconfig を使う
    target_link_libraries(hajime PRIVATE Fcitx5::Module::Wayland PkgConfig::HAJIME_WAYLAND_CLIENT PkgConfig::HAJIME_DRAWING)
endif()

install(TARGETS hajime DESTINATION "${FCITX_INSTALL_ADDONDIR}")
install(FILES "${CMAKE_CURRENT_BINARY_DIR}/addon.conf" RENAME hajime.conf DESTINATION "${FCITX_INSTALL_PKGDATADIR}/addon")
install(FILES conf/inputmethod.conf RENAME hajime.conf DESTINATION "${FCITX_INSTALL_PKGDATADIR}/inputmethod")
