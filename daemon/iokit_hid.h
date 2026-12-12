#ifndef XBOXCONTROL_IOKIT_HID_H
#define XBOXCONTROL_IOKIT_HID_H

#include <CoreFoundation/CoreFoundation.h>
#include <dispatch/dispatch.h>
#include <mach/mach.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef kern_return_t IOReturn;
#define kIOReturnSuccess KERN_SUCCESS

typedef mach_port_t io_object_t;
typedef io_object_t io_iterator_t;
typedef io_object_t io_registry_entry_t;
typedef io_object_t io_service_t;
typedef struct IONotificationPort *IONotificationPortRef;
typedef void (*IOServiceMatchingCallback)(void *refcon, io_iterator_t iterator);

extern const mach_port_t kIOMasterPortDefault;

#define kIOFirstMatchNotification "IOServiceFirstMatch"
#define kIOTerminatedNotification "IOServiceTerminate"

kern_return_t IOMasterPort(mach_port_t bootstrapPort, mach_port_t *masterPort);
IONotificationPortRef IONotificationPortCreate(mach_port_t masterPort);
void IONotificationPortDestroy(IONotificationPortRef notify);
CFRunLoopSourceRef IONotificationPortGetRunLoopSource(IONotificationPortRef notify);
CFMutableDictionaryRef IOServiceMatching(const char *name);
kern_return_t IOServiceAddMatchingNotification(
    IONotificationPortRef notifyPort,
    const char *notificationType,
    CFDictionaryRef matching,
    IOServiceMatchingCallback callback,
    void *refCon,
    io_iterator_t *notification);
io_object_t IOIteratorNext(io_iterator_t iterator);
kern_return_t IOObjectRelease(io_object_t object);
kern_return_t IORegistryEntryCreateCFProperties(
    io_registry_entry_t entry,
    CFMutableDictionaryRef *properties,
    CFAllocatorRef allocator,
    uint32_t options);

/* IOHIDDevice (physical HID device) */
typedef struct __IOHIDDevice *IOHIDDeviceRef;
typedef struct __IOHIDElement *IOHIDElementRef;
typedef struct __IOHIDValue *IOHIDValueRef;

typedef uint32_t IOHIDOptions;
#define kIOHIDOptionsTypeNone 0x00

typedef enum {
    kIOHIDReportTypeInput = 0,
    kIOHIDReportTypeOutput,
    kIOHIDReportTypeFeature,
    kIOHIDReportTypeCount
} IOHIDReportType;

typedef void (*IOHIDReportCallback)(
    void *context,
    IOReturn result,
    void *sender,
    IOHIDReportType type,
    uint32_t reportID,
    uint8_t *report,
    CFIndex reportLength);

typedef void (*IOHIDValueCallback)(
    void *context,
    IOReturn result,
    void *sender,
    IOHIDValueRef value);

typedef void (*IOHIDCallback)(
    void *context,
    IOReturn result,
    void *sender);

IOHIDDeviceRef IOHIDDeviceCreate(CFAllocatorRef allocator, io_service_t service);
IOReturn IOHIDDeviceOpen(IOHIDDeviceRef device, IOHIDOptions options);
IOReturn IOHIDDeviceClose(IOHIDDeviceRef device, IOHIDOptions options);
CFTypeRef IOHIDDeviceGetProperty(IOHIDDeviceRef device, CFStringRef key);
void IOHIDDeviceScheduleWithRunLoop(IOHIDDeviceRef device, CFRunLoopRef runLoop, CFStringRef runLoopMode);
void IOHIDDeviceUnscheduleFromRunLoop(IOHIDDeviceRef device, CFRunLoopRef runLoop, CFStringRef runLoopMode);
void IOHIDDeviceRegisterInputReportCallback(
    IOHIDDeviceRef device,
    uint8_t *report,
    CFIndex reportLength,
    IOHIDReportCallback callback,
    void *context);
void IOHIDDeviceRegisterInputValueCallback(
    IOHIDDeviceRef device,
    IOHIDValueCallback callback,
    void *context);
void IOHIDDeviceRegisterRemovalCallback(
    IOHIDDeviceRef device,
    IOHIDCallback callback,
    void *context);
IOReturn IOHIDDeviceSetReport(
    IOHIDDeviceRef device,
    IOHIDReportType reportType,
    CFIndex reportID,
    const uint8_t *report,
    CFIndex reportLength);

IOHIDElementRef IOHIDValueGetElement(IOHIDValueRef value);
CFIndex IOHIDValueGetIntegerValue(IOHIDValueRef value);
uint32_t IOHIDElementGetUsagePage(IOHIDElementRef element);
uint32_t IOHIDElementGetUsage(IOHIDElementRef element);
CFIndex IOHIDElementGetLogicalMin(IOHIDElementRef element);
CFIndex IOHIDElementGetLogicalMax(IOHIDElementRef element);

/* IOHIDUserDevice (virtual HID device) */
typedef struct __IOHIDUserDevice *IOHIDUserDeviceRef;

typedef IOReturn (*IOHIDUserDeviceReportCallback)(
    void *refcon,
    IOHIDReportType type,
    uint32_t reportID,
    uint8_t *report,
    CFIndex reportLength);

typedef IOReturn (*IOHIDUserDeviceGetReportCallback)(
    void *refcon,
    IOHIDReportType type,
    uint32_t reportID,
    uint8_t *report,
    CFIndex *reportLength);

IOHIDUserDeviceRef IOHIDUserDeviceCreate(CFAllocatorRef allocator, CFDictionaryRef properties);
void IOHIDUserDeviceScheduleWithDispatchQueue(IOHIDUserDeviceRef device, dispatch_queue_t queue);
void IOHIDUserDeviceUnscheduleFromDispatchQueue(IOHIDUserDeviceRef device, dispatch_queue_t queue);
IOReturn IOHIDUserDeviceHandleReport(IOHIDUserDeviceRef device, const uint8_t *report, CFIndex reportLength);
void IOHIDUserDeviceRegisterGetReportCallback(
    IOHIDUserDeviceRef device,
    IOHIDUserDeviceGetReportCallback callback,
    void *refcon);
void IOHIDUserDeviceRegisterSetReportCallback(
    IOHIDUserDeviceRef device,
    IOHIDUserDeviceReportCallback callback,
    void *refcon);

#ifdef __cplusplus
}
#endif

#endif /* XBOXCONTROL_IOKIT_HID_H */
