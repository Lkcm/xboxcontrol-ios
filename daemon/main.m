#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <pthread.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "iokit_hid.h"
#include "mfi_descriptor.h"

#define LOG_PATH "/var/log/xboxcontrold.log"
#define VIRTUAL_PRODUCT_TAG "XboxControl MFi"
#define STICK_DEADZONE 4

static FILE *gLogFile = NULL;
static pthread_mutex_t gLogMutex = PTHREAD_MUTEX_INITIALIZER;
static dispatch_queue_t gVirtualQueue = NULL;

static void xlog(const char *fmt, ...) {
    pthread_mutex_lock(&gLogMutex);
    va_list args;
    va_start(args, fmt);

    time_t now = time(NULL);
    struct tm tmNow;
    localtime_r(&now, &tmNow);
    char ts[32];
    strftime(ts, sizeof(ts), "%H:%M:%S", &tmNow);

    char msg[1024];
    vsnprintf(msg, sizeof(msg), fmt, args);
    va_end(args);

    fprintf(stderr, "[%s] %s\n", ts, msg);
    if (gLogFile) {
        fprintf(gLogFile, "[%s] %s\n", ts, msg);
        fflush(gLogFile);
    }
    pthread_mutex_unlock(&gLogMutex);
}

static void init_log_file(void) {
    // Truncate on startup so the log stays small and easy to inspect.
    gLogFile = fopen(LOG_PATH, "w");
    if (!gLogFile) {
        gLogFile = fopen("/tmp/xboxcontrold.log", "w");
    }
}

static void disable_jetsam(void) {
    typedef int (*memorystatus_control_fn)(uint32_t, int32_t, uint32_t, void *, size_t);
    void *handle = dlopen(NULL, RTLD_NOW);
    if (!handle) return;
    memorystatus_control_fn fn = (memorystatus_control_fn)dlsym(handle, "memorystatus_control");
    if (fn) {
        // MEMORYSTATUS_CMD_SET_JETSAM_HIGH_WATER_MARK / priority
        fn(6, getpid(), 0, NULL, 0);
    }
}

typedef enum {
    ControllerProfileGeneric = 0,
    ControllerProfileXbox02E0,   // 16-byte Report ID 1 (Machenike G5 Pro / Xbox One S old FW)
    ControllerProfileXbox02FD,   // 17-byte Report ID 1 (Xbox One S new FW / Series X|S)
} ControllerProfile;

typedef struct ControllerBridge {
    io_service_t service;
    IOHIDDeviceRef physDevice;
    IOHIDUserDeviceRef virtDevice;
    uint8_t *inputBuffer;
    ControllerProfile profile;
    uint32_t vendorID;
    uint32_t productID;
    char productName[128];
    char uniqueKey[128];
    MFiGamepadReport report;
    BOOL rawHandled;
    BOOL homeButtonPressed;
    BOOL menuButtonPressed;
    uint32_t loggedReports;
    pthread_mutex_t reportMutex;
    struct ControllerBridge *next;
} ControllerBridge;

static ControllerBridge *gBridges = NULL;
static pthread_mutex_t gBridgesMutex = PTHREAD_MUTEX_INITIALIZER;

static inline int8_t clamp_i8(int v) {
    if (v > 127) return 127;
    if (v < -127) return -127;
    if (v >= -STICK_DEADZONE && v <= STICK_DEADZONE) return 0;
    return (int8_t)v;
}

static inline int8_t u8_to_mfi_x(uint8_t raw) {
    // 0x00 -> -127 (left), 0x80 -> 0 (center), 0xFF -> +127 (right)
    return clamp_i8((int)raw - 128);
}

static inline int8_t u8_to_mfi_y(uint8_t raw) {
    // HID Y: 0x00 = up, 0xFF = down. MFi Y: +127 = up, -127 = down.
    return clamp_i8(128 - (int)raw);
}

static inline uint8_t trigger10_to_u8(uint16_t raw10) {
    if (raw10 > 1023) raw10 = 1023;
    return (uint8_t)((raw10 * 255u) / 1023u);
}

