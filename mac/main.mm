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
    *kExpanded = @"expanded", *kSound = @"sound";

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
static BOOL gCtrlShiftArmed;
static NSString *const kStateChanged = @"LuxKeyStateChanged";

static void postKey(CGKeyCode code, BOOL down) {
    CGEventRef e = CGEventCreateKeyboardEvent(NULL, code, down);
    CGEventSetIntegerValueField(e, kCGEventSourceUserData, kSelfTag);
    CGEventSetFlags(e, 0);
    CGEventPost(kCGSessionEventTap, e);
    CFRelease(e);
}

static void sendResult(const lux::Result &r) {
    for (int i = 0; i < r.backspaces; i++) { postKey(51, YES); postKey(51, NO); }
    const std::u16string &t = r.text;
    // Gửi theo từng đoạn nhỏ, mỗi đoạn là một sự kiện bàn phím chứa chuỗi Unicode.
    for (size_t i = 0; i < t.size(); i += 16) {
        size_t n = std::min<size_t>(16, t.size() - i);
        // Không cắt giữa cặp thay thế (surrogate).
        if (i + n < t.size() && t[i + n - 1] >= 0xD800 && t[i + n - 1] < 0xDC00) n--;
        for (int down = 1; down >= 0; down--) {
            CGEventRef e = CGEventCreateKeyboardEvent(NULL, 0, down);
            CGEventSetIntegerValueField(e, kCGEventSourceUserData, kSelfTag);
            CGEventKeyboardSetUnicodeString(e, n, (const UniChar *)t.data() + i);
            CGEventSetFlags(e, 0);
            CGEventPost(kCGSessionEventTap, e);
            CFRelease(e);
        }
    }
}

