cmake_minimum_required(VERSION 3.21)
project(DreadCreationKit VERSION 0.1.0 LANGUAGES CXX)

find_package(Qt6 6.5 REQUIRED COMPONENTS Widgets Svg)

qt_add_executable(DreadCreationKit WIN32
    src/main.cpp
    src/MainWindow.h
    src/MainWindow.cpp
    src/RenderWindow.h
    src/RenderWindow.cpp
    src/PreviewWeatherState.h
    src/WarningsWindow.h
    src/WarningsWindow.cpp
    src/ContentBridge.h
    src/ContentBridge.cpp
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
    src/RegionDialog.h
    src/RegionDialog.cpp
    src/CellView.h
    src/CellView.cpp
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
    src/ImageInspectorDialog.h
    src/ImageInspectorDialog.cpp
    src/MaterialEditorDialog.h
    src/MaterialEditorDialog.cpp
    src/MaterialPreviewPane.h
    src/MaterialPreviewPane.cpp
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
if(WIN32)
    set(DREAD_KIT_ICON "${CMAKE_CURRENT_SOURCE_DIR}/assets/dread_creation_kit.ico")
    configure_file(assets/dread_creation_kit.rc.in dread_creation_kit.rc @ONLY)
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
