#pragma once
#include <stdint.h>
struct DreadInput {
    uint32_t width, height;
    float seconds, forward, right, yaw, pitch, hour, cloud, fog, rain, snow;
    uint32_t jump;
    uint32_t fly, focus;
    float up,focusX,focusZ,focusHeight;
};
struct DreadState {
    float x,y,z;
    uint32_t tiles, loaded, retired, grounded, shadowMaps;
};
#ifdef DreadRuntime_EXPORTS
#define DREAD_API extern "C" __declspec(dllexport)
#else
#define DREAD_API extern "C"
#endif
DREAD_API bool dreadOpen(void *window, const wchar_t *world, char *error, uint32_t capacity);
DREAD_API bool dreadStep(const DreadInput *input, DreadState *state, char *error, uint32_t capacity);
DREAD_API void dreadClose();
DREAD_API bool dreadCapture(const char *png);
DREAD_API uint32_t dreadPath(float x,float y,float z,float *points,uint32_t capacity,char *error,uint32_t length);
