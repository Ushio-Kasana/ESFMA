// End-to-end test driver for ESFMA.
// It uses the same ESFMAManager calls as the buttons in the app, with real apps
// and a real USB drive. Build and run it through scripts/e2e_test.sh.
//
// Commands:
//   scan                                  list volumes, apps and data items
//   transfer <volume name> <app path>     same as "Transfer to USB"
//   mount    <volume name> <app path>     same as "Mount on USB"
//   resign   <app path>                   same as "Re-sign App"
//   restore  <volume name> <app path>     same as "Bring back to Mac"
//   info     <app path>                   list data items for one app

#import <Cocoa/Cocoa.h>
#import "ESFMACore.h"

static void waitUntil(BOOL (^ready)(void), NSTimeInterval timeout) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (!ready() && [deadline timeIntervalSinceNow] > 0) {
        [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
}

static ESFMAAppInfo * _Nullable findApp(ESFMAManager *m, NSString *arg) {
    for (ESFMAAppInfo *a in m.apps) {
        if ([a.path isEqualToString:arg] || [a.bundleID isEqualToString:arg]) return a;
    }
    return nil;
}

static void printItems(ESFMAManager *m, ESFMAAppInfo *app) {
    for (ESFMADataItem *item in [m dataItemsForApp:app]) {
        NSString *flatStatus = [item.status stringByReplacingOccurrencesOfString:@"\t" withString:@" "];
        printf("ITEM\t%s\t%d\t%d\t%d\t%s\n",
               item.path.UTF8String, item.managed, item.local, item.reachable, flatStatus.UTF8String);
    }
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc < 2) {
            fprintf(stderr, "usage: e2e_harness scan | transfer <volume> <app> | mount <volume> <app> | resign <app> | restore <volume> <app> | info <app>\n");
            return 2;
        }
        NSString *cmd = @(argv[1]);
        ESFMAManager *m = [ESFMAManager sharedManager];
        [m start];
        // start() begins the first app scan in the background. Wait for it to finish.
        waitUntil(^BOOL{ return m.apps.count > 0; }, 20);
        if (m.apps.count == 0) {
            __block BOOL scanned = NO;
            [m refreshAppsWithCompletion:^{ scanned = YES; }];
            waitUntil(^BOOL{ return scanned; }, 20);
        }

        if ([cmd isEqualToString:@"scan"] || [cmd isEqualToString:@"info"]) {
            if (![cmd isEqualToString:@"scan"]) {
                ESFMAAppInfo *app = findApp(m, @(argv[2]));
                if (!app) { fprintf(stderr, "app not found: %s\n", argv[2]); return 1; }
                printItems(m, app);
                return 0;
            }
            for (ESFMAVolume *v in m.volumes) {
                printf("VOL\t%s\t%s\t%s\t%llu\n", v.name.UTF8String, v.path.UTF8String, v.uuid.UTF8String, v.freeBytes);
            }
            for (ESFMAAppInfo *app in m.apps) {
                BOOL mas = [NSFileManager.defaultManager fileExistsAtPath:[app.path stringByAppendingPathComponent:@"Contents/_MASReceipt/receipt"]];
                BOOL running = [m appIsRunning:app];
                printf("APP\t%s\t%s\t%s\t%s\t%d\n", app.path.UTF8String, app.bundleID.UTF8String,
                       app.name.UTF8String, mas ? "MAS" : "NONMAS", running);
                printItems(m, app);
            }
            return 0;
        }

        if ([cmd isEqualToString:@"resign"]) {
            if (argc < 3) { fprintf(stderr, "resign needs <app>\n"); return 2; }
            ESFMAAppInfo *app = findApp(m, @(argv[2]));
            if (!app) { fprintf(stderr, "app not found: %s\n", argv[2]); return 1; }
            __block BOOL done = NO;
            __block NSError *resultError = nil;
            __block NSString *resultSummary = @"";
            [m resignApp:app completion:^(NSError *error, NSString *summary) {
                resultError = error; resultSummary = summary ?: @""; done = YES;
            }];
            waitUntil(^BOOL{ return done; }, 120);
            if (!done) { printf("RESULT\tFAIL\tno completion (timed out)\n"); return 1; }
            NSString *flatError = [resultError.localizedDescription stringByReplacingOccurrencesOfString:@"\n" withString:@" | "];
            printf("RESULT\t%s\t%s\t%s\n", resultError ? "FAIL" : "OK", resultSummary.UTF8String, flatError ? flatError.UTF8String : "");
            return resultError ? 1 : 0;
        }

        if (argc < 4) { fprintf(stderr, "%s needs <volume> <app>\n", argv[1]); return 2; }
        NSString *volArg = @(argv[2]);
        NSString *appArg = @(argv[3]);
        ESFMAAppInfo *app = findApp(m, appArg);
        if (!app) { fprintf(stderr, "app not found: %s\n", argv[3]); return 1; }
        ESFMAVolume *vol = nil;
        for (ESFMAVolume *v in m.volumes) {
            if ([v.name isEqualToString:volArg] || [v.path isEqualToString:volArg]) { vol = v; break; }
        }
        if (!vol) { fprintf(stderr, "volume not found: %s\n", argv[2]); return 1; }

        __block BOOL done = NO;
        __block NSError *resultError = nil;
        __block NSString *resultSummary = @"";
        NSMutableArray<NSString *> *pick = nil;
        if (argc > 4) {
            pick = [NSMutableArray array];
            for (int i = 4; i < argc; i++) [pick addObject:@(argv[i])];
        }
        if ([cmd isEqualToString:@"transfer"]) {
            [m transferDataForApp:app toVolume:vol paths:pick completion:^(NSError *error, NSString *summary) {
                resultError = error; resultSummary = summary ?: @""; done = YES;
            }];
        } else if ([cmd isEqualToString:@"mount"]) {
            [m mountDataForApp:app toVolume:vol paths:pick completion:^(NSError *error, NSString *summary) {
                resultError = error; resultSummary = summary ?: @""; done = YES;
            }];
        } else if ([cmd isEqualToString:@"restore"]) {
            [m restoreDataForApp:app completion:^(NSError *error, NSString *summary) {
                resultError = error; resultSummary = summary ?: @""; done = YES;
            }];
        } else {
            fprintf(stderr, "unknown command: %s\n", argv[1]);
            return 2;
        }
        waitUntil(^BOOL{ return done; }, 3600);
        if (!done) {
            printf("RESULT\tFAIL\tno completion (timed out)\n");
            return 1;
        }
        NSString *flatError = [resultError.localizedDescription stringByReplacingOccurrencesOfString:@"\n" withString:@" | "];
        printf("RESULT\t%s\t%s\t%s\n", resultError ? "FAIL" : "OK", resultSummary.UTF8String, flatError ? flatError.UTF8String : "");
        return resultError ? 1 : 0;
    }
}
