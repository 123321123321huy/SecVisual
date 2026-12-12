#import "PrivateDisplay.h"
#import <Foundation/Foundation.h>

@interface CGVirtualDisplayDescriptor : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic) unsigned int maxPixelsWide, maxPixelsHigh;
@property (nonatomic) CGSize sizeInMillimeters;
@property (nonatomic) unsigned int vendorID, productID, serialNum;
- (void)setDispatchQueue:(dispatch_queue_t)queue;
@end
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(NSUInteger)width height:(NSUInteger)height refreshRate:(double)rate;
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

void *SecVisualCreateDisplay(void) {
    Class descriptorClass = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class modeClass = NSClassFromString(@"CGVirtualDisplayMode");
    Class settingsClass = NSClassFromString(@"CGVirtualDisplaySettings");
    Class displayClass = NSClassFromString(@"CGVirtualDisplay");
    if (!descriptorClass || !modeClass || !settingsClass || !displayClass) return NULL;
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
    if (!display) return NULL;
    CGVirtualDisplaySettings *settings = [settingsClass new];
    settings.hiDPI = 0;
    settings.modes = @[[[modeClass alloc] initWithWidth:1920 height:1080 refreshRate:60]];
    if (![display applySettings:settings]) return NULL;
    return (__bridge_retained void *)display;
}

CGDirectDisplayID SecVisualDisplayID(void *display) {
    return display ? ((__bridge CGVirtualDisplay *)display).displayID : 0;
}

void SecVisualReleaseDisplay(void *display) {
    if (display) CFBridgingRelease(display);
}
