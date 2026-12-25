// LuxKey - bộ gõ tiếng Việt cho macOS, giao diện theo UniKey bản Windows.
// Lõi xử lý: UniKey ukengine (GPL-2.0-or-later, Phạm Kim Long).
// SPDX-License-Identifier: GPL-2.0-or-later
#import <Cocoa/Cocoa.h>
#import <ApplicationServices/ApplicationServices.h>
#include "LuxCore.h"
#include <memory>
#include <cstring>
#include <cstdio>

static const int64_t kSelfTag = 0x4C55584B; // "LUXK": đánh dấu phím do chính app gửi ra

#pragma mark - Cài đặt

static NSUserDefaults *D() { return NSUserDefaults.standardUserDefaults; }
static NSString *const kCharset = @"charset", *kMethod = @"method", *kViet = @"viet",
    *kFree = @"freeMarking", *kModern = @"modern", *kSpell = @"spell", *kRestore = @"restore",
    *kMacro = @"macro", *kMacroEn = @"macroEn", *kHotkey = @"hotkey", *kStartup = @"startup",
    *kSound = @"sound";

static NSString *macroPath() {
    NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/LuxKey"];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir stringByAppendingPathComponent:@"macro.txt"];
}

// Tạo hoặc xóa LaunchAgent khởi động cùng macOS. Gọi cả khi khởi động để cập
// nhật đường dẫn nếu ứng dụng được di chuyển sang thư mục khác.
static void applyStartup() {
    NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/LaunchAgents"];
    NSString *plist = [dir stringByAppendingPathComponent:@"com.luxkey.app.plist"];
    if ([D() boolForKey:kStartup]) {
        [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        NSDictionary *p = @{@"Label": @"com.luxkey.app",
                            @"ProgramArguments": @[NSBundle.mainBundle.executablePath],
                            @"RunAtLoad": @YES,
                            @"LimitLoadToSessionType": @"Aqua"};
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:p format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
        [data writeToFile:plist atomically:YES];
    } else if ([NSFileManager.defaultManager fileExistsAtPath:plist]) {
        [NSFileManager.defaultManager removeItemAtPath:plist error:nil];
    }
}

#pragma mark - Bộ gõ

@interface Typer : NSObject
@property(nonatomic) BOOL viet;
+ (instancetype)shared;
- (void)reloadSettings;
- (BOOL)start;
- (void)toggle;
+ (BOOL)active;
@end

static std::unique_ptr<lux::Engine> gEngine;
static CFMachPortRef gTap;
static CGEventSourceRef gEventSource;
static BOOL gCtrlShiftArmed;
static NSString *const kStateChanged = @"LuxKeyStateChanged";

// Nguồn sự kiện riêng để bàn phím ảo không bị trộn với trạng thái phím thật.
static CGEventSourceRef eventSource() {
    if (!gEventSource) gEventSource = CGEventSourceCreate(kCGEventSourceStatePrivate);
    return gEventSource;
}

// Đăng sự kiện qua proxy của event tap để nó được xếp ngay sau sự kiện đang xử lý,
// trước các phím người dùng đã bấm tiếp theo. Nếu dùng CGEventPost thông thường,
// khi gõ nhanh các phím xóa lùi / chữ chèn thêm có thể bị xếp sau phím kế tiếp và
// làm lệch nội dung (mất chữ phía trước, dấu bị đặt sai).
static void postKey(CGEventTapProxy proxy, CGKeyCode code, BOOL down) {
    CGEventRef e = CGEventCreateKeyboardEvent(eventSource(), code, down);
    CGEventSetIntegerValueField(e, kCGEventSourceUserData, kSelfTag);
    CGEventSetFlags(e, 0);
    CGEventTapPostEvent(proxy, e);
    CFRelease(e);
}

static void postChar(CGEventTapProxy proxy, const UniChar *chars, size_t n) {
    // Chỉ gán chuỗi Unicode cho sự kiện key-down. Key-up không cần (và một số
    // app bị nhầm khi nhận Unicode trên sự kiện nhả phím).
    CGEventRef down = CGEventCreateKeyboardEvent(eventSource(), 0, YES);
    CGEventSetIntegerValueField(down, kCGEventSourceUserData, kSelfTag);
    CGEventKeyboardSetUnicodeString(down, (UniCharCount)n, chars);
    CGEventSetFlags(down, 0);
    CGEventTapPostEvent(proxy, down);
    CFRelease(down);

    CGEventRef up = CGEventCreateKeyboardEvent(eventSource(), 0, NO);
    CGEventSetIntegerValueField(up, kCGEventSourceUserData, kSelfTag);
    CGEventSetFlags(up, 0);
    CGEventTapPostEvent(proxy, up);
    CFRelease(up);
}

static void sendResult(CGEventTapProxy proxy, const lux::Result &r) {
    for (int i = 0; i < r.backspaces; i++) { postKey(proxy, 51, YES); postKey(proxy, 51, NO); }
    const std::u16string &t = r.text;
    // Gửi từng ký tự riêng để mọi ứng dụng đều nhận đủ (một số app chỉ lấy ký tự
    // đầu tiên trong chuỗi Unicode của một sự kiện). Giữ cặp surrogate đi liền nhau.
    for (size_t i = 0; i < t.size();) {
        size_t n = 1;
        if (t[i] >= 0xD800 && t[i] < 0xDC00 && i + 1 < t.size()) n = 2;
        postChar(proxy, (const UniChar *)t.data() + i, n);
        i += n;
    }
}

static CGEventRef tapCallback(CGEventTapProxy proxy, CGEventType type, CGEventRef ev, void *) {
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        if (gTap) CGEventTapEnable(gTap, true);
        return ev;
    }
    if (CGEventGetIntegerValueField(ev, kCGEventSourceUserData) == kSelfTag) return ev;

    Typer *T = Typer.shared;
    CGEventFlags f = CGEventGetFlags(ev);
    BOOL ctrl = f & kCGEventFlagMaskControl, shift = f & kCGEventFlagMaskShift,
         alt = f & kCGEventFlagMaskAlternate, cmd = f & kCGEventFlagMaskCommand,
         caps = f & kCGEventFlagMaskAlphaShift;

    if (type == kCGEventLeftMouseDown || type == kCGEventRightMouseDown || type == kCGEventOtherMouseDown) {
        gEngine->reset();
        return ev;
    }
    if (type == kCGEventFlagsChanged) {
        // Ctrl+Shift: nhấn cả hai rồi nhả mà không gõ phím nào khác.
        if (ctrl && shift && !alt && !cmd) gCtrlShiftArmed = YES;
        else if (!ctrl && !shift && gCtrlShiftArmed) {
            gCtrlShiftArmed = NO;
            if ([D() integerForKey:kHotkey] == 0) dispatch_async(dispatch_get_main_queue(), ^{ [T toggle]; });
        } else if (!(ctrl || shift)) gCtrlShiftArmed = NO;
        return ev;
    }
    if (type != kCGEventKeyDown) return ev;
    gCtrlShiftArmed = NO;
    int64_t code = CGEventGetIntegerValueField(ev, kCGKeyboardEventKeycode);

    // Option+Z: đổi V/E (phím chuyển thứ hai, giống Alt+Z của UniKey)
    if (alt && !ctrl && !cmd && code == 6 && [D() integerForKey:kHotkey] == 1) {
        dispatch_async(dispatch_get_main_queue(), ^{ [T toggle]; });
        return NULL;
    }
    // Khi tắt tiếng Việt vẫn phải đi qua lõi nếu bật "Gõ tắt cả khi tắt tiếng Việt".
    BOOL macroOnly = [D() boolForKey:kMacro] && [D() boolForKey:kMacroEn];
    if (!T.viet && !macroOnly) return ev;
    if (ctrl || cmd || alt) { gEngine->reset(); return ev; }

    switch (code) {
    case 51: { // Delete (xóa lùi)
        lux::Result r = gEngine->backspace();
        if (!r.handled) return ev;
        sendResult(proxy, r);
        return NULL;
    }
    case 123: case 124: case 125: case 126: case 115: case 119: case 116: case 121: // mũi tên, Home/End, PgUp/PgDn
    case 53: case 117: // Esc, Forward delete
        gEngine->reset();
        return ev;
    }

    UniChar buf[4]; UniCharCount len = 0;
    CGEventKeyboardGetUnicodeString(ev, 4, &len, buf);
    if (len != 1) { gEngine->reset(); return ev; }
    UniChar ch = buf[0];
    if (ch == 0x0D || ch == 0x03) ch = 13;
    lux::Result r = gEngine->key(ch, shift, caps);
    if (!r.handled) return ev;
    sendResult(proxy, r);
    if (r.passKey) { postKey(proxy, (CGKeyCode)code, YES); postKey(proxy, (CGKeyCode)code, NO); }
    return NULL;
}

