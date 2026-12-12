#import <UIKit/UIKit.h>
#import <CoreBluetooth/CoreBluetooth.h>
#import <GameController/GameController.h>

/* Private BluetoothManager.framework interface declarations (iOS 12) */
@interface BluetoothDevice : NSObject
- (NSString *)name;
- (NSString *)address;
- (BOOL)paired;
- (BOOL)connected;
- (unsigned int)majorClass;
- (unsigned int)minorClass;
- (unsigned int)vendorId;
- (unsigned int)productId;
- (void)connect;
- (void)disconnect;
- (void)unpair;
- (void)acceptSSP:(long long)arg1;
@end

@interface BluetoothManager : NSObject
+ (instancetype)sharedInstance;
- (BOOL)powered;
- (BOOL)enabled;
- (void)setPowered:(BOOL)powered;
- (void)setEnabled:(BOOL)enabled;
- (void)setBlacklistEnabled:(BOOL)enabled;
- (void)setDeviceScanningEnabled:(BOOL)enabled;
- (void)setDevicePairingEnabled:(BOOL)enabled;
- (void)scanForServices:(unsigned int)services;
- (void)scanForConnectableDevices:(unsigned int)services;
- (void)resetDeviceScanning;
- (void)_setScanState:(int)state;
- (NSArray<BluetoothDevice *> *)pairedDevices;
- (NSArray<BluetoothDevice *> *)connectedDevices;
@end

@interface MainViewController : UIViewController <UITableViewDataSource, UITableViewDelegate, CBCentralManagerDelegate>
@property (strong, nonatomic) UILabel *mfiStatusLabel;
@property (strong, nonatomic) UILabel *mfiInputLabel;
@property (strong, nonatomic) UIButton *scanButton;
@property (strong, nonatomic) UITableView *tableView;
@property (strong, nonatomic) NSMutableArray<BluetoothDevice *> *discoveredDevices;
@property (strong, nonatomic) NSMutableArray<BluetoothDevice *> *pairedDevices;
@property (strong, nonatomic) NSMutableArray<CBPeripheral *> *blePeripherals;
@property (strong, nonatomic) CBCentralManager *centralManager;
@property (assign, nonatomic) BOOL scanning;
@property (assign, nonatomic) NSInteger pauseTapCount;
@end

@implementation MainViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"XboxControl";
    self.view.backgroundColor = [UIColor colorWithWhite:0.96 alpha:1.0];

    self.discoveredDevices = [NSMutableArray array];
    self.pairedDevices = [NSMutableArray array];
    self.blePeripherals = [NSMutableArray array];

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithTitle:@"Logs"
                style:UIBarButtonItemStylePlain
               target:self
               action:@selector(showDaemonLogs)];

    [self setupUI];
    [self setupBluetoothManager];
    [self setupGameControllerObservers];

    self.centralManager = [[CBCentralManager alloc] initWithDelegate:self queue:dispatch_get_main_queue()];
    [self refreshDeviceLists];
    [self refreshGameControllerStatus];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)setupUI {
    CGFloat w = self.view.bounds.size.width;
    CGFloat topY = 72.0;

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(12, topY, w - 24, 126)];
    card.backgroundColor = [UIColor whiteColor];
    card.layer.cornerRadius = 10.0;
    card.layer.borderWidth = 1.0;
    card.layer.borderColor = [UIColor colorWithWhite:0.85 alpha:1.0].CGColor;
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.view addSubview:card];

    self.mfiStatusLabel = [[UILabel alloc] initWithFrame:CGRectMake(12, 8, card.bounds.size.width - 24, 24)];
    self.mfiStatusLabel.font = [UIFont boldSystemFontOfSize:14.0];
    self.mfiStatusLabel.text = @"MFi: Waiting for controller...";
    self.mfiStatusLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [card addSubview:self.mfiStatusLabel];

    self.mfiInputLabel = [[UILabel alloc] initWithFrame:CGRectMake(12, 34, card.bounds.size.width - 24, 84)];
    self.mfiInputLabel.font = [UIFont fontWithName:@"Menlo" size:11.0] ?: [UIFont systemFontOfSize:11.0];
    self.mfiInputLabel.numberOfLines = 4;
    self.mfiInputLabel.textColor = [UIColor darkGrayColor];
    self.mfiInputLabel.text = @"Connect your Xbox / Bluetooth controller below.\nLive sticks, triggers, and buttons will appear here.";
    self.mfiInputLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [card addSubview:self.mfiInputLabel];

    self.scanButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.scanButton.frame = CGRectMake(12, CGRectGetMaxY(card.frame) + 10, w - 24, 42);
    self.scanButton.backgroundColor = [UIColor colorWithRed:0.05 green:0.48 blue:0.95 alpha:1.0];
    [self.scanButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.scanButton.titleLabel.font = [UIFont boldSystemFontOfSize:15.0];
    self.scanButton.layer.cornerRadius = 8.0;
    self.scanButton.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.scanButton setTitle:@"Start Bluetooth Scan" forState:UIControlStateNormal];
    [self.scanButton addTarget:self action:@selector(toggleScan) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.scanButton];

    CGFloat tableY = CGRectGetMaxY(self.scanButton.frame) + 10;
    self.tableView = [[UITableView alloc] initWithFrame:CGRectMake(0, tableY, w, self.view.bounds.size.height - tableY)
                                                  style:UITableViewStyleGrouped];
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:self.tableView];
}

