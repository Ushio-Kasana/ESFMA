#import "ESFMAAppDelegate.h"
#import "ESFMACore.h"
#import "ESFMALocalization.h"

static NSString *ESFMABytes(unsigned long long bytes) {
    NSByteCountFormatter *f = [NSByteCountFormatter new];
    f.countStyle = NSByteCountFormatterCountStyleFile;
    f.allowedUnits = NSByteCountFormatterUseKB | NSByteCountFormatterUseMB | NSByteCountFormatterUseGB | NSByteCountFormatterUseTB;
    return bytes == 0 ? @"0 KB" : [f stringFromByteCount:(long long)bytes];
}

static BOOL ESFMAIsSymlinkPath(NSString *path);

#pragma mark - App list cell

@interface ESFMAAppCell : NSTableCellView
@property (nonatomic, strong) NSImageView *iconView;
@property (nonatomic, strong) NSTextField *nameLabel;
@property (nonatomic, strong) NSTextField *detailLabel;
@property (nonatomic, strong) NSTextField *sizeLabel;
@end

@implementation ESFMAAppCell

- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.iconView = [NSImageView new];
        self.iconView.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:self.iconView];

        self.nameLabel = [NSTextField labelWithString:@""];
        self.nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
        self.nameLabel.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
        self.nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self addSubview:self.nameLabel];

        self.detailLabel = [NSTextField labelWithString:@""];
        self.detailLabel.translatesAutoresizingMaskIntoConstraints = NO;
        self.detailLabel.font = [NSFont systemFontOfSize:11];
        self.detailLabel.textColor = NSColor.secondaryLabelColor;
        self.detailLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
        [self addSubview:self.detailLabel];

        self.sizeLabel = [NSTextField labelWithString:@""];
        self.sizeLabel.translatesAutoresizingMaskIntoConstraints = NO;
        self.sizeLabel.font = [NSFont systemFontOfSize:11];
        self.sizeLabel.textColor = NSColor.secondaryLabelColor;
        self.sizeLabel.alignment = NSTextAlignmentRight;
        [self.sizeLabel setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self.sizeLabel setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self addSubview:self.sizeLabel];

        [NSLayoutConstraint activateConstraints:@[
            [self.iconView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:12],
            [self.iconView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [self.iconView.widthAnchor constraintEqualToConstant:36],
            [self.iconView.heightAnchor constraintEqualToConstant:36],

            [self.nameLabel.leadingAnchor constraintEqualToAnchor:self.iconView.trailingAnchor constant:10],
            [self.nameLabel.topAnchor constraintEqualToAnchor:self.topAnchor constant:9],
            [self.nameLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.sizeLabel.leadingAnchor constant:-8],

            [self.detailLabel.leadingAnchor constraintEqualToAnchor:self.nameLabel.leadingAnchor],
            [self.detailLabel.topAnchor constraintEqualToAnchor:self.nameLabel.bottomAnchor constant:3],
            [self.detailLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.sizeLabel.leadingAnchor constant:-8],

            [self.sizeLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12],
            [self.sizeLabel.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        ]];
    }
    return self;
}
@end

#pragma mark - App delegate

@interface ESFMAAppDelegate () <NSTableViewDataSource, NSTableViewDelegate>
@property (nonatomic, strong) ESFMAManager *manager;
@property (nonatomic, strong) NSWindow *window;

@property (nonatomic, strong) NSTableView *appTable;
@property (nonatomic, strong) NSTableView *dataTable;
@property (nonatomic, strong) NSScrollView *dataScroll;
@property (nonatomic, strong) NSPopUpButton *volumePopup;
@property (nonatomic, strong) NSButton *refreshButton;
@property (nonatomic, strong) NSButton *helpButton;
@property (nonatomic, strong) NSWindow *guideSheet;
@property (nonatomic, strong) NSButton *transferButton;
@property (nonatomic, strong) NSButton *restoreButton;
@property (nonatomic, strong) NSButton *moveAppButton;
@property (nonatomic, strong) NSButton *mountButton;
@property (nonatomic, strong) NSPopUpButton *moreButton;
@property (nonatomic, strong) NSMenuItem *resignMenuItem;
@property (nonatomic, strong) NSMenuItem *moveAppMenuItem;
@property (nonatomic, strong) NSButton *useUSBFilesButton;
@property (nonatomic, strong) NSButton *deleteButton;
@property (nonatomic, strong) NSButton *watchCheckbox;
@property (nonatomic, strong) NSTextField *statusLabel;
@property (nonatomic, strong) NSTextField *nameLabel;
@property (nonatomic, strong) NSTextField *subLabel;
@property (nonatomic, strong) NSTextField *hintLabel;
@property (nonatomic, strong) NSTextField *dataHeader;
@property (nonatomic, strong) NSTextField *destLabel;
@property (nonatomic, strong) NSTextField *emptyDataLabel;
@property (nonatomic, strong) NSImageView *iconView;

@property (nonatomic, copy) NSArray<ESFMAAppInfo *> *apps;
@property (nonatomic, copy) NSArray<ESFMADataItem *> *dataItems;
@property (nonatomic, strong) ESFMAAppInfo *selectedApp;
@property (nonatomic, copy) NSString *selectedPath;
@property (nonatomic, copy) NSString *statusMessage;
@property (nonatomic, strong) NSMutableArray<ESFMAAppInfo *> *queuedNewApps;
@property (nonatomic) BOOL promptVisible;
@property (nonatomic) BOOL busy;

// Rows selected in the app data list (the folders Transfer / Mount uses).
@property (nonatomic, copy) NSArray<NSString *> *selectedDataPaths;
@property (nonatomic, copy) NSString *selectedDataAppPath;
@end

@implementation ESFMAAppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    self.manager = [ESFMAManager sharedManager];
    self.apps = @[];
    self.dataItems = @[];
    self.queuedNewApps = [NSMutableArray array];
    self.selectedDataPaths = @[];

    [self buildMenu];
    [self buildWindow];

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(appsDidChange:) name:ESFMAManagerAppsDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(managerDidChange:) name:ESFMAManagerDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(newAppsDetected:) name:ESFMAManagerNewAppsNotification object:nil];

    [self.manager start];
    [self refreshVolumePopup];
    [self updateDetail];
    [self updateStatus];

    [NSApp activateIgnoringOtherApps:YES];
    [self.window makeKeyAndOrderFront:nil];

    // Show the short guide the first time ESFMA opens. "How it works" opens it again later.
    if (![NSUserDefaults.standardUserDefaults boolForKey:@"ESFMAIntroShown"]) {
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"ESFMAIntroShown"];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self showHowItWorks:nil];
        });
    }
}

- (NSTextField *)guideHeader:(NSString *)text {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    label.textColor = NSColor.labelColor;
    return label;
}

- (NSTextField *)guideBody:(NSString *)text color:(NSColor *)color {
    NSTextField *label = [NSTextField wrappingLabelWithString:text];
    label.font = [NSFont systemFontOfSize:12];
    label.textColor = color;
    label.selectable = NO;
    return label;
}

// One line with a fixed-width bold name on the left and a wrapping text on the right.
- (NSStackView *)guideRowWithName:(NSString *)name info:(NSString *)info {
    NSTextField *nameLabel = [NSTextField labelWithString:name];
    nameLabel.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    nameLabel.textColor = NSColor.labelColor;
    nameLabel.alignment = NSTextAlignmentRight;
    nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [nameLabel.widthAnchor constraintEqualToConstant:205].active = YES;
    NSTextField *infoLabel = [self guideBody:info color:NSColor.secondaryLabelColor];
    NSStackView *row = [NSStackView stackViewWithViews:@[nameLabel, infoLabel]];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeFirstBaseline;
    row.spacing = 12;
    return row;
}

- (void)languageSelected:(NSMenuItem *)sender {
    NSString *code = sender.representedObject;
    if (![code isKindOfClass:[NSString class]]) return;
    if ([code isEqualToString:ESFMACurrentLanguage()]) return;
    [NSUserDefaults.standardUserDefaults setObject:code forKey:@"ESFMALanguage"];
    NSAlert *alert = [NSAlert new];
    alert.alertStyle = NSAlertStyleInformational;
    alert.messageText = @"Language changed";
    alert.informativeText = @"Quit and reopen ESFMA to use the new language.";
    [alert addButtonWithTitle:@"Quit and Reopen"];
    [alert addButtonWithTitle:@"Later"];
    __weak typeof(self) weakSelf = self;
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        if (response != NSAlertFirstButtonReturn) return;
        ESFMAAppDelegate *strongSelf = weakSelf;
        if (!strongSelf) return;
        NSString *bundlePath = NSBundle.mainBundle.bundlePath;
        dispatch_async(dispatch_get_main_queue(), ^{
            NSTask *task = [NSTask new];
            task.launchPath = @"/usr/bin/open";
            task.arguments = @[@"-n", bundlePath];
            @try { [task launch]; } @catch (NSException *e) {}
            [NSApp terminate:nil];
        });
    }];
}