@implementation Typer
+ (instancetype)shared { static Typer *t; static dispatch_once_t o; dispatch_once(&o, ^{ t = [Typer new]; gEngine.reset(new lux::Engine()); }); return t; }

- (void)reloadSettings {
    NSUserDefaults *d = D();
    lux::Options o;
    o.freeMarking = [d boolForKey:kFree]; o.modernStyle = [d boolForKey:kModern];
    o.spellCheck = [d boolForKey:kSpell]; o.autoRestore = [d boolForKey:kRestore];
    o.macroEnabled = [d boolForKey:kMacro]; o.macroInEnglish = [d boolForKey:kMacroEn];
    gEngine->loadMacros(macroPath().UTF8String);
    gEngine->configure((lux::Method)[d integerForKey:kMethod], (lux::Charset)[d integerForKey:kCharset], o);
    gEngine->setVietnamese(self.viet);
}

- (void)setViet:(BOOL)v { _viet = v; [D() setBool:v forKey:kViet]; if (gEngine) gEngine->setVietnamese(v); }

- (void)toggle {
    self.viet = !self.viet;
    if ([D() boolForKey:kSound]) [[NSSound soundNamed:@"Pop"] play];
    [NSNotificationCenter.defaultCenter postNotificationName:kStateChanged object:nil];
}

+ (BOOL)active { return gTap && CGEventTapIsEnabled(gTap); }

- (BOOL)start {
    if (gTap) return YES;
    CGEventMask mask = CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventFlagsChanged) |
                       CGEventMaskBit(kCGEventLeftMouseDown) | CGEventMaskBit(kCGEventRightMouseDown) |
                       CGEventMaskBit(kCGEventOtherMouseDown);
    gTap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault, mask, tapCallback, NULL);
    if (!gTap) return NO;
    CFRunLoopSourceRef src = CFMachPortCreateRunLoopSource(NULL, gTap, 0);
    CFRunLoopAddSource(CFRunLoopGetMain(), src, kCFRunLoopCommonModes);
    CGEventTapEnable(gTap, true);
    return YES;
}
@end

#pragma mark - Tiện ích giao diện

