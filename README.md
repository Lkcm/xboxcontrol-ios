# XboxControl (iOS 12)

An open-source, lightweight **virtual MFi Extended Gamepad bridge** and **Bluetooth pairing utility** for **jailbroken iOS 12** (`arm64`) devices.

Apple only added native Xbox / DualShock Bluetooth controller support in iOS 13, leaving iOS 12 devices (such as iPhone 5s, iPhone 6, iPad Air 1, and iPad mini 2/3) limited to official MFi controllers. **XboxControl** bridges standard Xbox Bluetooth controllers and third-party X-Input Bluetooth controllers (such as the **Machenike G5 Pro**) into a native virtual **MFi Extended Gamepad** recognized by `GameController.framework` in any MFi-compatible game or emulator — **with no MobileSubstrate hooks required**.

## Features

- **Native MFi Extended Gamepad Emulation:** Translates raw HID input reports into an authenticated virtual `IOHIDUserDevice` (`IAPHIDAccessoryCategory = 6`) with full analog sticks, analog triggers (`L2`/`R2`), D-Pad, face buttons (`A`/`B`/`X`/`Y`), bumpers (`L1`/`R1`), thumbstick clicks (`L3`/`R3` on iOS 12.1+), and `Pause/Menu` (`AC Home`).
- **Built-in Bluetooth Pairing App:** iOS 12's Settings app hides many non-MFi Bluetooth controllers behind an internal blacklist. The companion **XboxControl** app disables the `BluetoothManager` blacklist, scans Classic Bluetooth (`BR/EDR`) and `BLE`, pairs/connects your controller, and includes a **live `GCController` input tester** plus an in-app **daemon log viewer**.
- **Broad Controller Support:**
  - Xbox One S Bluetooth (`045E:02E0`, `045E:02FD`) & Xbox Series X|S (`045E:0B13`)
  - Third-party Xbox-mode Bluetooth controllers (verified with **Machenike G5 Pro**, including dual SDP PnP `1949:040A` / HID `045E:02E0` identities)
  - Generic HID Gamepad fallback via IOKit HID Usages (`IOHIDDeviceRegisterInputValueCallback`)
- **Zero Substrate Injection:** Runs as a standalone LaunchDaemon (`/usr/bin/xboxcontrold`), leaving SpringBoard and system processes untouched.

## Tested Compatibility

- **Device:** iPhone 5s (`arm64`) on **iOS 12.5.7** (jailbroken)
- **Controller:** Machenike G5 Pro (PC/iOS Bluetooth mode)
- **Target OS:** Jailbroken iOS 12.0 – 12.5.7 (`arm64`)

## Architecture

```
Physical Controller (Classic BT HID / BLE HOGP / USB HID)
        │
        ▼
iOS bluetoothd ──► IOKit (IOBluetoothHIDDriver / IOHIDUserDevice / IOUSBHostHIDDevice)
        │
        ▼
/usr/bin/xboxcontrold (LaunchDaemon)
  ├─ Reads raw HID reports via IOHIDDevice
  ├─ Translates Xbox (0x02E0 / 0x02FD / 0x0B13) or generic HID usages
  └─ Emits 146-byte MFi Extended Gamepad HID reports via IOHIDUserDeviceCreate
        │
        ▼
iOS 12 GameController.framework (GCController / GCExtendedGamepad)
        │
        ▼
Any iOS 12 MFi-compatible game or emulator
```

## Installation

1. **Remove conflicting controller daemons** (if you previously installed other controller bridge tweaks, uninstall them first so only one daemon claims the HID device).
2. Download the latest `.deb` from **Releases** (or build from source below) and transfer it to your iPhone.
3. Install using **Filza**, or via SSH:
   ```sh
   dpkg -i com.lkcm.xboxcontrol_1.0.0_iphoneos-arm.deb
   ```
   The `postinst` script automatically loads `/Library/LaunchDaemons/com.lkcm.xboxcontrol.plist` and runs `uicache` so **XboxControl** appears on your Home Screen.

## Usage

1. Put your Bluetooth controller into **pairing mode** (for the **Machenike G5 Pro**, switch to **PC/iOS mode** and hold the pairing button until the indicator flashes).
2. Open the **XboxControl** app on your iPhone.
3. Tap **Start Bluetooth Scan**.
4. Tap your controller (e.g., `Xbox Wireless Controller`) under **Discovered** (or **Paired** if already paired) to connect.
5. Once connected, the top status card turns green (**`MFi ACTIVE`**) and displays real-time analog stick, trigger, D-Pad, and button inputs.
6. Launch any iOS 12 game or emulator that supports MFi controllers and play!

## Building from Source

Requires [Theos](https://theos.dev/) with an iOS SDK (e.g., `iPhoneOS16.5.sdk` or `iPhoneOS14.5.sdk`) and `ldid`.

```sh
git clone https://github.com/Lkcm/xboxcontrol-ios.git
cd xboxcontrol-ios
make clean package FINALPACKAGE=1 DEBUG=0
```

> **Note for Linux builds:** Make sure host `CFLAGS`/`CXXFLAGS`/`LDFLAGS` are unset before building so Linux sanitizer/debug flags are not passed to the iOS cross-compiler:
> ```sh
> unset CFLAGS CXXFLAGS LDFLAGS OBJCFLAGS
> make clean package FINALPACKAGE=1 DEBUG=0
> ```

The resulting `.deb` package is generated in `packages/`.

## Project Layout

```
xboxcontrol-ios/
├── Makefile                    # Root Theos aggregate Makefile
├── control                     # Debian package metadata
├── daemon/
│   ├── Makefile
│   ├── entitlements.plist      # IOKit HID & Jetsam entitlements for xboxcontrold
│   ├── iokit_hid.h             # Minimal IOKit HID / IOHIDUserDevice declarations
│   ├── mfi_descriptor.h        # 146-byte MFi Extended Gamepad HID Report Descriptor
│   └── main.m                  # IOKit HID monitor & Xbox/Generic -> MFi translator
├── app/
│   ├── Makefile
│   ├── entitlements.plist      # BluetoothManager & CoreBluetooth pairing entitlements
│   ├── main.m
│   ├── AppDelegate.m           # Bluetooth scanner, live GCController tester, log viewer
│   └── Resources/
│       ├── Info.plist
│       └── AppIcon60x60@2x.png
└── layout/
    ├── DEBIAN/
    │   ├── postinst            # Loads LaunchDaemon & refreshes icon cache
    │   └── prerm               # Unloads LaunchDaemon on uninstall
    └── Library/LaunchDaemons/
        └── com.lkcm.xboxcontrol.plist
```

## Troubleshooting

- **Controller connects via Bluetooth, but the top card stays red (`MFi: No active virtual controller`):**
  - Tap **Logs** in the top-right corner of **XboxControl** (or read `/var/log/xboxcontrold.log` via SSH).
  - Verify the daemon is running:
    ```sh
    launchctl list | grep xboxcontrol
    ```
  - Make sure no other HID bridge daemon is running and holding an exclusive lock on the controller.
  - Check the `Seen HID service: ...` and `INPUT rid=...` lines in the log to inspect your controller's VID, PID, and report length.
- **Uninstalling:**
  ```sh
  dpkg -r com.lkcm.xboxcontrol
  ```

## License

This project is released under the [MIT License](LICENSE).
