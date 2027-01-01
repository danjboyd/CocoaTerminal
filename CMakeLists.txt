# SPDX-License-Identifier: LGPL-2.1-or-later
# Copyright (C) 2026 Daniel Boyd

cmake_minimum_required(VERSION 3.24)

project(CocoaTerminal
  VERSION 0.1.0
  LANGUAGES C CXX OBJC OBJCXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_OBJCXX_STANDARD 17)
set(CMAKE_OBJCXX_STANDARD_REQUIRED ON)

option(COCOATERMINAL_BUILD_DEMO "Build the CocoaTerminal demo app" ON)
option(COCOATERMINAL_BUILD_TESTS "Build CocoaTerminal tests" ON)
# CocoaTerminal.app (app/): a small terminal on the library. Off until it ships.
option(COCOATERMINAL_BUILD_APP "Build the CocoaTerminal app" OFF)
# The OpenGL renderer (COCOATERMINAL_RENDERER=gl at run time). On by default on Windows and Linux (not on macOS,
# which draws with Core Graphics). On Linux it needs the egl, freetype2 and fontconfig development files: when the
# option is on only by default and they're missing, the library is built without it, with a warning; asked for
# explicitly (-DCOCOATERMINAL_GL_RENDERER=ON), it's an error.
if(DEFINED COCOATERMINAL_GL_RENDERER)
  set(COT_GL_RENDERER_EXPLICIT ON)
endif()
if(APPLE)
  option(COCOATERMINAL_GL_RENDERER "Build the OpenGL renderer" OFF)
else()
  option(COCOATERMINAL_GL_RENDERER "Build the OpenGL renderer" ON)
endif()

include(GNUInstallDirs)
find_package(PkgConfig REQUIRED)

pkg_check_modules(VTERM REQUIRED vterm)

if(APPLE)
  set(COCOATERMINAL_PLATFORM_MACOS YES)
else()
  pkg_check_modules(GNUSTEP_GUI REQUIRED gnustep-gui)
  set(COCOATERMINAL_PLATFORM_GNUSTEP YES)
endif()

add_library(CocoaTerminal
  src/COTCairoCells.mm
  src/COTConPTY.cpp
  src/COTGLRenderer.cpp
  src/COTTerminalConfiguration.mm
  src/COTTerminalGrid.cpp
  src/COTTransportWriter.cpp
  src/COTSessionLifecycle.cpp
  src/COTTerminalSession.mm
  src/COTTerminalTheme.mm
  src/COTTerminalView.mm
  src/COTTerminalView+Input.mm
  src/COTTerminalView+OpenGL.mm
  src/COTTerminalView+Selection.mm
)
if(NOT WIN32)
  # The forkpty child's plan (Unix only; Windows starts the shell through ConPTY, src/COTConPTY.cpp), given the host's
  # environment back inside an AppImage.
  target_sources(CocoaTerminal PRIVATE src/COTSpawnPlan.cpp src/COTHostEnvironment.cpp)
endif()
if(NOT WIN32 AND NOT APPLE)
  # The link opener's task (xdg-open), likewise; the same condition as its one caller in COTTerminalView+Selection.mm
  # (Windows opens links with ShellExecuteW, a Mac with NSWorkspace).
  target_sources(CocoaTerminal PRIVATE src/COTLinkOpenTask.mm)
endif()

add_library(CocoaTerminal::CocoaTerminal ALIAS CocoaTerminal)

if(COCOATERMINAL_GL_RENDERER AND NOT APPLE AND NOT WIN32 AND NOT COT_GL_RENDERER_EXPLICIT)
  pkg_check_modules(COT_GL_DEPENDENCIES QUIET egl freetype2 fontconfig)
  if(NOT COT_GL_DEPENDENCIES_FOUND)
    message(WARNING "CocoaTerminal: building without the OpenGL renderer (it needs the egl, freetype2 and fontconfig "
                    "development files). Install them, or pass -DCOCOATERMINAL_GL_RENDERER=OFF to silence this.")
    set(COCOATERMINAL_GL_RENDERER OFF)
  endif()
endif()

if(COCOATERMINAL_GL_RENDERER AND NOT APPLE)
  pkg_check_modules(COT_FREETYPE REQUIRED freetype2 fontconfig)
  target_sources(CocoaTerminal PRIVATE src/COTGlyphsFreeType.cpp)
  target_compile_definitions(CocoaTerminal PRIVATE COCOATERMINAL_GL_RENDERER=1)
  # pkg-config lists the toolchain's own include directory too; as an -I it would come before libc++'s headers.
  list(FILTER COT_FREETYPE_INCLUDE_DIRS EXCLUDE REGEX "[/\\]include$")
  target_include_directories(CocoaTerminal PRIVATE ${COT_FREETYPE_INCLUDE_DIRS})
  target_link_directories(CocoaTerminal PUBLIC ${COT_FREETYPE_LIBRARY_DIRS})
  target_link_libraries(CocoaTerminal PUBLIC ${COT_FREETYPE_LIBRARIES})
  if(WIN32)
    target_sources(CocoaTerminal PRIVATE src/COTGLContextWGL.cpp src/COTGlyphsDirectWrite.cpp)
    target_link_libraries(CocoaTerminal PUBLIC opengl32 gdi32 dwrite)
  else()
    pkg_check_modules(COT_EGL REQUIRED egl)
    target_sources(CocoaTerminal PRIVATE src/COTGLContextEGL.cpp)
    # EGL and GLX are loaded at run time (COTGLContextEGL.cpp), never linked: a program built with the OpenGL renderer
    # still starts where there's no libEGL or libGL, and draws with Cairo. Only their headers are needed here.
    target_include_directories(CocoaTerminal PRIVATE ${COT_EGL_INCLUDE_DIRS})
    target_link_libraries(CocoaTerminal PUBLIC ${CMAKE_DL_LIBS})
    # GLX, to draw straight into an NSOpenGLView (GNUstep's x11 back end draws it with GLX). Optional: without it the
    # renderer draws off screen through EGL and the view shows the image.
    pkg_check_modules(COT_GLX QUIET gl)
    if(COT_GLX_FOUND)
      target_compile_definitions(CocoaTerminal PRIVATE COCOATERMINAL_GLX=1)
      target_include_directories(CocoaTerminal PRIVATE ${COT_GLX_INCLUDE_DIRS})
    endif()
  endif()