static NSTextField *label(NSString *s, NSRect r) {
    NSTextField *t = [NSTextField labelWithString:s]; t.frame = r; return t;
}
static NSTextField *text(NSString *s, CGFloat size, NSFontWeight w, NSColor *c) {
    NSTextField *t = [NSTextField labelWithString:s];
    t.font = [NSFont systemFontOfSize:size weight:w];
    t.textColor = c ?: NSColor.labelColor;
    t.lineBreakMode = NSLineBreakByWordWrapping;
    t.maximumNumberOfLines = 0;
    return t;
}
static NSImage *symbol(NSString *name, CGFloat pt) {
    NSImage *i = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
    return [i imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:pt weight:NSFontWeightRegular]];
}
static NSStackView *vstack(NSArray<NSView *> *v, CGFloat spacing) {
    NSStackView *s = [NSStackView stackViewWithViews:v];
    s.orientation = NSUserInterfaceLayoutOrientationVertical;
    s.alignment = NSLayoutAttributeLeading;
    s.spacing = spacing;
    s.translatesAutoresizingMaskIntoConstraints = NO;
    return s;
}
static NSStackView *hstack(NSArray<NSView *> *v, CGFloat spacing) {
    NSStackView *s = [NSStackView stackViewWithViews:v];
    s.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    s.alignment = NSLayoutAttributeCenterY;
    s.spacing = spacing;
    s.translatesAutoresizingMaskIntoConstraints = NO;
    return s;
}
// Thẻ bo góc chứa các hàng, rộng đúng w.
static NSBox *card(NSArray<NSView *> *rows, CGFloat w) {
    NSBox *b = [NSBox new];
    b.boxType = NSBoxCustom; b.titlePosition = NSNoTitle; b.cornerRadius = 10; b.borderWidth = 1;
    b.borderColor = NSColor.separatorColor;
    b.fillColor = [NSColor.controlBackgroundColor colorWithAlphaComponent:0.55];
    b.contentViewMargins = NSZeroSize;
    b.translatesAutoresizingMaskIntoConstraints = NO;
    NSStackView *s = vstack(rows, 10);
    s.edgeInsets = NSEdgeInsetsMake(12, 14, 12, 14);
    [b.contentView addSubview:s];
    [NSLayoutConstraint activateConstraints:@[
        [s.leadingAnchor constraintEqualToAnchor:b.contentView.leadingAnchor],
        [s.trailingAnchor constraintEqualToAnchor:b.contentView.trailingAnchor],
        [s.topAnchor constraintEqualToAnchor:b.contentView.topAnchor],
        [s.bottomAnchor constraintEqualToAnchor:b.contentView.bottomAnchor],
        [b.widthAnchor constraintEqualToConstant:w]]];
    for (NSView *r in rows) [r.widthAnchor constraintEqualToConstant:w - 28].active = YES;
    return b;
}
static NSStackView *settingRow(NSString *title, NSView *control) {
    NSTextField *t = text(title, 13, NSFontWeightRegular, nil);
    [t setContentHuggingPriority:200 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [t setContentCompressionResistancePriority:250 forOrientation:NSLayoutConstraintOrientationHorizontal];
    return hstack(@[t, control], 8);
}
static void relaunchApp() {
    NSTask *t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/open"];
    t.arguments = @[@"-n", NSBundle.mainBundle.bundlePath];
    [t launchAndReturnError:nil];
    [NSApp terminate:nil];
}
static void openPane(NSString *pane) {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:[@"x-apple.systempreferences:com.apple.preference.security?" stringByAppendingString:pane]]];
}
static NSWindow *makeWindow(CGFloat w, NSString *title) {
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, w, 400)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskFullSizeContentView
        backing:NSBackingStoreBuffered defer:NO];
    win.title = title;
    win.titlebarAppearsTransparent = YES;
    win.titleVisibility = NSWindowTitleHidden;
    win.movableByWindowBackground = YES;
    win.releasedWhenClosed = NO;
    NSVisualEffectView *fx = [NSVisualEffectView new];
    fx.material = NSVisualEffectMaterialUnderWindowBackground;
    fx.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    fx.state = NSVisualEffectStateFollowsWindowActiveState;
    win.contentView = fx;
    return win;
}
// Đặt stack vào cửa sổ và co cửa sổ vừa nội dung.
static void fitWindow(NSWindow *win, NSStackView *root, CGFloat w) {
    NSView *fx = win.contentView;
    [fx addSubview:root];
    [NSLayoutConstraint activateConstraints:@[
        [root.topAnchor constraintEqualToAnchor:fx.topAnchor constant:38],
        [root.leadingAnchor constraintEqualToAnchor:fx.leadingAnchor constant:20],
        [root.widthAnchor constraintEqualToConstant:w - 40]]];
    [fx layoutSubtreeIfNeeded];
    CGFloat h = root.fittingSize.height + 38 + 20;
    [win setContentSize:NSMakeSize(w, h)];
    [win center];
}

#pragma mark - Bảng điều khiển chính

@interface MainWindow : NSWindowController
@property(strong) NSSegmentedControl *mode, *method, *hotkey;
@property(strong) NSPopUpButton *charset;
@property(strong) NSMutableDictionary<NSString *, NSSwitch *> *switches;
@property(strong) NSTextField *statusText;
@property(strong) NSImageView *statusDot;
@property(strong) NSView *banner;
- (void)refresh;
@end