- (void)guideDonePressed:(id)sender {
    NSWindow *sheet = self.guideSheet;
    if (!sheet) return;
    [self.window endSheet:sheet];
    self.guideSheet = nil;
}

- (void)showHowItWorks:(id)sender {
    if (self.window.attachedSheet) return;

    NSWindow *sheet = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 680, 380) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    sheet.title = ESFMATr(@"How ESFMA works");
    NSView *content = sheet.contentView;

    NSTextField *title = [NSTextField labelWithString:ESFMATr(@"How ESFMA works")];
    title.font = [NSFont systemFontOfSize:19 weight:NSFontWeightSemibold];
    NSTextField *sub = [self guideBody:ESFMATr(@"Move an app's data to a USB drive, and the app keeps using it.") color:NSColor.secondaryLabelColor];

    NSMutableArray<NSView *> *views = [NSMutableArray array];
    [views addObjectsFromArray:@[title, sub]];

    NSView *stepsHeader = [self guideHeader:ESFMATr(@"Move data in 4 steps")];
    [views addObject:stepsHeader];
    NSArray<NSString *> *steps = @[
        ESFMATr(@"1.  Plug in the USB drive and quit the app you want to move."),
        ESFMATr(@"2.  Pick the app in the list on the left."),
        ESFMATr(@"3.  Select the folders you want to move in the folder list. If you select none, ESFMA uses all local folders."),
        ESFMATr(@"4.  Press the button marked (Recommended)."),
    ];
    NSMutableArray<NSView *> *stepViews = [NSMutableArray array];
    for (NSString *step in steps) {
        NSTextField *l = [self guideBody:step color:NSColor.labelColor];
        [views addObject:l];
        [stepViews addObject:l];
    }

    NSView *whichHeader = [self guideHeader:ESFMATr(@"Which button should I use?")];
    [views addObject:whichHeader];
    NSStackView *transferRow = [self guideRowWithName:ESFMATr(@"Transfer to USB") info:ESFMATr(@"Links the folders to the drive. Best for normal Mac apps. Works on any drive format.")];
    NSStackView *mountRow = [self guideRowWithName:ESFMATr(@"Mount on USB") info:ESFMATr(@"Makes one new APFS volume on the drive for each selected folder and mounts it at the same folder path. Best for sandboxed apps: App Store apps and PlayCover games. Needs an APFS drive.")];
    [views addObjectsFromArray:@[transferRow, mountRow]];

    NSView *otherHeader = [self guideHeader:ESFMATr(@"Other buttons")];
    [views addObject:otherHeader];
    NSStackView *restoreRow = [self guideRowWithName:ESFMATr(@"Bring back to Mac") info:ESFMATr(@"Copies the data back to this Mac and removes the USB copy.")];
    NSStackView *moveRow = [self guideRowWithName:ESFMATr(@"Move app to USB") info:ESFMATr(@"Moves the app itself to the drive and keeps a link in Applications.")];
    NSStackView *resignRow = [self guideRowWithName:ESFMATr(@"Re-sign App") info:ESFMATr(@"Removes the App Store sandbox from an app. Some apps then stop opening.")];
    NSStackView *refreshRow = [self guideRowWithName:ESFMATr(@"Refresh") info:ESFMATr(@"Looks again for apps and USB drives.")];
    [views addObjectsFromArray:@[restoreRow, moveRow, resignRow, refreshRow]];

    NSTextField *footer = [self guideBody:ESFMATr(@"Keep the drive plugged in while the app uses it. Eject the drive before you unplug it, or data can be damaged.") color:NSColor.secondaryLabelColor];
    [views addObject:footer];

    NSStackView *stack = [NSStackView stackViewWithViews:views];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 6;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:stack];

    [stack setCustomSpacing:14 afterView:sub];
    [stack setCustomSpacing:8 afterView:stepsHeader];
    for (NSUInteger i = 0; i < stepViews.count; i++) {
        if (i + 1 < stepViews.count) [stack setCustomSpacing:6 afterView:stepViews[i]];
    }
    [stack setCustomSpacing:16 afterView:stepViews.lastObject];
    [stack setCustomSpacing:8 afterView:whichHeader];
    [stack setCustomSpacing:8 afterView:transferRow];
    [stack setCustomSpacing:16 afterView:mountRow];
    [stack setCustomSpacing:8 afterView:otherHeader];
    [stack setCustomSpacing:14 afterView:resignRow];

    NSButton *done = [NSButton buttonWithTitle:ESFMATr(@"Got it") target:self action:@selector(guideDonePressed:)];
    done.translatesAutoresizingMaskIntoConstraints = NO;
    done.keyEquivalent = @"\r";
    [content addSubview:done];

    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:28],
        [stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-28],
        [stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:24],
        [done.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-28],
        [done.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-18],
        [stack.bottomAnchor constraintLessThanOrEqualToAnchor:done.topAnchor constant:-12],
    ]];

    self.guideSheet = sheet;
    [self.window beginSheet:sheet completionHandler:nil];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    return YES;
}

#pragma mark Menu