- (void)setupBluetoothManager {
    BluetoothManager *bt = [BluetoothManager sharedInstance];
    if ([bt respondsToSelector:@selector(setBlacklistEnabled:)]) {
        [bt setBlacklistEnabled:NO];
    }

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    NSArray *names = @[
        @"BluetoothAvailabilityChangedNotification",
        @"BluetoothPowerChangedNotification",
        @"BluetoothDeviceDiscoveredNotification",
        @"BluetoothDeviceRemovedNotification",
        @"BluetoothDeviceUpdatedNotification",
        @"BluetoothDeviceConnectSuccessNotification",
        @"BluetoothDeviceConnectFailedNotification",
        @"BluetoothDeviceDisconnectSuccessNotification",
        @"BluetoothDeviceDisconnectFailedNotification",
        @"BluetoothDiscoveryStateChangedNotification",
        @"BluetoothPairingPINRequestNotification",
        @"BluetoothPairingUserConfirmationNotification",
        @"BluetoothPairingUserNumericComparisionNotification"
    ];
    for (NSString *n in names) {
        [nc addObserver:self selector:@selector(handleBTNotification:) name:n object:nil];
    }
}

- (void)handleBTNotification:(NSNotification *)note {
    NSString *name = note.name;
    id obj = note.object;

    if ([name isEqualToString:@"BluetoothDeviceDiscoveredNotification"] && obj) {
        BluetoothDevice *dev = (BluetoothDevice *)obj;
        BOOL exists = NO;
        for (BluetoothDevice *existing in self.discoveredDevices) {
            if ([[existing address] isEqualToString:[dev address]]) {
                exists = YES;
                break;
            }
        }
        if (!exists) {
            [self.discoveredDevices addObject:dev];
        }
    } else if ([name isEqualToString:@"BluetoothDeviceRemovedNotification"] && obj) {
        BluetoothDevice *dev = (BluetoothDevice *)obj;
        NSMutableArray *toRemove = [NSMutableArray array];
        for (BluetoothDevice *existing in self.discoveredDevices) {
            if ([[existing address] isEqualToString:[dev address]]) {
                [toRemove addObject:existing];
            }
        }
        [self.discoveredDevices removeObjectsInArray:toRemove];
    } else if ([name containsString:@"BluetoothPairingUser"] && obj) {
        BluetoothDevice *dev = (BluetoothDevice *)obj;
        if ([dev respondsToSelector:@selector(acceptSSP:)]) {
            [dev acceptSSP:0];
        }
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        [self refreshDeviceLists];
    });
}