@implementation MainWindow
- (instancetype)init {
    const CGFloat W = 460, CW = W - 40;
    NSWindow *win = makeWindow(W, @"LuxKey");
    self = [super initWithWindow:win];
    self.switches = [NSMutableDictionary new];

    // Đầu trang: tên + trạng thái
    NSImageView *logo = [NSImageView imageViewWithImage:NSApp.applicationIconImage];
    [logo.widthAnchor constraintEqualToConstant:44].active = YES;
    [logo.heightAnchor constraintEqualToConstant:44].active = YES;
    self.statusText = text(@"", 12, NSFontWeightRegular, NSColor.secondaryLabelColor);
    NSStackView *titles = vstack(@[text(@"LuxKey", 20, NSFontWeightBold, nil), self.statusText], 1);
    NSStackView *head = hstack(@[logo, titles], 12);

    // Thông báo thiếu quyền (chỉ hiện khi chưa hoạt động)
    NSButton *fix = [NSButton buttonWithTitle:@"Cấp quyền" target:self action:@selector(openPermissions:)];
    fix.bezelStyle = NSBezelStyleRounded; fix.controlSize = NSControlSizeSmall;
    NSImageView *warn = [NSImageView imageViewWithImage:symbol(@"exclamationmark.triangle.fill", 16)];
    warn.contentTintColor = NSColor.systemOrangeColor;
    NSTextField *wt = text(@"Cần cấp quyền để gõ được tiếng Việt.", 12, NSFontWeightMedium, nil);
    [wt setContentHuggingPriority:200 forOrientation:NSLayoutConstraintOrientationHorizontal];
    self.banner = card(@[hstack(@[warn, wt, fix], 8)], CW);
    ((NSBox *)self.banner).fillColor = [NSColor.systemOrangeColor colorWithAlphaComponent:0.15];

    // Chế độ Việt/Anh
    self.mode = [NSSegmentedControl segmentedControlWithLabels:@[@"Tiếng Việt", @"English"] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(modeChanged:)];
    self.mode.segmentStyle = NSSegmentStyleRounded;
    NSBox *c1 = card(@[settingRow(@"Chế độ gõ", self.mode)], CW);

    // Kiểu gõ, bảng mã, phím chuyển
    self.method = [NSSegmentedControl segmentedControlWithLabels:@[@"Telex", @"VNI", @"VIQR", @"Telex đơn giản"] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(changed:)];
    self.charset = [NSPopUpButton new];
    for (int i = 0; i < (int)lux::Charset::Count; i++) [self.charset addItemWithTitle:@(lux::charsetName((lux::Charset)i))];
    self.charset.target = self; self.charset.action = @selector(changed:);
    self.hotkey = [NSSegmentedControl segmentedControlWithLabels:@[@"Ctrl + Shift", @"Option + Z"] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(changed:)];
    NSStackView *r2 = vstack(@[text(@"Kiểu gõ", 13, NSFontWeightRegular, nil), self.method], 6);
    [self.method.widthAnchor constraintEqualToConstant:CW - 28].active = YES;
    NSBox *c2 = card(@[r2, settingRow(@"Bảng mã", self.charset), settingRow(@"Phím chuyển Việt/Anh", self.hotkey)], CW);

    // Tùy chọn
    struct { NSString *t, *k; } items[] = {
        {@"Gõ tự do (bỏ dấu không theo thứ tự)", @"freeMarking"},
        {@"Đặt dấu kiểu mới (oà, uý)", @"modern"},
        {@"Kiểm tra chính tả", @"spell"},
        {@"Tự khôi phục phím với từ sai", @"restore"},
        {@"Bật gõ tắt", @"macro"},
        {@"Gõ tắt cả khi tắt tiếng Việt", @"macroEn"},
        {@"Khởi động cùng macOS", @"startup"},
        {@"Phát âm thanh khi chuyển Việt/Anh", @"sound"},
    };
    NSMutableArray *rows = [NSMutableArray new];
    for (int i = 0; i < 8; i++) {
        NSSwitch *sw = [NSSwitch new]; sw.target = self; sw.action = @selector(changed:);
        self.switches[items[i].k] = sw;
        [rows addObject:settingRow(items[i].t, sw)];
    }
    NSBox *c3 = card(rows, CW);

    // Gõ thử
    NSTextField *tryF = [NSTextField textFieldWithString:@""];
    tryF.placeholderString = @"Gõ thử ở đây, ví dụ: vieetj → việt";
    tryF.bezelStyle = NSTextFieldRoundedBezel;
    [tryF.widthAnchor constraintEqualToConstant:CW - 28].active = YES;
    NSBox *c4 = card(@[text(@"Gõ thử", 13, NSFontWeightRegular, nil), tryF], CW);

    // Các nút phụ
    NSButton *tools = [NSButton buttonWithTitle:@"Chuyển mã…" target:self action:@selector(openToolkit:)];
    NSButton *macro = [NSButton buttonWithTitle:@"Sửa gõ tắt…" target:self action:@selector(editMacro:)];
    NSButton *help = [NSButton buttonWithTitle:@"Hướng dẫn" target:self action:@selector(help:)];
    NSButton *quit = [NSButton buttonWithTitle:@"Thoát" target:self action:@selector(quit:)];
    NSStackView *foot = hstack(@[tools, macro, help, quit], 8);

    NSStackView *root = vstack(@[head, self.banner, c1, c2, c3, c4, foot], 12);
    fitWindow(win, root, W);
    [self refresh];
    return self;
}

