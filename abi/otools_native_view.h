#ifndef OTOOLS_NATIVE_VIEW_H
#define OTOOLS_NATIVE_VIEW_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* All view callbacks run on the UI thread. The provider retains +1 ownership
 * of each returned NSView until destroy_view. Zero indicates create failure.
 * Sizes are logical points; scale is the backing scale, not a size multiplier.
 * No exception may cross the C boundary. view_event delivers host-call receipts. */
typedef uintptr_t OtoolsViewHandle;
typedef OtoolsViewHandle (*OtoolsViewCreate)(const uint8_t *, size_t, const uint8_t *, size_t);
typedef void (*OtoolsViewDestroy)(OtoolsViewHandle);
typedef void (*OtoolsViewLayout)(OtoolsViewHandle, uint32_t, uint32_t, double);
typedef void (*OtoolsViewEvent)(OtoolsViewHandle, const uint8_t *, size_t);

/* Optional. The host installs this once per loaded image. Calls are asynchronous
 * and scoped to the view handle supplied by the plugin; zero means rejected. */
typedef uint64_t (*OtoolsNativeHostCall)(OtoolsViewHandle, const uint8_t *, size_t);
void otools_plugin_native_view_set_host_call_v1(OtoolsNativeHostCall callback);

typedef struct OtoolsPluginNativeViewApiV1 {
    uint32_t version;
    OtoolsViewCreate create_view;
    OtoolsViewDestroy destroy_view;
    OtoolsViewLayout layout_view;
    OtoolsViewEvent view_event;
} OtoolsPluginNativeViewApiV1;

const OtoolsPluginNativeViewApiV1 *otools_plugin_native_view_api_v1(void);

#ifdef __cplusplus
}
#endif
#endif