- (void)buildMenu {
    NSMenu *mainMenu = [NSMenu new];
    NSMenuItem *appItem = [NSMenuItem new];
    [mainMenu addItem:appItem];
    NSMenu *appMenu = [NSMenu new];
    [appMenu addItemWithTitle:@"About ESFMA" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [appMenu addItem:[NSMenuItem separatorItem]];
    [appMenu addItemWithTitle:@"Hide ESFMA" action:@selector(hide:) keyEquivalent:@"h"];
    [appMenu addItemWithTitle:@"Quit ESFMA" action:@selector(terminate:) keyEquivalent:@"q"];
    [appMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *langItem = [[NSMenuItem alloc] initWithTitle:@"Language" action:nil keyEquivalent:@""];
    NSMenu *langMenu = [NSMenu new];
    NSString *currentLang = ESFMACurrentLanguage();
    for (NSArray<NSString *> *lang in ESFMASupportedLanguages()) {
        NSMenuItem *it = [[NSMenuItem alloc] initWithTitle:lang[1] action:@selector(languageSelected:) keyEquivalent:@""];
        it.target = self;
        it.representedObject = lang[0];
        it.state = [lang[0] isEqualToString:currentLang] ? NSControlStateValueOn : NSControlStateValueOff;
        [langMenu addItem:it];
    }
    langItem.submenu = langMenu;
    [appMenu addItem:langItem];
    appItem.submenu = appMenu;

    NSMenuItem *windowItem = [NSMenuItem new];
    [mainMenu addItem:windowItem];
    NSMenu *windowMenu = [NSMenu new];
    [windowMenu addItemWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    [windowMenu addItemWithTitle:@"Close" action:@selector(performClose:) keyEquivalent:@"w"];
    windowItem.submenu = windowMenu;

    NSMenuItem *helpItem = [NSMenuItem new];
    [mainMenu addItem:helpItem];
    NSMenu *helpMenu = [NSMenu new];
    NSMenuItem *how = [helpMenu addItemWithTitle:ESFMATr(@"How it works") action:@selector(showHowItWorks:) keyEquivalent:@"?"];
    how.target = self;
    helpItem.submenu = helpMenu;

    NSApp.mainMenu = mainMenu;
    NSApp.helpMenu = helpMenu;
    NSApp.windowsMenu = windowMenu;
}

#pragma mark Window

- (void)buildWindow {
    NSRect frame = NSMakeRect(0, 0, 1020, 640);
    NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable;
    self.window = [[NSWindow alloc] initWithContentRect:frame styleMask:style backing:NSBackingStoreBuffered defer:NO];
    self.window.title = @"ESFMA - External Storage for Mac Applications";
    self.window.minSize = NSMakeSize(880, 520);
    [self.window center];

    NSView *content = self.window.contentView;

    // Header
    NSTextField *title = [NSTextField labelWithString:ESFMATr(@"Apps")];
    title.font = [NSFont systemFontOfSize:20 weight:NSFontWeightSemibold];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:title];

    self.watchCheckbox = [NSButton checkboxWithTitle:ESFMATr(@"Ask me about new apps") target:self action:@selector(watchChanged:)];
    self.watchCheckbox.translatesAutoresizingMaskIntoConstraints = NO;
    self.watchCheckbox.state = NSControlStateValueOn;
    self.watchCheckbox.toolTip = @"Show a prompt when a new app appears in Applications.";
    [content addSubview:self.watchCheckbox];

    self.refreshButton = [NSButton buttonWithTitle:ESFMATr(@"Refresh") target:self action:@selector(refreshPressed:)];
    self.refreshButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.refreshButton.keyEquivalent = @"r";
    self.refreshButton.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    [content addSubview:self.refreshButton];

    self.helpButton = [NSButton buttonWithTitle:ESFMATr(@"How it works") target:self action:@selector(showHowItWorks:)];
    self.helpButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.helpButton.toolTip = @"Open the guide: steps and what each button does.";
    [content addSubview:self.helpButton];

    NSBox *headerLine = [NSBox new];
    headerLine.boxType = NSBoxSeparator;
    headerLine.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:headerLine];

    NSBox *statusLine = [NSBox new];
    statusLine.boxType = NSBoxSeparator;
    statusLine.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:statusLine];

    self.statusLabel = [NSTextField labelWithString:@""];
    self.statusLabel.font = [NSFont systemFontOfSize:11];
    self.statusLabel.textColor = NSColor.secondaryLabelColor;
    self.statusLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    self.statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:self.statusLabel];

    [NSLayoutConstraint activateConstraints:@[
        [title.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
        [title.topAnchor constraintEqualToAnchor:content.topAnchor constant:12],

        [self.refreshButton.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-20],
        [self.refreshButton.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
        [self.watchCheckbox.trailingAnchor constraintEqualToAnchor:self.refreshButton.leadingAnchor constant:-16],
        [self.watchCheckbox.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
        [self.helpButton.trailingAnchor constraintEqualToAnchor:self.watchCheckbox.leadingAnchor constant:-16],
        [self.helpButton.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],

        [headerLine.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [headerLine.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [headerLine.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:12],

        [statusLine.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [statusLine.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [statusLine.bottomAnchor constraintEqualToAnchor:self.statusLabel.topAnchor constant:-6],

        [self.statusLabel.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
        [self.statusLabel.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-20],
        [self.statusLabel.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-7],
    ]];

    // Split view
    NSSplitView *split = [[NSSplitView alloc] initWithFrame:NSZeroRect];
    split.vertical = YES;
    split.dividerStyle = NSSplitViewDividerStyleThin;
    split.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:split];
    [NSLayoutConstraint activateConstraints:@[
        [split.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [split.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [split.topAnchor constraintEqualToAnchor:headerLine.bottomAnchor],
        [split.bottomAnchor constraintEqualToAnchor:statusLine.topAnchor],
    ]];

    NSView *leftPane = [self buildLeftPane];
    NSView *rightPane = [self buildRightPane];
    [split addArrangedSubview:leftPane];
    [split addArrangedSubview:rightPane];
    [leftPane.widthAnchor constraintEqualToConstant:370].priority = NSLayoutPriorityDefaultLow;
    [leftPane.widthAnchor constraintGreaterThanOrEqualToConstant:280].active = YES;
    [rightPane.widthAnchor constraintGreaterThanOrEqualToConstant:460].active = YES;

    dispatch_async(dispatch_get_main_queue(), ^{
        [split setPosition:370 ofDividerAtIndex:0];
    });
}

- (NSView *)buildLeftPane {
    NSView *pane = [NSView new];

    self.appTable = [NSTableView new];
    self.appTable.usesAlternatingRowBackgroundColors = NO;
    self.appTable.rowHeight = 56;
    self.appTable.intercellSpacing = NSMakeSize(0, 0);
    self.appTable.selectionHighlightStyle = NSTableViewSelectionHighlightStyleRegular;
    self.appTable.allowsEmptySelection = YES;
    self.appTable.allowsMultipleSelection = NO;
    self.appTable.dataSource = self;
    self.appTable.delegate = self;
    NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:@"app"];
    col.resizingMask = NSTableColumnAutoresizingMask;
    [self.appTable addTableColumn:col];
    self.appTable.headerView = nil;
    self.appTable.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle;

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.documentView = self.appTable;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSNoBorder;
    scroll.drawsBackground = YES;
    scroll.backgroundColor = NSColor.controlBackgroundColor;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [pane addSubview:scroll];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:pane.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:pane.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:pane.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:pane.bottomAnchor],
    ]];
    return pane;
}

- (NSView *)buildRightPane {
    NSView *pane = [NSView new];

    self.iconView = [[NSImageView alloc] initWithFrame:NSZeroRect];
    self.iconView.translatesAutoresizingMaskIntoConstraints = NO;
    [pane addSubview:self.iconView];

    self.nameLabel = [NSTextField labelWithString:@""];
    self.nameLabel.font = [NSFont systemFontOfSize:18 weight:NSFontWeightSemibold];
    self.nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    self.nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [pane addSubview:self.nameLabel];

    self.subLabel = [NSTextField labelWithString:@""];
    self.subLabel.font = [NSFont systemFontOfSize:11];
    self.subLabel.textColor = NSColor.secondaryLabelColor;
    self.subLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    self.subLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [pane addSubview:self.subLabel];

    self.dataHeader = [NSTextField labelWithString:ESFMATr(@"App data and folders (select the folders to move)")];
    self.dataHeader.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    self.dataHeader.translatesAutoresizingMaskIntoConstraints = NO;
    [pane addSubview:self.dataHeader];

    self.dataTable = [NSTableView new];
    self.dataTable.rowHeight = 26;
    self.dataTable.intercellSpacing = NSMakeSize(0, 0);
    self.dataTable.usesAlternatingRowBackgroundColors = NO;
    self.dataTable.allowsEmptySelection = YES;
    self.dataTable.allowsMultipleSelection = YES;
    self.dataTable.selectionHighlightStyle = NSTableViewSelectionHighlightStyleRegular;
    self.dataTable.dataSource = self;
    self.dataTable.delegate = self;

    NSTableColumn *pathCol = [[NSTableColumn alloc] initWithIdentifier:@"path"];
    pathCol.title = ESFMATr(@"Location");
    pathCol.width = 300;
    pathCol.minWidth = 160;
    pathCol.resizingMask = NSTableColumnAutoresizingMask;
    [self.dataTable addTableColumn:pathCol];

    NSTableColumn *sizeCol = [[NSTableColumn alloc] initWithIdentifier:@"size"];
    sizeCol.title = ESFMATr(@"Size");
    sizeCol.width = 80;
    sizeCol.minWidth = 70;
    sizeCol.resizingMask = NSTableColumnUserResizingMask;
    [self.dataTable addTableColumn:sizeCol];

    NSTableColumn *statusCol = [[NSTableColumn alloc] initWithIdentifier:@"status"];
    statusCol.title = ESFMATr(@"Status");
    statusCol.width = 170;
    statusCol.minWidth = 130;
    statusCol.resizingMask = NSTableColumnUserResizingMask;
    [self.dataTable addTableColumn:statusCol];

    self.dataScroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    self.dataScroll.documentView = self.dataTable;
    self.dataScroll.hasVerticalScroller = YES;
    self.dataScroll.autohidesScrollers = YES;
    self.dataScroll.borderType = NSBezelBorder;
    self.dataScroll.translatesAutoresizingMaskIntoConstraints = NO;
    [pane addSubview:self.dataScroll];

    self.emptyDataLabel = [NSTextField labelWithString:ESFMATr(@"Select an app to see where it keeps its data.")];
    self.emptyDataLabel.font = [NSFont systemFontOfSize:12];
    self.emptyDataLabel.textColor = NSColor.secondaryLabelColor;
    self.emptyDataLabel.alignment = NSTextAlignmentCenter;
    self.emptyDataLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [pane addSubview:self.emptyDataLabel];

    self.destLabel = [NSTextField labelWithString:ESFMATr(@"USB drive:")];
    self.destLabel.font = [NSFont systemFontOfSize:12];
    self.destLabel.textColor = NSColor.secondaryLabelColor;
    self.destLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [pane addSubview:self.destLabel];

    self.volumePopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    self.volumePopup.translatesAutoresizingMaskIntoConstraints = NO;
    self.volumePopup.target = self;
    self.volumePopup.action = @selector(volumeChanged:);
    [pane addSubview:self.volumePopup];

    self.transferButton = [NSButton buttonWithTitle:ESFMATr(@"Transfer to USB") target:self action:@selector(transferPressed:)];
    self.transferButton.translatesAutoresizingMaskIntoConstraints = NO;
    [pane addSubview:self.transferButton];

    self.restoreButton = [NSButton buttonWithTitle:ESFMATr(@"Bring back to Mac") target:self action:@selector(restorePressed:)];
    self.restoreButton.translatesAutoresizingMaskIntoConstraints = NO;
    [pane addSubview:self.restoreButton];

    self.mountButton = [NSButton buttonWithTitle:ESFMATr(@"Mount on USB") target:self action:@selector(mountPressed:)];
    self.mountButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.mountButton.toolTip = @"For sandboxed apps (App Store or PlayCover). Puts each data folder on its own APFS volume on the USB drive, mounted at the same folder path.";

    self.useUSBFilesButton = [NSButton buttonWithTitle:ESFMATr(@"Use USB files") target:self action:@selector(useUSBFilesPressed:)];
    self.useUSBFilesButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.useUSBFilesButton.toolTip = @"Ignore the new local folders and mount the existing USB volumes at their original paths again. New local folders are kept as <name>.esfma-local.";
    self.useUSBFilesButton.hidden = YES;

    self.deleteButton = [NSButton buttonWithTitle:ESFMATr(@"Delete Mac Files") target:self action:@selector(deleteLocalFilesPressed:)];
    self.deleteButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.deleteButton.toolTip = @"Delete the selected local folders on this Mac, or all local folders of the app when none is selected. This cannot be undone.";
    self.deleteButton.hidden = YES;

    self.moreButton = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
    self.moreButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.moreButton addItemWithTitle:ESFMATr(@"More…")];
    self.resignMenuItem = [[NSMenuItem alloc] initWithTitle:ESFMATr(@"Re-sign App") action:@selector(resignPressed:) keyEquivalent:@""];
    self.resignMenuItem.target = self;
    [self.moreButton.menu addItem:self.resignMenuItem];
    self.moveAppMenuItem = [[NSMenuItem alloc] initWithTitle:ESFMATr(@"Move app to USB") action:@selector(moveAppPressed:) keyEquivalent:@""];
    self.moveAppMenuItem.target = self;
    [self.moreButton.menu addItem:self.moveAppMenuItem];

    NSStackView *actionStack = [NSStackView stackViewWithViews:@[self.useUSBFilesButton, self.deleteButton, self.moreButton, self.mountButton]];
    actionStack.translatesAutoresizingMaskIntoConstraints = NO;
    actionStack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    actionStack.spacing = 8;
    actionStack.detachesHiddenViews = YES;
    [pane addSubview:actionStack];

    self.hintLabel = [NSTextField wrappingLabelWithString:@"Quit the app before you transfer. A USB drive must be plugged in. The app stays on this Mac and links to its data on the drive."];
    self.hintLabel.font = [NSFont systemFontOfSize:11];
    self.hintLabel.textColor = NSColor.secondaryLabelColor;
    self.hintLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [pane addSubview:self.hintLabel];

    [NSLayoutConstraint activateConstraints:@[
        [self.iconView.leadingAnchor constraintEqualToAnchor:pane.leadingAnchor constant:20],
        [self.iconView.topAnchor constraintEqualToAnchor:pane.topAnchor constant:18],
        [self.iconView.widthAnchor constraintEqualToConstant:56],
        [self.iconView.heightAnchor constraintEqualToConstant:56],

        [self.nameLabel.leadingAnchor constraintEqualToAnchor:self.iconView.trailingAnchor constant:14],
        [self.nameLabel.topAnchor constraintEqualToAnchor:pane.topAnchor constant:20],
        [self.nameLabel.trailingAnchor constraintLessThanOrEqualToAnchor:pane.trailingAnchor constant:-20],

        [self.subLabel.leadingAnchor constraintEqualToAnchor:self.nameLabel.leadingAnchor],
        [self.subLabel.topAnchor constraintEqualToAnchor:self.nameLabel.bottomAnchor constant:5],
        [self.subLabel.trailingAnchor constraintLessThanOrEqualToAnchor:pane.trailingAnchor constant:-20],

        [self.dataHeader.leadingAnchor constraintEqualToAnchor:pane.leadingAnchor constant:20],
        [self.dataHeader.trailingAnchor constraintEqualToAnchor:pane.trailingAnchor constant:-20],
        [self.dataHeader.topAnchor constraintEqualToAnchor:self.iconView.bottomAnchor constant:20],

        [self.dataScroll.leadingAnchor constraintEqualToAnchor:pane.leadingAnchor constant:20],
        [self.dataScroll.trailingAnchor constraintEqualToAnchor:pane.trailingAnchor constant:-20],
        [self.dataScroll.topAnchor constraintEqualToAnchor:self.dataHeader.bottomAnchor constant:8],

        [self.emptyDataLabel.centerXAnchor constraintEqualToAnchor:self.dataScroll.centerXAnchor],
        [self.emptyDataLabel.centerYAnchor constraintEqualToAnchor:self.dataScroll.centerYAnchor],
        [self.emptyDataLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.dataScroll.leadingAnchor constant:12],
        [self.emptyDataLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.dataScroll.trailingAnchor constant:-12],

        [self.hintLabel.leadingAnchor constraintEqualToAnchor:pane.leadingAnchor constant:20],
        [self.hintLabel.trailingAnchor constraintEqualToAnchor:pane.trailingAnchor constant:-20],
        [self.hintLabel.bottomAnchor constraintEqualToAnchor:pane.bottomAnchor constant:-12],

        [self.transferButton.trailingAnchor constraintEqualToAnchor:pane.trailingAnchor constant:-20],
        [self.transferButton.bottomAnchor constraintEqualToAnchor:self.hintLabel.topAnchor constant:-12],
        [self.restoreButton.trailingAnchor constraintEqualToAnchor:self.transferButton.leadingAnchor constant:-8],
        [self.restoreButton.centerYAnchor constraintEqualToAnchor:self.transferButton.centerYAnchor],

        [actionStack.trailingAnchor constraintEqualToAnchor:pane.trailingAnchor constant:-20],
        [actionStack.bottomAnchor constraintEqualToAnchor:self.transferButton.topAnchor constant:-10],

        [self.destLabel.leadingAnchor constraintEqualToAnchor:pane.leadingAnchor constant:20],
        [self.destLabel.centerYAnchor constraintEqualToAnchor:self.transferButton.centerYAnchor],
        [self.volumePopup.leadingAnchor constraintEqualToAnchor:self.destLabel.trailingAnchor constant:8],
        [self.volumePopup.centerYAnchor constraintEqualToAnchor:self.transferButton.centerYAnchor],
        [self.volumePopup.widthAnchor constraintEqualToConstant:220],
        [self.volumePopup.trailingAnchor constraintLessThanOrEqualToAnchor:self.restoreButton.leadingAnchor constant:-12],

        [self.dataScroll.bottomAnchor constraintEqualToAnchor:actionStack.topAnchor constant:-14],
    ]];
    return pane;
}

#pragma mark Data source

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return tableView == self.appTable ? (NSInteger)self.apps.count : (NSInteger)self.dataItems.count;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    if (tableView == self.appTable) {
        if (row < 0 || row >= (NSInteger)self.apps.count) return nil;
        ESFMAAppCell *cell = [tableView makeViewWithIdentifier:@"AppCell" owner:self];
        if (!cell) {
            cell = [[ESFMAAppCell alloc] initWithFrame:NSMakeRect(0, 0, 370, 56)];
            cell.identifier = @"AppCell";
        }
        ESFMAAppInfo *app = self.apps[row];
        NSImage *icon = [[NSWorkspace sharedWorkspace] iconForFile:app.path];
        icon.size = NSMakeSize(36, 36);
        cell.iconView.image = icon;
        cell.nameLabel.stringValue = app.name;
        NSString *location = app.movedToUSB ? [NSString stringWithFormat:ESFMATr(@"%@ (app on USB)"), app.location] : app.location;
        cell.detailLabel.stringValue = [NSString stringWithFormat:@"%@  -  %@", location, app.path.stringByDeletingLastPathComponent];
        cell.sizeLabel.stringValue = app.size ? ESFMABytes(app.size) : @"...";
        return cell;
    }

    if (row < 0 || row >= (NSInteger)self.dataItems.count) return nil;
    ESFMADataItem *item = self.dataItems[row];
    NSString *ident = [@"DataCell_" stringByAppendingString:tableColumn.identifier];
    NSTableCellView *cell = [tableView makeViewWithIdentifier:ident owner:self];
    NSTextField *field = nil;
    if (!cell) {
        cell = [NSTableCellView new];
        cell.identifier = ident;
        field = [NSTextField labelWithString:@""];
        field.translatesAutoresizingMaskIntoConstraints = NO;
        field.lineBreakMode = NSLineBreakByTruncatingMiddle;
        field.font = [NSFont systemFontOfSize:11];
        [cell addSubview:field];
        cell.textField = field;
        [NSLayoutConstraint activateConstraints:@[
            [field.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:6],
            [field.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-6],
            [field.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        ]];
    }
    field = cell.textField;
    if ([tableColumn.identifier isEqualToString:@"path"]) {
        field.alignment = NSTextAlignmentLeft;
        field.stringValue = item.displayPath;
        field.textColor = NSColor.labelColor;
        field.toolTip = item.path;
    } else if ([tableColumn.identifier isEqualToString:@"size"]) {
        field.alignment = NSTextAlignmentRight;
        field.stringValue = ESFMABytes(item.size);
        field.textColor = NSColor.secondaryLabelColor;
        field.toolTip = nil;
    } else {
        field.alignment = NSTextAlignmentLeft;
        field.stringValue = item.status;
        field.textColor = item.managed ? (item.reachable ? NSColor.systemBlueColor : NSColor.systemRedColor) : NSColor.secondaryLabelColor;
        field.toolTip = nil;
    }
    return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    if (notification.object == self.dataTable) {
        NSMutableArray<NSString *> *paths = [NSMutableArray array];
        NSIndexSet *rows = self.dataTable.selectedRowIndexes;
        for (NSUInteger i = rows.firstIndex; i != NSNotFound; i = [rows indexGreaterThanIndex:i]) {
            if (i < self.dataItems.count) [paths addObject:self.dataItems[i].path];
        }
        self.selectedDataPaths = paths;
        [self updateButtons];
        [self updateHint];
        return;
    }
    if (notification.object != self.appTable) return;
    NSInteger row = self.appTable.selectedRow;
    self.selectedApp = (row >= 0 && row < (NSInteger)self.apps.count) ? self.apps[row] : nil;
    self.selectedPath = self.selectedApp.path;
    [self updateDetail];
}

#pragma mark UI updates

- (void)refreshVolumePopup {
    [self.manager refreshVolumes];
    NSString *previous = [self.volumePopup.selectedItem.representedObject isKindOfClass:[NSString class]] ? self.volumePopup.selectedItem.representedObject : nil;
    [self.volumePopup removeAllItems];
    if (self.manager.volumes.count == 0) {
        [self.volumePopup addItemWithTitle:ESFMATr(@"No USB drive connected")];
        self.volumePopup.lastItem.representedObject = nil;
        self.volumePopup.enabled = NO;
    } else {
        self.volumePopup.enabled = YES;
        NSInteger selectIndex = 0;
        for (ESFMAVolume *v in self.manager.volumes) {
            NSString *title = [NSString stringWithFormat:ESFMATr(@"%@ - %@ free"), v.name, ESFMABytes(v.freeBytes)];
            [self.volumePopup addItemWithTitle:title];
            self.volumePopup.lastItem.representedObject = v.uuid;
            if (previous && [previous isEqualToString:v.uuid]) selectIndex = self.volumePopup.numberOfItems - 1;
        }
        [self.volumePopup selectItemAtIndex:selectIndex];
    }
}

- (ESFMAVolume *)selectedVolume {
    NSString *uuid = self.volumePopup.selectedItem.representedObject;
    if (![uuid isKindOfClass:[NSString class]]) return nil;
    for (ESFMAVolume *v in self.manager.volumes) {
        if ([v.uuid isEqualToString:uuid]) return v;
    }
    return nil;
}

- (void)updateStatus {
    if (self.statusMessage.length) {
        self.statusLabel.stringValue = self.statusMessage;
        return;
    }
    NSUInteger count = self.manager.volumes.count;
    if (count == 0) {
        self.statusLabel.stringValue = [NSString stringWithFormat:ESFMATr(@"No USB drive connected. %lu apps found."), (unsigned long)self.apps.count];
    } else {
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (ESFMAVolume *v in self.manager.volumes) [names addObject:v.name];
        self.statusLabel.stringValue = [NSString stringWithFormat:ESFMATr(@"%lu USB drive%@ connected (%@). %lu apps found."),
                                        (unsigned long)count, count == 1 ? @"" : ESFMATr(@"s"),
                                        [names componentsJoinedByString:@", "], (unsigned long)self.apps.count];
    }
}

- (void)updateDetail {
    ESFMAAppInfo *app = self.selectedApp;
    [self refreshVolumePopup];
    if (!app) {
        self.iconView.image = nil;
        self.nameLabel.stringValue = ESFMATr(@"No app selected");
        self.subLabel.stringValue = ESFMATr(@"Pick an app on the left to see its data folders.");
        self.dataItems = @[];
        self.selectedDataAppPath = nil;
        self.selectedDataPaths = @[];
        [self.dataTable reloadData];
        self.emptyDataLabel.stringValue = ESFMATr(@"Select an app to see where it keeps its data.");
        self.emptyDataLabel.hidden = NO;
        [self updateButtons];
        [self updateHint];
        return;
    }
    NSImage *icon = [[NSWorkspace sharedWorkspace] iconForFile:app.path];
    icon.size = NSMakeSize(56, 56);
    self.iconView.image = icon;
    self.nameLabel.stringValue = app.name;

    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (app.location.length) [parts addObject:app.movedToUSB ? [NSString stringWithFormat:@"%@ (app on USB)", app.location] : app.location];
    if (app.size) [parts addObject:ESFMABytes(app.size)];
    if (app.appStore) [parts addObject:ESFMATr(@"App Store")];
    if (app.bundleID.length) [parts addObject:app.bundleID];
    self.subLabel.stringValue = [parts componentsJoinedByString:@"  -  "];

    if (![self.selectedDataAppPath isEqualToString:app.path]) {
        // New app selected: start with no rows selected, so Transfer / Mount uses all local folders.
        self.selectedDataAppPath = app.path;
        self.selectedDataPaths = @[];
    }
    self.dataItems = [self.manager dataItemsForApp:app];
    [self.dataTable reloadData];
    // Keep the selected rows after a reload (drop rows that are gone).
    NSMutableIndexSet *sel = [NSMutableIndexSet indexSet];
    NSMutableArray<NSString *> *keptPaths = [NSMutableArray array];
    for (NSUInteger i = 0; i < self.dataItems.count; i++) {
        if ([self.selectedDataPaths containsObject:self.dataItems[i].path]) {
            [sel addIndex:i];
            [keptPaths addObject:self.dataItems[i].path];
        }
    }
    self.selectedDataPaths = keptPaths;
    [self.dataTable selectRowIndexes:sel byExtendingSelection:NO];
    if (self.dataItems.count == 0) {
        self.emptyDataLabel.stringValue = ESFMATr(@"No data folders found yet for this app.\nWhen you transfer, ESFMA creates its folder on the USB drive.");
        self.emptyDataLabel.hidden = NO;
    } else {
        self.emptyDataLabel.hidden = YES;
    }
    [self updateButtons];
    [self updateHint];
}

- (void)updateHint {
    if (self.manager.dataPermissionDenied) {
        self.hintLabel.stringValue = ESFMATr(@"ESFMA cannot read some app data because macOS blocks it. Open System Settings > Privacy & Security > Full Disk Access, turn on ESFMA, then quit and reopen ESFMA.");
        self.hintLabel.textColor = NSColor.systemOrangeColor;
        return;
    }
    if (self.selectedApp && self.selectedApp.wrappedIOS) {
        self.hintLabel.stringValue = ESFMATr(@"This is an iPhone/iPad app from the App Store, so macOS sandboxes it. Re-sign App is available, but the app will probably stop opening because its code is encrypted, and you may need to reinstall it. Mount on USB keeps the path the same, and the game may still work or may refuse it.");
        self.hintLabel.textColor = NSColor.labelColor;
        return;
    }
    if (self.selectedApp && self.selectedApp.appStore) {
        self.hintLabel.stringValue = ESFMATr(@"This app is from the App Store, so macOS sandboxes it. Mount on USB is recommended: the folder path stays the same, so the sandbox allows it. Select folders in the list, then press Mount on USB. If you select none, ESFMA uses all local folders.");
        self.hintLabel.textColor = NSColor.labelColor;
        return;
    }
    if (self.selectedApp && self.selectedApp.sandboxed) {
        self.hintLabel.stringValue = ESFMATr(@"macOS sandboxes this app, so Mount on USB is recommended. Transfer to USB makes a link, so the app opens but cannot write or delete its data on the drive. Select folders in the list, then press Mount on USB. If you select none, ESFMA uses all local folders.");
        self.hintLabel.textColor = NSColor.labelColor;
        return;
    }
    if (self.selectedApp && [self prefersMount:self.selectedApp]) {
        self.hintLabel.stringValue = ESFMATr(@"This app already uses mounted folders on the USB drive, so Mount on USB is recommended for the rest. Select folders in the list, then press Mount on USB. If you select none, ESFMA uses all local folders.");
        self.hintLabel.textColor = NSColor.labelColor;
        return;
    }
    self.hintLabel.stringValue = ESFMATr(@"Quit the app before you transfer. Select the folders you want in the list, then press Transfer to USB (recommended for this app). If you select none, ESFMA uses all local folders.");
    self.hintLabel.textColor = NSColor.secondaryLabelColor;
}

- (void)updateButtons {
    ESFMAAppInfo *app = self.selectedApp;
    ESFMAVolume *vol = [self selectedVolume];
    BOOL hasLocal = NO, hasManaged = NO, canUseUSB = NO;
    for (ESFMADataItem *item in self.dataItems) {
        if (item.local) hasLocal = YES;
        if (item.managed) hasManaged = YES;
        if (item.localDataBlocking) canUseUSB = YES;
    }
    BOOL hasPick = [self selectedLocalItems].count > 0;
    BOOL recMount = [self prefersMount:app];
    self.transferButton.title = recMount ? ESFMATr(@"Transfer to USB") : ESFMATr(@"Transfer to USB (Recommended)");
    self.mountButton.title = recMount ? ESFMATr(@"Mount on USB (Recommended)") : ESFMATr(@"Mount on USB");
    self.transferButton.enabled = !self.busy && app != nil && vol != nil && hasLocal && hasPick;
    self.transferButton.toolTip = recMount
        ? @"Links the selected folders to the USB drive. Not recommended for this app."
        : @"Recommended for this app. Copies the selected folders to the USB drive and links them back.";
    self.restoreButton.enabled = !self.busy && app != nil && hasManaged;
    BOOL canMoveBundle = app != nil && vol != nil && !ESFMAIsSymlinkPath(app.path) &&
        ([app.path hasPrefix:@"/Applications/"] || [app.path hasPrefix:[NSHomeDirectory() stringByAppendingString:@"/Applications/"]]);
    self.moveAppMenuItem.enabled = !self.busy && canMoveBundle;
    self.mountButton.enabled = !self.busy && app != nil && vol != nil && hasLocal && hasPick;
    self.mountButton.toolTip = recMount
        ? @"Recommended for this app. Puts each selected folder on its own APFS volume on the USB drive, mounted at the same folder path."
        : @"For sandboxed apps (App Store or PlayCover). Puts each selected folder on its own APFS volume on the USB drive, mounted at the same folder path.";
    self.resignMenuItem.enabled = !self.busy && app != nil && [self.manager appCanBeResigned:app];
    BOOL canDelete = hasLocal || canUseUSB;
    self.useUSBFilesButton.hidden = !canUseUSB;
    self.deleteButton.hidden = !canDelete;
    self.useUSBFilesButton.enabled = !self.busy && app != nil && canUseUSB;
    self.deleteButton.enabled = !self.busy && app != nil && canDelete;
    self.moreButton.enabled = !self.busy;
    self.refreshButton.enabled = !self.busy;
    self.volumePopup.enabled = !self.busy && self.manager.volumes.count > 0;
}

static BOOL ESFMAIsSymlinkPath(NSString *path) {
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
    return [attrs[NSFileType] isEqual:NSFileTypeSymbolicLink];
}

#pragma mark Actions

- (void)watchChanged:(id)sender {
    // The checkbox only controls the prompt; polling stays on so drives and pending apps still work.
}

- (void)refreshPressed:(id)sender {
    if (self.busy) return;
    self.statusMessage = ESFMATr(@"Scanning apps and folders...");
    [self updateStatus];
    [self.manager refreshVolumes];
    [self.manager refreshAppsWithCompletion:^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            self.statusMessage = nil;
            [self updateStatus];
        });
    }];
}