- (void)refresh {
    NSUserDefaults *d = D();
    BOOL on = [Typer active];
    self.mode.selectedSegment = Typer.shared.viet ? 0 : 1;
    self.method.selectedSegment = [d integerForKey:kMethod];
    [self.charset selectItemAtIndex:[d integerForKey:kCharset]];
    self.hotkey.selectedSegment = [d integerForKey:kHotkey];
    for (NSString *k in self.switches) self.switches[k].state = [d boolForKey:k] ? NSControlStateValueOn : NSControlStateValueOff;
    self.banner.hidden = on;
    self.statusText.stringValue = !on ? @"Chưa có quyền gõ" : Typer.shared.viet ? @"Đang hoạt động · Tiếng Việt" : @"Đang hoạt động · English";
    self.statusText.textColor = on ? NSColor.secondaryLabelColor : NSColor.systemOrangeColor;
}

- (void)modeChanged:(id)s {
    Typer.shared.viet = self.mode.selectedSegment == 0;
    [NSNotificationCenter.defaultCenter postNotificationName:kStateChanged object:nil];
}
- (void)changed:(id)s {
    NSUserDefaults *d = D();
    [d setInteger:self.method.selectedSegment forKey:kMethod];
    [d setInteger:self.charset.indexOfSelectedItem forKey:kCharset];
    [d setInteger:self.hotkey.selectedSegment forKey:kHotkey];
    for (NSString *k in self.switches) [d setBool:self.switches[k].state == NSControlStateValueOn forKey:k];
    applyStartup();
    [Typer.shared reloadSettings];
    [NSNotificationCenter.defaultCenter postNotificationName:kStateChanged object:nil];
}
- (void)openPermissions:(id)s { [(id)NSApp.delegate performSelector:@selector(showPermissions)]; }
- (void)openToolkit:(id)s { [(id)NSApp.delegate performSelector:@selector(showToolkit)]; }
- (void)quit:(id)s { [NSApp terminate:nil]; }
- (void)editMacro:(id)s {
    NSString *p = macroPath();
    if (![NSFileManager.defaultManager fileExistsAtPath:p])
        [@"\xEF\xBB\xBF;DO NOT DELETE THIS LINE*** version=1 ***\nvn:Việt Nam\n" writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:p]];
}
- (void)help:(id)s {
    NSAlert *a = [NSAlert new];
    a.messageText = @"Hướng dẫn nhanh";
    a.informativeText = @"• Ctrl+Shift (hoặc Option+Z): chuyển Việt/Anh.\n• Telex: aa â, aw ă, ee ê, oo ô, ow ơ, uw ư, dd đ; s f r x j = sắc huyền hỏi ngã nặng; z xóa dấu.\n• VNI: 6 mũ, 7 móc, 8 trăng, 9 đ; 1-5 là các dấu.\n• Bấm biểu tượng LuxKey trên thanh menu để đổi nhanh chế độ, kiểu gõ, bảng mã.";
    [a runModal];
}
@end

#pragma mark - Hướng dẫn cấp quyền

@interface PermWindow : NSWindowController
@property(strong) NSImageView *axIcon, *lisIcon;
@property(strong) NSButton *axBtn, *lisBtn, *resetBtn, *restartBtn;
@property(strong) NSTextField *note;
@property(nonatomic) int stuck;
- (void)refresh;
@end