endif()

target_include_directories(CocoaTerminal
  PUBLIC
    $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/include>
    $<INSTALL_INTERFACE:${CMAKE_INSTALL_INCLUDEDIR}>)

target_compile_features(CocoaTerminal PUBLIC cxx_std_17)

target_include_directories(CocoaTerminal PRIVATE ${VTERM_INCLUDE_DIRS})
# PUBLIC: -lvterm reaches whatever links the static library, which needs its directory too.
target_link_directories(CocoaTerminal PUBLIC ${VTERM_LIBRARY_DIRS})
target_link_libraries(CocoaTerminal PRIVATE ${VTERM_LIBRARIES})

if(APPLE)
  target_compile_definitions(CocoaTerminal PRIVATE COCOATERMINAL_PLATFORM_MACOS=1)
  target_link_libraries(CocoaTerminal PUBLIC "-framework Cocoa")
else()
  target_compile_definitions(CocoaTerminal PRIVATE COCOATERMINAL_PLATFORM_GNUSTEP=1)
  set(COCOATERMINAL_GNUSTEP_INCLUDE_DIRS ${GNUSTEP_GUI_INCLUDE_DIRS})
  set(COCOATERMINAL_GNUSTEP_CFLAGS_OTHER ${GNUSTEP_GUI_CFLAGS_OTHER})
  list(REMOVE_ITEM COCOATERMINAL_GNUSTEP_INCLUDE_DIRS ".")
  list(REMOVE_ITEM COCOATERMINAL_GNUSTEP_CFLAGS_OTHER "-MMD" "-MP" "-fobjc-nonfragile-abi")
  target_include_directories(CocoaTerminal PUBLIC ${COCOATERMINAL_GNUSTEP_INCLUDE_DIRS})
  foreach(flag IN LISTS COCOATERMINAL_GNUSTEP_CFLAGS_OTHER)
    target_compile_options(CocoaTerminal PUBLIC "$<$<OR:$<COMPILE_LANGUAGE:OBJC>,$<COMPILE_LANGUAGE:OBJCXX>>:${flag}>")
  endforeach()
  target_compile_options(CocoaTerminal PUBLIC "$<$<OR:$<COMPILE_LANGUAGE:OBJC>,$<COMPILE_LANGUAGE:OBJCXX>>:-Wno-nullability-completeness>")
  target_link_directories(CocoaTerminal PUBLIC ${GNUSTEP_GUI_LIBRARY_DIRS})
  target_link_options(CocoaTerminal PUBLIC ${GNUSTEP_GUI_LDFLAGS_OTHER})
  target_link_libraries(CocoaTerminal PUBLIC ${GNUSTEP_GUI_LIBRARIES})
  if(NOT "gnustep-gui" IN_LIST GNUSTEP_GUI_LIBRARIES)
    # MSYS2's gnustep-gui.pc lists only gnustep-base.
    target_link_libraries(CocoaTerminal PUBLIC gnustep-gui)
  endif()
  if(NOT WIN32)
    target_link_libraries(CocoaTerminal PUBLIC util)  # forkpty
  else()
    target_link_libraries(CocoaTerminal PUBLIC shell32)  # ShellExecuteW opens links
    target_link_libraries(CocoaTerminal PUBLIC imm32)  # placing the IME's composition window
  endif()
  target_link_libraries(CocoaTerminal PUBLIC dispatch)
  # The library and anything linking it call the Objective-C runtime directly; gnustep-gui.pc doesn't always list it,
  # and linkers that don't follow indirect dependencies stop at "libobjc.so.4.6: DSO missing from command line". It's
  # linked by full path, found first where gnustep-config says the runtime is: a bare -lobjc can find GCC's libobjc
  # (Debian's libobjc-*-dev) instead of the libobjc2 GNUstep was built with.
  set(COT_OBJC_HINTS ${GNUSTEP_GUI_LIBRARY_DIRS})
  find_program(COT_GNUSTEP_CONFIG gnustep-config)
  if(COT_GNUSTEP_CONFIG)
    execute_process(COMMAND ${COT_GNUSTEP_CONFIG} --objc-libs OUTPUT_VARIABLE COT_OBJC_LIBS_FLAGS ERROR_QUIET
                    OUTPUT_STRIP_TRAILING_WHITESPACE)
    separate_arguments(COT_OBJC_LIBS_FLAGS UNIX_COMMAND "${COT_OBJC_LIBS_FLAGS}")
    foreach(flag IN LISTS COT_OBJC_LIBS_FLAGS)
      if(flag MATCHES "^-L(.+)$")
        list(APPEND COT_OBJC_HINTS "${CMAKE_MATCH_1}")
      endif()
    endforeach()
  endif()
  find_library(COT_OBJC_LIBRARY NAMES objc HINTS ${COT_OBJC_HINTS} NO_DEFAULT_PATH)
  if(NOT COT_OBJC_LIBRARY)
    find_library(COT_OBJC_LIBRARY NAMES objc)
  endif()
  if(COT_OBJC_LIBRARY)
    target_link_libraries(CocoaTerminal PUBLIC ${COT_OBJC_LIBRARY})
  else()
    target_link_libraries(CocoaTerminal PUBLIC objc)
  endif()
  message(STATUS "CocoaTerminal: Objective-C runtime ${COT_OBJC_LIBRARY}")
