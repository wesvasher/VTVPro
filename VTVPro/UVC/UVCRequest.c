#include "UVCRequest.h"
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/usb/IOUSBLib.h>
#include <stdlib.h>

struct UVCHandle {
    IOUSBDeviceInterface182 **device;
    uint8_t interface;
    uint8_t unit;
    uint32_t controls;
};

static uint32_t number(io_service_t service, CFStringRef key) {
    uint32_t value = 0;
    CFTypeRef ref = IORegistryEntryCreateCFProperty(service, key, kCFAllocatorDefault, 0);
    if (ref) {
        if (CFGetTypeID(ref) == CFNumberGetTypeID()) CFNumberGetValue(ref, kCFNumberSInt32Type, &value);
        CFRelease(ref);
    }
    return value;
}

static io_service_t find(uint32_t location, uint16_t vendor, uint16_t product) {
    io_iterator_t iterator = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator)) return 0;
    io_service_t service;
    while ((service = IOIteratorNext(iterator))) {
        if (number(service, CFSTR("locationID")) == location && number(service, CFSTR("idVendor")) == vendor &&
            number(service, CFSTR("idProduct")) == product) break;
        IOObjectRelease(service);
    }
    IOObjectRelease(iterator);
    return service;
}

/// Walks the configuration descriptor to the video control interface's processing unit.
static bool parse(UVCHandle *h) {
    IOUSBConfigurationDescriptorPtr config = NULL;
    if ((*h->device)->GetConfigurationDescriptorPtr(h->device, 0, &config) || !config) return false;
    const uint8_t *bytes = (const uint8_t *)config;
    size_t total = bytes[2] | bytes[3] << 8;
    bool videoControl = false;
    for (size_t i = 0; i + 2 <= total; i += bytes[i]) {
        const uint8_t *d = bytes + i;
        size_t length = d[0];
        if (length < 2 || i + length > total) break;
        if (d[1] == 4 && length >= 9) {                       // Interface
            videoControl = d[5] == 14 && d[6] == 1;           // Video, Video Control
            if (videoControl) h->interface = d[2];
        } else if (videoControl && d[1] == 0x24 && d[2] == 5 && length >= 8) { // Processing unit
            h->unit = d[3];
            for (size_t b = 0; b < d[7] && b < 4 && 8 + b < length; b++) h->controls |= (uint32_t)d[8 + b] << (8 * b);
            return true;
        }
    }
    return false;
}

UVCHandle *uvc_open(uint32_t locationID, uint16_t vendorID, uint16_t productID) {
    io_service_t service = find(locationID, vendorID, productID);
    if (!service) return NULL;
    IOCFPlugInInterface **plugin = NULL;
    SInt32 score = 0;
    kern_return_t result = IOCreatePlugInInterfaceForService(service, kIOUSBDeviceUserClientTypeID,
                                                             kIOCFPlugInInterfaceID, &plugin, &score);
    IOObjectRelease(service);
    if (result || !plugin) return NULL;
    UVCHandle *h = calloc(1, sizeof(UVCHandle));
    if (h) (*plugin)->QueryInterface(plugin, CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID182), (LPVOID *)&h->device);
    IODestroyPlugInInterface(plugin);
    if (!h || !h->device || !parse(h)) { uvc_close(h); return NULL; }
    return h;
}

void uvc_close(UVCHandle *h) {
    if (!h) return;
    if (h->device) (*h->device)->Release(h->device);
    free(h);
}

uint32_t uvc_controls(const UVCHandle *h) { return h->controls; }

static bool transfer(UVCHandle *h, uint8_t type, uint8_t request, uint8_t selector, uint8_t data[2]) {
    IOUSBDevRequestTO r = {
        .bmRequestType = type, .bRequest = request, .wValue = (UInt16)(selector << 8),
        .wIndex = (UInt16)(h->unit << 8 | h->interface), .wLength = 2, .pData = data,
        .noDataTimeout = 500, .completionTimeout = 500,
    };
    return (*h->device)->DeviceRequestTO(h->device, &r) == kIOReturnSuccess && r.wLenDone == 2;
}

// The device isn't opened: macOS keeps it for its own video driver, and control
// requests are allowed alongside.
bool uvc_get(UVCHandle *h, uint8_t request, uint8_t selector, uint16_t *value) {
    uint8_t data[2] = {0};
    if (!transfer(h, 0xA1, request, selector, data)) return false;
    *value = (uint16_t)(data[0] | data[1] << 8);
    return true;
}

bool uvc_set(UVCHandle *h, uint8_t selector, uint16_t value) {
    uint8_t data[2] = { value & 0xFF, value >> 8 };
    return transfer(h, 0x21, UVC_SET_CUR, selector, data);
}