@implementation PermWindow
static NSStackView *permRow(NSString *sym, NSString *title, NSString *desc, NSImageView *__strong *icon, NSButton *btn) {
    NSImageView *lead = [NSImageView imageViewWithImage:symbol(sym, 22)];
    lead.contentTintColor = NSColor.controlAccentColor;
    [lead.widthAnchor constraintEqualToConstant:30].active = YES;
    NSTextField *d = text(desc, 12, NSFontWeightRegular, NSColor.secondaryLabelColor);
    d.preferredMaxLayoutWidth = 220;
    NSStackView *t = vstack(@[text(title, 13, NSFontWeightSemibold, nil), d], 2);
    [t setContentHuggingPriority:200 forOrientation:NSLayoutConstraintOrientationHorizontal];
    *icon = [NSImageView new];
    [(*icon).widthAnchor constraintEqualToConstant:20].active = YES;
    return hstack(@[lead, t, *icon, btn], 10);
}
- (instancetype)init {
    const CGFloat W = 460, CW = W - 40;
    NSWindow *win = makeWindow(W, @"Cấp quyền cho LuxKey");
    self = [super initWithWindow:win];
    self.axBtn = [NSButton buttonWithTitle:@"Cấp quyền" target:self action:@selector(askAX:)];
    self.lisBtn = [NSButton buttonWithTitle:@"Cấp quyền" target:self action:@selector(askListen:)];
    NSStackView *r1 = permRow(@"hand.raised.fill", @"Trợ năng", @"Cho phép LuxKey chèn chữ có dấu vào ứng dụng đang gõ.", &_axIcon, self.axBtn);
    NSStackView *r2 = permRow(@"keyboard.fill", @"Giám sát đầu vào", @"Cho phép LuxKey nhận biết phím bạn bấm để ghép dấu.", &_lisIcon, self.lisBtn);
    NSBox *c = card(@[r1, r2], CW);
    self.note = text(@"Bật LuxKey ở cả hai mục. Cửa sổ này sẽ tự cập nhật khi bạn cấp quyền xong.", 12, NSFontWeightRegular, NSColor.secondaryLabelColor);
    self.note.preferredMaxLayoutWidth = CW;
    self.resetBtn = [NSButton buttonWithTitle:@"Quyền đã bật mà vẫn không gõ được? Đặt lại quyền" target:self action:@selector(resetPerms:)];
    self.resetBtn.bezelStyle = NSBezelStyleInline; self.resetBtn.hidden = YES;
    self.restartBtn = [NSButton buttonWithTitle:@"Khởi động lại LuxKey" target:self action:@selector(restart:)];
    NSStackView *root = vstack(@[text(@"Cấp quyền cho LuxKey", 20, NSFontWeightBold, nil),
        text(@"macOS cần bạn đồng ý một lần để bộ gõ hoạt động trong mọi ứng dụng.", 13, NSFontWeightRegular, NSColor.secondaryLabelColor),
        c, self.note, self.resetBtn, self.restartBtn], 12);
    fitWindow(win, root, W);
    [self refresh];
    return self;
}
- (void)setIcon:(NSImageView *)v ok:(BOOL)ok {
    v.image = symbol(ok ? @"checkmark.circle.fill" : @"circle", 18);
    v.contentTintColor = ok ? NSColor.systemGreenColor : NSColor.tertiaryLabelColor;
}
- (void)refresh {
    BOOL ax = AXIsProcessTrusted(), lis = CGPreflightListenEventAccess();
    [self setIcon:self.axIcon ok:ax]; [self setIcon:self.lisIcon ok:lis];
    self.axBtn.hidden = ax; self.lisBtn.hidden = lis;
    BOOL both = ax && lis;
    if (both && ![Typer active]) self.stuck++; else self.stuck = 0;
    self.resetBtn.hidden = self.stuck < 4;
    self.restartBtn.hidden = !both || [Typer active];
    if ([Typer active]) self.note.stringValue = @"Hoàn tất! LuxKey đã sẵn sàng gõ tiếng Việt.";
    else if (both) self.note.stringValue = self.stuck < 4 ? @"Đã đủ quyền, đang kết nối… Nếu lâu quá hãy bấm Khởi động lại LuxKey." : @"Quyền cũ có thể đã hết hiệu lực sau khi cài bản mới. Bấm Đặt lại quyền bên dưới.";
}
- (void)askAX:(id)s {
    NSDictionary *o = @{(__bridge id)kAXTrustedCheckOptionPrompt: @YES};
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)o);
    openPane(@"Privacy_Accessibility");
}
- (void)askListen:(id)s {
    CGRequestListenEventAccess();
    CGRequestPostEventAccess();
    openPane(@"Privacy_ListenEvent");
}
- (void)restart:(id)s { relaunchApp(); }
- (void)resetPerms:(id)s {
    for (NSString *svc in @[@"Accessibility", @"ListenEvent", @"PostEvent"]) {
        NSTask *t = [NSTask new];
        t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/tccutil"];
        t.arguments = @[@"reset", svc, @"com.luxkey.app"];
        [t launchAndReturnError:nil]; [t waitUntilExit];
    }
    relaunchApp(); // mở lại để macOS hỏi quyền từ đầu
}
@end

#pragma mark - Công cụ chuyển mã (UniKeyToolkit)

@interface Toolkit : NSWindowController
@property(strong) NSPopUpButton *from, *to;
@property(strong) NSTextField *status;
@end

@implementation Toolkit
- (instancetype)init {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 360, 170)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    w.title = @"Công cụ chuyển mã";
    self = [super initWithWindow:w];
    NSView *v = w.contentView;
    [v addSubview:label(@"Nguồn:", NSMakeRect(16, 126, 50, 18))];
    [v addSubview:label(@"Đích:", NSMakeRect(16, 92, 50, 18))];
    self.from = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(70, 122, 160, 26) pullsDown:NO];
    self.to = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(70, 88, 160, 26) pullsDown:NO];
    for (int i = 0; i < (int)lux::Charset::Count; i++) {
        [self.from addItemWithTitle:@(lux::charsetName((lux::Charset)i))];
        [self.to addItemWithTitle:@(lux::charsetName((lux::Charset)i))];
    }
    [self.to selectItemAtIndex:(int)lux::Charset::Unicode];
    [self.from selectItemAtIndex:(int)lux::Charset::TCVN3];
    [v addSubview:self.from]; [v addSubview:self.to];
    NSButton *go = [NSButton buttonWithTitle:@"Chuyển mã" target:self action:@selector(run:)];
    go.frame = NSMakeRect(245, 105, 100, 28); go.keyEquivalent = @"\r"; [v addSubview:go];
    NSButton *sw = [NSButton buttonWithTitle:@"Đảo" target:self action:@selector(swap:)];
    sw.frame = NSMakeRect(245, 72, 100, 28); [v addSubview:sw];
    [v addSubview:label(@"Chuyển nội dung bộ nhớ tạm (Clipboard).", NSMakeRect(16, 44, 330, 18))];
    self.status = label(@"", NSMakeRect(16, 16, 330, 18)); self.status.textColor = NSColor.secondaryLabelColor;
    [v addSubview:self.status];
    [w center];
    return self;
}
- (void)swap:(id)s {
    NSInteger a = self.from.indexOfSelectedItem; [self.from selectItemAtIndex:self.to.indexOfSelectedItem]; [self.to selectItemAtIndex:a];
}
- (void)run:(id)s {
    NSPasteboard *pb = NSPasteboard.generalPasteboard;
    NSString *in = [pb stringForType:NSPasteboardTypeString];
    if (!in.length) { self.status.stringValue = @"Bộ nhớ tạm đang trống."; return; }
    NSString *nfc = in.precomposedStringWithCanonicalMapping;
    std::u16string src((const char16_t *)[nfc cStringUsingEncoding:NSUTF16LittleEndianStringEncoding] ?: (const char16_t *)u"");
    std::u16string out;
    lux::Charset f = (lux::Charset)self.from.indexOfSelectedItem, t = (lux::Charset)self.to.indexOfSelectedItem;
    if (!lux::convert(src, f, t, out)) { self.status.stringValue = @"Chuyển mã thất bại."; return; }
    NSString *res = [NSString stringWithCharacters:(const unichar *)out.data() length:out.size()];
    [pb clearContents]; [pb setString:res forType:NSPasteboardTypeString];
    self.status.stringValue = @"Đã chuyển mã xong. Hãy dán (⌘V) vào nơi cần dùng.";
}
@end