endif()

install(TARGETS CocoaTerminal
  EXPORT CocoaTerminalTargets
  ARCHIVE DESTINATION ${CMAKE_INSTALL_LIBDIR}
  LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR}
  RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})

install(DIRECTORY include/CocoaTerminal
  DESTINATION ${CMAKE_INSTALL_INCLUDEDIR})

if(COCOATERMINAL_BUILD_DEMO)
  add_executable(CocoaTerminalDemo demo/main.mm demo/COTConfigLoader.mm)
  set_target_properties(CocoaTerminalDemo PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalDemo PRIVATE CocoaTerminal::CocoaTerminal)

  add_executable(CocoaTerminalBench bench/COTBench.mm bench/COTBenchMemory.cpp)
  if(WIN32)
    target_link_libraries(CocoaTerminalBench PRIVATE psapi)

    # Do OpenGL views work in GNUstep windows on Windows? Opens windows and reads the screen; not run by ctest.
    add_executable(CocoaTerminalGLCheck bench/COTGLCheck.mm bench/COTGLCheckWin.cpp)
    set_target_properties(CocoaTerminalGLCheck PROPERTIES LINKER_LANGUAGE OBJCXX)
    target_link_libraries(CocoaTerminalGLCheck PRIVATE CocoaTerminal::CocoaTerminal opengl32 psapi gdi32 user32)
  elseif(NOT APPLE)
    # The same check on X11 (GNUstep's x11 backend built with GLX). XTest and X-Resource are loaded at run time.
    add_executable(CocoaTerminalGLCheck bench/COTGLCheck.mm bench/COTGLCheckX11.cpp)
    set_target_properties(CocoaTerminalGLCheck PROPERTIES LINKER_LANGUAGE OBJCXX)
    target_link_libraries(CocoaTerminalGLCheck PRIVATE CocoaTerminal::CocoaTerminal GL X11 ${CMAKE_DL_LIBS})
  endif()
  set_target_properties(CocoaTerminalBench PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalBench PRIVATE CocoaTerminal::CocoaTerminal)
endif()