static void apply_hat_to_report(MFiGamepadReport *rep, uint8_t hat) {
    // Standard Xbox / HID Hat: 1=N, 2=NE, 3=E, 4=SE, 5=S, 6=SW, 7=W, 8=NW, 0=neutral
    rep->dpad_up    = (hat == 1 || hat == 2 || hat == 8) ? 0xFF : 0x00;
    rep->dpad_right = (hat == 2 || hat == 3 || hat == 4) ? 0xFF : 0x00;
    rep->dpad_down  = (hat == 4 || hat == 5 || hat == 6) ? 0xFF : 0x00;
    rep->dpad_left  = (hat == 6 || hat == 7 || hat == 8) ? 0xFF : 0x00;
}

static void update_pause_bit(ControllerBridge *bridge) {
    if (bridge->homeButtonPressed || bridge->menuButtonPressed) {
        bridge->report.extra_bits |= MFI_EXTRA_PAUSE;
    } else {
        bridge->report.extra_bits &= (uint8_t)~MFI_EXTRA_PAUSE;
    }
}

static void emit_virtual_report(ControllerBridge *bridge) {
    if (!bridge || !bridge->virtDevice) return;
    IOReturn ret = IOHIDUserDeviceHandleReport(
        bridge->virtDevice,
        (const uint8_t *)&bridge->report,
        sizeof(MFiGamepadReport));
    if (ret != kIOReturnSuccess && bridge->loggedReports < 10) {
        xlog("IOHIDUserDeviceHandleReport failed: 0x%08x", ret);
    }
}

static void log_hex_report(const char *tag, uint32_t reportID, const uint8_t *data, CFIndex len) {
    char hex[256];
    CFIndex maxBytes = len > 64 ? 64 : len;
    size_t pos = 0;
    for (CFIndex i = 0; i < maxBytes && pos + 3 < sizeof(hex); i++) {
        pos += (size_t)snprintf(hex + pos, sizeof(hex) - pos, "%02X ", data[i]);
    }
    hex[pos] = '\0';
    xlog("%s rid=%u len=%ld data=[%s]", tag, reportID, (long)len, hex);
}

static void parse_xbox_02e0_payload(ControllerBridge *bridge, const uint8_t *p, CFIndex payloadLen) {
    // Payload without Report ID byte (15 bytes):
    // [0..1] LX (u16 LE), [2..3] LY (u16 LE), [4..5] RX (u16 LE), [6..7] RY (u16 LE)
    // [8..9] LT (u16 LE, 0..1023), [10..11] RT (u16 LE, 0..1023)
    // [12]   Hat (low 4 bits: 1..8, 0=center)
    // [13]   Buttons 1..8: bit0=A, bit1=B, bit2=X, bit3=Y, bit4=LB, bit5=RB, bit6=View, bit7=Menu
    // [14]   Buttons 9..10: bit0=L3, bit1=R3
    uint16_t lt = (uint16_t)(p[8] | ((uint16_t)p[9] << 8));
    uint16_t rt = (uint16_t)(p[10] | ((uint16_t)p[11] << 8));
    uint8_t hat = p[12] & 0x0F;
    uint8_t b1 = p[13];
    uint8_t b2 = (payloadLen >= 15) ? p[14] : 0;

    MFiGamepadReport *r = &bridge->report;
    r->lx = u8_to_mfi_x(p[1]);
    r->ly = u8_to_mfi_y(p[3]);
    r->rx = u8_to_mfi_x(p[5]);
    r->ry = u8_to_mfi_y(p[7]);
    r->l2 = trigger10_to_u8(lt);
    r->r2 = trigger10_to_u8(rt);
    apply_hat_to_report(r, hat);

    r->btn_a  = (b1 & (1 << 0)) ? 0xFF : 0x00;
    r->btn_b  = (b1 & (1 << 1)) ? 0xFF : 0x00;
    r->btn_x  = (b1 & (1 << 2)) ? 0xFF : 0x00;
    r->btn_y  = (b1 & (1 << 3)) ? 0xFF : 0x00;
    r->btn_l1 = (b1 & (1 << 4)) ? 0xFF : 0x00;
    r->btn_r1 = (b1 & (1 << 5)) ? 0xFF : 0x00;

    r->extra_bits &= (uint8_t)~(MFI_EXTRA_L3 | MFI_EXTRA_R3);
    if (b2 & (1 << 0)) r->extra_bits |= MFI_EXTRA_L3;
    if (b2 & (1 << 1)) r->extra_bits |= MFI_EXTRA_R3;

    // Menu (bit 7) or View (bit 6) -> MFi Pause on iOS 12
    bridge->menuButtonPressed = ((b1 & (1 << 7)) != 0);
    update_pause_bit(bridge);
}

