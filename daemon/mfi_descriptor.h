#ifndef XBOXCONTROL_MFI_DESCRIPTOR_H
#define XBOXCONTROL_MFI_DESCRIPTOR_H

#include <stdint.h>
#include <stddef.h>

/*
 * Standard Apple MFi Extended Gamepad HID Report Descriptor (146 bytes)
 * Compatible with iOS 12 GameController.framework (including iOS 12.1+ L3/R3
 * and AC Home pause/menu button).
 */
static const uint8_t kMFiExtendedGamepadReportDescriptor[146] = {
    0x05, 0x01,       // Usage Page (Generic Desktop)
    0x09, 0x05,       // Usage (Game Pad)
    0xA1, 0x01,       // Collection (Application)
    0x09, 0x05,       //   Usage (Game Pad)
    0xA1, 0x02,       //   Collection (Logical)
    0x15, 0x81,       //     Logical Minimum (-127)
    0x25, 0x7F,       //     Logical Maximum (127)
    0x35, 0x81,       //     Physical Minimum (-127)
    0x45, 0x7F,       //     Physical Maximum (127)
    0x05, 0x01,       //     Usage Page (Generic Desktop)
    0x09, 0x01,       //     Usage (Pointer)
    0xA1, 0x00,       //     Collection (Physical)
    0x75, 0x08,       //       Report Size (8)
    0x95, 0x04,       //       Report Count (4)
    0x09, 0x30,       //       Usage (X)  -> Left Stick X
    0x09, 0x31,       //       Usage (Y)  -> Left Stick Y
    0x09, 0x32,       //       Usage (Z)  -> Right Stick X
    0x09, 0x35,       //       Usage (Rz) -> Right Stick Y
    0x81, 0x02,       //       Input (Data,Var,Abs)  [4 bytes: 0..3]
    0xC0,             //     End Collection
    0x95, 0x02,       //     Report Count (2)
    0x15, 0x00,       //     Logical Minimum (0)
    0x26, 0xFF, 0x00, //     Logical Maximum (255)
    0x35, 0x00,       //     Physical Minimum (0)
    0x46, 0xFF, 0x00, //     Physical Maximum (255)
    0x05, 0x09,       //     Usage Page (Button)
    0x09, 0x07,       //     Usage (Button 7) -> L2 Trigger
    0x09, 0x08,       //     Usage (Button 8) -> R2 Trigger
    0x81, 0x02,       //     Input (Data,Var,Abs)  [2 bytes: 4..5]
    0x95, 0x04,       //     Report Count (4)
    0x05, 0x01,       //     Usage Page (Generic Desktop)
    0x09, 0x90,       //     Usage (D-pad Up)
    0x09, 0x92,       //     Usage (D-pad Right)
    0x09, 0x91,       //     Usage (D-pad Down)
    0x09, 0x93,       //     Usage (D-pad Left)
    0x81, 0x02,       //     Input (Data,Var,Abs)  [4 bytes: 6..9]
    0x95, 0x06,       //     Report Count (6)
    0x05, 0x09,       //     Usage Page (Button)
    0x19, 0x01,       //     Usage Minimum (Button 1) -> A
    0x29, 0x06,       //     Usage Maximum (Button 6) -> B, X, Y, L1, R1
    0x81, 0x02,       //     Input (Data,Var,Abs)  [6 bytes: 10..15]
    0x75, 0x01,       //     Report Size (1)
    0x95, 0x02,       //     Report Count (2)
    0x15, 0x00,       //     Logical Minimum (0)
    0x25, 0x01,       //     Logical Maximum (1)
    0x35, 0x00,       //     Physical Minimum (0)
    0x45, 0x01,       //     Physical Maximum (1)
    0x09, 0x09,       //     Usage (Button 9)  -> L3
    0x09, 0x0A,       //     Usage (Button 10) -> R3
    0x81, 0x02,       //     Input (Data,Var,Abs)  [2 bits: byte 16 bits 0..1]
    0x95, 0x01,       //     Report Count (1)
    0x05, 0x0C,       //     Usage Page (Consumer)
    0x0A, 0x23, 0x02, //     Usage (AC Home)       -> iOS 12 Pause/Menu [bit 2]
    0x81, 0x02,       //     Input (Data,Var,Abs)
    0x95, 0x01,       //     Report Count (1)
    0x0A, 0x09, 0x02, //     Usage (AC Properties) -> iOS 13+ Menu      [bit 3]
    0x81, 0x02,       //     Input (Data,Var,Abs)
    0x95, 0x01,       //     Report Count (1)
    0x0A, 0x04, 0x02, //     Usage (AC Exit)       -> iOS 13+ Home      [bit 4]
    0x81, 0x02,       //     Input (Data,Var,Abs)
    0x95, 0x02,       //     Report Count (2)
    0x81, 0x03,       //     Input (Const,Var,Abs) [padding]
    0x95, 0x04,       //     Report Count (4)
    0x05, 0x08,       //     Usage Page (LEDs)
    0x1A, 0x00, 0xFF, //     Usage Minimum (0xFF00)
    0x2A, 0x03, 0xFF, //     Usage Maximum (0xFF03)
    0x91, 0x01,       //     Output (Const,Arr,Abs)
    0x95, 0x04,       //     Report Count (4)
    0x91, 0x01,       //     Output (Const,Arr,Abs)
    0xC0,             //   End Collection
    0xC0              // End Collection
};

typedef struct __attribute__((packed)) {
    int8_t  lx;         // byte 0:  -127..+127 (left..right)
    int8_t  ly;         // byte 1:  -127..+127 (down..up)
    int8_t  rx;         // byte 2:  -127..+127 (left..right)
    int8_t  ry;         // byte 3:  -127..+127 (down..up)
    uint8_t l2;         // byte 4:  0..255
    uint8_t r2;         // byte 5:  0..255
    uint8_t dpad_up;    // byte 6:  0..255
    uint8_t dpad_right; // byte 7:  0..255
    uint8_t dpad_down;  // byte 8:  0..255
    uint8_t dpad_left;  // byte 9:  0..255
    uint8_t btn_a;      // byte 10: 0..255
    uint8_t btn_b;      // byte 11: 0..255
    uint8_t btn_x;      // byte 12: 0..255
    uint8_t btn_y;      // byte 13: 0..255
    uint8_t btn_l1;     // byte 14: 0..255
    uint8_t btn_r1;     // byte 15: 0..255
    uint8_t extra_bits; // byte 16: bit0=L3, bit1=R3, bit2=AC Home (Pause), bit3=Menu(13+), bit4=Home(13+)
    uint8_t reserved[2];// bytes 17..18: padding (19 bytes total)
} MFiGamepadReport;

#define MFI_EXTRA_L3      (1 << 0)
#define MFI_EXTRA_R3      (1 << 1)
#define MFI_EXTRA_PAUSE   (1 << 2)
#define MFI_EXTRA_MENU13  (1 << 3)
#define MFI_EXTRA_HOME13  (1 << 4)

#endif /* XBOXCONTROL_MFI_DESCRIPTOR_H */
