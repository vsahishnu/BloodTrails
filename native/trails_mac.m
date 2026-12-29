#import "trails_mac.h"
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#include <fcntl.h>
#include <sqlite3.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

static const NSUInteger kMaxBytes = 64u * 1024u * 1024u;
static NSString *const kOwnType = @"app.bloodtrails.self";
static NSString *const kPopupTitle = @"BloodTrails";

static NSData *g_slot[BT_SLOTS];

static void slot_set(uint64_t slot, NSData *data) {
    g_slot[slot] = data.length <= kMaxBytes ? data : nil;
}

static void slot_text(uint64_t slot, NSString *text) {
    slot_set(slot, [text dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES]);
}

static NSString *text_of(const uint8_t *p, size_t len) {
    if (!p || !len) return @"";
    return [[NSString alloc] initWithBytes:p length:len encoding:NSUTF8StringEncoding] ?: @"";
}

uint64_t bt_slot_len(uint64_t slot) { return slot < BT_SLOTS ? g_slot[slot].length : 0; }

uint64_t bt_slot_copy(uint64_t slot, uint8_t *out, size_t cap) {
    if (slot >= BT_SLOTS || !out) return 0;
    NSData *d = g_slot[slot];
    if (!d.length || d.length > cap) return 0;
    memcpy(out, d.bytes, d.length);
    return d.length;
}

#pragma mark - Startup

// Takes the lock for the life of the process, so a second copy cannot poll the same clipboard.
static BOOL hold(NSString *path) {
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return NO;
    if (flock(fd, LOCK_EX | LOCK_NB) == 0) return YES;
    close(fd);
    return NO;
}

// Up to 0.1 the history lived in Application Support. The database goes last, so an interrupted
// move carries on at the next start.
static int32_t move_old_data(NSString *to) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *base = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    NSString *from = [base stringByAppendingPathComponent:@"BloodTrails"];
    NSString *db = [from stringByAppendingPathComponent:@"trails.db"];
    if (![fm fileExistsAtPath:db] || [fm fileExistsAtPath:[to stringByAppendingPathComponent:@"trails.db"]]) return 0;
    if (!hold([from stringByAppendingPathComponent:@"lock"])) return 1;
    for (NSString *name in @[ @"images", @"trails.db-shm", @"trails.db-wal", @"trails.db" ]) {
        NSString *src = [from stringByAppendingPathComponent:name];
        if ([fm fileExistsAtPath:src] && ![fm moveItemAtPath:src toPath:[to stringByAppendingPathComponent:name] error:nil]) return -1;
    }
    [fm removeItemAtPath:from error:nil];
    return 0;
}

int32_t bt_init(const uint8_t *dir, size_t len) {
    @autoreleasepool {
        umask(077);
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *path = text_of(dir, len);
        BOOL usual = path.length == 0;
        if (usual) {
            NSString *config = NSProcessInfo.processInfo.environment[@"XDG_CONFIG_HOME"];
            if (!config.isAbsolutePath) config = [NSHomeDirectory() stringByAppendingPathComponent:@".config"];
            path = [config stringByAppendingPathComponent:@"bloodtrails"];
        }
        if (![fm createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil]) return -1;
        if (chmod(path.fileSystemRepresentation, 0700) != 0) return -1;
        if (!hold(path)) return 1;
        if (usual) {
            int32_t moved = move_old_data(path);
            if (moved != 0) return moved;
        }
        NSString *images = [path stringByAppendingPathComponent:@"images"];
        if (![fm createDirectoryAtPath:images withIntermediateDirectories:YES attributes:nil error:nil]) return -1;
        if (chmod(images.fileSystemRepresentation, 0700) != 0) return -1;
        // What config.json and pins/ don't cover stays out of Git unless the user edits this file.
        NSString *ignore = [path stringByAppendingPathComponent:@".gitignore"];
        NSString *old = [NSString stringWithContentsOfFile:ignore encoding:NSUTF8StringEncoding error:nil];
        if (![fm fileExistsAtPath:ignore] || [old isEqualToString:@"trails.db-shm\ntrails.db-wal\n"])
            [@"# The history. Settings, groups and pins are in config.json and pins/.\ntrails.db*\nimages/\nconfig.broken.json\n" writeToFile:ignore atomically:YES encoding:NSUTF8StringEncoding error:nil];
        slot_text(BT_DIR, path);
        // Inside the app the art sits in Resources; a bare binary finds it in the source folder.
        NSString *res = NSBundle.mainBundle.resourcePath;
        if (![fm fileExistsAtPath:[res stringByAppendingPathComponent:@"art"]])
            res = [fm.currentDirectoryPath stringByAppendingPathComponent:@"assets"];
        slot_text(BT_RES, res);
        return 0;
    }
}