static CGEventRef tapCallback(CGEventTapProxy, CGEventType type, CGEventRef ev, void *) {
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
        sendResult(r);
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
    sendResult(r);
    if (r.passKey) { postKey((CGKeyCode)code, YES); postKey((CGKeyCode)code, NO); }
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
    // macOS mới yêu cầu thêm quyền "Giám sát đầu vào" và "gửi phím" ngoài Trợ năng.
    if (@available(macOS 10.15, *)) {
        if (!CGPreflightListenEventAccess()) CGRequestListenEventAccess();
        if (!CGPreflightPostEventAccess()) CGRequestPostEventAccess();
    }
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

#pragma mark - Cửa sổ chính (giống hộp thoại UniKey)

@interface MainWindow : NSWindowController
@property(strong) NSPopUpButton *charset, *method;
@property(strong) NSMutableDictionary<NSString *, NSButton *> *checks;
@property(strong) NSButton *expandBtn;
@property(strong) NSBox *optionsBox;
@property(strong) NSPopUpButton *hotkey;
@property(strong) NSTextField *statusLabel;
- (void)refreshStatus;
- (void)syncFromDefaults;
@end

@implementation MainWindow

static NSTextField *label(NSString *s, NSRect r) {
    NSTextField *t = [NSTextField labelWithString:s]; t.frame = r; return t;
}
static NSButton *check(NSString *title, NSRect r, NSString *key, id target, SEL action) {
    NSButton *b = [NSButton checkboxWithTitle:title target:target action:action]; b.frame = r;
    b.state = [D() boolForKey:key] ? NSControlStateValueOn : NSControlStateValueOff;
    return b;
}

- (instancetype)init {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 380, 232)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered defer:NO];
    w.title = @"LuxKey";
    self = [super initWithWindow:w];
    self.checks = [NSMutableDictionary new];
    NSView *v = w.contentView;

    // Khung "Điều khiển"
    NSBox *ctl = [[NSBox alloc] initWithFrame:NSMakeRect(10, 70, 250, 152)];
    ctl.title = @"Điều khiển";
    [v addSubview:ctl];
    NSView *c = ctl.contentView;
    [c addSubview:label(@"Bảng mã:", NSMakeRect(10, 92, 70, 18))];
    self.charset = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(82, 88, 150, 26) pullsDown:NO];
    for (int i = 0; i < (int)lux::Charset::Count; i++) [self.charset addItemWithTitle:@(lux::charsetName((lux::Charset)i))];
    [self.charset selectItemAtIndex:[D() integerForKey:kCharset]];
    self.charset.target = self; self.charset.action = @selector(changed:);
    [c addSubview:self.charset];
    [c addSubview:label(@"Kiểu gõ:", NSMakeRect(10, 58, 70, 18))];
    self.method = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(82, 54, 150, 26) pullsDown:NO];
    for (int i = 0; i < (int)lux::Method::Count; i++) [self.method addItemWithTitle:@(lux::methodName((lux::Method)i))];
    [self.method selectItemAtIndex:[D() integerForKey:kMethod]];
    self.method.target = self; self.method.action = @selector(changed:);
    [c addSubview:self.method];
    [c addSubview:label(@"Phím chuyển:", NSMakeRect(10, 24, 85, 18))];
    self.hotkey = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(98, 20, 134, 26) pullsDown:NO];
    [self.hotkey addItemsWithTitles:@[@"Ctrl + Shift", @"Option + Z"]];
    [self.hotkey selectItemAtIndex:[D() integerForKey:kHotkey]];
    self.hotkey.target = self; self.hotkey.action = @selector(changed:);
    [c addSubview:self.hotkey];

    // Các nút bên phải
    NSArray *btns = @[@[@"Đóng", @"closeWin:"], @[@"Kết thúc", @"quit:"], @[@"Mở rộng", @"expand:"], @[@"Hướng dẫn", @"help:"]];
    for (int i = 0; i < 4; i++) {
        NSButton *b = [NSButton buttonWithTitle:btns[i][0] target:self action:NSSelectorFromString(btns[i][1])];
        b.frame = NSMakeRect(272, 192 - i * 34, 98, 28);
        [v addSubview:b];
        if (i == 2) self.expandBtn = b;
        if (i == 0) b.keyEquivalent = @"\r";
    }
    self.statusLabel = label(@"", NSMakeRect(12, 44, 255, 18));
    [v addSubview:self.statusLabel];
    NSButton *perm = [NSButton buttonWithTitle:@"Cấp quyền…" target:self action:@selector(openPermissions:)];
    perm.frame = NSMakeRect(10, 12, 110, 26);
    [v addSubview:perm];
    NSButton *conv = [NSButton buttonWithTitle:@"Công cụ…" target:self action:@selector(openToolkit:)];
    conv.frame = NSMakeRect(272, 56, 98, 28);
    [v addSubview:conv];

    // Khung tùy chọn (hiện khi "Mở rộng")
    self.optionsBox = [[NSBox alloc] initWithFrame:NSMakeRect(10, 10, 360, 200)];
    self.optionsBox.title = @"Tùy chọn mở rộng";
    NSView *o = self.optionsBox.contentView;
    struct { NSString *t, *k; } items[] = {
        {@"Cho phép gõ tự do (bỏ dấu không theo thứ tự)", @"freeMarking"},
        {@"Bỏ dấu kiểu mới (oà, uý)", @"modern"},
        {@"Kiểm tra chính tả", @"spell"},
        {@"Tự khôi phục phím với từ sai", @"restore"},
        {@"Cho phép gõ tắt", @"macro"},
        {@"Gõ tắt cả khi tắt tiếng Việt", @"macroEn"},
        {@"Khởi động cùng macOS", @"startup"},
        {@"Phát âm thanh khi chuyển V/E", @"sound"},
    };
    for (int i = 0; i < 8; i++) {
        NSButton *b = check(items[i].t, NSMakeRect(12, 14 + (7 - i) * 22, 330, 20), items[i].k, self, @selector(changed:));
        b.identifier = items[i].k;
        [o addSubview:b];
        self.checks[items[i].k] = b;
    }
    NSButton *edit = [NSButton buttonWithTitle:@"Sửa bảng gõ tắt…" target:self action:@selector(editMacro:)];
    edit.frame = NSMakeRect(200, 14 + 7 * 22 - 2, 140, 24);
    [o addSubview:edit];
    self.optionsBox.frame = NSMakeRect(10, 10, 360, 200);
    self.optionsBox.autoresizingMask = NSViewMaxYMargin;
    [v addSubview:self.optionsBox];
    for (NSView *sv in v.subviews) if (sv != self.optionsBox) sv.autoresizingMask = NSViewMinYMargin; // bám mép trên
    [w center];
    [self setExpanded:[D() boolForKey:kExpanded] animate:NO];
    return self;
}