static void parse_xbox_02fd_payload(ControllerBridge *bridge, const uint8_t *p, CFIndex payloadLen) {
    // Payload without Report ID byte (16 bytes):
    // [0..1] LX, [2..3] LY, [4..5] RX, [6..7] RY
    // [8..9] LT (0..1023), [10..11] RT (0..1023)
    // [12]   Hat (low 4 bits: 1..8)
    // [13]   bit0=A, bit1=B, bit3=X, bit4=Y, bit6=LB, bit7=RB
    // [14]   bit2=View(0b13), bit3=Menu, bit4=Guide(0b13), bit5=L3, bit6=R3
    // [15]   bit0=View(02fd)
    uint16_t lt = (uint16_t)(p[8] | ((uint16_t)p[9] << 8));
    uint16_t rt = (uint16_t)(p[10] | ((uint16_t)p[11] << 8));
    uint8_t hat = p[12] & 0x0F;
    uint8_t b1 = p[13];
    uint8_t b2 = (payloadLen >= 15) ? p[14] : 0;

    MFiGamepadReport *r = &bridge->report;
    r->lx = u8_to_mfi_x(p[1]);
    r->ly = u8_to_mfi_y(p[3]);
    r->rx = u8_to_mfi_x(p[5]);
    r->ry = u8_to_mfi_y(p[7]);
    r->l2 = trigger10_to_u8(lt);
    r->r2 = trigger10_to_u8(rt);
    apply_hat_to_report(r, hat);

    r->btn_a  = (b1 & (1 << 0)) ? 0xFF : 0x00;
    r->btn_b  = (b1 & (1 << 1)) ? 0xFF : 0x00;
    r->btn_x  = (b1 & (1 << 3)) ? 0xFF : 0x00;
    r->btn_y  = (b1 & (1 << 4)) ? 0xFF : 0x00;
    r->btn_l1 = (b1 & (1 << 6)) ? 0xFF : 0x00;
    r->btn_r1 = (b1 & (1 << 7)) ? 0xFF : 0x00;

    r->extra_bits &= (uint8_t)~(MFI_EXTRA_L3 | MFI_EXTRA_R3);
    if (b2 & (1 << 5)) r->extra_bits |= MFI_EXTRA_L3;
    if (b2 & (1 << 6)) r->extra_bits |= MFI_EXTRA_R3;

    bridge->menuButtonPressed = ((b2 & (1 << 3)) != 0) || ((b2 & (1 << 4)) != 0);
    update_pause_bit(bridge);
}

static void onInputReport(
    void *context,
    IOReturn result,
    void *sender,
    IOHIDReportType type,
    uint32_t reportID,
    uint8_t *report,
    CFIndex reportLength)
{
    (void)result;
    (void)sender;
    (void)type;
    ControllerBridge *bridge = (ControllerBridge *)context;
    if (!bridge || !report || reportLength <= 0) return;

    if (bridge->loggedReports < 5) {
        bridge->loggedReports++;
        log_hex_report("INPUT", reportID, report, reportLength);
    }

    pthread_mutex_lock(&bridge->reportMutex);

    // Handle Xbox Home/Guide button report (Report ID 2)
    if (reportID == 2 && (reportLength == 2 || reportLength == 1)) {
        uint8_t val = (reportLength == 2) ? report[1] : report[0];
        bridge->homeButtonPressed = ((val & 0x01) != 0);
        update_pause_bit(bridge);
        bridge->rawHandled = YES;
        emit_virtual_report(bridge);
        pthread_mutex_unlock(&bridge->reportMutex);
        return;
    }

    // Ignore battery status report (Report ID 4) so it doesn't confuse fallback
    if (reportID == 4 && reportLength <= 2) {
        pthread_mutex_unlock(&bridge->reportMutex);
        return;
    }

    if (reportID == 1) {
        // Strip leading reportID byte if present (iOS IOHIDDevice typically includes report[0] == reportID)
        const uint8_t *payload = report;
        CFIndex payloadLen = reportLength;
        if (report[0] == 0x01 && (reportLength == 16 || reportLength == 17 || reportLength == 19 || reportLength == 39)) {
            payload = report + 1;
            payloadLen = reportLength - 1;
        }

        if (payloadLen == 15) {
            // Exact Machenike G5 Pro / Xbox 0x02e0 format!
            parse_xbox_02e0_payload(bridge, payload, payloadLen);
            bridge->rawHandled = YES;
            emit_virtual_report(bridge);
            pthread_mutex_unlock(&bridge->reportMutex);
            return;
        } else if (payloadLen == 16 || payloadLen == 18 || payloadLen == 38) {
            // Xbox One S new FW (0x02fd) / Series X|S (0x0b13) / Elite
            parse_xbox_02fd_payload(bridge, payload, payloadLen);
            bridge->rawHandled = YES;
            emit_virtual_report(bridge);
            pthread_mutex_unlock(&bridge->reportMutex);
            return;
        }
    }

    pthread_mutex_unlock(&bridge->reportMutex);
}

