#import <Cocoa/Cocoa.h>
#import "ESFMAAppDelegate.h"

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        app.activationPolicy = NSApplicationActivationPolicyRegular;
        ESFMAAppDelegate *delegate = [ESFMAAppDelegate new];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
