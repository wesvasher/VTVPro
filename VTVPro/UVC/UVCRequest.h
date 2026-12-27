// Minimal USB Video Class "processing unit" access: the brightness, contrast,
// hue, saturation... registers inside a capture device or webcam.
#ifndef UVCRequest_h
#define UVCRequest_h
#include <stdint.h>
#include <stdbool.h>

typedef struct UVCHandle UVCHandle;

enum { UVC_SET_CUR = 0x01, UVC_GET_CUR = 0x81, UVC_GET_MIN = 0x82, UVC_GET_MAX = 0x83, UVC_GET_RES = 0x84, UVC_GET_DEF = 0x87 };

/// Finds the USB device at a location. NULL when it isn't there or has no processing unit.
UVCHandle *uvc_open(uint32_t locationID, uint16_t vendorID, uint16_t productID);
void uvc_close(UVCHandle *handle);
/// The bmControls bitmap: which processing unit controls the device has.
uint32_t uvc_controls(const UVCHandle *handle);
/// Reads or writes a two byte control. False when the device refuses.
bool uvc_get(UVCHandle *handle, uint8_t request, uint8_t selector, uint16_t *value);
bool uvc_set(UVCHandle *handle, uint8_t selector, uint16_t value);
#endif