static int8_t normalize_axis(CFIndex val, CFIndex lmin, CFIndex lmax, BOOL invert) {
    if (lmax <= lmin) return 0;
    double norm = ((double)(val - lmin) / (double)(lmax - lmin)) * 2.0 - 1.0;
    if (invert) norm = -norm;
    int scaled = (int)(norm * 127.0);
    return clamp_i8(scaled);
}

static uint8_t normalize_trigger(CFIndex val, CFIndex lmin, CFIndex lmax) {
    if (lmax <= lmin) return 0;
    double norm = (double)(val - lmin) / (double)(lmax - lmin);
    if (norm < 0.0) norm = 0.0;
    if (norm > 1.0) norm = 1.0;
    return (uint8_t)(norm * 255.0);
}

/*
 * Universal HID Usage fallback: activates automatically if a controller uses a
 * non-Xbox report length (e.g. generic HID gamepad or Switch/Android mode).
 */
static void onInputValue(void *context, IOReturn result, void *sender, IOHIDValueRef value) {
    (void)result;
    (void)sender;
    ControllerBridge *bridge = (ControllerBridge *)context;
    if (!bridge || !value || bridge->rawHandled) return;

    IOHIDElementRef elem = IOHIDValueGetElement(value);
    if (!elem) return;

    uint32_t page = IOHIDElementGetUsagePage(elem);
    uint32_t usage = IOHIDElementGetUsage(elem);
    CFIndex val = IOHIDValueGetIntegerValue(value);
    CFIndex lmin = IOHIDElementGetLogicalMin(elem);
    CFIndex lmax = IOHIDElementGetLogicalMax(elem);

    pthread_mutex_lock(&bridge->reportMutex);
    MFiGamepadReport *r = &bridge->report;
    BOOL changed = YES;

    if (page == 0x01) { // Generic Desktop
        switch (usage) {
            case 0x30: r->lx = normalize_axis(val, lmin, lmax, NO); break;
            case 0x31: r->ly = normalize_axis(val, lmin, lmax, YES); break;
            case 0x32:
                // Some controllers use Z as Left Trigger (0..1023), others as Right Stick X
                if (lmax == 1023 || lmax == 255) {
                    r->l2 = normalize_trigger(val, lmin, lmax);
                } else {
                    r->rx = normalize_axis(val, lmin, lmax, NO);
                }
                break;
            case 0x33: r->rx = normalize_axis(val, lmin, lmax, NO); break;
            case 0x34: r->ry = normalize_axis(val, lmin, lmax, YES); break;
            case 0x35:
                if (lmax == 1023 || lmax == 255) {
                    r->r2 = normalize_trigger(val, lmin, lmax);
                } else {
                    r->ry = normalize_axis(val, lmin, lmax, YES);
                }
                break;
            case 0x39: {
                // Hat switch: normalize min=0 or min=1 to 1..8 (0=neutral)
                uint8_t hat = 0;
                if (val >= lmin && val <= lmax) {
                    hat = (uint8_t)((val - lmin) + 1);
                }
                apply_hat_to_report(r, hat);
                break;
            }
            case 0x85: // System Main Menu
                bridge->homeButtonPressed = (val != 0);
                update_pause_bit(bridge);
                break;
            default:
                changed = NO;
                break;
        }
    } else if (page == 0x02) { // Simulation Controls
        if (usage == 0xC5) { // Brake -> L2
            r->l2 = normalize_trigger(val, lmin, lmax);
        } else if (usage == 0xC4) { // Accelerator -> R2
            r->r2 = normalize_trigger(val, lmin, lmax);
        } else {
            changed = NO;
        }
    } else if (page == 0x09) { // Button Page
        uint8_t pressed = (val != 0) ? 0xFF : 0x00;
        switch (usage) {
            case 1: r->btn_a = pressed; break;
            case 2: r->btn_b = pressed; break;
            case 3: r->btn_x = pressed; break;
            case 4: r->btn_y = pressed; break;
            case 5: r->btn_l1 = pressed; break;
            case 6: r->btn_r1 = pressed; break;
            case 7: // View / L2 on some pads
                changed = NO;
                break;
            case 8: // Menu / Start
                bridge->menuButtonPressed = (val != 0);
                update_pause_bit(bridge);
                break;
            case 9:
                if (val) r->extra_bits |= MFI_EXTRA_L3; else r->extra_bits &= (uint8_t)~MFI_EXTRA_L3;
                break;
            case 10:
                if (val) r->extra_bits |= MFI_EXTRA_R3; else r->extra_bits &= (uint8_t)~MFI_EXTRA_R3;
                break;
            default:
                changed = NO;
                break;
        }
    } else if (page == 0x0C) { // Consumer Page
        if (usage == 0x0223 || usage == 0x0224 || usage == 0x0209) {
            bridge->homeButtonPressed = (val != 0);
            update_pause_bit(bridge);
        } else {
            changed = NO;
        }
    } else {
        changed = NO;
    }

    if (changed) {
        emit_virtual_report(bridge);
    }
    pthread_mutex_unlock(&bridge->reportMutex);
}