#pragma mark - Ứng dụng và biểu tượng thanh menu

@interface AppDelegate : NSObject <NSApplicationDelegate, NSMenuDelegate>
@property(strong) NSStatusItem *item;
@property(strong) MainWindow *main;
@property(strong) PermWindow *perm;
@property(strong) Toolkit *toolkit;
@end

@implementation AppDelegate

static NSImage *iconFor(BOOL viet, BOOL active) {
    NSImage *img = [NSImage imageWithSize:NSMakeSize(24, 16) flipped:NO drawingHandler:^BOOL(NSRect r) {
        NSColor *bg = !active ? NSColor.systemGrayColor : viet ? [NSColor colorWithSRGBRed:0.86 green:0.15 blue:0.15 alpha:1]
                                                               : [NSColor colorWithSRGBRed:0.15 green:0.38 blue:0.88 alpha:1];
        [bg setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, 1, 0.5) xRadius:4.5 yRadius:4.5] fill];
        NSDictionary *a = @{NSFontAttributeName: [NSFont systemFontOfSize:11 weight:NSFontWeightHeavy], NSForegroundColorAttributeName: NSColor.whiteColor};
        NSString *s = !active ? @"!" : viet ? @"V" : @"E";
        NSSize sz = [s sizeWithAttributes:a];
        [s drawAtPoint:NSMakePoint((r.size.width - sz.width) / 2, (r.size.height - sz.height) / 2) withAttributes:a];
        return YES;
    }];
    [img setTemplate:NO];
    return img;
}

- (void)refreshAll {
    BOOL on = [Typer active];
    self.item.button.image = iconFor(Typer.shared.viet, on);
    self.item.button.toolTip = !on ? @"LuxKey: chưa có quyền gõ" : Typer.shared.viet ? @"LuxKey: tiếng Việt" : @"LuxKey: English";
    [self.main refresh];
    [self.perm refresh];
}

- (void)applicationDidFinishLaunching:(NSNotification *)n {
    [D() registerDefaults:@{kCharset: @0, kMethod: @0, kViet: @YES, kFree: @YES, kModern: @NO, kSpell: @YES,
        kRestore: @YES, kMacro: @NO, kMacroEn: @NO, kHotkey: @0, kStartup: @NO, kSound: @NO}];
    Typer.shared.viet = [D() boolForKey:kViet];
    [Typer.shared reloadSettings];
    applyStartup(); // làm mới đường dẫn LaunchAgent nếu có bật khởi động cùng macOS

    self.item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    NSMenu *menu = [NSMenu new]; menu.delegate = self; menu.autoenablesItems = NO;
    self.item.menu = menu;

    // Quay lại ứng dụng (ví dụ sau khi sửa bảng gõ tắt trong TextEdit) thì nạp lại cài đặt + gõ tắt.
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidBecomeActiveNotification object:nil queue:nil
                                                 usingBlock:^(NSNotification *) { [Typer.shared reloadSettings]; }];
    self.main = [MainWindow new];
    [NSNotificationCenter.defaultCenter addObserverForName:kStateChanged object:nil queue:nil usingBlock:^(NSNotification *) { [self refreshAll]; }];

    // Thử bắt phím ngay; nếu thiếu quyền thì tự xin và mở hướng dẫn.
    if (!AXIsProcessTrusted() || !CGPreflightListenEventAccess() || ![Typer.shared start]) {
        BOOL prompted = [D() boolForKey:@"permPrompted"];
        if (!prompted) {
            [D() setBool:YES forKey:@"permPrompted"];
            NSDictionary *o = @{(__bridge id)kAXTrustedCheckOptionPrompt: @YES};
            AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)o);
            CGRequestListenEventAccess();
            CGRequestPostEventAccess();
        }
        [self showPermissions];
    } else [self showMain];

    // Mỗi giây: tự nối lại bắt phím khi quyền vừa được cấp, và cập nhật giao diện.
    [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *) {
        if (![Typer active]) {
            if (gTap) CGEventTapEnable(gTap, true);
            else if (AXIsProcessTrusted() && CGPreflightListenEventAccess()) [Typer.shared start];
            if ([Typer active] && self.perm.window.visible) { [self.perm.window orderOut:nil]; [self showMain]; }
        }
        [self refreshAll];
    }];
    [self refreshAll];
}

