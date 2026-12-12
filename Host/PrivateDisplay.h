#import <CoreGraphics/CoreGraphics.h>

// Research-only bridge to private CoreGraphics classes. Never ship in an App Store build.
void *SecVisualCreateDisplay(void);
CGDirectDisplayID SecVisualDisplayID(void *display);
void SecVisualReleaseDisplay(void *display);