static IOReturn onVirtualGetReport(
    void *refcon,
    IOHIDReportType type,
    uint32_t reportID,
    uint8_t *report,
    CFIndex *reportLength)
{
    ControllerBridge *bridge = (ControllerBridge *)refcon;
    (void)type;
    (void)reportID;
    if (bridge && report && reportLength && *reportLength > 0) {
        CFIndex copyLen = (*reportLength < (CFIndex)sizeof(MFiGamepadReport))
                              ? *reportLength
                              : (CFIndex)sizeof(MFiGamepadReport);
        pthread_mutex_lock(&bridge->reportMutex);
        memcpy(report, &bridge->report, (size_t)copyLen);
        pthread_mutex_unlock(&bridge->reportMutex);
        *reportLength = copyLen;
    }
    return kIOReturnSuccess;
}

static IOReturn onVirtualSetReport(
    void *refcon,
    IOHIDReportType type,
    uint32_t reportID,
    uint8_t *report,
    CFIndex reportLength)
{
    (void)refcon;
    (void)type;
    (void)reportID;
    (void)report;
    (void)reportLength;
    return kIOReturnSuccess;
}

static void destroy_bridge(ControllerBridge *bridge) {
    if (!bridge) return;
    xlog("Removing controller bridge: %s (%04X:%04X)",
         bridge->productName, bridge->vendorID, bridge->productID);

    pthread_mutex_lock(&gBridgesMutex);
    ControllerBridge **pp = &gBridges;
    while (*pp) {
        if (*pp == bridge) {
            *pp = bridge->next;
            break;
        }
        pp = &(*pp)->next;
    }
    pthread_mutex_unlock(&gBridgesMutex);

    if (bridge->physDevice) {
        IOHIDDeviceUnscheduleFromRunLoop(bridge->physDevice, CFRunLoopGetMain(), kCFRunLoopDefaultMode);
        IOHIDDeviceClose(bridge->physDevice, kIOHIDOptionsTypeNone);
        CFRelease(bridge->physDevice);
        bridge->physDevice = NULL;
    }
    if (bridge->virtDevice) {
        IOHIDUserDeviceUnscheduleFromDispatchQueue(bridge->virtDevice, gVirtualQueue);
        CFRelease(bridge->virtDevice);
        bridge->virtDevice = NULL;
    }
    if (bridge->service) {
        IOObjectRelease(bridge->service);
        bridge->service = 0;
    }
    if (bridge->inputBuffer) {
        free(bridge->inputBuffer);
        bridge->inputBuffer = NULL;
    }
    pthread_mutex_destroy(&bridge->reportMutex);
    free(bridge);
}