int32_t bt_open(const uint8_t *target, size_t len, uint64_t is_file) {
    @autoreleasepool {
        NSString *t = text_of(target, len);
        if (is_file) return [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:t]] ? 1 : 0;
        if ([t containsString:@"@"] && ![t containsString:@":"]) t = [@"mailto:" stringByAppendingString:t];
        else if ([t.lowercaseString hasPrefix:@"www."]) t = [@"https://" stringByAppendingString:t];
        NSURL *url = [NSURL URLWithString:t];
        // Copied text must not be able to start any app that registered a scheme.
        if (![@[ @"http", @"https", @"mailto" ] containsObject:url.scheme.lowercaseString ?: @""]) return 0;
        return [NSWorkspace.sharedWorkspace openURL:url] ? 1 : 0;
    }
}

#pragma mark - Pasteboard

int64_t bt_pb_change_count(void) {
    @autoreleasepool { return NSPasteboard.generalPasteboard.changeCount; }
}

int32_t bt_pb_access(void) {
    @autoreleasepool {
        if (@available(macOS 15.4, *)) return (int32_t)NSPasteboard.generalPasteboard.accessBehavior;
        return 2;
    }
}

int32_t bt_pb_types(void) {
    @autoreleasepool {
        @try {
            NSPasteboard *pb = NSPasteboard.generalPasteboard;
            slot_text(BT_TYPES, [pb.types componentsJoinedByString:@"\n"]);
            NSRunningApplication *app = NSWorkspace.sharedWorkspace.frontmostApplication;
            slot_text(BT_APP, app.localizedName ?: @"");
            slot_text(BT_APP_ID, app.bundleIdentifier ?: @"");
            return pb.types.count ? 1 : 0;
        } @catch (__unused NSException *e) {
            return 0;
        }
    }
}

static NSData *png_of(NSPasteboard *pb) {
    NSData *png = [pb dataForType:NSPasteboardTypePNG];
    if (png.length) return png;
    NSData *tiff = [pb dataForType:NSPasteboardTypeTIFF];
    if (!tiff.length || tiff.length > 2 * kMaxBytes) return nil;
    return [[NSBitmapImageRep imageRepWithData:tiff] representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

int32_t bt_pb_read(void) {
    @autoreleasepool {
        for (uint64_t i = BT_TEXT; i <= BT_FILES; i++) g_slot[i] = nil;
        @try {
            NSPasteboard *pb = NSPasteboard.generalPasteboard;
            NSArray<NSURL *> *urls = [pb readObjectsForClasses:@[ NSURL.class ] options:@{NSPasteboardURLReadingFileURLsOnlyKey : @YES}];
            if (urls.count) {
                NSMutableArray<NSString *> *paths = [NSMutableArray array];
                for (NSURL *u in urls)
                    if (u.path.length) [paths addObject:u.path];
                slot_text(BT_FILES, [paths componentsJoinedByString:@"\n"]);
                return g_slot[BT_FILES].length ? 1 : 0;
            }
            NSString *text = [pb stringForType:NSPasteboardTypeString];
            if (text.length) {
                slot_text(BT_TEXT, text);
                slot_set(BT_RTF, [pb dataForType:NSPasteboardTypeRTF]);
                slot_set(BT_HTML, [pb dataForType:NSPasteboardTypeHTML]);
                return g_slot[BT_TEXT].length ? 1 : 0;
            }
            slot_set(BT_PNG, png_of(pb));
            return g_slot[BT_PNG].length ? 1 : 0;
        } @catch (__unused NSException *e) {
            return 0;
        }
    }
}

static NSMutableDictionary<NSNumber *, NSData *> *g_out;

void bt_pb_begin(void) { g_out = [NSMutableDictionary dictionary]; }

void bt_pb_put(uint64_t slot, const uint8_t *data, size_t len) {
    if (slot > BT_FILES || !data || !len) return;
    g_out[@(slot)] = [NSData dataWithBytes:data length:len];
}

int64_t bt_pb_commit(void) {
    @autoreleasepool {
        NSDictionary<NSNumber *, NSData *> *out = g_out;
        g_out = nil;
        if (!out.count) return -1;
        @try {
            NSPasteboard *pb = NSPasteboard.generalPasteboard;
            NSMutableArray<NSPasteboardItem *> *items = [NSMutableArray array];
            NSData *files = out[@(BT_FILES)];
            if (files) {
                NSString *list = [[NSString alloc] initWithData:files encoding:NSUTF8StringEncoding];
                for (NSString *path in [list componentsSeparatedByString:@"\n"]) {
                    if (!path.length) continue;
                    NSPasteboardItem *it = [NSPasteboardItem new];
                    [it setString:[NSURL fileURLWithPath:path].absoluteString forType:NSPasteboardTypeFileURL];
                    [items addObject:it];
                }
            } else {
                NSPasteboardItem *it = [NSPasteboardItem new];
                NSDictionary<NSNumber *, NSPasteboardType> *types = @{
                    @(BT_TEXT) : NSPasteboardTypeString,
                    @(BT_RTF) : NSPasteboardTypeRTF,
                    @(BT_HTML) : NSPasteboardTypeHTML,
                    @(BT_PNG) : NSPasteboardTypePNG,
                };
                for (NSNumber *slot in types)
                    if (out[slot]) [it setData:out[slot] forType:types[slot]];
                [items addObject:it];
            }
            if (!items.count) return -1;
            [items.firstObject setString:@"1" forType:kOwnType];
            [pb clearContents];
            return [pb writeObjects:items] ? pb.changeCount : -1;
        } @catch (__unused NSException *e) {
            return -1;
        }
    }
}

#pragma mark - Images

// The size as width << 32 | height, or 0. Leaves the slots alone, so any thread may call it.
static uint64_t pixels_of(CGImageRef img, NSData **out) {
    if (!img) return 0;
    size_t w = CGImageGetWidth(img), h = CGImageGetHeight(img);
    if (!w || !h || w > 4096 || h > 4096) return 0;
    NSMutableData *buf = [NSMutableData dataWithLength:w * h * 4];
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef cg = CGBitmapContextCreate(buf.mutableBytes, w, h, 8, w * 4, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!cg) return 0;
    CGContextDrawImage(cg, CGRectMake(0, 0, w, h), img);
    CGContextRelease(cg);
    // CoreGraphics only draws premultiplied; Blood's image upload expects straight alpha.
    uint8_t *p = buf.mutableBytes;
    for (size_t i = 0; i < w * h; i++, p += 4) {
        uint32_t a = p[3];
        if (a == 0 || a == 255) continue;
        for (int c = 0; c < 3; c++) p[c] = (uint8_t)MIN(255u, (p[c] * 255u + a / 2) / a);
    }
    *out = buf;
    return ((uint64_t)w << 32) | h;
}

static uint64_t thumb_of(NSString *path, uint64_t max, NSData **out) {
    if (!path.length) return 0;
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
    if (!src) return 0;
    NSDictionary *opts = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
        (id)kCGImageSourceCreateThumbnailWithTransform : @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize : @(max),
    };
    CGImageRef img = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)opts);
    CFRelease(src);
    uint64_t size = pixels_of(img, out);
    if (img) CGImageRelease(img);
    return size;
}

