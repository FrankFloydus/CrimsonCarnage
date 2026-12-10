// Copyright Francesco Di Blasi 2026 - All Rights Reserved

#include "modules/weapon_animation/register_weapon_animation.hpp"

#include <gdextension_interface.h>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/godot.hpp>

/// Initialize the standalone weapon animation resource bindings.
extern "C" GDExtensionBool GDE_EXPORT crimson_weapon_animation_init(
        GDExtensionInterfaceGetProcAddress get_proc_address,
        GDExtensionClassLibraryPtr library,
        GDExtensionInitialization *initialization) {
    godot::GDExtensionBinding::InitObject init(get_proc_address, library, initialization);
    init.register_initializer(crimson::weapon_animation::register_types);
    init.register_terminator(crimson::weapon_animation::unregister_types);
    init.set_minimum_library_initialization_level(godot::MODULE_INITIALIZATION_LEVEL_SCENE);
    return init.init();
}