static void onDeviceRemoved(void *context, IOReturn result, void *sender) {
    (void)result;
    (void)sender;
    ControllerBridge *bridge = (ControllerBridge *)context;
    destroy_bridge(bridge);
}

static BOOL report_descriptor_looks_like_gamepad(NSData *desc) {
    if (!desc || desc.length < 4) return NO;
    const uint8_t *b = (const uint8_t *)desc.bytes;
    // Usage Page (Generic Desktop = 0x05 0x01), Usage (Gamepad = 0x09 0x05 or Joystick = 0x09 0x04)
    if (b[0] == 0x05 && b[1] == 0x01 && b[2] == 0x09 && (b[3] == 0x05 || b[3] == 0x04)) {
        return YES;
    }
    return NO;
}

static BOOL should_handle_device(NSDictionary *props, uint32_t vid, uint32_t pid, NSString *product) {
    (void)pid;
    // Skip already-authenticated MFi controllers & our own virtual device!
    if ([props[@"Authenticated"] boolValue]) {
        return NO;
    }
    if ([product containsString:@VIRTUAL_PRODUCT_TAG]) {
        return NO;
    }
    // Skip Apple internal/Bluetooth peripherals (keyboards, AirPods, trackpads)
    if (vid == 0x05AC || vid == 0x004C) {
        return NO;
    }

    // Known Xbox / Machenike / Switch controller VIDs
    if (vid == 0x045E || vid == 0x1949 || vid == 0x057E || vid == 0x2345) {
        return YES;
    }

    uint32_t usagePage = [props[@"PrimaryUsagePage"] unsignedIntValue];
    uint32_t usage = [props[@"PrimaryUsage"] unsignedIntValue];
    if (usagePage == 0x01 && (usage == 0x05 || usage == 0x04)) {
        return YES;
    }

    NSData *desc = props[@"ReportDescriptor"];
    if ([desc isKindOfClass:[NSData class]] && report_descriptor_looks_like_gamepad(desc)) {
        return YES;
    }

    if (product.length > 0) {
        NSString *lower = [product lowercaseString];
        if ([lower containsString:@"xbox"] ||
            [lower containsString:@"gamepad"] ||
            [lower containsString:@"controller"] ||
            [lower containsString:@"machenike"]) {
            return YES;
        }
    }

    return NO;
}

static BOOL bridge_already_exists(const char *uniqueKey) {
    if (!uniqueKey || uniqueKey[0] == '\0') return NO;
    BOOL found = NO;
    pthread_mutex_lock(&gBridgesMutex);
    for (ControllerBridge *b = gBridges; b != NULL; b = b->next) {
        if (strcmp(b->uniqueKey, uniqueKey) == 0) {
            found = YES;
            break;
        }
    }
    pthread_mutex_unlock(&gBridgesMutex);
    return found;
}