#pragma mark Menu thanh trạng thái
- (void)menuNeedsUpdate:(NSMenu *)m {
    [m removeAllItems];
    BOOL on = [Typer active], viet = Typer.shared.viet;
    NSMenuItem *h = [m addItemWithTitle:on ? @"LuxKey đang hoạt động" : @"LuxKey chưa có quyền gõ" action:nil keyEquivalent:@""];
    h.enabled = NO;
    if (!on) { [self item:m title:@"Cấp quyền…" sel:@selector(showPermissions) tag:0 on:NO]; }
    [m addItem:NSMenuItem.separatorItem];
    [self item:m title:@"Tiếng Việt" sel:@selector(setViet) tag:0 on:viet];
    [self item:m title:@"English" sel:@selector(setEnglish) tag:0 on:!viet];
    [m addItem:NSMenuItem.separatorItem];
    NSMenu *mm = [NSMenu new];
    for (int i = 0; i < (int)lux::Method::Count; i++) [self item:mm title:@(lux::methodName((lux::Method)i)) sel:@selector(pickMethod:) tag:i on:[D() integerForKey:kMethod] == i];
    NSMenuItem *mi = [m addItemWithTitle:@"Kiểu gõ" action:nil keyEquivalent:@""]; mi.submenu = mm;
    NSMenu *cm = [NSMenu new];
    for (int i = 0; i < (int)lux::Charset::Count; i++) [self item:cm title:@(lux::charsetName((lux::Charset)i)) sel:@selector(pickCharset:) tag:i on:[D() integerForKey:kCharset] == i];
    NSMenuItem *ci = [m addItemWithTitle:@"Bảng mã" action:nil keyEquivalent:@""]; ci.submenu = cm;
    [self item:m title:@"Bật gõ tắt" sel:@selector(toggleMacro) tag:0 on:[D() boolForKey:kMacro]];
    [m addItem:NSMenuItem.separatorItem];
    [self item:m title:@"Bảng điều khiển…" sel:@selector(showMain) tag:0 on:NO];
    [self item:m title:@"Công cụ chuyển mã…" sel:@selector(showToolkit) tag:0 on:NO];
    [self item:m title:@"Giới thiệu LuxKey" sel:@selector(about:) tag:0 on:NO];
    [m addItem:NSMenuItem.separatorItem];
    NSMenuItem *q = [m addItemWithTitle:@"Thoát LuxKey" action:@selector(terminate:) keyEquivalent:@"q"]; q.target = NSApp;
}
- (NSMenuItem *)item:(NSMenu *)m title:(NSString *)t sel:(SEL)s tag:(NSInteger)tag on:(BOOL)on {
    NSMenuItem *i = [m addItemWithTitle:t action:s keyEquivalent:@""];
    i.target = self; i.tag = tag; i.state = on ? NSControlStateValueOn : NSControlStateValueOff;
    return i;
}
- (void)setViet { Typer.shared.viet = YES; [NSNotificationCenter.defaultCenter postNotificationName:kStateChanged object:nil]; }
- (void)setEnglish { Typer.shared.viet = NO; [NSNotificationCenter.defaultCenter postNotificationName:kStateChanged object:nil]; }
- (void)pickMethod:(NSMenuItem *)i { [D() setInteger:i.tag forKey:kMethod]; [Typer.shared reloadSettings]; [self refreshAll]; }
- (void)pickCharset:(NSMenuItem *)i { [D() setInteger:i.tag forKey:kCharset]; [Typer.shared reloadSettings]; [self refreshAll]; }
- (void)toggleMacro { [D() setBool:![D() boolForKey:kMacro] forKey:kMacro]; [Typer.shared reloadSettings]; [self refreshAll]; }

- (void)about:(id)s {
    NSDictionary *info = NSBundle.mainBundle.infoDictionary;
    NSAlert *a = [NSAlert new];
    a.messageText = [NSString stringWithFormat:@"LuxKey %@", info[@"CFBundleShortVersionString"] ?: @"1.0.0"];
    a.informativeText = @"Bộ gõ tiếng Việt cho macOS, giao diện theo UniKey bản Windows.\nLõi xử lý: UniKey (ukengine) của Phạm Kim Long.\nGiấy phép: GPL-2.0-or-later.";
    [NSApp activateIgnoringOtherApps:YES];
    [a runModal];
}
- (void)showMain { [NSApp activateIgnoringOtherApps:YES]; [self.main refresh]; [self.main showWindow:nil]; }
- (void)showPermissions { if (!self.perm) self.perm = [PermWindow new]; [NSApp activateIgnoringOtherApps:YES]; [self.perm refresh]; [self.perm showWindow:nil]; }
- (void)showToolkit { if (!self.toolkit) self.toolkit = [Toolkit new]; [NSApp activateIgnoringOtherApps:YES]; [self.toolkit showWindow:nil]; }
- (BOOL)applicationShouldHandleReopen:(NSApplication *)a hasVisibleWindows:(BOOL)f { [self showMain]; return YES; }
@end

int main(int argc, const char *argv[]) {
    if (argc > 1 && !strcmp(argv[1], "--selftest")) { // dùng cho CI: kiểm tra lõi đã liên kết đúng
        lux::Engine e; lux::Options o;
        e.configure(lux::Method::Telex, lux::Charset::Unicode, o);
        std::u16string out;
        for (char k : std::string("vieetj")) {
            lux::Result r = e.key((unsigned char)k, false, false);
            if (r.handled) { out.resize(out.size() - std::min<size_t>(out.size(), r.backspaces)); out += r.text; }
            else out += (char16_t)k;
        }
        std::string u = lux::toUtf8(out);
        printf("%s\n", u.c_str());
        return u == "việt" ? 0 : 1;
    }
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        app.activationPolicy = NSApplicationActivationPolicyAccessory;
        AppDelegate *d = [AppDelegate new];
        app.delegate = d;
        [app run];
    }
    return 0;
}
