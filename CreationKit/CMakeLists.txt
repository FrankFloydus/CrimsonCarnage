cmake_minimum_required(VERSION 3.21)
project(DreadCreationKit VERSION 0.1.0 LANGUAGES CXX)

find_package(Qt6 6.5 REQUIRED COMPONENTS Widgets Svg)

qt_add_executable(DreadCreationKit WIN32
    src/main.cpp
    src/MainWindow.h
    src/MainWindow.cpp
    src/NativePlay.cpp
    src/GameLaunchController.cpp
    src/GameLaunchController.h
    src/RecordTableModel.h
    src/RecordTableModel.cpp
    src/RenderWindow.h
    src/RenderWindow.cpp
    src/PreviewWeatherState.h
    src/WarningsWindow.h
    src/WarningsWindow.cpp
    src/ContentBridge.h
    src/ContentBridge.cpp
    src/RegionObjectEditor.h
    src/RegionObjectEditor.cpp
    src/RegionTextureEditor.h
    src/RegionTextureEditor.cpp
    src/RegionRuleControls.h
    src/RegionRuleControls.cpp
    src/EnvironmentDialog.cpp
    src/EnvironmentDialog.h
    src/ClimateDialog.h
    src/ClimateDialog.cpp
    src/WeatherDialog.h
    src/WeatherDialog.cpp
    src/WeatherAudioLayersEditor.h
    src/WeatherAudioLayersEditor.cpp
    src/WeatherPreviewPane.h
    src/WeatherPreviewPane.cpp
    src/GeneratorDialog.h
    src/GeneratorDialog.cpp
    src/MaterialStackPane.h
    src/MaterialStackPane.cpp
    src/MaterialRecipes.cpp
    src/MaterialRecipes.h
    src/RegionDialog.h
    src/RegionDialog.cpp
    src/TerrainTextureThumbnail.h
    src/TextureSetListModel.h
    src/MaterialThumbnails.h
    src/MaterialThumbnails.cpp
    src/RegionBrushSession.h
    src/RegionBrushSession.cpp
    src/RegionMap.h
    src/RegionMap.cpp
    src/CellView.h
    src/CellView.cpp
    src/WorldspaceDialog.cpp
    src/WorldspaceDialog.h
    src/CellMap.cpp
    src/CellMap.h
    src/WorldObjectPanel.cpp
    src/WorldObjectPanel.h
    src/LandscapeToolOptions.cpp
    src/LandscapeToolOptions.h
    src/TerrainLayerPanel.cpp
    src/TerrainLayerPanel.h
    src/SoundDialog.h
    src/SoundDialog.cpp
    src/AudioRecordDialog.h
    src/AudioRecordDialog.cpp
    src/AudioPreview.h
    src/AudioPreview.cpp
    src/AudioKnob.h
    src/AudioKnob.cpp
    src/WeatherSoundPreview.h
    src/WeatherSoundPreview.cpp
    src/AssetImport.h
    src/AssetImport.cpp
    src/ProjectImageReader.h
    src/ProjectImageReader.cpp
    src/ImagePreview.h
    src/ImagePreview.cpp
    src/ImageInspectorDialog.h
    src/ImageInspectorDialog.cpp
    src/MaterialEditorDialog.h
    src/MaterialEditorDialog.cpp
    src/MaterialPreviewPane.h
    src/MaterialPreviewPane.cpp
    src/TextureLabStorage.cpp
    src/TextureLabStorage.h
    src/TextureLabPane.cpp
    src/TextureLabPane.h
    src/CodexImageSession.h
    src/CodexImageSession.cpp
    src/TextureAuthoring.h
    src/TextureAuthoring.cpp
    src/TextureCanvas.h
    src/TextureCanvas.cpp
    src/TextureLabDialog.h
    src/TextureLabDialog.cpp
    src/Appearance.h
    src/Appearance.cpp
)
qt_add_resources(DreadCreationKit "dread_branding"
    PREFIX "/branding"
    BASE "assets"
    FILES "assets/dread_creation_kit.ico"
)
set_target_properties(DreadCreationKit PROPERTIES AUTOMOC ON)
target_compile_features(DreadCreationKit PRIVATE cxx_std_17)
target_link_libraries(DreadCreationKit PRIVATE Qt6::Widgets Qt6::Svg)
add_executable(NativePlayCheck EXCLUDE_FROM_ALL tests/native_play.cpp src/NativePlay.cpp src/PreviewWeatherState.h)
set_target_properties(NativePlayCheck PROPERTIES AUTOMOC ON)
target_compile_features(NativePlayCheck PRIVATE cxx_std_17)
target_link_libraries(NativePlayCheck PRIVATE Qt6::Widgets)
if(MSVC)
    target_compile_options(DreadCreationKit PRIVATE /utf-8)
endif()
if(WIN32)
    add_custom_target(check_kit_text
        COMMAND powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass
                -File "${CMAKE_CURRENT_SOURCE_DIR}/tests/check_ui_text.ps1"
        VERBATIM
    )
    add_dependencies(DreadCreationKit check_kit_text)
    set(DREAD_KIT_ICON "${CMAKE_CURRENT_SOURCE_DIR}/assets/dread_creation_kit.ico")
    configure_file(assets/dread_creation_kit.rc.in dread_creation_kit.rc @ONLY)
    # Share the same artwork with Windows shortcuts, the Qt windows and the PE resource.
    add_custom_command(TARGET DreadCreationKit POST_BUILD
        COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${DREAD_KIT_ICON}"
                "$<TARGET_FILE_DIR:DreadCreationKit>/DreadCreationKit.ico"
        VERBATIM
    )
    if(MINGW)
        # Windres's preprocessor mishandles include directories containing spaces.
        set(dread_icon_object "${CMAKE_CURRENT_BINARY_DIR}/dread_creation_kit_icon.o")
        add_custom_command(OUTPUT "${dread_icon_object}"
            COMMAND "${CMAKE_RC_COMPILER}" -O coff -i dread_creation_kit.rc -o dread_creation_kit_icon.o
            DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/dread_creation_kit.rc" "${DREAD_KIT_ICON}"
            WORKING_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}"
            VERBATIM
        )
        set_source_files_properties("${dread_icon_object}" PROPERTIES EXTERNAL_OBJECT TRUE GENERATED TRUE)
        target_sources(DreadCreationKit PRIVATE "${dread_icon_object}")
    else()
        target_sources(DreadCreationKit PRIVATE "${CMAKE_CURRENT_BINARY_DIR}/dread_creation_kit.rc")
    endif()
    target_link_libraries(DreadCreationKit PRIVATE dwmapi shell32)
endif()