- (void)volumeChanged:(id)sender {
    [self updateButtons];
}

- (void)appsDidChange:(NSNotification *)note {
    NSArray<ESFMAAppInfo *> *apps = self.manager.apps;
    self.apps = apps;
    [self.appTable reloadData];
    NSInteger selectRow = -1;
    self.selectedApp = nil;
    if (self.selectedPath.length) {
        for (NSInteger i = 0; i < (NSInteger)apps.count; i++) {
            if ([apps[i].path isEqualToString:self.selectedPath]) { selectRow = i; break; }
        }
    }
    if (selectRow < 0 && apps.count > 0) {
        selectRow = 0;
    }
    if (selectRow >= 0) {
        [self.appTable selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)selectRow] byExtendingSelection:NO];
        self.selectedApp = apps[selectRow];
        self.selectedPath = self.selectedApp.path;
    }
    [self updateDetail];
    [self updateStatus];
}

- (void)managerDidChange:(NSNotification *)note {
    if (self.busy) return;
    self.statusMessage = nil;
    [self refreshVolumePopup];
    [self.manager refreshAppsWithCompletion:nil];
    [self updateStatus];
}

#pragma mark Operations

- (void)showError:(NSString *)message info:(NSString *)info {
    NSAlert *alert = [NSAlert new];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = message;
    alert.informativeText = info ?: @"";
    [alert addButtonWithTitle:ESFMATr(@"OK")];
    if (self.window.attachedSheet) {
        [alert runModal];
    } else {
        [alert beginSheetModalForWindow:self.window completionHandler:nil];
    }
}