if(COCOATERMINAL_BUILD_APP)
  # The config loader is the demo's, shared.
  add_library(CocoaTerminalAppCore STATIC app/COTAppConfigStore.mm app/COTAppMenu.mm app/COTTabModel.cpp app/COTTabStripView.mm app/COTSettings.cpp
            demo/COTConfigLoader.mm)
  set_target_properties(CocoaTerminalAppCore PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_include_directories(CocoaTerminalAppCore PUBLIC app demo)
  target_link_libraries(CocoaTerminalAppCore PUBLIC CocoaTerminal::CocoaTerminal)

  # The Preferences window is laid out with Trellis (github.com/danjboyd/gnustep-trellis). Without it the app builds
  # all the same, and Preferences... opens the config file instead.
  # gnustep-make installs it into a GNUstep domain (Local by default), which CMake doesn't search on its own.
  find_program(COT_GNUSTEP_CONFIG gnustep-config HINTS /usr/GNUstep/System/Tools ENV GNUSTEP_SYSTEM_TOOLS)
  set(COT_GNUSTEP_HEADER_DIRS "")
  set(COT_GNUSTEP_LIBRARY_DIRS "")
  if(COT_GNUSTEP_CONFIG)
    foreach(domain LOCAL USER SYSTEM NETWORK)
      foreach(kind HEADERS LIBRARIES)
        execute_process(COMMAND ${COT_GNUSTEP_CONFIG} --variable=GNUSTEP_${domain}_${kind}
                        OUTPUT_VARIABLE dir OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET)
        if(dir)
          if(kind STREQUAL "HEADERS")
            list(APPEND COT_GNUSTEP_HEADER_DIRS "${dir}")
          else()
            list(APPEND COT_GNUSTEP_LIBRARY_DIRS "${dir}")
          endif()
        endif()
      endforeach()
    endforeach()
  endif()
  find_path(TRELLIS_INCLUDE_DIR Trellis/TRLoader.h HINTS ${COT_GNUSTEP_HEADER_DIRS})
  find_library(TRELLIS_LIBRARY Trellis HINTS ${COT_GNUSTEP_LIBRARY_DIRS})
  find_library(TRELLIS_ENGINE_LIBRARY TrellisEngine HINTS ${COT_GNUSTEP_LIBRARY_DIRS})
  if(TRELLIS_INCLUDE_DIR AND TRELLIS_LIBRARY AND TRELLIS_ENGINE_LIBRARY)
    message(STATUS "CocoaTerminal app: Preferences with Trellis (${TRELLIS_LIBRARY})")
    file(READ app/Preferences.trellis COT_PREFERENCES_MARKUP)
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS app/Preferences.trellis)
    configure_file(app/COTPreferencesMarkup.h.in ${CMAKE_CURRENT_BINARY_DIR}/generated/COTPreferencesMarkup.h @ONLY)
    target_sources(CocoaTerminalAppCore PRIVATE app/COTPreferencesController.mm)
    set_source_files_properties(app/COTPreferencesController.mm PROPERTIES COMPILE_OPTIONS "-fobjc-arc;-fblocks")
    target_include_directories(CocoaTerminalAppCore PRIVATE ${TRELLIS_INCLUDE_DIR} ${CMAKE_CURRENT_BINARY_DIR}/generated)
    target_compile_definitions(CocoaTerminalAppCore PUBLIC COCOATERMINAL_PREFERENCES=1)
    target_link_libraries(CocoaTerminalAppCore PUBLIC ${TRELLIS_LIBRARY} ${TRELLIS_ENGINE_LIBRARY})
  else()
    message(STATUS "CocoaTerminal app: Trellis not found; Preferences... opens the config file")
  endif()

  # WIN32: a GUI program, no console window (MinGW still enters it at main()).
  add_executable(CocoaTerminalApp WIN32 app/main.mm app/COTAppDelegate.mm app/COTTerminalWindowController.mm)
  set_target_properties(CocoaTerminalApp PROPERTIES LINKER_LANGUAGE OBJCXX OUTPUT_NAME CocoaTerminal)
  target_link_libraries(CocoaTerminalApp PRIVATE CocoaTerminalAppCore)
  if(NOT APPLE)
    # Window tabbing (Apple's API) for themes that don't bring it, such as GNUstep's own: see
    # third_party/gnustep-window-tabbing/VENDORED.md. A loadable module beside the executable, not linked in: a theme
    # with its own copy (Adwaita, WinUITheme) must be the only copy loaded (each copy keeps its own state, such as which
    # window's "+" was pressed), and GSWindowTabbingInstall() finds its classes by name, which a static link would drop.
    # main.mm loads it only when NSWindow has no -addTabbedWindow:ordered: after the theme is up. Manual retain/release
    # code, so no ARC.
    set(COT_TABBING_DIR ${CMAKE_CURRENT_SOURCE_DIR}/third_party/gnustep-window-tabbing)
    add_library(CocoaTerminalWindowTabbing MODULE
      ${COT_TABBING_DIR}/Source/NSWindowTab.m ${COT_TABBING_DIR}/Source/NSWindowTabGroup.m
      ${COT_TABBING_DIR}/Source/GSWindowTabbingWindow.m ${COT_TABBING_DIR}/Source/GSWindowTabbingDecorationView.m
      ${COT_TABBING_DIR}/Source/GSWindowTabBarView.m ${COT_TABBING_DIR}/Source/GSWindowTabBarLayout.m
      ${COT_TABBING_DIR}/Source/GSWindowTabbingTheme.m ${COT_TABBING_DIR}/Source/GSWindowTabbingInstall.m)
    set_target_properties(CocoaTerminalWindowTabbing PROPERTIES PREFIX "" OUTPUT_NAME CocoaTerminalWindowTabbing
                          RUNTIME_OUTPUT_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}
                          LIBRARY_OUTPUT_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR})
    target_include_directories(CocoaTerminalWindowTabbing PRIVATE ${COT_TABBING_DIR}/Headers ${COT_TABBING_DIR}/Source
                               ${COCOATERMINAL_GNUSTEP_INCLUDE_DIRS})
    foreach(flag IN LISTS COCOATERMINAL_GNUSTEP_CFLAGS_OTHER)
      target_compile_options(CocoaTerminalWindowTabbing PRIVATE ${flag})
    endforeach()
    target_compile_options(CocoaTerminalWindowTabbing PRIVATE -Wno-nullability-completeness -Wno-unused-variable
                           -Wno-deprecated-declarations)
    target_link_directories(CocoaTerminalWindowTabbing PRIVATE ${GNUSTEP_GUI_LIBRARY_DIRS})
    target_link_options(CocoaTerminalWindowTabbing PRIVATE ${GNUSTEP_GUI_LDFLAGS_OTHER})
    target_link_libraries(CocoaTerminalWindowTabbing PRIVATE ${GNUSTEP_GUI_LIBRARIES} gnustep-gui
                          ${COT_OBJC_LIBRARY})
    add_dependencies(CocoaTerminalApp CocoaTerminalWindowTabbing)
    target_sources(CocoaTerminalApp PRIVATE app/COTWindowTabbingLoader.mm)
    target_compile_definitions(CocoaTerminalApp PRIVATE COCOATERMINAL_WINDOW_TABBING=1)
    if(NOT WIN32)
      target_link_libraries(CocoaTerminalApp PRIVATE ${CMAKE_DL_LIBS})
    endif()
  endif()

  # In-app updates: gnustep-packager's updater (MIT), from a checkout of it at a tagged release, given as
  # COCOATERMINAL_UPDATER_DIR=<checkout>/updater/objc. Builds GPUpdaterCore and GPUpdaterUI into the app and
  # gp-update-helper beside it. The packaged config (from the manifest's "updates") decides whether it checks.
  set(COCOATERMINAL_UPDATER_DIR "" CACHE PATH "gnustep-packager's updater/objc, to build in-app updates")
  if(COCOATERMINAL_UPDATER_DIR AND NOT APPLE)
    set(COT_UPD ${COCOATERMINAL_UPDATER_DIR})
    if(NOT EXISTS ${COT_UPD}/GPUpdaterUI/Headers/GPStandardUpdaterController.h)
      message(FATAL_ERROR "COCOATERMINAL_UPDATER_DIR has no GPUpdaterUI: ${COT_UPD}")
    endif()
    message(STATUS "CocoaTerminal app: in-app updates from ${COT_UPD}")
    add_library(COTGPUpdaterCore STATIC ${COT_UPD}/GPUpdaterCore/Source/GPUpdater.m
      ${COT_UPD}/GPUpdaterCore/Source/GPUpdaterDownload.m ${COT_UPD}/GPUpdaterCore/Source/GPUpdaterApplyOutcome.m
      ${COT_UPD}/GPUpdaterCore/Source/GPUpdaterPrivateFile.m ${COT_UPD}/GPUpdaterCore/Source/GPUpdaterWinHTTP.c)
    add_library(COTGPUpdaterUI STATIC ${COT_UPD}/GPUpdaterUI/Source/GPStandardUpdaterController.m
      ${COT_UPD}/GPUpdaterUI/Source/GPUpdaterUIShell.c)
    add_executable(gp-update-helper ${COT_UPD}/gp-update-helper/Source/main.m
      ${COT_UPD}/gp-update-helper/Source/monocypher/monocypher.c
      ${COT_UPD}/gp-update-helper/Source/monocypher/monocypher-ed25519.c)
    set_target_properties(gp-update-helper PROPERTIES RUNTIME_OUTPUT_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}
                          LINKER_LANGUAGE OBJCXX)  # libobjc2 needs the C++ runtime for its exceptions
    foreach(target COTGPUpdaterCore COTGPUpdaterUI gp-update-helper)
      target_include_directories(${target} PRIVATE ${COT_UPD}/GPUpdaterCore/Headers ${COCOATERMINAL_GNUSTEP_INCLUDE_DIRS})
      foreach(flag IN LISTS COCOATERMINAL_GNUSTEP_CFLAGS_OTHER)
        target_compile_options(${target} PRIVATE $<$<COMPILE_LANGUAGE:OBJC>:${flag}>)
      endforeach()
      # The packager's code, built as its Makefiles build it: its warnings are for the packager to fix.
      target_compile_options(${target} PRIVATE -w)
    endforeach()
    target_include_directories(COTGPUpdaterUI PUBLIC ${COT_UPD}/GPUpdaterUI/Headers ${COT_UPD}/GPUpdaterCore/Headers)
    target_link_directories(gp-update-helper PRIVATE ${GNUSTEP_GUI_LIBRARY_DIRS})
    target_link_options(gp-update-helper PRIVATE ${GNUSTEP_GUI_LDFLAGS_OTHER})
    target_link_libraries(gp-update-helper PRIVATE COTGPUpdaterCore gnustep-base ${COT_OBJC_LIBRARY})
    target_link_libraries(COTGPUpdaterUI PUBLIC COTGPUpdaterCore)
    if(WIN32)
      target_link_libraries(COTGPUpdaterCore PUBLIC winhttp)
      target_link_libraries(COTGPUpdaterUI PUBLIC shell32)  # ShellExecuteW opens release notes and downloads
    endif()
    target_link_libraries(CocoaTerminalApp PRIVATE COTGPUpdaterUI)
    target_compile_definitions(CocoaTerminalApp PRIVATE COCOATERMINAL_UPDATER=1)
    add_dependencies(CocoaTerminalApp gp-update-helper)
  endif()