uint64_t bt_thumb_file(const uint8_t *path, size_t len, uint64_t max) {
    @autoreleasepool {
        NSData *px = nil;
        uint64_t size = thumb_of(text_of(path, len), max, &px);
        slot_set(BT_PIXELS, px);
        return size;
    }
}

#pragma mark - Pictures in the background

static NSOperationQueue *g_work;
static NSMutableSet<NSNumber *> *g_busy; // started and not collected yet; also the lock
static NSMutableArray<NSArray *> *g_done; // id, size, pixels
static int g_work_pipe[2] = {-1, -1};
static uint64_t g_done_size;

int32_t bt_thumbs_open(void) {
    if (g_work) return g_work_pipe[0];
    if (pipe(g_work_pipe) != 0) return -1;
    for (int i = 0; i < 2; i++) {
        fcntl(g_work_pipe[i], F_SETFL, O_NONBLOCK);
        fcntl(g_work_pipe[i], F_SETFD, FD_CLOEXEC);
    }
    g_busy = [NSMutableSet new];
    g_done = [NSMutableArray new];
    g_work = [NSOperationQueue new];
    g_work.maxConcurrentOperationCount = 4;
    g_work.qualityOfService = NSQualityOfServiceUserInitiated;
    return g_work_pipe[0];
}

void bt_thumbs_forget(void) { [g_work cancelAllOperations]; }

void bt_thumbs_ask(int64_t clip, const uint8_t *path, size_t len, uint64_t max) {
    @autoreleasepool {
        NSString *p = text_of(path, len);
        NSNumber *key = @(clip);
        [g_work addOperationWithBlock:^{
            @synchronized(g_busy) {
                if ([g_busy containsObject:key]) return;
                [g_busy addObject:key];
            }
            NSData *px = nil;
            uint64_t size = thumb_of(p, max, &px);
            @synchronized(g_busy) { [g_done addObject:@[ key, @(size), px ?: NSData.data ]]; }
            (void)write(g_work_pipe[1], "", 1);
        }];
    }
}

int64_t bt_thumbs_next(void) {
    @autoreleasepool {
        if (!g_work) return -1;
        // Emptied before looking, so a picture finished right after still wakes the loop.
        uint8_t sink[64];
        while (read(g_work_pipe[0], sink, sizeof sink) > 0) {}
        NSArray *hit;
        @synchronized(g_busy) {
            hit = g_done.firstObject;
            if (!hit) return -1;
            [g_done removeObjectAtIndex:0];
            [g_busy removeObject:hit[0]];
        }
        g_done_size = [hit[1] unsignedLongLongValue];
        slot_set(BT_PIXELS, hit[2]);
        return [hit[0] longLongValue];
    }
}

uint64_t bt_thumbs_size(void) { return g_done_size; }

uint64_t bt_image_size(const uint8_t *data, size_t len) {
    @autoreleasepool {
        if (!data || !len) return 0;
        NSData *d = [NSData dataWithBytes:data length:len];
        CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)d, NULL);
        if (!src) return 0;
        NSDictionary *props = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(src, 0, NULL));
        CFRelease(src);
        uint64_t w = [props[(id)kCGImagePropertyPixelWidth] unsignedLongLongValue];
        uint64_t h = [props[(id)kCGImagePropertyPixelHeight] unsignedLongLongValue];
        return (w << 32) | (h & 0xffffffffu);
    }
}