- (void)confirmWithTitle:(NSString *)title
                    info:(NSString *)info
             actionTitle:(NSString *)actionTitle
                 handler:(void (^)(void))handler {
    NSAlert *alert = [NSAlert new];
    alert.messageText = title;
    alert.informativeText = info;
    [alert addButtonWithTitle:actionTitle];
    [alert addButtonWithTitle:ESFMATr(@"Cancel")];
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        if (response == NSAlertFirstButtonReturn) handler();
    }];
}


- (void)finishOperationWithError:(NSError *)error summary:(NSString *)summary {
    self.busy = NO;
    if (error) {
        self.statusMessage = error.localizedDescription;
        [self updateStatus];
        [self showError:ESFMATr(@"The operation did not fully complete.") info:error.localizedDescription];
    } else {
        self.statusMessage = summary;
        [self updateStatus];
        // After a successful change, clear the selected rows.
        self.selectedDataPaths = @[];
    }
    [self updateDetail];
    [self.manager refreshAppsWithCompletion:nil];
}

- (void)transferPressed:(id)sender {
    ESFMAAppInfo *app = self.selectedApp;
    ESFMAVolume *vol = [self selectedVolume];
    if (!app || !vol || self.busy) return;
    if ([self.manager appIsRunning:app]) {
        [self showError:[NSString stringWithFormat:ESFMATr(@"Quit %@ first"), app.name]
                   info:@"Close the app, then press Transfer to USB again. Open files cannot be copied safely."];
        return;
    }
    if (app.appStore || app.sandboxed) {
        NSAlert *alert = [NSAlert new];
        alert.alertStyle = NSAlertStyleInformational;
        alert.messageText = [NSString stringWithFormat:@"Use Mount on USB for %@", app.name];
        NSString *why = app.appStore
            ? [NSString stringWithFormat:@"%@ is from the App Store. macOS sandboxes it, so a normal transfer (links) will not work for it.", app.name]
            : [NSString stringWithFormat:@"%@ is sandboxed by macOS. Transfer to USB makes a link, so the app opens but then cannot write or delete its data on the drive.", app.name];
        alert.informativeText = [NSString stringWithFormat:@"%@\n\nMount on USB creates an APFS volume on the drive and mounts it at the same data folder path, so the sandbox still sees the same path.\n\nKeep the drive plugged in while you use the app. Eject it before you unplug it, or data can be damaged.", why];
        [alert addButtonWithTitle:@"Mount on USB"];
        [alert addButtonWithTitle:@"Cancel"];
        __weak typeof(self) weakSelf = self;
        [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
            if (response == NSAlertFirstButtonReturn) [weakSelf mountPressed:nil];
        }];
        return;
    }
    NSArray<ESFMADataItem *> *chosen = [self selectedLocalItems];
    if (chosen.count == 0) {
        [self showError:ESFMATr(@"No local folders to move") info:@"ESFMA did not find local data folders for this app. Check that ESFMA has Full Disk Access."];
        return;
    }
    NSMutableArray<NSString *> *chosenPaths = [NSMutableArray array];
    unsigned long long bytes = 0;
    for (ESFMADataItem *item in chosen) {
        [chosenPaths addObject:item.path];
        bytes += item.size;
    }
    NSUInteger count = chosen.count;
    NSString *info = [NSString stringWithFormat:@"ESFMA copies %lu folder%@ (%@) to %@/ESFMA/%@, checks the copy, then puts a link at the original path.\n\nFolders you did not select stay on this Mac. The app stays on this Mac. If the drive is unplugged, the app cannot read the moved folders until you plug it back in.",
                      (unsigned long)count, count == 1 ? @"" : @"s", ESFMABytes(bytes), vol.path, app.name];
    __weak typeof(self) weakSelf = self;
    [self confirmWithTitle:[NSString stringWithFormat:@"Move %@'s data to %@?", app.name, vol.name]
                      info:info
               actionTitle:@"Transfer"
                   handler:^{
        ESFMAAppDelegate *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.busy = YES;
        strongSelf.statusMessage = [NSString stringWithFormat:@"Copying %@ to %@...", app.name, vol.name];
        [strongSelf updateStatus];
        [strongSelf updateButtons];
        [strongSelf.manager transferDataForApp:app toVolume:vol paths:chosenPaths completion:^(NSError *error, NSString *summary) {
            [strongSelf finishOperationWithError:error summary:summary];
        }];
    }];
}