static void attach_controller_service(io_service_t service) {
    @autoreleasepool {
        CFMutableDictionaryRef cfProps = NULL;
        kern_return_t kr = IORegistryEntryCreateCFProperties(service, &cfProps, kCFAllocatorDefault, 0);
        if (kr != KERN_SUCCESS || !cfProps) {
            return;
        }
        NSDictionary *props = CFBridgingRelease(cfProps);

        NSString *product = [props[@"Product"] isKindOfClass:[NSString class]] ? props[@"Product"] : @"Unknown HID";
        NSString *transport = [props[@"Transport"] isKindOfClass:[NSString class]] ? props[@"Transport"] : @"Bluetooth";
        uint32_t vid = [props[@"VendorID"] unsignedIntValue];
        uint32_t pid = [props[@"ProductID"] unsignedIntValue];
        NSData *desc = [props[@"ReportDescriptor"] isKindOfClass:[NSData class]] ? props[@"ReportDescriptor"] : nil;

        xlog("Seen HID service: Product='%s' Transport='%s' VID=0x%04X PID=0x%04X Auth=%d DescLen=%lu Usage=%u/%u",
             product.UTF8String,
             transport.UTF8String,
             vid, pid,
             [props[@"Authenticated"] boolValue] ? 1 : 0,
             (unsigned long)desc.length,
             [props[@"PrimaryUsagePage"] unsignedIntValue],
             [props[@"PrimaryUsage"] unsignedIntValue]);

        if (!should_handle_device(props, vid, pid, product)) {
            return;
        }

        NSString *serial = nil;
        if ([transport isEqualToString:@"BluetoothLowEnergy"] &&
            [props[@"PhysicalDeviceUniqueID"] isKindOfClass:[NSString class]]) {
            serial = props[@"PhysicalDeviceUniqueID"];
        } else if ([props[@"SerialNumber"] isKindOfClass:[NSString class]]) {
            serial = props[@"SerialNumber"];
        } else if ([props[@"PhysicalDeviceUniqueID"] isKindOfClass:[NSString class]]) {
            serial = props[@"PhysicalDeviceUniqueID"];
        } else {
            serial = [NSString stringWithFormat:@"XBOXCTL-%04X-%04X-%u", vid, pid, (unsigned int)service];
        }

        if (bridge_already_exists(serial.UTF8String)) {
            xlog("Skipping duplicate controller for serial=%s", serial.UTF8String);
            return;
        }

        NSData *mfiDesc = [NSData dataWithBytes:kMFiExtendedGamepadReportDescriptor
                                         length:sizeof(kMFiExtendedGamepadReportDescriptor)];

        NSString *virtName = [NSString stringWithFormat:@"%@ (%@)", product, @VIRTUAL_PRODUCT_TAG];
        NSMutableDictionary *virtProps = [NSMutableDictionary dictionaryWithDictionary:@{
            @"Authenticated": @YES,
            @"IAPHIDAccessoryCategory": @6,
            @"Transport": @"Bluetooth",
            @"Product": virtName,
            @"VendorID": @(0x0539),
            @"ProductID": @(0x0539),
            @"SerialNumber": serial,
            @"ReportDescriptor": mfiDesc,
        }];

        IOHIDUserDeviceRef virtDev = IOHIDUserDeviceCreate(kCFAllocatorDefault, (__bridge CFDictionaryRef)virtProps);
        if (!virtDev) {
            xlog("ERROR: IOHIDUserDeviceCreate failed! Check entitlements (IOHIDResourceDeviceUserClient).");
            return;
        }

        IOHIDDeviceRef physDev = IOHIDDeviceCreate(kCFAllocatorDefault, service);
        if (!physDev) {
            xlog("ERROR: IOHIDDeviceCreate failed for %s", product.UTF8String);
            CFRelease(virtDev);
            return;
        }

        ControllerBridge *bridge = (ControllerBridge *)calloc(1, sizeof(ControllerBridge));
        bridge->service = service;
        bridge->physDevice = physDev;
        bridge->virtDevice = virtDev;
        bridge->inputBuffer = (uint8_t *)calloc(1, 1024);
        bridge->vendorID = vid;
        bridge->productID = pid;
        strlcpy(bridge->productName, product.UTF8String, sizeof(bridge->productName));
        strlcpy(bridge->uniqueKey, serial.UTF8String, sizeof(bridge->uniqueKey));
        pthread_mutex_init(&bridge->reportMutex, NULL);

        if (vid == 0x045E && (pid == 0x02FD || pid == 0x0B13 || pid == 0x1DF2)) {
            bridge->profile = ControllerProfileXbox02FD;
        } else if ((vid == 0x045E && pid == 0x02E0) || (vid == 0x1949 && pid == 0x040A)) {
            bridge->profile = ControllerProfileXbox02E0;
        } else {
            bridge->profile = ControllerProfileGeneric;
        }

        IOHIDUserDeviceScheduleWithDispatchQueue(virtDev, gVirtualQueue);
        IOHIDUserDeviceRegisterGetReportCallback(virtDev, onVirtualGetReport, bridge);
        IOHIDUserDeviceRegisterSetReportCallback(virtDev, onVirtualSetReport, bridge);

        IOHIDDeviceRegisterInputReportCallback(physDev, bridge->inputBuffer, 1024, onInputReport, bridge);
        IOHIDDeviceRegisterInputValueCallback(physDev, onInputValue, bridge);
        IOHIDDeviceRegisterRemovalCallback(physDev, onDeviceRemoved, bridge);

        IOReturn openRet = IOHIDDeviceOpen(physDev, kIOHIDOptionsTypeNone);
        if (openRet != kIOReturnSuccess) {
            xlog("ERROR: IOHIDDeviceOpen failed for %s: 0x%08x", product.UTF8String, openRet);
            bridge->service = 0; // caller releases service on failure
            destroy_bridge(bridge);
            return;
        }

        IOHIDDeviceScheduleWithRunLoop(physDev, CFRunLoopGetMain(), kCFRunLoopDefaultMode);

        pthread_mutex_lock(&gBridgesMutex);
        bridge->next = gBridges;
        gBridges = bridge;
        pthread_mutex_unlock(&gBridgesMutex);

        xlog("SUCCESS: Bridged '%s' (%04X:%04X, serial=%s) -> Virtual MFi Extended Gamepad!",
             bridge->productName, vid, pid, bridge->uniqueKey);

        // Send initial neutral report
        emit_virtual_report(bridge);
    }
}