- (void)refreshDeviceLists {
    BluetoothManager *bt = [BluetoothManager sharedInstance];
    NSArray<BluetoothDevice *> *paired = [bt pairedDevices] ?: @[];
    self.pairedDevices = [paired mutableCopy];

    // Remove already-paired addresses from discovered list
    NSMutableSet *pairedAddrs = [NSMutableSet set];
    for (BluetoothDevice *d in self.pairedDevices) {
        if ([d address]) [pairedAddrs addObject:[d address]];
    }
    NSMutableArray *filtered = [NSMutableArray array];
    for (BluetoothDevice *d in self.discoveredDevices) {
        if ([d address] && ![pairedAddrs containsObject:[d address]]) {
            [filtered addObject:d];
        }
    }
    self.discoveredDevices = filtered;
    [self.tableView reloadData];
}

- (void)toggleScan {
    BluetoothManager *bt = [BluetoothManager sharedInstance];
    if (!self.scanning) {
        self.scanning = YES;
        [self.scanButton setTitle:@"Stop Bluetooth Scan" forState:UIControlStateNormal];
        self.scanButton.backgroundColor = [UIColor colorWithRed:0.85 green:0.22 blue:0.20 alpha:1.0];

        if ([bt respondsToSelector:@selector(setBlacklistEnabled:)]) {
            [bt setBlacklistEnabled:NO];
        }
        if (![bt powered]) {
            [bt setPowered:YES];
        }
        [bt setDeviceScanningEnabled:YES];
        if ([bt respondsToSelector:@selector(scanForServices:)]) {
            [bt scanForServices:0xFFFFFFFF];
        }
        if ([bt respondsToSelector:@selector(scanForConnectableDevices:)]) {
            [bt scanForConnectableDevices:0xFFFFFFFF];
        }
        if ([bt respondsToSelector:@selector(_setScanState:)]) {
            [bt _setScanState:1];
        }
        [bt setDevicePairingEnabled:YES];

        if (self.centralManager.state == CBManagerStatePoweredOn) {
            [self.centralManager scanForPeripheralsWithServices:nil options:@{
                CBCentralManagerScanOptionAllowDuplicatesKey: @NO
            }];
        }
    } else {
        self.scanning = NO;
        [self.scanButton setTitle:@"Start Bluetooth Scan" forState:UIControlStateNormal];
        self.scanButton.backgroundColor = [UIColor colorWithRed:0.05 green:0.48 blue:0.95 alpha:1.0];

        [bt setDeviceScanningEnabled:NO];
        if ([bt respondsToSelector:@selector(resetDeviceScanning)]) {
            [bt resetDeviceScanning];
        }
        [self.centralManager stopScan];
    }
    [self refreshDeviceLists];
}

#pragma mark - CBCentralManagerDelegate (BLE HID fallback)

- (void)centralManagerDidUpdateState:(CBCentralManager *)central {
    if (central.state == CBManagerStatePoweredOn && self.scanning) {
        [central scanForPeripheralsWithServices:nil options:nil];
    }
}

- (void)centralManager:(CBCentralManager *)central
 didDiscoverPeripheral:(CBPeripheral *)peripheral
     advertisementData:(NSDictionary<NSString *, id> *)advertisementData
                  RSSI:(NSNumber *)RSSI
{
    (void)central; (void)advertisementData; (void)RSSI;
    if (peripheral.name.length == 0) return;
    NSString *lower = [peripheral.name lowercaseString];
    if (!([lower containsString:@"xbox"] ||
          [lower containsString:@"controller"] ||
          [lower containsString:@"gamepad"] ||
          [lower containsString:@"machenike"] ||
          [lower containsString:@"pro"])) {
        return;
    }
    if (![self.blePeripherals containsObject:peripheral]) {
        [self.blePeripherals addObject:peripheral];
        [self.tableView reloadData];
    }
}

- (void)centralManager:(CBCentralManager *)central didConnectPeripheral:(CBPeripheral *)peripheral {
    (void)central; (void)peripheral;
    [self.tableView reloadData];
}

#pragma mark - Live GCController Tester

- (void)setupGameControllerObservers {
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self
           selector:@selector(refreshGameControllerStatus)
               name:GCControllerDidConnectNotification
             object:nil];
    [nc addObserver:self
           selector:@selector(refreshGameControllerStatus)
               name:GCControllerDidDisconnectNotification
             object:nil];
}