#pragma mark - Permissions and pasting

// AXIsProcessTrusted can answer yes for a helper of a trusted app that still may not post keys.
int32_t bt_ax_trusted(void) { return AXIsProcessTrusted() && CGPreflightPostEventAccess() ? 1 : 0; }

void bt_ax_prompt(void) {
    @autoreleasepool {
        (void)AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef) @{(__bridge id)kAXTrustedCheckOptionPrompt : @YES});
    }
}

int32_t bt_paste(void) {
    if (!bt_ax_trusted()) return 0;
    // A private source ignores the Option key the user may still be holding from the shortcut.
    CGEventSourceRef src = CGEventSourceCreate(kCGEventSourceStatePrivate);
    CGEventRef down = CGEventCreateKeyboardEvent(src, 9, true);
    CGEventRef up = CGEventCreateKeyboardEvent(src, 9, false);
    int32_t ok = down && up;
    if (ok) {
        CGEventSetFlags(down, kCGEventFlagMaskCommand);
        CGEventSetFlags(up, kCGEventFlagMaskCommand);
        CGEventPost(kCGSessionEventTap, down);
        CGEventPost(kCGSessionEventTap, up);
    }
    if (down) CFRelease(down);
    if (up) CFRelease(up);
    if (src) CFRelease(src);
    return ok;
}

void bt_open_privacy(uint64_t page) {
    @autoreleasepool {
        NSString *anchor = page == 0 ? @"Privacy_Accessibility" : @"Privacy_Pasteboard";
        NSString *url = [@"x-apple.systempreferences:com.apple.preference.security?" stringByAppendingString:anchor];
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:url]];
    }
}

void bt_reveal(const uint8_t *path, size_t len) {
    @autoreleasepool {
        NSString *p = text_of(path, len);
        if (p.length) [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[ [NSURL fileURLWithPath:p] ]];
    }
}

// A launch agent, not SMAppService: that one ties the app to its signature, and an ad hoc signature
// changes with every build, after which macOS refuses to register the app again.
static NSString *agent_path(void) {
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/LaunchAgents/app.bloodtrails.plist"];
}

int32_t bt_login_get(void) {
    @autoreleasepool {
        NSDictionary *agent = [NSDictionary dictionaryWithContentsOfFile:agent_path()];
        return [agent[@"ProgramArguments"] isEqual:@[ NSBundle.mainBundle.executablePath ?: @"" ]] ? 1 : 0;
    }
}