- (void)moveAppPressed:(id)sender {
    ESFMAAppInfo *app = self.selectedApp;
    ESFMAVolume *vol = [self selectedVolume];
    if (!app || !vol || self.busy) return;
    if ([self.manager appIsRunning:app]) {
        [self showError:[NSString stringWithFormat:ESFMATr(@"Quit %@ first"), app.name]
                   info:@"Close the app, then press Move app to USB again."];
        return;
    }
    NSString *info = [NSString stringWithFormat:@"ESFMA moves %@ itself (%@) to %@/ESFMA/%@ and keeps a link in %@, so it still shows up in Applications and Spotlight as normal.\n\nIf the drive is unplugged, the app cannot start.",
                      app.name, ESFMABytes(app.size), vol.path, app.name, app.path.stringByDeletingLastPathComponent];
    __weak typeof(self) weakSelf = self;
    [self confirmWithTitle:[NSString stringWithFormat:@"Move the %@ app to %@?", app.name, vol.name]
                      info:info
               actionTitle:@"Move App"
                   handler:^{
        ESFMAAppDelegate *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.busy = YES;
        strongSelf.statusMessage = [NSString stringWithFormat:@"Moving %@ to %@...", app.name, vol.name];
        [strongSelf updateStatus];
        [strongSelf updateButtons];
        [strongSelf.manager moveAppBundleToUSB:app volume:vol completion:^(NSError *error, NSString *summary) {
            [strongSelf finishOperationWithError:error summary:summary];
        }];
    }];
}