- (void)setExpanded:(BOOL)e animate:(BOOL)a {
    CGFloat contentH = e ? 232 + 210 : 232;
    NSRect f = [self.window frameRectForContentRect:NSMakeRect(0, 0, 380, contentH)];
    NSRect cur = self.window.frame;
    f.origin = NSMakePoint(cur.origin.x, cur.origin.y + cur.size.height - f.size.height); // giữ nguyên mép trên
    self.optionsBox.hidden = !e;
    [self.window setFrame:f display:YES animate:a];
    self.expandBtn.title = e ? @"Thu gọn" : @"Mở rộng";
    [D() setBool:e forKey:kExpanded];
}

- (void)refreshStatus {
    BOOL on = [Typer active];
    self.statusLabel.stringValue = on ? @"● Đang hoạt động" : @"○ Chưa có quyền gõ — bấm Cấp quyền";
    self.statusLabel.textColor = on ? NSColor.systemGreenColor : NSColor.systemRedColor;
}

- (void)openPermissions:(id)s {
    [Typer.shared start];
    NSAlert *a = [NSAlert new];
    a.messageText = @"Cấp quyền cho LuxKey";
    a.informativeText = @"Trong Cài đặt Hệ thống → Quyền riêng tư & Bảo mật, bật LuxKey ở cả hai mục: Trợ năng và Giám sát đầu vào.\n\nNếu LuxKey đã được bật mà vẫn không gõ được (thường sau khi cài bản mới): chọn LuxKey, bấm dấu −, rồi thêm lại bằng dấu +, sau đó mở lại LuxKey.";
    [a addButtonWithTitle:@"Mở mục Trợ năng"];
    [a addButtonWithTitle:@"Mở mục Giám sát đầu vào"];
    [a addButtonWithTitle:@"Đóng"];
    NSModalResponse r = [a runModal];
    NSString *u = r == NSAlertFirstButtonReturn ? @"Privacy_Accessibility" : r == NSAlertSecondButtonReturn ? @"Privacy_ListenEvent" : nil;
    if (u) [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:[@"x-apple.systempreferences:com.apple.preference.security?" stringByAppendingString:u]]];
}

- (void)expand:(id)s { [self setExpanded:![D() boolForKey:kExpanded] animate:YES]; }
- (void)closeWin:(id)s { [self.window orderOut:nil]; }
- (void)quit:(id)s { [NSApp terminate:nil]; }
- (void)help:(id)s {
    NSAlert *a = [NSAlert new];
    a.messageText = @"Hướng dẫn nhanh";
    a.informativeText = @"• Ctrl+Shift (hoặc Option+Z): chuyển Việt/Anh.\n• Biểu tượng V/E trên thanh menu: bấm để đổi, bấm phải để mở bảng điều khiển.\n• Telex: aa â, aw ă, ee ê, oo ô, ow ơ, uw ư, dd đ; s f r x j = sắc huyền hỏi ngã nặng; z xóa dấu.\n• VNI: 6 mũ, 7 móc, 8 trăng, 9 đ; 1-5 dấu.\n• Lần đầu cần cấp quyền Trợ năng và Giám sát đầu vào trong Cài đặt Hệ thống > Quyền riêng tư & Bảo mật.";
    [a runModal];
}

- (void)changed:(id)s {
    NSUserDefaults *d = D();
    [d setInteger:self.charset.indexOfSelectedItem forKey:kCharset];
    [d setInteger:self.method.indexOfSelectedItem forKey:kMethod];
    [d setInteger:self.hotkey.indexOfSelectedItem forKey:kHotkey];
    for (NSString *k in self.checks) [d setBool:self.checks[k].state == NSControlStateValueOn forKey:k];
    applyStartup();
    [Typer.shared reloadSettings];
}

// Đồng bộ giao diện với NSUserDefaults (khi đổi bảng mã / kiểu gõ từ menu).
- (void)syncFromDefaults {
    NSUserDefaults *d = D();
    NSInteger cs = [d integerForKey:kCharset], me = [d integerForKey:kMethod], hk = [d integerForKey:kHotkey];
    if (cs < 0 || cs >= (NSInteger)lux::Charset::Count) cs = 0;
    if (me < 0 || me >= (NSInteger)lux::Method::Count) me = 0;
    if (hk < 0 || hk > 1) hk = 0;
    [self.charset selectItemAtIndex:cs];
    [self.method selectItemAtIndex:me];
    [self.hotkey selectItemAtIndex:hk];
    for (NSString *k in self.checks) self.checks[k].state = [d boolForKey:k] ? NSControlStateValueOn : NSControlStateValueOff;
    [self setExpanded:[d boolForKey:kExpanded] animate:NO];
}