int32_t bt_login_set(uint64_t on) {
    @autoreleasepool {
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *path = agent_path();
        if (!on) return ![fm fileExistsAtPath:path] || [fm removeItemAtPath:path error:nil] ? 1 : 0;
        // A bare binary finds its art in the folder it is started from, which at login is another one.
        if (![NSBundle.mainBundle.bundlePath hasSuffix:@".app"]) return 0;
        NSDictionary *agent = @{
            @"Label" : @"app.bloodtrails",
            @"ProgramArguments" : @[ NSBundle.mainBundle.executablePath ],
            @"AssociatedBundleIdentifiers" : @"app.bloodtrails",
            @"LimitLoadToSessionType" : @"Aqua",
            @"ProcessType" : @"Interactive",
            @"RunAtLoad" : @YES,
        };
        [fm createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:agent format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
        return [data writeToFile:path atomically:YES] ? 1 : 0;
    }
}

#pragma mark - Menu bar

@interface TrailsTray : NSObject
@property(nonatomic, strong) NSStatusItem *item;
@property(nonatomic, strong) NSMenu *menu;
@property(nonatomic, strong) NSMenuItem *note;
@property(nonatomic, strong) NSMenuItem *pause;
@property(nonatomic, strong) NSMenuItem *skip;
@end

static TrailsTray *g_tray;
static int g_pipe[2] = {-1, -1};

static void tray_push(uint8_t action) {
    if (g_pipe[1] >= 0) (void)write(g_pipe[1], &action, 1);
}

@implementation TrailsTray
- (void)clicked:(id)sender {
    (void)sender;
    NSEvent *e = NSApp.currentEvent;
    NSEventModifierFlags m = e.modifierFlags;
    if (e.type == NSEventTypeRightMouseUp || (m & NSEventModifierFlagControl)) {
        // Attached only while it is open, so a plain click keeps reaching this method.
        self.item.menu = self.menu;
        [self.item.button performClick:nil];
        self.item.menu = nil;
    } else if ((m & NSEventModifierFlagOption) && (m & NSEventModifierFlagShift)) {
        tray_push(BT_TRAY_SKIP);
    } else if (m & NSEventModifierFlagOption) {
        tray_push(BT_TRAY_PAUSE);
    } else {
        tray_push(BT_TRAY_OPEN);
    }
}
- (void)picked:(NSMenuItem *)it {
    tray_push((uint8_t)it.tag);
}
@end

static NSMenuItem *tray_item(NSString *title, NSInteger tag) {
    NSMenuItem *it = [[NSMenuItem alloc] initWithTitle:title action:@selector(picked:) keyEquivalent:@""];
    it.target = g_tray;
    it.tag = tag;
    [g_tray.menu addItem:it];
    return it;
}

int32_t bt_tray_open(void) {
    @autoreleasepool {
        if (g_tray) return g_pipe[0];
        if (pipe(g_pipe) != 0) return -1;
        for (int i = 0; i < 2; i++) {
            fcntl(g_pipe[i], F_SETFL, O_NONBLOCK);
            fcntl(g_pipe[i], F_SETFD, FD_CLOEXEC);
        }
        g_tray = [TrailsTray new];
        g_tray.menu = [NSMenu new];
        g_tray.note = [[NSMenuItem alloc] initWithTitle:@"" action:nil keyEquivalent:@""];
        [g_tray.menu addItem:g_tray.note];
        tray_item(@"Open BloodTrails", BT_TRAY_OPEN);
        g_tray.pause = tray_item(@"Pause", BT_TRAY_PAUSE);
        g_tray.skip = tray_item(@"Ignore Next Copy", BT_TRAY_SKIP);
        [g_tray.menu addItem:NSMenuItem.separatorItem];
        tray_item(@"Clear Unpinned History", BT_TRAY_CLEAR);
        tray_item(@"Settings…", BT_TRAY_SETTINGS);
        [g_tray.menu addItem:NSMenuItem.separatorItem];
        tray_item(@"Quit BloodTrails", BT_TRAY_QUIT);

        g_tray.item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
        NSStatusBarButton *b = g_tray.item.button;
        b.target = g_tray;
        b.action = @selector(clicked:);
        [b sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
        bt_tray_state(0, 0, NULL, 0);
        return g_pipe[0];
    }
}

int32_t bt_tray_next(void) {
    uint8_t action = 0;
    return g_pipe[0] >= 0 && read(g_pipe[0], &action, 1) == 1 ? action : 0;
}

void bt_tray_state(uint64_t paused, uint64_t skip, const uint8_t *note, size_t len) {
    @autoreleasepool {
        if (!g_tray) return;
        NSImage *img = [NSImage imageWithSystemSymbolName:paused ? @"drop" : @"drop.fill" accessibilityDescription:@"BloodTrails"];
        img.template = YES;
        g_tray.item.button.image = img;
        g_tray.item.button.appearsDisabled = paused || skip;
        g_tray.pause.state = paused ? NSControlStateValueOn : NSControlStateValueOff;
        g_tray.skip.state = skip ? NSControlStateValueOn : NSControlStateValueOff;
        NSString *text = text_of(note, len);
        g_tray.note.title = text;
        g_tray.note.hidden = text.length == 0;
        g_tray.item.button.toolTip = text.length ? text : (paused ? @"BloodTrails is paused" : @"BloodTrails");
    }
}

#pragma mark - Popup placement

static NSWindow *popup(void) {
    for (NSWindow *w in NSApp.windows)
        if ([w isKindOfClass:NSPanel.class] && [w.title isEqualToString:kPopupTitle]) return w;
    return nil;
}

void bt_place(uint64_t mode, double left, double top, double right, double bottom) {
    @autoreleasepool {
        NSWindow *win = popup();
        if (mode == 2 || !win) return;
        NSPoint mouse = NSEvent.mouseLocation;
        NSScreen *screen = NSScreen.mainScreen;
        for (NSScreen *s in NSScreen.screens)
            if (NSMouseInRect(mouse, s.frame, NO)) screen = s;
        NSRect area = screen.visibleFrame;
        NSSize size = win.frame.size;
        double w = size.width - left - right, h = size.height - top - bottom;
        NSPoint at; // the panel's lower left corner
        if (mode == 1) {
            at = NSMakePoint(mouse.x - w / 2, mouse.y - h);
        } else {
            at = NSMakePoint(NSMidX(area) - w / 2, NSMidY(area) - h / 2 + area.size.height * 0.04);
        }
        at.x = MAX(NSMinX(area) + 8, MIN(at.x, NSMaxX(area) - w - 8));
        at.y = MAX(NSMinY(area) + 8, MIN(at.y, NSMaxY(area) - h - 8));
        [win setFrameOrigin:NSMakePoint(at.x - left, at.y - bottom)];
    }
}

void bt_drag(uint64_t first) {
    @autoreleasepool {
        static NSPoint grip;
        NSWindow *win = popup();
        NSPoint mouse = NSEvent.mouseLocation, at = win.frame.origin;
        if (first) grip = NSMakePoint(mouse.x - at.x, mouse.y - at.y);
        else [win setFrameOrigin:NSMakePoint(mouse.x - grip.x, mouse.y - grip.y)];
    }
}

void bt_inset_glass(double left, double top, double right, double bottom, double radius) {
    @autoreleasepool {
        NSWindow *win = popup();
        Class glass = NSClassFromString(@"NSGlassEffectView");
        NSRect full = win.contentView.bounds;
        for (NSView *v in win.contentView.subviews) {
            BOOL native = glass && [v isKindOfClass:glass];
            if (!native && !([v isKindOfClass:NSVisualEffectView.class] && !v.hidden)) continue;
            v.frame = NSMakeRect(left, bottom, full.size.width - left - right, full.size.height - top - bottom);
            if (native && [v respondsToSelector:NSSelectorFromString(@"setCornerRadius:")]) {
                [v setValue:@(radius) forKey:@"cornerRadius"];
            } else {
                v.wantsLayer = YES;
                v.layer.cornerRadius = radius;
                v.layer.masksToBounds = YES;
            }
        }
        // The blood casts its own shadow; the system's would outline the glass instead.
        win.hasShadow = NO;
    }
}

#pragma mark - Splash

static NSArray *g_splats;
static id g_drop, g_run;

static id splash_art(NSString *name) {
    NSString *res = [[NSString alloc] initWithData:g_slot[BT_RES] ?: NSData.data encoding:NSUTF8StringEncoding];
    NSString *path = [NSString stringWithFormat:@"%@/art/%@.png", res, name];
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
    if (!src) return nil;
    CGImageRef img = CGImageSourceCreateImageAtIndex(src, 0, (__bridge CFDictionaryRef) @{(id)kCGImageSourceShouldCacheImmediately : @YES});
    CFRelease(src);
    return CFBridgingRelease(img);
}

void bt_splash_load(void) {
    @autoreleasepool {
        NSMutableArray *all = [NSMutableArray new];
        for (NSString *name in @[ @"splat1", @"splat2", @"splat3" ]) {
            id img = splash_art(name);
            if (img) [all addObject:img];
        }
        g_splats = all;
        g_drop = splash_art(@"drop");
        g_run = splash_art(@"run");
    }
}

static double between(double a, double b) { return a + (b - a) * arc4random_uniform(10001) / 10000.0; }

static CALayer *splash_layer(CALayer *in, id img, double w, double h, CGPoint at) {
    CALayer *l = [CALayer layer];
    l.contents = img;
    l.contentsScale = 2;
    l.bounds = CGRectMake(0, 0, w, h);
    l.position = at;
    [in addSublayer:l];
    return l;
}

static void animate(CALayer *l, NSString *key, NSArray *values, NSArray *times, double wait, double seconds) {
    CAKeyframeAnimation *a = [CAKeyframeAnimation animationWithKeyPath:key];
    a.values = values;
    a.keyTimes = times;
    a.beginTime = [l convertTime:CACurrentMediaTime() fromLayer:nil] + wait;
    a.duration = seconds;
    a.calculationMode = kCAAnimationCubic;
    a.fillMode = kCAFillModeBoth;
    a.removedOnCompletion = NO;
    [l addAnimation:a forKey:key];
}

// The drops fly in arcs and stay where they land until everything fades.
static void throw_drops(CALayer *in, CGPoint c, double k, int count) {
    for (int i = 0; i < count; i++) {
        double angle = (i + between(-0.4, 0.4)) * 2 * M_PI / count, far = between(75, 235) * k;
        double size = between(0.35, 1.25) * k * (far > 170 * k ? 0.65 : 1);
        CGPoint end = CGPointMake(c.x + cos(angle) * far, c.y + sin(angle) * far - 34 * k);
        CGMutablePathRef path = CGPathCreateMutable();
        CGPathMoveToPoint(path, NULL, c.x + cos(angle) * 14 * k, c.y + sin(angle) * 14 * k);
        CGPathAddQuadCurveToPoint(path, NULL, c.x + cos(angle) * far * 0.62, c.y + sin(angle) * far * 0.62 + 16 * k, end.x, end.y);
        CALayer *l = splash_layer(in, g_drop, 34 * size, 16 * size, end);
        CAKeyframeAnimation *fly = [CAKeyframeAnimation animationWithKeyPath:@"position"];
        fly.path = path;
        CGPathRelease(path);
        fly.rotationMode = kCAAnimationRotateAuto;
        fly.duration = between(0.24, 0.44);
        fly.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.12:0.75:0.35:1];
        fly.fillMode = kCAFillModeBoth;
        fly.removedOnCompletion = NO;
        [l addAnimation:fly forKey:@"fly"];
        // Long while it is fast, round once it has landed.
        animate(l, @"transform.scale.x", @[ @2.2, @1.4, @0.85 ], @[ @0, @0.5, @1 ], 0, fly.duration);
    }
}

// A window that never takes the keyboard from the app in front.
static NSPanel *overlay(NSPoint at, double side) {
    NSPanel *win = [[NSPanel alloc] initWithContentRect:NSMakeRect(at.x - side / 2, at.y - side / 2, side, side)
                                              styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    win.releasedWhenClosed = NO;
    win.opaque = NO;
    win.backgroundColor = NSColor.clearColor;
    win.hasShadow = NO;
    win.hidesOnDeactivate = NO;
    win.animationBehavior = NSWindowAnimationBehaviorNone;
    win.level = NSStatusWindowLevel;
    win.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorTransient;
    return win;
}

static void hide_after(NSWindow *win, double seconds) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [win orderOut:nil]; });
}