- (void)refreshGameControllerStatus {
    NSArray<GCController *> *controllers = [GCController controllers];
    if (controllers.count == 0) {
        self.mfiStatusLabel.text = @"MFi: No active virtual controller";
        self.mfiStatusLabel.textColor = [UIColor colorWithRed:0.75 green:0.20 blue:0.15 alpha:1.0];
        self.mfiInputLabel.text = @"Connect a controller below.\nIf already connected, tap 'Logs' in the top right.";
        return;
    }

    GCController *ctrl = controllers.firstObject;
    self.mfiStatusLabel.text = [NSString stringWithFormat:@"MFi ACTIVE: %@", ctrl.vendorName ?: @"Gamepad"];
    self.mfiStatusLabel.textColor = [UIColor colorWithRed:0.10 green:0.55 blue:0.18 alpha:1.0];

    __weak typeof(self) weakSelf = self;
    ctrl.controllerPausedHandler = ^(GCController *c) {
        dispatch_async(dispatch_get_main_queue(), ^{
            weakSelf.pauseTapCount++;
            [weakSelf updateInputPreview:c.extendedGamepad];
        });
    };

    if (ctrl.extendedGamepad) {
        ctrl.extendedGamepad.valueChangedHandler = ^(GCExtendedGamepad *gp, GCControllerElement *el) {
            (void)el;
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf updateInputPreview:gp];
            });
        };
        [self updateInputPreview:ctrl.extendedGamepad];
    }
}

- (void)updateInputPreview:(GCExtendedGamepad *)gp {
    if (!gp) return;
    NSMutableArray *pressed = [NSMutableArray array];
    if (gp.buttonA.isPressed) [pressed addObject:@"A"];
    if (gp.buttonB.isPressed) [pressed addObject:@"B"];
    if (gp.buttonX.isPressed) [pressed addObject:@"X"];
    if (gp.buttonY.isPressed) [pressed addObject:@"Y"];
    if (gp.leftShoulder.isPressed) [pressed addObject:@"L1"];
    if (gp.rightShoulder.isPressed) [pressed addObject:@"R1"];
    if (gp.dpad.up.isPressed) [pressed addObject:@"UP"];
    if (gp.dpad.down.isPressed) [pressed addObject:@"DN"];
    if (gp.dpad.left.isPressed) [pressed addObject:@"LF"];
    if (gp.dpad.right.isPressed) [pressed addObject:@"RT"];

    if ([gp respondsToSelector:@selector(leftThumbstickButton)]) {
        GCControllerButtonInput *l3 = [gp valueForKey:@"leftThumbstickButton"];
        if (l3.isPressed) [pressed addObject:@"L3"];
    }
    if ([gp respondsToSelector:@selector(rightThumbstickButton)]) {
        GCControllerButtonInput *r3 = [gp valueForKey:@"rightThumbstickButton"];
        if (r3.isPressed) [pressed addObject:@"R3"];
    }

    NSString *btnStr = pressed.count > 0 ? [pressed componentsJoinedByString:@" "] : @"(none)";
    self.mfiInputLabel.text = [NSString stringWithFormat:
        @"L:(%+.2f,%+.2f) R:(%+.2f,%+.2f)\n"
        @"LT:%.2f  RT:%.2f  Pause:%ld\n"
        @"Buttons: %@",
        gp.leftThumbstick.xAxis.value, gp.leftThumbstick.yAxis.value,
        gp.rightThumbstick.xAxis.value, gp.rightThumbstick.yAxis.value,
        gp.leftTrigger.value, gp.rightTrigger.value,
        (long)self.pauseTapCount,
        btnStr];
}

#pragma mark - Daemon Logs Viewer