endif()

if(COCOATERMINAL_BUILD_TESTS)
  enable_testing()
  add_executable(CocoaTerminalCoreTests tests/COTTerminalGridTests.cpp src/COTTerminalGrid.cpp)
  target_include_directories(CocoaTerminalCoreTests PRIVATE src ${VTERM_INCLUDE_DIRS})
  target_link_directories(CocoaTerminalCoreTests PRIVATE ${VTERM_LIBRARY_DIRS})
  target_link_libraries(CocoaTerminalCoreTests PRIVATE ${VTERM_LIBRARIES})
  target_compile_features(CocoaTerminalCoreTests PRIVATE cxx_std_17)
  add_test(NAME CocoaTerminalCoreTests COMMAND CocoaTerminalCoreTests)
  # Cursor shape across resets, grid against libvterm (DECRQSS).
  # Function keys as xterm sends them, with modifiers. No display.
  add_executable(CocoaTerminalKeyEncodingTests tests/COTKeyEncodingTests.cpp)
  target_include_directories(CocoaTerminalKeyEncodingTests PRIVATE src)
  target_compile_features(CocoaTerminalKeyEncodingTests PRIVATE cxx_std_17)
  add_test(NAME CocoaTerminalKeyEncodingTests COMMAND CocoaTerminalKeyEncodingTests)

  add_executable(CocoaTerminalCursorShapeTests tests/COTTerminalCursorShapeTests.cpp src/COTTerminalGrid.cpp)
  target_include_directories(CocoaTerminalCursorShapeTests PRIVATE src ${VTERM_INCLUDE_DIRS})
  target_link_directories(CocoaTerminalCursorShapeTests PRIVATE ${VTERM_LIBRARY_DIRS})
  target_link_libraries(CocoaTerminalCursorShapeTests PRIVATE ${VTERM_LIBRARIES})
  target_compile_features(CocoaTerminalCursorShapeTests PRIVATE cxx_std_17)
  add_test(NAME CocoaTerminalCursorShapeTests COMMAND CocoaTerminalCursorShapeTests)
  add_executable(CocoaTerminalMouseGridTests tests/COTTerminalMouseGridTests.cpp src/COTTerminalGrid.cpp)
  target_include_directories(CocoaTerminalMouseGridTests PRIVATE src ${VTERM_INCLUDE_DIRS})
  target_link_directories(CocoaTerminalMouseGridTests PRIVATE ${VTERM_LIBRARY_DIRS})
  target_link_libraries(CocoaTerminalMouseGridTests PRIVATE ${VTERM_LIBRARIES})
  target_compile_features(CocoaTerminalMouseGridTests PRIVATE cxx_std_17)
  add_test(NAME CocoaTerminalMouseGridTests COMMAND CocoaTerminalMouseGridTests)

  if(WIN32)
    add_executable(CocoaTerminalConPTYTests tests/COTConPTYTests.cpp src/COTConPTY.cpp)
    target_include_directories(CocoaTerminalConPTYTests PRIVATE src)
    target_compile_features(CocoaTerminalConPTYTests PRIVATE cxx_std_17)
    add_test(NAME CocoaTerminalConPTYTests COMMAND CocoaTerminalConPTYTests)
    add_executable(CocoaTerminalConPTYResizeTests tests/COTConPTYResizeTests.cpp src/COTConPTY.cpp src/COTTerminalGrid.cpp)
    target_include_directories(CocoaTerminalConPTYResizeTests PRIVATE src ${VTERM_INCLUDE_DIRS})
    target_link_directories(CocoaTerminalConPTYResizeTests PRIVATE ${VTERM_LIBRARY_DIRS})
    target_link_libraries(CocoaTerminalConPTYResizeTests PRIVATE ${VTERM_LIBRARIES})
    target_compile_features(CocoaTerminalConPTYResizeTests PRIVATE cxx_std_17)
    add_test(NAME CocoaTerminalConPTYResizeTests COMMAND CocoaTerminalConPTYResizeTests)
  endif()

  add_executable(CocoaTerminalGLRendererTests tests/COTGLRendererTests.cpp)
  set_target_properties(CocoaTerminalGLRendererTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalGLRendererTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalGLRendererTests COMMAND CocoaTerminalGLRendererTests)

  add_executable(CocoaTerminalThemeTests tests/COTTerminalThemeTests.mm)
  set_target_properties(CocoaTerminalThemeTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalThemeTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalThemeTests COMMAND CocoaTerminalThemeTests)

  add_executable(CocoaTerminalApplyThemeTests tests/COTTerminalApplyThemeTests.mm)
  set_target_properties(CocoaTerminalApplyThemeTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalApplyThemeTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalApplyThemeTests COMMAND CocoaTerminalApplyThemeTests)

  add_executable(CocoaTerminalSessionLifetimeTests tests/COTSessionLifetimeTests.mm)
  set_target_properties(CocoaTerminalSessionLifetimeTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalSessionLifetimeTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalSessionLifetimeTests COMMAND CocoaTerminalSessionLifetimeTests)

  add_executable(CocoaTerminalSessionShellTests tests/COTSessionShellTests.mm)
  set_target_properties(CocoaTerminalSessionShellTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalSessionShellTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalSessionShellTests COMMAND CocoaTerminalSessionShellTests)
  add_executable(CocoaTerminalRunningCommandTests tests/COTRunningCommandTests.mm)
  set_target_properties(CocoaTerminalRunningCommandTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalRunningCommandTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalRunningCommandTests COMMAND CocoaTerminalRunningCommandTests)

  # A real bash and vim in a window that changes size; skipped where they're missing.
  add_executable(CocoaTerminalResizeShellTests tests/COTResizeShellTests.mm)
  set_target_properties(CocoaTerminalResizeShellTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalResizeShellTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalResizeShellTests COMMAND CocoaTerminalResizeShellTests)
  set_tests_properties(CocoaTerminalResizeShellTests PROPERTIES SKIP_RETURN_CODE 77)

  add_executable(CocoaTerminalAttributeTests tests/COTTerminalAttributeTests.mm)
  set_target_properties(CocoaTerminalAttributeTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalAttributeTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalAttributeTests COMMAND CocoaTerminalAttributeTests)

  add_executable(CocoaTerminalGlyphTests tests/COTTerminalGlyphTests.mm)
  set_target_properties(CocoaTerminalGlyphTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalGlyphTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalGlyphTests COMMAND CocoaTerminalGlyphTests)

  add_executable(CocoaTerminalFontTests tests/COTTerminalFontTests.mm)
  set_target_properties(CocoaTerminalFontTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalFontTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalFontTests COMMAND CocoaTerminalFontTests)

  add_executable(CocoaTerminalViewStyleTests tests/COTTerminalViewStyleTests.mm)
  set_target_properties(CocoaTerminalViewStyleTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalViewStyleTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalViewStyleTests COMMAND CocoaTerminalViewStyleTests)

  add_executable(CocoaTerminalSearchTests tests/COTTerminalSearchTests.mm)
  set_target_properties(CocoaTerminalSearchTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalSearchTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalSearchTests COMMAND CocoaTerminalSearchTests)

  # Focus reports leave a scrolled-up view and its selection alone, and still reach the program. Needs a display.
  add_executable(CocoaTerminalFocusReportScrollTests tests/COTFocusReportScrollTests.mm)
  set_target_properties(CocoaTerminalFocusReportScrollTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalFocusReportScrollTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalFocusReportScrollTests COMMAND CocoaTerminalFocusReportScrollTests)

  add_executable(CocoaTerminalOSCTests tests/COTTerminalOSCTests.mm)
  set_target_properties(CocoaTerminalOSCTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalOSCTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalOSCTests COMMAND CocoaTerminalOSCTests)

  add_executable(CocoaTerminalLinkHoverTests tests/COTTerminalLinkHoverTests.mm)
  set_target_properties(CocoaTerminalLinkHoverTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalLinkHoverTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalLinkHoverTests COMMAND CocoaTerminalLinkHoverTests)

  add_executable(CocoaTerminalKeyPolicyTests tests/COTKeyPolicyTests.mm)
  set_target_properties(CocoaTerminalKeyPolicyTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalKeyPolicyTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalKeyPolicyTests COMMAND CocoaTerminalKeyPolicyTests)

  add_executable(CocoaTerminalShellIntegrationTests tests/COTShellIntegrationTests.mm)
  set_target_properties(CocoaTerminalShellIntegrationTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalShellIntegrationTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalShellIntegrationTests COMMAND CocoaTerminalShellIntegrationTests)

  add_executable(CocoaTerminalRepaintTests tests/COTTerminalRepaintTests.mm)
  set_target_properties(CocoaTerminalRepaintTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalRepaintTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalRepaintTests COMMAND CocoaTerminalRepaintTests)
  add_executable(CocoaTerminalGLScrollTests tests/COTTerminalGLScrollTests.mm)
  set_target_properties(CocoaTerminalGLScrollTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalGLScrollTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalGLScrollTests COMMAND CocoaTerminalGLScrollTests)

  add_executable(CocoaTerminalKeyboardLayoutTests tests/COTKeyboardLayoutTests.mm)
  set_target_properties(CocoaTerminalKeyboardLayoutTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalKeyboardLayoutTests PRIVATE CocoaTerminal::CocoaTerminal)
  if(WIN32)
    target_link_libraries(CocoaTerminalKeyboardLayoutTests PRIVATE imm32)
  endif()
  add_test(NAME CocoaTerminalKeyboardLayoutTests COMMAND CocoaTerminalKeyboardLayoutTests)

  add_executable(CocoaTerminalRendererChoiceTests tests/COTRendererChoiceTests.mm)
  set_target_properties(CocoaTerminalRendererChoiceTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalRendererChoiceTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalRendererChoiceTests COMMAND CocoaTerminalRendererChoiceTests)

  add_executable(CocoaTerminalCaptureTests tests/COTTerminalCaptureTests.mm)
  set_target_properties(CocoaTerminalCaptureTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalCaptureTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalCaptureTests COMMAND CocoaTerminalCaptureTests)

  add_executable(CocoaTerminalCairoRenderTests tests/COTTerminalCairoRenderTests.mm)
  set_target_properties(CocoaTerminalCairoRenderTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalCairoRenderTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalCairoRenderTests COMMAND CocoaTerminalCairoRenderTests)

  add_executable(CocoaTerminalKeyTests tests/COTTerminalKeyTests.mm)
  set_target_properties(CocoaTerminalKeyTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalKeyTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalKeyTests COMMAND CocoaTerminalKeyTests)