void bt_catch_click(void) {
    @autoreleasepool {
        NSPanel *win = overlay(NSEvent.mouseLocation, 32);
        // Clicks fall through a window that is fully clear.
        win.backgroundColor = [NSColor colorWithWhite:0 alpha:0.01];
        win.ignoresMouseEvents = NO;
        [win orderFrontRegardless];
        hide_after(win, 0.4);
    }
}

void bt_splash(double x, double y, uint64_t pointer, uint64_t level) {
    @autoreleasepool {
        NSWindow *from = popup();
        if (!from || !g_splats.count) return;
        double k = level <= 1 ? 0.75 : level == 2 ? 1.05 : 1.4, side = 600 * k;
        NSPoint at = pointer ? NSEvent.mouseLocation : NSMakePoint(NSMinX(from.frame) + x, NSMaxY(from.frame) - y);

        NSPanel *win = overlay(at, side);
        win.ignoresMouseEvents = YES;
        NSView *view = win.contentView;
        view.layer = [CALayer layer];
        view.wantsLayer = YES;
        [win orderFrontRegardless];

        CGPoint c = CGPointMake(side / 2, side / 2);
        CALayer *all = [CALayer layer];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        all.frame = CGRectMake(0, 0, side, side);
        [view.layer addSublayer:all];
        double life = 0.95;
        for (int i = 0; i < (int)level + 1; i++) {
            double size = between(0.55, 1) * k;
            CALayer *l = splash_layer(all, g_run, 16 * size, 110 * size, CGPointMake(c.x + between(-20, 20) * k, c.y + 4 * k));
            l.anchorPoint = CGPointMake(0.5, 1);
            animate(l, @"transform.scale.y", @[ @0.02, @0.7, @1 ], @[ @0, @0.5, @1 ], 0.1, between(0.5, 0.8));
        }
        throw_drops(all, c, k, 8 + 9 * (int)level);
        CALayer *body = splash_layer(all, g_splats[arc4random_uniform((uint32_t)g_splats.count)], 260 * k, 260 * k, c);
        [body setValue:@(between(-0.5, 0.5)) forKeyPath:@"transform.rotation.z"];
        animate(body, @"transform.scale", @[ @0.1, @1.14, @0.95, @1 ], @[ @0, @0.42, @0.7, @1 ], 0, 0.26);
        animate(all, @"opacity", @[ @1, @1, @1, @0 ], @[ @0, @0.2, @0.55, @1 ], 0, life);
        [CATransaction commit];
        [CATransaction flush];
        hide_after(win, life + 0.03);
    }
}

