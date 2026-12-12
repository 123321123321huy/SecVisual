#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <signal.h>

// Local research only: these Objective-C classes are private CoreGraphics API.
@interface CGVirtualDisplayDescriptor : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic) unsigned int maxPixelsWide;
@property (nonatomic) unsigned int maxPixelsHigh;
@property (nonatomic) CGSize sizeInMillimeters;
@property (nonatomic) unsigned int vendorID;
@property (nonatomic) unsigned int productID;
@property (nonatomic) unsigned int serialNum;
- (void)setDispatchQueue:(dispatch_queue_t)queue;
@end

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(NSUInteger)width height:(NSUInteger)height refreshRate:(double)refreshRate;
@end

@interface CGVirtualDisplaySettings : NSObject
@property (nonatomic, copy) NSArray<CGVirtualDisplayMode *> *modes;
@property (nonatomic) unsigned int hiDPI;
@end

@interface CGVirtualDisplay : NSObject
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
@property (nonatomic, readonly) CGDirectDisplayID displayID;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

static volatile sig_atomic_t stopped = 0;
static void stopHandler(int signalNumber) { (void)signalNumber; stopped = 1; }

static void logDisplays(NSString *stage) {
    CGDirectDisplayID ids[16] = {0};
    uint32_t count = 0;
    CGError error = CGGetActiveDisplayList(16, ids, &count);
    printf("%s activeDisplayError=%d count=%u\n", stage.UTF8String, error, count);
    for (uint32_t i = 0; i < count; i++) {
        CGRect b = CGDisplayBounds(ids[i]);
        CGDisplayModeRef mode = CGDisplayCopyDisplayMode(ids[i]);
        printf("  id=%u main=%d builtin=%d mirror=%d bounds=(%.0f,%.0f %.0fx%.0f) mode=%zux%zu@%.1f\n",
               ids[i], CGDisplayIsMain(ids[i]), CGDisplayIsBuiltin(ids[i]),
               CGDisplayIsInMirrorSet(ids[i]), b.origin.x, b.origin.y, b.size.width, b.size.height,
               mode ? CGDisplayModeGetPixelWidth(mode) : 0,
               mode ? CGDisplayModeGetPixelHeight(mode) : 0,
               mode ? CGDisplayModeGetRefreshRate(mode) : 0);
        if (mode) CFRelease(mode);
    }
    fflush(stdout);
}

static BOOL isActive(CGDirectDisplayID target) {
    CGDirectDisplayID ids[16] = {0};
    uint32_t count = 0;
    if (CGGetActiveDisplayList(16, ids, &count) != kCGErrorSuccess) return NO;
    for (uint32_t i = 0; i < count; i++) if (ids[i] == target) return YES;
    return NO;
}

static void pump(double seconds) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (!stopped && [end timeIntervalSinceNow] > 0) {
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
}

static BOOL runCycle(int cycle, double hold) {
    @autoreleasepool {
        Class descriptorClass = NSClassFromString(@"CGVirtualDisplayDescriptor");
        Class displayClass = NSClassFromString(@"CGVirtualDisplay");
        Class settingsClass = NSClassFromString(@"CGVirtualDisplaySettings");
        Class modeClass = NSClassFromString(@"CGVirtualDisplayMode");
        if (!descriptorClass || !displayClass || !settingsClass || !modeClass) {
            fprintf(stderr, "FAIL: private CGVirtualDisplay class unavailable\n");
            return NO;
        }

        CGVirtualDisplayDescriptor *descriptor = [descriptorClass new];
        descriptor.name = @"SecVisual Research Display";
        descriptor.maxPixelsWide = 1920;
        descriptor.maxPixelsHigh = 1080;
        descriptor.sizeInMillimeters = CGSizeMake(480, 270);
        descriptor.vendorID = 0x5345;
        descriptor.productID = 0x4356;
        descriptor.serialNum = 1;
        [descriptor setDispatchQueue:dispatch_get_main_queue()];

        CGVirtualDisplay *display = [[displayClass alloc] initWithDescriptor:descriptor];
        if (!display) {
            fprintf(stderr, "FAIL: initWithDescriptor returned nil\n");
            return NO;
        }
        CGVirtualDisplaySettings *settings = [settingsClass new];
        settings.hiDPI = 0;
        settings.modes = @[[[modeClass alloc] initWithWidth:1920 height:1080 refreshRate:60]];
        if (![display applySettings:settings]) {
            fprintf(stderr, "FAIL: applySettings returned NO\n");
            return NO;
        }

        CGDirectDisplayID target = display.displayID;
        pump(1);
        CGRect bounds = CGDisplayBounds(target);
        BOOL valid = isActive(target) && bounds.size.width == 1920 && bounds.size.height == 1080
                     && !CGDisplayIsInMirrorSet(target) && !CGDisplayIsMain(target);
        printf("cycle=%d created id=%u active=%d geometryValid=%d\n",
               cycle, target, isActive(target), valid);
        logDisplays(@"created");
        pump(hold);
        printf("cycle=%d releasing id=%u\n", cycle, display.displayID);
        // The strong reference goes away at scope exit; WindowServer should remove the display.
        return valid;
    }
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        int cycles = 2;
        double hold = 3;
        if (argc == 3) {
            cycles = atoi(argv[1]);
            hold = atof(argv[2]);
        } else if (argc != 1 || cycles < 1 || cycles > 10 || hold < 0 || hold > 120) {
            fprintf(stderr, "usage: VirtualDisplayGate [cycles 1..10] [holdSeconds 0..120]\n");
            return 2;
        }
        if (cycles < 1 || cycles > 10 || hold < 0 || hold > 120) return 2;
        signal(SIGINT, stopHandler);
        signal(SIGTERM, stopHandler);
        logDisplays(@"before");
        BOOL success = YES;
        for (int i = 1; i <= cycles && !stopped; i++) {
            if (!runCycle(i, hold)) success = NO;
            pump(1);
            logDisplays(@"afterRelease");
        }
        printf("result=%s\n", success ? "PASS" : "FAIL");
        return success ? 0 : 1;
    }
}