- (void)showDaemonLogs {
    NSString *logText = [NSString stringWithContentsOfFile:@"/var/log/xboxcontrold.log"
                                                  encoding:NSUTF8StringEncoding
                                                     error:nil];
    if (logText.length == 0) {
        logText = [NSString stringWithContentsOfFile:@"/tmp/xboxcontrold.log"
                                            encoding:NSUTF8StringEncoding
                                               error:nil];
    }
    if (logText.length == 0) {
        logText = @"Log file is empty. Make sure /usr/bin/xboxcontrold is running (launchctl list | grep xboxcontrol).";
    }

    UIViewController *vc = [[UIViewController alloc] init];
    vc.title = @"xboxcontrold.log";
    vc.view.backgroundColor = [UIColor blackColor];

    UITextView *tv = [[UITextView alloc] initWithFrame:vc.view.bounds];
    tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    tv.editable = NO;
    tv.backgroundColor = [UIColor blackColor];
    tv.textColor = [UIColor greenColor];
    tv.font = [UIFont fontWithName:@"Menlo" size:10.5] ?: [UIFont systemFontOfSize:11.0];
    tv.text = logText;
    [vc.view addSubview:tv];

    vc.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
        initWithTitle:@"Close"
                style:UIBarButtonItemStyleDone
               target:self
               action:@selector(dismissPresented)];

    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)dismissPresented {
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - UITableViewDataSource / Delegate

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    (void)tableView;
    return 3;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    (void)tableView;
    if (section == 0) return @"Paired (Classic Bluetooth)";
    if (section == 1) return @"Discovered (Tap to Pair / Connect)";
    return @"Bluetooth Low Energy (BLE)";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView;
    if (section == 0) return (NSInteger)self.pairedDevices.count;
    if (section == 1) return (NSInteger)self.discoveredDevices.count;
    return (NSInteger)self.blePeripherals.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *cellId = @"BTCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cellId];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cellId];
    }

    if (indexPath.section == 0 || indexPath.section == 1) {
        BluetoothDevice *dev = (indexPath.section == 0)
            ? self.pairedDevices[(NSUInteger)indexPath.row]
            : self.discoveredDevices[(NSUInteger)indexPath.row];
        NSString *name = [dev name].length > 0 ? [dev name] : @"(Unnamed)";
        cell.textLabel.text = name;
        NSString *state = [dev connected] ? @"Connected" : ([dev paired] ? @"Paired" : @"Available");
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@  |  %@", state, [dev address] ?: @""];
        cell.accessoryType = [dev connected] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    } else {
        CBPeripheral *p = self.blePeripherals[(NSUInteger)indexPath.row];
        cell.textLabel.text = p.name ?: @"BLE Device";
        cell.detailTextLabel.text = (p.state == CBPeripheralStateConnected) ? @"BLE Connected" : @"BLE Available";
        cell.accessoryType = (p.state == CBPeripheralStateConnected) ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    if (indexPath.section == 0 || indexPath.section == 1) {
        BluetoothDevice *dev = (indexPath.section == 0)
            ? self.pairedDevices[(NSUInteger)indexPath.row]
            : self.discoveredDevices[(NSUInteger)indexPath.row];
        if ([dev connected]) {
            UIAlertController *ac = [UIAlertController alertControllerWithTitle:[dev name] ?: @"Device"
                                                                        message:[dev address]
                                                                 preferredStyle:UIAlertControllerStyleActionSheet];
            [ac addAction:[UIAlertAction actionWithTitle:@"Disconnect" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                (void)a;
                [dev disconnect];
                [self refreshDeviceLists];
            }]];
            [ac addAction:[UIAlertAction actionWithTitle:@"Forget (Unpair)" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
                (void)a;
                [dev unpair];
                [self refreshDeviceLists];
            }]];
            [ac addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
            [self presentViewController:ac animated:YES completion:nil];
        } else {
            [dev connect];
        }
    } else {
        CBPeripheral *p = self.blePeripherals[(NSUInteger)indexPath.row];
        [self.centralManager connectPeripheral:p options:nil];
    }
}

@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (strong, nonatomic) UIWindow *window;
@end

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    (void)application; (void)launchOptions;
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    MainViewController *root = [[MainViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:root];
    self.window.rootViewController = nav;
    [self.window makeKeyAndVisible];
    return YES;
}

@end