#pragma mark - Import from Maccy

static sqlite3 *g_maccy;
static sqlite3_stmt *g_maccy_items, *g_maccy_parts;
static NSString *g_maccy_dir;

static void maccy_close(void) {
    sqlite3_finalize(g_maccy_items);
    sqlite3_finalize(g_maccy_parts);
    sqlite3_close(g_maccy);
    g_maccy_items = g_maccy_parts = NULL;
    g_maccy = NULL;
    if (g_maccy_dir) [NSFileManager.defaultManager removeItemAtPath:g_maccy_dir error:nil];
    g_maccy_dir = nil;
}

// Works on a copy, so Maccy can stay open and its file is never touched. 1 copied, 0 missing, -1 refused.
static int maccy_copy(NSString *from) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSError *err = nil;
    NSString *to = [g_maccy_dir stringByAppendingPathComponent:@"maccy.sqlite"];
    [fm removeItemAtPath:to error:nil];
    if (![fm copyItemAtPath:from toPath:to error:&err]) {
        return err.code == NSFileReadNoSuchFileError || err.code == NSFileNoSuchFileError ? 0 : -1;
    }
    // Recent copies can still be in the write-ahead log.
    [fm copyItemAtPath:[from stringByAppendingString:@"-wal"] toPath:[to stringByAppendingString:@"-wal"] error:nil];
    return 1;
}