- (void)editMacro:(id)s {
    NSString *p = macroPath();
    if (![NSFileManager.defaultManager fileExistsAtPath:p])
        [@"\xEF\xBB\xBF;DO NOT DELETE THIS LINE*** version=1 ***\nvn:Việt Nam\n" writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:p]];
}

- (void)openToolkit:(id)s { [(id)NSApp.delegate performSelector:@selector(showToolkit)]; }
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

@interface AppDelegate : NSObject <NSApplicationDelegate>
@property(strong) NSStatusItem *item;
@property(strong) MainWindow *main;
@property(strong) Toolkit *toolkit;
@end

@implementation AppDelegate

static NSImage *iconFor(BOOL viet, BOOL active) {
    NSImage *img = [NSImage imageWithSize:NSMakeSize(20, 16) flipped:NO drawingHandler:^BOOL(NSRect r) {
        NSColor *bg = !active ? NSColor.systemGrayColor : viet ? [NSColor colorWithSRGBRed:0.80 green:0.10 blue:0.10 alpha:1]
                           : [NSColor colorWithSRGBRed:0.12 green:0.30 blue:0.75 alpha:1];
        [bg setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(r, 1, 0) xRadius:3 yRadius:3] fill];
        NSDictionary *a = @{NSFontAttributeName: [NSFont boldSystemFontOfSize:12], NSForegroundColorAttributeName: NSColor.whiteColor};
        NSString *s = !active ? @"!" : viet ? @"V" : @"E";
        NSSize sz = [s sizeWithAttributes:a];
        [s drawAtPoint:NSMakePoint((r.size.width - sz.width) / 2, (r.size.height - sz.height) / 2) withAttributes:a];
        return YES;
    }];
    [img setTemplate:NO];
    return img;
}

- (void)refreshIcon {
    BOOL on = [Typer active];
    self.item.button.image = iconFor(Typer.shared.viet, on);
    self.item.button.toolTip = !on ? @"LuxKey: CHƯA có quyền gõ. Bấm để xem hướng dẫn." : Typer.shared.viet ? @"LuxKey: tiếng Việt" : @"LuxKey: tiếng Anh";
    [self.main refreshStatus];
}

- (void)applicationDidFinishLaunching:(NSNotification *)n {
    [D() registerDefaults:@{kCharset: @0, kMethod: @0, kViet: @YES, kFree: @YES, kModern: @NO, kSpell: @YES,
        kRestore: @YES, kMacro: @NO, kMacroEn: @NO, kHotkey: @0, kStartup: @NO, kExpanded: @NO, kSound: @NO}];
    Typer.shared.viet = [D() boolForKey:kViet];
    [Typer.shared reloadSettings];
    [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *) {
        if (![Typer active]) { if (gTap) CGEventTapEnable(gTap, true); else if (AXIsProcessTrusted()) [Typer.shared start]; }
        [self refreshIcon];
    }];

    NSDictionary *opts = @{(__bridge id)kAXTrustedCheckOptionPrompt: @YES};
    BOOL trusted = AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)opts);
    if (!(trusted && [Typer.shared start])) [self waitForPermission];

    applyStartup(); // làm mới đường dẫn LaunchAgent nếu có bật khởi động cùng macOS

    self.item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    self.item.button.target = self;
    self.item.button.action = @selector(statusClicked:);
    [self.item.button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
    [self refreshIcon];
    [NSNotificationCenter.defaultCenter addObserverForName:kStateChanged object:nil queue:nil usingBlock:^(NSNotification *) { [self refreshIcon]; }];
    // Quay lại ứng dụng (ví dụ sau khi sửa bảng gõ tắt trong TextEdit) thì nạp lại cài đặt + gõ tắt.
    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidBecomeActiveNotification object:nil queue:nil
                                                 usingBlock:^(NSNotification *) { [Typer.shared reloadSettings]; }];

    self.main = [MainWindow new];
    [self refreshIcon];
    BOOL first = ![D() boolForKey:@"launched"];
    [D() setBool:YES forKey:@"launched"];
    if (first || ![Typer active]) [self showMain];
}