- (void)resignPressed:(id)sender {
    ESFMAAppInfo *app = self.selectedApp;
    if (!app || self.busy) return;
    if (![self.manager appCanBeResigned:app]) {
        [self showError:@"This app cannot be re-signed" info:@"ESFMA did not find a signable app bundle in Applications or on the USB drive."];
        return;
    }
    if ([self.manager appIsRunning:app]) {
        [self showError:[NSString stringWithFormat:ESFMATr(@"Quit %@ first"), app.name]
                   info:@"Close the app, then press Re-sign App again."];
        return;
    }
    NSString *info = nil;
    NSString *actionTitle = @"Re-sign";
    if (app.wrappedIOS) {
        info = [NSString stringWithFormat:@"%@ is an iPhone/iPad app. Its code is encrypted (protected by Apple). A new signature will almost certainly stop it from opening.\n\n- You will probably need to reinstall it from the App Store to open it again.\n- Your data folder is not touched by Re-sign.\n- If macOS protects the app in Applications, ESFMA leaves it alone and makes a re-signed copy in ~/Applications.\n\nPress Re-sign Anyway only if you accept that the app may stop working.", app.name];
        actionTitle = @"Re-sign Anyway";
    } else {
        info = [NSString stringWithFormat:@"ESFMA gives %@ a new local signature and removes the App Store sandbox permission.\n\n- Some apps then open and keep their data in a normal folder, so Transfer to USB can work.\n- Some apps may stop opening, or lose their App Store license check.\n- App Store updates put the original signature back.\n- If macOS protects the app in Applications (App Store apps), ESFMA leaves the original alone and makes a re-signed copy in ~/Applications.\n\nYou cannot undo a direct re-sign without reinstalling the app. Quit the app first.", app.name];
    }
    __weak typeof(self) weakSelf = self;
    [self confirmWithTitle:[NSString stringWithFormat:@"Re-sign %@ without the sandbox?", app.name]
                      info:info
               actionTitle:actionTitle
                   handler:^{
        ESFMAAppDelegate *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.busy = YES;
        strongSelf.statusMessage = [NSString stringWithFormat:@"Re-signing %@...", app.name];
        [strongSelf updateStatus];
        [strongSelf updateButtons];
        [strongSelf.manager resignApp:app completion:^(NSError *error, NSString *summary) {
            [strongSelf finishOperationWithError:error summary:summary];
        }];
    }];
}

- (void)mountPressed:(id)sender {
    ESFMAAppInfo *app = self.selectedApp;
    ESFMAVolume *vol = [self selectedVolume];
    if (!app || !vol || self.busy) return;
    if ([self.manager appIsRunning:app]) {
        [self showError:[NSString stringWithFormat:ESFMATr(@"Quit %@ first"), app.name]
                   info:@"Close the app, then press Mount on USB again."];
        return;
    }
    NSArray<ESFMADataItem *> *chosen = [self selectedLocalItems];
    if (chosen.count == 0) {
        [self showError:ESFMATr(@"No local data folders to mount") info:@"ESFMA did not find local data folders for this app. Check that ESFMA has Full Disk Access."];
        return;
    }
    NSMutableArray<NSString *> *chosenPaths = [NSMutableArray array];
    unsigned long long bytes = 0;
    for (ESFMADataItem *item in chosen) {
        [chosenPaths addObject:item.path];
        bytes += item.size;
    }
    NSUInteger count = chosen.count;
    NSString *info = [NSString stringWithFormat:@"ESFMA creates %lu APFS volume%@ on %@ (one per chosen folder), copies the data (%@) into it, and mounts it at the same folder path on this Mac. The path stays the same, so this works for sandboxed apps (App Store or PlayCover). The drive must be APFS format.\n\nFolders you did not select stay on this Mac. Keep the drive plugged in and eject it before you unplug it. Unplugging it while mounted can damage the data. Use Bring back to Mac to undo.",
                      (unsigned long)count, count == 1 ? @"" : @"s", vol.name, ESFMABytes(bytes)];
    __weak typeof(self) weakSelf = self;
    [self confirmWithTitle:[NSString stringWithFormat:@"Mount %@'s data on %@?", app.name, vol.name]
                      info:info
               actionTitle:@"Mount"
                   handler:^{
        ESFMAAppDelegate *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.busy = YES;
        strongSelf.statusMessage = [NSString stringWithFormat:@"Copying %@ and mounting on %@...", app.name, vol.name];
        [strongSelf updateStatus];
        [strongSelf updateButtons];
        [strongSelf.manager mountDataForApp:app toVolume:vol paths:chosenPaths completion:^(NSError *error, NSString *summary) {
            [strongSelf finishOperationWithError:error summary:summary];
        }];
    }];
}

- (void)useUSBFilesPressed:(id)sender {
    ESFMAAppInfo *app = self.selectedApp;
    if (!app || self.busy) return;
    if ([self.manager appIsRunning:app]) {
        [self showError:[NSString stringWithFormat:ESFMATr(@"Quit %@ first"), app.name]
                   info:@"Close the app, then press Use USB files again."];
        return;
    }
    NSMutableArray<NSString *> *chosen = [NSMutableArray array];
    for (ESFMADataItem *item in self.dataItems) {
        if (!item.localDataBlocking || !item.path.length) continue;
        if (self.selectedDataPaths.count && ![self.selectedDataPaths containsObject:item.path]) continue;
        [chosen addObject:item.path];
    }
    if (chosen.count == 0) {
        [self showError:ESFMATr(@"No folders to switch to USB files")
                   info:@"Select the folders that show new local data, or select none to use all of them."];
        return;
    }
    NSString *info = [NSString stringWithFormat:@"ESFMA keeps each new local folder for %@ next to its folder as <name>.esfma-local, then mounts the existing USB volume at the original folder path again. The app then uses the data on the USB drive.\n\nUse Delete Mac Files instead to permanently delete the new local folders.\n\nQuit the app first. You can undo this with Bring back to Mac.", app.name];
    __weak typeof(self) weakSelf = self;
    [self confirmWithTitle:[NSString stringWithFormat:@"Use the USB files for %@?", app.name]
                      info:info
               actionTitle:@"Use USB Files"
                   handler:^{
        ESFMAAppDelegate *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.busy = YES;
        strongSelf.statusMessage = [NSString stringWithFormat:@"Mounting the USB files for %@...", app.name];
        [strongSelf updateStatus];
        [strongSelf updateButtons];
        [strongSelf.manager useUSBFilesForApp:app paths:chosen deleteLocal:NO completion:^(NSError *error, NSString *summary) {
            [strongSelf finishOperationWithError:error summary:summary];
        }];
    }];
}

- (void)deleteLocalFilesPressed:(id)sender {
    ESFMAAppInfo *app = self.selectedApp;
    if (!app || self.busy) return;
    if ([self.manager appIsRunning:app]) {
        [self showError:[NSString stringWithFormat:ESFMATr(@"Quit %@ first"), app.name]
                   info:@"Close the app, then press Delete Mac Files again."];
        return;
    }
    NSMutableArray<NSString *> *chosen = [NSMutableArray array];
    NSIndexSet *selected = self.dataTable.selectedRowIndexes;
    for (NSUInteger i = selected.firstIndex; i != NSNotFound; i = [selected indexGreaterThanIndex:i]) {
        if (i >= self.dataItems.count) continue;
        ESFMADataItem *item = self.dataItems[i];
        if ((item.local && !item.mounted) || item.localDataBlocking) [chosen addObject:item.path];
    }
    if (chosen.count == 0) {
        for (ESFMADataItem *item in self.dataItems) {
            if ((item.local && !item.mounted) || item.localDataBlocking) [chosen addObject:item.path];
        }
    }
    if (chosen.count == 0) {
        [self showError:ESFMATr(@"No local folders to delete")
                   info:@"ESFMA did not find local data folders for this app."];
        return;
    }
    NSString *info = [NSString stringWithFormat:@"ESFMA permanently deletes %lu local folder%@ on this Mac for %@, including folders made while the drive was away. If a folder blocks a USB volume, ESFMA mounts the USB volume again. This cannot be undone.\n\nQuit the app first.", (unsigned long)chosen.count, chosen.count == 1 ? @"" : @"s", app.name];
    __weak typeof(self) weakSelf = self;
    [self confirmWithTitle:[NSString stringWithFormat:@"Delete the local files for %@?", app.name]
                      info:info
               actionTitle:@"Delete Local Files"
                   handler:^{
        ESFMAAppDelegate *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.busy = YES;
        strongSelf.statusMessage = [NSString stringWithFormat:@"Deleting local files for %@...", app.name];
        [strongSelf updateStatus];
        [strongSelf updateButtons];
        [strongSelf.manager deleteLocalDataForApp:app paths:chosen completion:^(NSError *error, NSString *summary) {
            [strongSelf finishOperationWithError:error summary:summary];
        }];
    }];
}

