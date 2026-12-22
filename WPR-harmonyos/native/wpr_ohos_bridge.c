/* Minimal OHOS native-window bridge for WPR.
 *
 * FNA3D's Vulkan backend needs a native window + surface to present onto.
 * On HarmonyOS the UIAbility obtains an OH_NativeWindow from XComponent;
 * this bridge forwards its dimensions and (later) the window handle to FNA3D.
 *
 * Build with the OHOS NDK CMake toolchain (see CMakeLists.txt).
 */
#include <stdint.h>
#include <native_window/external_window.h>

int32_t wpr_ohos_query_window(void *native_window, int32_t *width, int32_t *height)
{
    if (!native_window || !width || !height) {
        return -1;
    }
    OHNativeWindow *win = (OHNativeWindow *)native_window;
    *width = OH_NativeWindow_GetWidth(win);
    *height = OH_NativeWindow_GetHeight(win);
    return (*width > 0 && *height > 0) ? 0 : -1;
}

/* TODO: expose OH_NativeWindow_GetSurfaceId / native buffer handles to
 * FNA3D_PrepareWindowAttributes and the Vulkan swapchain once the OHOS
 * SDL2 video driver or direct Vulkan surface extension is wired up. */