int64_t bt_maccy_open(const uint8_t *path, size_t len) {
    @autoreleasepool {
        maccy_close();
        g_maccy_dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        if (![NSFileManager.defaultManager createDirectoryAtPath:g_maccy_dir withIntermediateDirectories:YES attributes:nil error:nil]) return -3;
        int got = 0;
        NSString *given = text_of(path, len);
        if (given.length) {
            got = maccy_copy(given);
        } else {
            NSString *home = NSHomeDirectory();
            NSString *box = [home stringByAppendingPathComponent:@"Library/Containers/org.p0deje.Maccy/Data/Library/Application Support/Maccy"];
            got = maccy_copy([box stringByAppendingPathComponent:@"Storage.sqlite"]);
            if (got == 0) got = maccy_copy([home stringByAppendingPathComponent:@"Library/Application Support/Maccy/Storage.sqlite"]);
            if (got == -1) {
                // Choosing the folder by hand is a permission of its own.
                NSOpenPanel *p = [NSOpenPanel openPanel];
                p.message = @"macOS blocked access to Maccy's history. Choose the “Maccy” folder to allow it.";
                p.prompt = @"Import";
                p.canChooseDirectories = YES;
                p.canChooseFiles = NO;
                p.directoryURL = [NSURL fileURLWithPath:box];
                [NSApp activateIgnoringOtherApps:YES];
                if ([p runModal] == NSModalResponseOK) got = maccy_copy([p.URL.path stringByAppendingPathComponent:@"Storage.sqlite"]);
            }
        }
        if (got != 1) {
            maccy_close();
            return got == 0 ? -1 : -2;
        }
        NSString *db = [g_maccy_dir stringByAppendingPathComponent:@"maccy.sqlite"];
        sqlite3_stmt *count = NULL;
        int64_t n = -3;
        if (sqlite3_open_v2(db.fileSystemRepresentation, &g_maccy, SQLITE_OPEN_READWRITE, NULL) == SQLITE_OK &&
            sqlite3_prepare_v2(g_maccy, "SELECT count(*) FROM ZHISTORYITEM", -1, &count, NULL) == SQLITE_OK &&
            sqlite3_step(count) == SQLITE_ROW &&
            sqlite3_prepare_v2(g_maccy, "SELECT Z_PK, ZAPPLICATION, ZFIRSTCOPIEDAT, ZLASTCOPIEDAT, ZNUMBEROFCOPIES, ZPIN FROM ZHISTORYITEM ORDER BY ZLASTCOPIEDAT", -1, &g_maccy_items, NULL) == SQLITE_OK &&
            sqlite3_prepare_v2(g_maccy, "SELECT ZTYPE, ZVALUE FROM ZHISTORYITEMCONTENT WHERE ZITEM = ? ORDER BY Z_PK", -1, &g_maccy_parts, NULL) == SQLITE_OK) {
            n = sqlite3_column_int64(count, 0);
        }
        sqlite3_finalize(count);
        if (n < 0) maccy_close();
        return n;
    }
}

static NSString *column_text(sqlite3_stmt *st, int i) {
    const char *s = (const char *)sqlite3_column_text(st, i);
    return s ? @(s) : @"";
}

int32_t bt_maccy_next(void) {
    @autoreleasepool {
        if (!g_maccy_items || sqlite3_step(g_maccy_items) != SQLITE_ROW) {
            maccy_close();
            return 0;
        }
        for (uint64_t i = BT_TEXT; i <= BT_FILES; i++) g_slot[i] = nil;
        NSString *bundle = column_text(g_maccy_items, 1);
        NSURL *app = bundle.length ? [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:bundle] : nil;
        slot_text(BT_APP_ID, bundle);
        slot_text(BT_APP, app ? [NSFileManager.defaultManager displayNameAtPath:app.path].stringByDeletingPathExtension : @"");
        // Core Data counts seconds from 2001.
        int64_t first = (int64_t)(sqlite3_column_double(g_maccy_items, 2) + NSTimeIntervalSince1970);
        int64_t last = (int64_t)(sqlite3_column_double(g_maccy_items, 3) + NSTimeIntervalSince1970);
        slot_text(BT_META, [NSString stringWithFormat:@"%lld\n%lld\n%lld\n%@", first, last, sqlite3_column_int64(g_maccy_items, 4), column_text(g_maccy_items, 5)]);

        NSMutableArray<NSString *> *types = [NSMutableArray array], *files = [NSMutableArray array];
        NSData *image = nil;
        sqlite3_reset(g_maccy_parts);
        sqlite3_bind_int64(g_maccy_parts, 1, sqlite3_column_int64(g_maccy_items, 0));
        while (sqlite3_step(g_maccy_parts) == SQLITE_ROW) {
            NSString *type = column_text(g_maccy_parts, 0);
            NSData *data = [NSData dataWithBytes:sqlite3_column_blob(g_maccy_parts, 1) length:(NSUInteger)sqlite3_column_bytes(g_maccy_parts, 1)];
            [types addObject:type];
            if (!data.length) continue;
            if ([type isEqualToString:NSPasteboardTypeString]) slot_set(BT_TEXT, data);
            else if ([type isEqualToString:NSPasteboardTypeRTF]) slot_set(BT_RTF, data);
            else if ([type isEqualToString:NSPasteboardTypeHTML]) slot_set(BT_HTML, data);
            else if ([type isEqualToString:NSPasteboardTypeFileURL]) {
                NSURL *u = [NSURL URLWithString:[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @""];
                if (u.filePathURL.path.length) [files addObject:u.filePathURL.path];
            } else if ([type isEqualToString:NSPasteboardTypePNG]) slot_set(BT_PNG, data);
            else if ([@[ NSPasteboardTypeTIFF, @"public.jpeg", @"public.heic" ] containsObject:type]) image = data;
        }
        slot_text(BT_TYPES, [types componentsJoinedByString:@"\n"]);
        if (files.count) slot_text(BT_FILES, [files componentsJoinedByString:@"\n"]);
        if (image && !g_slot[BT_PNG]) {
            slot_set(BT_PNG, [[NSBitmapImageRep imageRepWithData:image] representationUsingType:NSBitmapImageFileTypePNG properties:@{}]);
        }
        return 1;
    }
}