- (void)restorePressed:(id)sender {
    ESFMAAppInfo *app = self.selectedApp;
    if (!app || self.busy) return;
    if ([self.manager appIsRunning:app]) {
        [self showError:[NSString stringWithFormat:ESFMATr(@"Quit %@ first"), app.name]
                   info:@"Close the app, then press Bring back to Mac again."];
        return;
    }
    unsigned long long bytes = 0;
    NSUInteger count = 0;
    for (ESFMADataItem *item in self.dataItems) {
        if (item.managed) { bytes += item.size; count++; }
    }
    NSString *info = [NSString stringWithFormat:@"ESFMA copies %lu item%@ (%@) from the USB drive back to the original paths on this Mac, checks the copy, and removes the USB copy. For mounted folders, ESFMA also unmounts and deletes the USB volume. If the app made a new folder on this Mac while the drive was away, ESFMA keeps that folder next to it as <name>.esfma-local.\n\nPlug in the drive before you continue.",
                      (unsigned long)count, count == 1 ? @"" : @"s", ESFMABytes(bytes)];
    __weak typeof(self) weakSelf = self;
    [self confirmWithTitle:[NSString stringWithFormat:@"Bring %@'s data back to this Mac?", app.name]
                      info:info
               actionTitle:@"Bring Back"
                   handler:^{
        ESFMAAppDelegate *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.busy = YES;
        strongSelf.statusMessage = [NSString stringWithFormat:@"Copying %@ back to this Mac...", app.name];
        [strongSelf updateStatus];
        [strongSelf updateButtons];
        [strongSelf.manager restoreDataForApp:app completion:^(NSError *error, NSString *summary) {
            [strongSelf finishOperationWithError:error summary:summary];
        }];
    }];
}

#pragma mark Folder choice

// Mount on USB is recommended for sandboxed apps, and for apps that already use mounted folders.
// Transfer to USB (links) is recommended for normal Mac apps and apps that already use links.
- (BOOL)prefersMount:(ESFMAAppInfo *)app {
    if (!app) return NO;
    if (app.appStore || app.sandboxed || app.wrappedIOS) return YES;
    for (ESFMADataItem *item in self.dataItems) {
        if (item.managed && item.mounted) return YES;
    }
    return NO;
}

// Local folders to move: the rows selected in the data list. If no row is selected,
// every local data folder is used.
- (NSArray<ESFMADataItem *> *)selectedLocalItems {
    NSMutableArray<ESFMADataItem *> *local = [NSMutableArray array];
    for (ESFMADataItem *item in self.dataItems) {
        if (item.local && !item.mounted && item.path.length) [local addObject:item];
    }
    if (local.count == 0) return @[];
    NSMutableArray<ESFMADataItem *> *chosen = [NSMutableArray array];
    NSIndexSet *rows = self.dataTable.selectedRowIndexes;
    for (NSUInteger i = rows.firstIndex; i != NSNotFound; i = [rows indexGreaterThanIndex:i]) {
        if (i >= self.dataItems.count) continue;
        ESFMADataItem *item = self.dataItems[i];
        if (item.local && !item.mounted && item.path.length && !ESFMAIsSymlinkPath(item.path)) [chosen addObject:item];
    }
    return chosen.count ? chosen : local;
}

#pragma mark New app prompts

- (void)newAppsDetected:(NSNotification *)note {
    if (self.watchCheckbox.state != NSControlStateValueOn) return;
    NSArray<ESFMAAppInfo *> *apps = note.userInfo[@"apps"];
    if (![apps isKindOfClass:[NSArray class]] || apps.count == 0) return;
    [self.queuedNewApps addObjectsFromArray:apps];
    self.statusMessage = nil;
    [self showNextNewApp];
}

- (void)showNextNewApp {
    if (self.promptVisible || self.queuedNewApps.count == 0 || self.busy) return;
    if (self.window.attachedSheet) return;
    ESFMAAppInfo *app = self.queuedNewApps.firstObject;
    [self.queuedNewApps removeObjectAtIndex:0];
    self.promptVisible = YES;

    if (app.appStore || app.sandboxed) {
        NSAlert *alert = [NSAlert new];
        if (app.appStore) {
            alert.messageText = [NSString stringWithFormat:@"New App Store app: %@", app.name];
            alert.informativeText = [NSString stringWithFormat:@"%@ is from the App Store. macOS sandboxes App Store apps, so a normal transfer will not work for it. ESFMA keeps it on this Mac for now.\n\nSelect %@ in the list and press Mount on USB to put its data on the drive.", app.name, app.name];
        } else {
            alert.messageText = [NSString stringWithFormat:@"New sandboxed app: %@", app.name];
            alert.informativeText = [NSString stringWithFormat:@"%@ is sandboxed by macOS. Transfer to USB makes a link, so the app opens but then cannot write or delete its data on the drive. ESFMA keeps it on this Mac for now.\n\nSelect %@ in the list and press Mount on USB to put its data on the drive.", app.name, app.name];
        }
        [alert addButtonWithTitle:@"OK"];
        __weak typeof(self) weakSelf = self;
        [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
            [weakSelf.manager keepAppOnMac:app];
            [weakSelf finishNewAppPrompt];
        }];
        return;
    }

    [self.manager refreshVolumes];
    NSAlert *alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:@"New app: %@", app.name];
    alert.informativeText = @"Where should this app and its data live? You can move things later in ESFMA.\n\n- Keep on this Mac: nothing moves.\n- Move app to USB: the app and its later data live on the drive.\n- Store data on USB: the app stays in Applications, and its data folders move to the drive after the app quits.";
    [alert addButtonWithTitle:@"Keep on this Mac"];
    [alert addButtonWithTitle:@"Move app to USB"];
    [alert addButtonWithTitle:@"Store data on USB"];
    [alert addButtonWithTitle:@"Decide later"];

    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 280, 26) pullsDown:NO];
    for (ESFMAVolume *v in self.manager.volumes) {
        [popup addItemWithTitle:[NSString stringWithFormat:@"%@ - %@ free", v.name, ESFMABytes(v.freeBytes)]];
        popup.lastItem.representedObject = v.uuid;
    }
    if (self.manager.volumes.count == 0) {
        [popup addItemWithTitle:@"No USB drive connected"];
        popup.enabled = NO;
    }
    NSTextField *label = [NSTextField labelWithString:@"USB drive:"];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *accessory = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 380, 34)];
    [accessory addSubview:label];
    [accessory addSubview:popup];
    popup.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [label.leadingAnchor constraintEqualToAnchor:accessory.leadingAnchor constant:2],
        [label.centerYAnchor constraintEqualToAnchor:accessory.centerYAnchor],
        [popup.leadingAnchor constraintEqualToAnchor:label.trailingAnchor constant:8],
        [popup.trailingAnchor constraintEqualToAnchor:accessory.trailingAnchor constant:-2],
        [popup.centerYAnchor constraintEqualToAnchor:accessory.centerYAnchor],
    ]];
    alert.accessoryView = accessory;

    __weak typeof(self) weakSelf = self;
    [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
        ESFMAAppDelegate *strongSelf = weakSelf;
        if (!strongSelf) return;
        ESFMAVolume *vol = nil;
        NSString *uuid = popup.selectedItem.representedObject;
        if ([uuid isKindOfClass:[NSString class]]) {
            for (ESFMAVolume *v in strongSelf.manager.volumes) {
                if ([v.uuid isEqualToString:uuid]) { vol = v; break; }
            }
        }
        if (response == NSAlertSecondButtonReturn) {              // Move app to USB
            if (!vol) {
                [strongSelf showError:@"Plug in a USB drive first" info:@"No USB drive is connected, so the app stays on this Mac for now."];
                [strongSelf.manager keepAppOnMac:app];
                [strongSelf finishNewAppPrompt];
            } else {
                strongSelf.busy = YES;
                strongSelf.promptVisible = NO;
                strongSelf.statusMessage = [NSString stringWithFormat:@"Moving %@ to %@...", app.name, vol.name];
                [strongSelf updateStatus];
                [strongSelf.manager moveAppBundleToUSB:app volume:vol completion:^(NSError *error, NSString *summary) {
                    [strongSelf finishOperationWithError:error summary:summary];
                    [strongSelf finishNewAppPrompt];
                }];
            }
        } else if (response == NSAlertThirdButtonReturn) {        // Store data on USB
            if (!vol) {
                [strongSelf showError:@"Plug in a USB drive first" info:@"No USB drive is connected, so the app stays on this Mac for now."];
                [strongSelf.manager keepAppOnMac:app];
            } else {
                [strongSelf.manager assignPendingDataForApp:app toVolume:vol];
                strongSelf.statusMessage = [NSString stringWithFormat:@"%@ will keep its data on %@. ESFMA moves the data there after the app quits and links it back.", app.name, vol.name];
                [strongSelf updateStatus];
                [strongSelf.manager refreshAppsWithCompletion:nil];
            }
            [strongSelf finishNewAppPrompt];
        } else {                                                  // Keep on this Mac or Decide later
            [strongSelf.manager keepAppOnMac:app];
            [strongSelf finishNewAppPrompt];
        }
    }];
}

- (void)finishNewAppPrompt {
    self.promptVisible = NO;
    [self.manager refreshAppsWithCompletion:nil];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self showNextNewApp];
    });
}

@end