endif()

if(COCOATERMINAL_BUILD_TESTS)
  add_executable(CocoaTerminalObserverTests tests/COTTerminalObserverTests.mm)
  set_target_properties(CocoaTerminalObserverTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalObserverTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalObserverTests COMMAND CocoaTerminalObserverTests)

  # Two sessions from one configuration stay apart. Output fed to observing sessions; no shell, PTY or window.
  add_executable(CocoaTerminalSessionIsolationTests tests/COTSessionIsolationTests.mm)
  set_target_properties(CocoaTerminalSessionIsolationTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalSessionIsolationTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalSessionIsolationTests COMMAND CocoaTerminalSessionIsolationTests)

  # No window, no shell, no real clipboard: a selection and Copy after the text under it moves.
  add_executable(CocoaTerminalSelectionStaleTests tests/COTSelectionStaleTests.mm)
  set_target_properties(CocoaTerminalSelectionStaleTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalSelectionStaleTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalSelectionStaleTests COMMAND CocoaTerminalSelectionStaleTests)

  # A selection and Paste: a paste that sends text drops the selection; one that sends nothing keeps it. No window, no
  # shell; a stand-in clipboard.
  add_executable(CocoaTerminalPasteSelectionTests tests/COTPasteSelectionTests.mm)
  set_target_properties(CocoaTerminalPasteSelectionTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalPasteSelectionTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalPasteSelectionTests COMMAND CocoaTerminalPasteSelectionTests)

  # Find at the scrollback's edges, and carrying on after lines leave a full scrollback. No window, no shell.
  add_executable(CocoaTerminalFindBoundsTests tests/COTFindBoundsTests.mm)
  set_target_properties(CocoaTerminalFindBoundsTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_link_libraries(CocoaTerminalFindBoundsTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalFindBoundsTests COMMAND CocoaTerminalFindBoundsTests)

  # What line ids, topLineId and screenGeneration do on the grid alone, including where they can't protect a
  # selection or a find (recorded as LIMIT cases).
  add_executable(CocoaTerminalGridLineIdTests tests/COTGridLineIdTests.cpp src/COTTerminalGrid.cpp)
  target_include_directories(CocoaTerminalGridLineIdTests PRIVATE src ${VTERM_INCLUDE_DIRS})
  target_link_directories(CocoaTerminalGridLineIdTests PRIVATE ${VTERM_LIBRARY_DIRS})
  target_link_libraries(CocoaTerminalGridLineIdTests PRIVATE ${VTERM_LIBRARIES})
  target_compile_features(CocoaTerminalGridLineIdTests PRIVATE cxx_std_17)
  add_test(NAME CocoaTerminalGridLineIdTests COMMAND CocoaTerminalGridLineIdTests)

  if(COCOATERMINAL_BUILD_APP)
    # The app's config file: missing, broken and half-saved files. Files in a temporary folder; no window.
    add_executable(CocoaTerminalAppConfigTests tests/COTAppConfigTests.mm)
    set_target_properties(CocoaTerminalAppConfigTests PROPERTIES LINKER_LANGUAGE OBJCXX)
    target_link_libraries(CocoaTerminalAppConfigTests PRIVATE CocoaTerminalAppCore)
    add_test(NAME CocoaTerminalAppConfigTests COMMAND CocoaTerminalAppConfigTests)
    # Saves that go wrong: cut off part way, and getting back from a refused file. Temporary folder; no window.
    add_executable(CocoaTerminalAppConfigSaveTests tests/COTAppConfigSaveTests.mm)
    set_target_properties(CocoaTerminalAppConfigSaveTests PROPERTIES LINKER_LANGUAGE OBJCXX)
    target_link_libraries(CocoaTerminalAppConfigSaveTests PRIVATE CocoaTerminalAppCore)
    add_test(NAME CocoaTerminalAppConfigSaveTests COMMAND CocoaTerminalAppConfigSaveTests)
    # The app's launch test (app/LAUNCH-TEST-PLAN.md). It opens windows and starts shells, so it is NOT a ctest test:
    # it runs only where a workflow step starts it on purpose, on a host approved for it.
    add_executable(CocoaTerminalAppSelfTest tests/app/COTAppSelfTest.mm app/COTAppDelegate.mm
                   app/COTTerminalWindowController.mm)
    set_target_properties(CocoaTerminalAppSelfTest PROPERTIES LINKER_LANGUAGE OBJCXX)
    target_link_libraries(CocoaTerminalAppSelfTest PRIVATE CocoaTerminalAppCore)
    # The tabs the app ships with: it loads the same module as the app (both are in the build folder).
    if(TARGET CocoaTerminalWindowTabbing)
      add_dependencies(CocoaTerminalAppSelfTest CocoaTerminalWindowTabbing)
      target_sources(CocoaTerminalAppSelfTest PRIVATE app/COTWindowTabbingLoader.mm)
      target_compile_definitions(CocoaTerminalAppSelfTest PRIVATE COCOATERMINAL_WINDOW_TABBING=1)
      if(NOT WIN32)
        target_link_libraries(CocoaTerminalAppSelfTest PRIVATE ${CMAKE_DL_LIBS})
      endif()
    endif()
  endif()

  # Local disposable children only (each case has a 5 s alarm); no SSH/GUI/clipboard.
  # Linux only: it counts fds, children and zombies through /proc, which macOS hasn't got.
  if(CMAKE_SYSTEM_NAME STREQUAL "Linux")
    add_executable(CocoaTerminalChildTests tests/COTSessionChildTests.mm)
    set_target_properties(CocoaTerminalChildTests PROPERTIES LINKER_LANGUAGE OBJCXX)
    target_link_libraries(CocoaTerminalChildTests PRIVATE CocoaTerminal::CocoaTerminal)
    add_test(NAME CocoaTerminalChildTests COMMAND CocoaTerminalChildTests)
    set_tests_properties(CocoaTerminalChildTests PROPERTIES TIMEOUT 25)
  endif()
endif()

if(COCOATERMINAL_BUILD_TESTS)
  add_executable(CocoaTerminalWriterTests tests/COTTransportWriterTests.cpp src/COTTransportWriter.cpp)
  target_include_directories(CocoaTerminalWriterTests PRIVATE src)
  add_test(NAME CocoaTerminalWriterTests COMMAND CocoaTerminalWriterTests)
endif()

if(COCOATERMINAL_BUILD_TESTS AND NOT WIN32)
  # Unix child reaping (its cases use SIGHUP and SIGKILL statuses); Windows sessions use ConPTY instead.
  add_executable(CocoaTerminalLifecycleTests tests/COTSessionLifecycleTests.cpp src/COTSessionLifecycle.cpp)
  target_include_directories(CocoaTerminalLifecycleTests PRIVATE src)
  target_compile_features(CocoaTerminalLifecycleTests PRIVATE cxx_std_17)
  add_test(NAME CocoaTerminalLifecycleTests COMMAND CocoaTerminalLifecycleTests)
endif()

if(COCOATERMINAL_BUILD_TESTS AND NOT WIN32)
  # Plain fork() children in a scratch dir (5 s alarm); no PTY/SSH/GUI/clipboard.
  add_executable(CocoaTerminalSpawnTests tests/COTSpawnPlanTests.cpp src/COTSpawnPlan.cpp src/COTHostEnvironment.cpp)
  target_include_directories(CocoaTerminalSpawnTests PRIVATE src)
  target_compile_features(CocoaTerminalSpawnTests PRIVATE cxx_std_17)
  add_test(NAME CocoaTerminalSpawnTests COMMAND CocoaTerminalSpawnTests)
  set_tests_properties(CocoaTerminalSpawnTests PROPERTIES TIMEOUT 15)
endif()

if(COCOATERMINAL_BUILD_TESTS AND NOT WIN32 AND NOT APPLE)
  # The task a clicked link starts (xdg-open): built from synthetic environments and inspected, never launched.
  add_executable(CocoaTerminalLinkOpenTests tests/COTLinkOpenTaskTests.mm)
  set_target_properties(CocoaTerminalLinkOpenTests PROPERTIES LINKER_LANGUAGE OBJCXX)
  target_include_directories(CocoaTerminalLinkOpenTests PRIVATE src)
  target_link_libraries(CocoaTerminalLinkOpenTests PRIVATE CocoaTerminal::CocoaTerminal)
  add_test(NAME CocoaTerminalLinkOpenTests COMMAND CocoaTerminalLinkOpenTests)
  set_tests_properties(CocoaTerminalLinkOpenTests PROPERTIES TIMEOUT 15)
endif()

if(COCOATERMINAL_BUILD_TESTS)
  # Restoring the host environment for a shell started from an AppImage: plain strings, so it runs everywhere.
  add_executable(CocoaTerminalHostEnvironmentTests tests/COTHostEnvironmentTests.cpp src/COTHostEnvironment.cpp)
  target_include_directories(CocoaTerminalHostEnvironmentTests PRIVATE src)
  target_compile_features(CocoaTerminalHostEnvironmentTests PRIVATE cxx_std_17)
  add_test(NAME CocoaTerminalHostEnvironmentTests COMMAND CocoaTerminalHostEnvironmentTests)

  # The settings table: docs/CONFIG.md matches it, and Preferences' in-place edits keep the rest of the file.
  add_executable(CocoaTerminalSettingsTests tests/COTSettingsTests.cpp app/COTSettings.cpp)
  target_include_directories(CocoaTerminalSettingsTests PRIVATE app)
  target_compile_features(CocoaTerminalSettingsTests PRIVATE cxx_std_17)
  add_test(NAME CocoaTerminalSettingsTests COMMAND CocoaTerminalSettingsTests ${CMAKE_CURRENT_SOURCE_DIR}/docs/CONFIG.md)
  # The tab model (app/TABS-DESIGN.md): plain data, no window or session.
  add_executable(CocoaTerminalTabModelTests tests/COTTabModelTests.cpp app/COTTabModel.cpp)
  target_include_directories(CocoaTerminalTabModelTests PRIVATE app)
  target_compile_features(CocoaTerminalTabModelTests PRIVATE cxx_std_17)
  add_test(NAME CocoaTerminalTabModelTests COMMAND CocoaTerminalTabModelTests)
endif()

if(COCOATERMINAL_BUILD_TESTS)
  add_executable(CocoaTerminalFairnessTests tests/COTTransportFairnessTests.cpp src/COTTransportWriter.cpp)
  target_include_directories(CocoaTerminalFairnessTests PRIVATE src)
  add_test(NAME CocoaTerminalFairnessTests COMMAND CocoaTerminalFairnessTests)
endif()