static void onServiceMatched(void *refcon, io_iterator_t iterator) {
    (void)refcon;
    io_service_t service;
    while ((service = IOIteratorNext(iterator)) != 0) {
        size_t beforeCount = 0;
        pthread_mutex_lock(&gBridgesMutex);
        for (ControllerBridge *b = gBridges; b; b = b->next) beforeCount++;
        pthread_mutex_unlock(&gBridgesMutex);

        attach_controller_service(service);

        size_t afterCount = 0;
        pthread_mutex_lock(&gBridgesMutex);
        for (ControllerBridge *b = gBridges; b; b = b->next) afterCount++;
        pthread_mutex_unlock(&gBridgesMutex);

        // If not retained by a new bridge, release the io_service_t
        if (afterCount == beforeCount) {
            IOObjectRelease(service);
        }
    }
}

static void register_matching(IONotificationPortRef notifyPort, const char *serviceClass) {
    CFMutableDictionaryRef matching = IOServiceMatching(serviceClass);
    if (!matching) {
        xlog("WARN: IOServiceMatching failed for %s", serviceClass);
        return;
    }
    io_iterator_t iter = 0;
    kern_return_t kr = IOServiceAddMatchingNotification(
        notifyPort,
        kIOFirstMatchNotification,
        matching,
        onServiceMatched,
        NULL,
        &iter);
    if (kr != KERN_SUCCESS) {
        xlog("ERROR: IOServiceAddMatchingNotification(%s) failed: 0x%08x", serviceClass, kr);
        return;
    }
    // Drain existing services and arm notification
    onServiceMatched(NULL, iter);
}

int main(int argc, char *argv[]) {
    (void)argc;
    (void)argv;
    @autoreleasepool {
        signal(SIGPIPE, SIG_IGN);
        init_log_file();
        disable_jetsam();

        xlog("=== xboxcontrold starting (pid=%d) ===", getpid());

        // Preload MobileBluetooth just in case IOKit BT HID depends on it
        dlopen("/System/Library/PrivateFrameworks/MobileBluetooth.framework/MobileBluetooth", RTLD_LAZY);

        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(
            DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0);
        gVirtualQueue = dispatch_queue_create("com.lkcm.xboxcontrol.hid", attr);

        mach_port_t masterPort = 0;
        kern_return_t kr = IOMasterPort(MACH_PORT_NULL, &masterPort);
        if (kr != KERN_SUCCESS || masterPort == 0) {
            xlog("FATAL: IOMasterPort failed: 0x%08x", kr);
            return 1;
        }

        IONotificationPortRef notifyPort = IONotificationPortCreate(masterPort);
        if (!notifyPort) {
            xlog("FATAL: IONotificationPortCreate failed");
            return 1;
        }

        CFRunLoopSourceRef rlSource = IONotificationPortGetRunLoopSource(notifyPort);
        CFRunLoopAddSource(CFRunLoopGetMain(), rlSource, kCFRunLoopDefaultMode);

        register_matching(notifyPort, "IOBluetoothHIDDriver");
        register_matching(notifyPort, "IOHIDUserDevice");
        register_matching(notifyPort, "IOUSBHostHIDDevice");

        xlog("Monitoring IOBluetoothHIDDriver, IOHIDUserDevice, IOUSBHostHIDDevice...");
        CFRunLoopRun();
    }
    return 0;
}