- (void)waitForPermission { /* bộ đếm giờ 1 giây ở applicationDidFinishLaunching sẽ thử lại */ }

static NSMenuItem *addItem(NSMenu *m, NSString *title, SEL action, id target, NSString *key) {
    NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key ?: @""];
    i.target = target;
    [m addItem:i];
    return i;
}

- (void)statusClicked:(id)s {
    NSEvent *e = NSApp.currentEvent;
    if (![Typer active]) { [self showMain]; [Typer.shared start]; [self refreshIcon]; return; }
    if (e.type == NSEventTypeRightMouseUp || (e.modifierFlags & NSEventModifierFlagControl)) {
        NSUserDefaults *d = D();
        NSMenu *m = [NSMenu new];
        [m setAutoenablesItems:NO];
        addItem(m, Typer.shared.viet ? @"Chuyển sang tiếng Anh (E)" : @"Chuyển sang tiếng Việt (V)", @selector(toggleViet), self, @"");
        [m addItem:NSMenuItem.separatorItem];

        // Chọn nhanh bảng mã
        NSMenuItem *csItem = [[NSMenuItem alloc] initWithTitle:@"Bảng mã" action:nil keyEquivalent:@""];
        NSMenu *csMenu = [NSMenu new];
        NSInteger curCs = [d integerForKey:kCharset];
        for (int i = 0; i < (int)lux::Charset::Count; i++) {
            NSMenuItem *it = addItem(csMenu, @(lux::charsetName((lux::Charset)i)), @selector(setCharsetFromMenu:), self, @"");
            it.tag = i;
            it.state = (i == curCs) ? NSControlStateValueOn : NSControlStateValueOff;
        }
        csItem.submenu = csMenu;
        [m addItem:csItem];

        // Chọn nhanh kiểu gõ
        NSMenuItem *meItem = [[NSMenuItem alloc] initWithTitle:@"Kiểu gõ" action:nil keyEquivalent:@""];
        NSMenu *meMenu = [NSMenu new];
        NSInteger curMe = [d integerForKey:kMethod];
        for (int i = 0; i < (int)lux::Method::Count; i++) {
            NSMenuItem *it = addItem(meMenu, @(lux::methodName((lux::Method)i)), @selector(setMethodFromMenu:), self, @"");
            it.tag = i;
            it.state = (i == curMe) ? NSControlStateValueOn : NSControlStateValueOff;
        }
        meItem.submenu = meMenu;
        [m addItem:meItem];

        [m addItem:NSMenuItem.separatorItem];
        addItem(m, @"Bảng điều khiển…", @selector(showMain), self, @"");
        addItem(m, @"Công cụ chuyển mã…", @selector(showToolkit), self, @"");
        addItem(m, @"Giới thiệu LuxKey", @selector(about:), self, @"");
        [m addItem:NSMenuItem.separatorItem];
        addItem(m, @"Kết thúc LuxKey", @selector(terminate:), NSApp, @"q");
        [NSMenu popUpContextMenu:m withEvent:e forView:self.item.button];
    } else [self toggleViet];
}

- (void)setCharsetFromMenu:(NSMenuItem *)s {
    [D() setInteger:s.tag forKey:kCharset];
    [Typer.shared reloadSettings];
    [self.main syncFromDefaults];
}
- (void)setMethodFromMenu:(NSMenuItem *)s {
    [D() setInteger:s.tag forKey:kMethod];
    [Typer.shared reloadSettings];
    [self.main syncFromDefaults];
}
- (void)about:(id)s {
    NSDictionary *info = NSBundle.mainBundle.infoDictionary;
    NSAlert *a = [NSAlert new];
    a.messageText = [NSString stringWithFormat:@"LuxKey %@", info[@"CFBundleShortVersionString"] ?: @"1.0.0"];
    a.informativeText = @"Bộ gõ tiếng Việt cho macOS, giao diện theo UniKey bản Windows.\n"
                        @"Lõi xử lý: UniKey (ukengine) của Phạm Kim Long.\n"
                        @"Giấy phép: GPL-2.0-or-later.";
    [NSApp activateIgnoringOtherApps:YES];
    [a runModal];
}

- (void)toggleViet { [Typer.shared toggle]; }
- (void)showMain { [NSApp activateIgnoringOtherApps:YES]; [self.main showWindow:nil]; }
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
