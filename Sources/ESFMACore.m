#import "ESFMACore.h"
#import "ESFMALocalization.h"
#import <Cocoa/Cocoa.h>
#import <sys/stat.h>
#import <unistd.h>
#import <limits.h>
#import <sys/mount.h>
#import <errno.h>

NSString * const ESFMAManagerDidChangeNotification = @"ESFMAManagerDidChangeNotification";
NSString * const ESFMAManagerAppsDidChangeNotification = @"ESFMAManagerAppsDidChangeNotification";
NSString * const ESFMAManagerNewAppsNotification = @"ESFMAManagerNewAppsNotification";

static const unsigned long long ESFMASpaceMargin = 300ULL * 1000ULL * 1000ULL;

@implementation ESFMAVolume
@end

@implementation ESFMAAppInfo
- (NSString *)description { return [NSString stringWithFormat:@"<%@ %@>", self.name, self.path]; }
@end

@implementation ESFMADataItem
@end

@implementation ESFMARecord
- (instancetype)init {
    if ((self = [super init])) { _paths = [NSMutableArray array]; _mounts = [NSMutableDictionary dictionary]; _state = @"active"; }
    return self;
}
@end

#pragma mark - File helpers

static BOOL ESFMAIsSymlink(NSString *path) {
    if (!path.length) return NO;
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) != 0) return NO;
    return S_ISLNK(st.st_mode);
}

static BOOL ESFMAIsRealDirectory(NSString *path) {
    if (!path.length) return NO;
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) != 0) return NO;
    return S_ISDIR(st.st_mode);
}

static BOOL ESFMAExists(NSString *path) {
    if (!path.length) return NO;
    struct stat st;
    return lstat(path.fileSystemRepresentation, &st) == 0;
}

static NSString * _Nullable ESFMALinkDestination(NSString *path) {
    char buf[PATH_MAX];
    ssize_t n = readlink(path.fileSystemRepresentation, buf, sizeof(buf) - 1);
    if (n < 0) return nil;
    buf[n] = 0;
    return [NSString stringWithUTF8String:buf];
}

static NSString *ESFMASafeName(NSString *name) {
    NSMutableString *s = [name mutableCopy];
    [s replaceOccurrencesOfString:@"/" withString:@"-" options:0 range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@":" withString:@"-" options:0 range:NSMakeRange(0, s.length)];
    while ([s hasPrefix:@"."]) [s deleteCharactersInRange:NSMakeRange(0, 1)];
    if (!s.length) s = [@"App" mutableCopy];
    return s;
}

static NSString *ESFMAFormatBytes(unsigned long long bytes) {
    if (bytes < 1000) return [NSString stringWithFormat:@"%llu B", bytes];
    NSByteCountFormatter *f = [NSByteCountFormatter new];
    f.countStyle = NSByteCountFormatterCountStyleFile;
    f.allowedUnits = NSByteCountFormatterUseKB | NSByteCountFormatterUseMB | NSByteCountFormatterUseGB | NSByteCountFormatterUseTB;
    return [f stringFromByteCount:(long long)bytes];
}

static unsigned long long ESFMASizeOfDirectory(NSString *path) {
    NSFileManager *fm = NSFileManager.defaultManager;
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:path isDirectory:&isDir] || !isDir) return 0;
    NSArray<NSURLResourceKey> *keys = @[NSURLIsRegularFileKey, NSURLFileSizeKey];
    NSDirectoryEnumerator<NSURL *> *en = [fm enumeratorAtURL:[NSURL fileURLWithPath:path]
                                  includingPropertiesForKeys:keys
                                                     options:0
                                                errorHandler:nil];
    unsigned long long total = 0;
    for (NSURL *u in en) {
        NSDictionary *r = [u resourceValuesForKeys:keys error:NULL];
        if ([r[NSURLIsRegularFileKey] boolValue]) total += [r[NSURLFileSizeKey] unsignedLongLongValue];
    }
    return total;
}

// Counts files, directories and file bytes under a folder without following links.
static NSDictionary *ESFMAContentStats(NSString *path) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray<NSURLResourceKey> *keys = @[NSURLIsRegularFileKey, NSURLIsDirectoryKey, NSURLFileSizeKey];
    NSDirectoryEnumerator<NSURL *> *en = [fm enumeratorAtURL:[NSURL fileURLWithPath:path]
                                  includingPropertiesForKeys:keys
                                                     options:0
                                                errorHandler:nil];
    unsigned long long files = 0, size = 0, dirs = 0;
    for (NSURL *u in en) {
        NSDictionary *r = [u resourceValuesForKeys:keys error:NULL];
        if ([r[NSURLIsRegularFileKey] boolValue]) { files++; size += [r[NSURLFileSizeKey] unsignedLongLongValue]; }
        else if ([r[NSURLIsDirectoryKey] boolValue]) dirs++;
    }
    return @{@"files": @(files), @"dirs": @(dirs), @"size": @(size)};
}

static BOOL ESFMAContentEquals(NSString *a, NSString *b) {
    NSDictionary *sa = ESFMAContentStats(a);
    NSDictionary *sb = ESFMAContentStats(b);
    return [sa[@"files"] isEqual:sb[@"files"]] && [sa[@"dirs"] isEqual:sb[@"dirs"]] && [sa[@"size"] isEqual:sb[@"size"]];
}

static NSError *ESFMAError(NSString *message) {
    return [NSError errorWithDomain:@"ESFMA" code:1 userInfo:@{NSLocalizedDescriptionKey: message}];
}

static BOOL ESFMAIsPermissionError(NSError *error) {
    if (!error) return NO;
    if (error.code == NSFileReadNoPermissionError) return YES;
    return [error.domain isEqualToString:NSPOSIXErrorDomain] && error.code == EACCES;
}

// YES when a volume is currently mounted at this exact path.
static BOOL ESFMAIsMountPoint(NSString *path) {
    if (!path.length) return NO;
    struct statfs *mounts = NULL;
    int count = getmntinfo(&mounts, MNT_NOWAIT);
    const char *target = path.fileSystemRepresentation;
    for (int i = 0; i < count; i++) {
        if (strcmp(mounts[i].f_mntonname, target) == 0) return YES;
    }
    return NO;
}

// File count and size, ignoring hidden (dot) items. Used to compare data with a folder
// on a mounted USB volume, which carries its own hidden system folders.
static NSDictionary *ESFMAContentStatsVisible(NSString *path) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray<NSURLResourceKey> *keys = @[NSURLIsRegularFileKey, NSURLIsDirectoryKey, NSURLFileSizeKey];
    NSDirectoryEnumerator<NSURL *> *en = [fm enumeratorAtURL:[NSURL fileURLWithPath:path]
                                  includingPropertiesForKeys:keys
                                                     options:NSDirectoryEnumerationSkipsHiddenFiles
                                                errorHandler:nil];
    unsigned long long files = 0, size = 0, dirs = 0;
    for (NSURL *u in en) {
        NSDictionary *r = [u resourceValuesForKeys:keys error:NULL];
        if ([r[NSURLIsRegularFileKey] boolValue]) { files++; size += [r[NSURLFileSizeKey] unsignedLongLongValue]; }
        else if ([r[NSURLIsDirectoryKey] boolValue]) dirs++;
    }
    return @{@"files": @(files), @"dirs": @(dirs), @"size": @(size)};
}

static BOOL ESFMASameVisibleContent(NSString *a, NSString *b) {
    return [ESFMAContentStatsVisible(a) isEqual:ESFMAContentStatsVisible(b)];
}

// Runs a system tool directly (no shell) and returns its combined output. Output goes
// through temporary files so a full pipe can never block the tool.
static BOOL ESFMARunTool(NSString *tool, NSArray<NSString *> *args, NSString **output) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *base = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"esfma-tool-%@", NSUUID.UUID.UUIDString]];
    NSString *outPath = [base stringByAppendingString:@".out"];
    NSString *errPath = [base stringByAppendingString:@".err"];
    [fm createFileAtPath:outPath contents:nil attributes:nil];
    [fm createFileAtPath:errPath contents:nil attributes:nil];
    NSFileHandle *outHandle = [NSFileHandle fileHandleForWritingAtPath:outPath];
    NSFileHandle *errHandle = [NSFileHandle fileHandleForWritingAtPath:errPath];
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:tool];
    task.arguments = args;
    task.standardOutput = outHandle;
    task.standardError = errHandle;
    task.standardInput = [NSFileHandle fileHandleWithNullDevice];
    NSError *launchError = nil;
    if (![task launchAndReturnError:&launchError]) {
        [outHandle closeFile];
        [errHandle closeFile];
        [fm removeItemAtPath:outPath error:NULL];
        [fm removeItemAtPath:errPath error:NULL];
        if (output) *output = launchError.localizedDescription ?: @"";
        return NO;
    }
    [task waitUntilExit];
    [outHandle closeFile];
    [errHandle closeFile];
    NSString *out = [[NSString alloc] initWithData:[NSData dataWithContentsOfFile:outPath] encoding:NSUTF8StringEncoding] ?: @"";
    NSString *err = [[NSString alloc] initWithData:[NSData dataWithContentsOfFile:errPath] encoding:NSUTF8StringEncoding] ?: @"";
    [fm removeItemAtPath:outPath error:NULL];
    [fm removeItemAtPath:errPath error:NULL];
    if (out.length && err.length) out = [out stringByAppendingFormat:@"\n%@", err];
    else if (!out.length) out = err;
    if (output) *output = out;
    return task.terminationStatus == 0;
}

static NSString *ESFMACleanToolOutput(NSString *output) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSString *line in [output componentsSeparatedByString:@"\n"]) {
        NSString *t = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (t.length) [lines addObject:t];
    }
    return [lines componentsJoinedByString:@" "];
}

static NSDictionary * _Nullable ESFMADiskInfo(NSString *target) {
    NSString *out = nil;
    if (!ESFMARunTool(@"/usr/sbin/diskutil", @[@"info", @"-plist", target], &out)) return nil;
    NSData *data = [out dataUsingEncoding:NSUTF8StringEncoding];
    id plist = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL] : nil;
    return [plist isKindOfClass:[NSDictionary class]] ? plist : nil;
}

static unsigned long long ESFMAFreeBytesAtPath(NSString *path) {
    struct statfs sb;
    if (statfs(path.fileSystemRepresentation, &sb) != 0) return 0;
    return (unsigned long long)sb.f_bavail * (unsigned long long)sb.f_bsize;
}

// Removes folders that macOS puts on every mounted volume (.Spotlight-V100, .fseventsd, ...).
static void ESFMARemoveVolumeSystemItems(NSString *dir) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray<NSString *> *names = @[@".Spotlight-V100", @".fseventsd", @".Trashes", @".TemporaryItems",
                                   @".DocumentRevisions-V100", @".com.apple.timemachine.donotpresent",
                                   @".AppleDouble", @".AppleDB", @".AppleDesktop"];
    for (NSString *n in names) {
        [fm removeItemAtPath:[dir stringByAppendingPathComponent:n] error:NULL];
    }
}

static BOOL ESFMAAPFSContainerHasVolumeNamed(NSString *containerRef, NSString *name) {
    NSString *out = nil;
    if (!ESFMARunTool(@"/usr/sbin/diskutil", @[@"apfs", @"list", @"-plist"], &out)) return YES;   // cannot check: let addVolume report it
    NSData *data = [out dataUsingEncoding:NSUTF8StringEncoding];
    id root = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL] : nil;
    if (![root isKindOfClass:[NSDictionary class]]) return YES;
    for (NSDictionary *c in root[@"Containers"]) {
        if (![c[@"ContainerReference"] isEqual:containerRef]) continue;
        for (NSDictionary *v in c[@"Volumes"]) {
            if ([v[@"Name"] isEqual:name]) return YES;
        }
    }
    return NO;
}

#pragma mark - Manager

@interface ESFMAManager ()
@property (nonatomic, readwrite) NSArray<ESFMAVolume *> *volumes;
@property (nonatomic, readwrite) NSArray<ESFMAAppInfo *> *apps;
@property (nonatomic, strong) NSMutableArray<ESFMARecord *> *records;
@property (nonatomic, strong) NSMutableOrderedSet<NSString *> *knownApps;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *dataSizeCache;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *bundleSizeCache;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic) BOOL scanning;
@property (nonatomic) BOOL busy;
@property (nonatomic, readwrite) BOOL dataPermissionDenied;
@property (nonatomic) BOOL started;
@property (nonatomic) BOOL polling;
@property (nonatomic, strong) NSDate *pendingRetryAfter;
@end

@implementation ESFMAManager

+ (instancetype)sharedManager {
    static ESFMAManager *shared = nil;
    @synchronized(self) {
        if (!shared) shared = [[ESFMAManager alloc] init];
    }
    return shared;
}

- (instancetype)init {
    if ((self = [super init])) {
        _volumes = @[];
        _apps = @[];
        _records = [NSMutableArray array];
        _knownApps = [NSMutableOrderedSet orderedSet];
        _dataSizeCache = [NSMutableDictionary dictionary];
        _bundleSizeCache = [NSMutableDictionary dictionary];
    }
    return self;
}

#pragma mark Paths and config

- (NSString *)supportDirectory {
    NSURL *base = [[NSFileManager defaultManager] URLForDirectory:NSApplicationSupportDirectory
                                                         inDomain:NSUserDomainMask
                                                appropriateForURL:nil
                                                           create:YES
                                                            error:NULL];
    NSString *dir = [base.path stringByAppendingPathComponent:@"ESFMA"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    return dir;
}

- (NSString *)configPath {
    return [[self supportDirectory] stringByAppendingPathComponent:@"config.json"];
}

- (void)loadConfig {
    NSData *data = [NSData dataWithContentsOfFile:[self configPath]];
    if (!data) return;
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (![root isKindOfClass:[NSDictionary class]]) return;
    for (NSDictionary *d in root[@"records"]) {
        if (![d isKindOfClass:[NSDictionary class]]) continue;
        ESFMARecord *r = [ESFMARecord new];
        r.appName = d[@"appName"] ?: @"";
        r.bundleID = d[@"bundleID"] ?: @"";
        r.volumeUUID = d[@"volumeUUID"] ?: @"";
        r.volumeName = d[@"volumeName"] ?: @"";
        r.state = d[@"state"] ?: @"active";
        if ([d[@"paths"] isKindOfClass:[NSArray class]]) {
            for (NSString *p in d[@"paths"]) {
                // Only links are managed paths. A real folder is listed from the app's data paths again.
                if ([p isKindOfClass:[NSString class]] && ESFMAIsSymlink(p)) [r.paths addObject:p];
            }
        }
        if ([d[@"mounts"] isKindOfClass:[NSDictionary class]]) {
            for (id key in d[@"mounts"]) {
                id val = d[@"mounts"][key];
                if (![key isKindOfClass:[NSString class]] || ![val isKindOfClass:[NSDictionary class]]) continue;
                NSMutableDictionary *info = [NSMutableDictionary dictionary];
                for (NSString *k in @[@"volume", @"uuid"]) {
                    if ([val[k] isKindOfClass:[NSString class]]) info[k] = val[k];
                }
                if (info[@"uuid"]) r.mounts[key] = info;
            }
        }
        if (r.paths.count > 0 || r.mounts.count > 0 || [r.state isEqualToString:@"pending"]) [self.records addObject:r];
    }
    if ([root[@"knownApps"] isKindOfClass:[NSArray class]]) {
        [self.knownApps addObjectsFromArray:root[@"knownApps"]];
    }
}

- (void)saveConfig {
    NSMutableArray *recs = [NSMutableArray array];
    for (ESFMARecord *r in self.records) {
        [recs addObject:@{@"appName": r.appName,
                          @"bundleID": r.bundleID,
                          @"volumeUUID": r.volumeUUID,
                          @"volumeName": r.volumeName,
                          @"state": r.state,
                          @"paths": r.paths,
                          @"mounts": r.mounts}];
    }
    NSDictionary *root = @{@"records": recs, @"knownApps": self.knownApps.array};
    NSData *data = [NSJSONSerialization dataWithJSONObject:root options:NSJSONWritingPrettyPrinted error:NULL];
    [data writeToFile:[self configPath] atomically:YES];
}

#pragma mark Start and monitoring

- (void)start {
    if (self.started) return;
    self.started = YES;
    [self loadConfig];
    [self refreshVolumes];

    NSNotificationCenter *nc = NSWorkspace.sharedWorkspace.notificationCenter;
    [nc addObserver:self selector:@selector(volumeDidMount:) name:NSWorkspaceDidMountNotification object:nil];
    [nc addObserver:self selector:@selector(volumeDidUnmount:) name:NSWorkspaceDidUnmountNotification object:nil];

    BOOL firstRun = self.knownApps.count == 0 && self.records.count == 0;
    if (firstRun) {
        // Do not ask about apps that are already installed on the first run.
        for (ESFMAAppInfo *a in [self scanBundlesSyncWithVolumes:[self.volumes copy]]) [self.knownApps addObject:a.path];
        [self saveConfig];
    }

    // Repair links that are missing while the drive is already plugged in at launch.
    for (ESFMAVolume *vol in [self.volumes copy]) [self ensureSymlinksForVolume:vol];
    for (ESFMAVolume *vol in [self.volumes copy]) [self ensureMountsForVolume:vol];

    [self refreshAppsWithCompletion:nil];
    [self processPendingRecords];

    __weak typeof(self) weakSelf = self;
    self.timer = [NSTimer scheduledTimerWithTimeInterval:5.0 repeats:YES block:^(NSTimer *t) {
        [weakSelf timerFired];
    }];
}

- (void)timerFired {
    [self pollForNewApps];
    [self processPendingRecords];
    [self refreshAppsWithCompletion:nil];
}

- (void)volumeDidMount:(NSNotification *)note {
    NSURL *url = note.userInfo[NSWorkspaceVolumeURLKey];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self refreshVolumes];
        [self.dataSizeCache removeAllObjects];
        if (url) {
            ESFMAVolume *vol = [self volumeMatchingURL:url];
            if (vol) {
                if (self.busy) {
                    // A transfer is writing links right now. Repair after it finishes.
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        [self refreshVolumes];
                        ESFMAVolume *later = [self volumeMatchingURL:url];
                        if (later && !self.busy) [self ensureSymlinksForVolume:later];
                        if (later && !self.busy) [self ensureMountsForVolume:later];
                        if (!later && !self.busy) [self ensureMountsForMountedURL:url];
                        [self refreshAppsWithCompletion:nil];
                    });
                } else {
                    [self ensureSymlinksForVolume:vol];
                    [self ensureMountsForVolume:vol];
                }
            } else {
                // One of ESFMA's own data volumes (for example "ESFMA Game ...").
                if (self.busy) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        if (!self.busy) [self ensureMountsForMountedURL:url];
                        [self refreshAppsWithCompletion:nil];
                    });
                } else {
                    [self ensureMountsForMountedURL:url];
                }
            }
        }
        [self saveConfig];
        [[NSNotificationCenter defaultCenter] postNotificationName:ESFMAManagerDidChangeNotification object:self];
        [self refreshAppsWithCompletion:nil];
        [self processPendingRecords];
    });
}

- (void)volumeDidUnmount:(NSNotification *)note {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self refreshVolumes];
        [self.dataSizeCache removeAllObjects];
        [[NSNotificationCenter defaultCenter] postNotificationName:ESFMAManagerDidChangeNotification object:self];
        [self refreshAppsWithCompletion:nil];
    });
}

#pragma mark Volumes

- (void)refreshVolumes {
    NSMutableArray<ESFMAVolume *> *result = [NSMutableArray array];
    NSArray<NSURLResourceKey> *keys = @[NSURLVolumeNameKey,
                                        NSURLVolumeUUIDStringKey,
                                        NSURLVolumeIsInternalKey,
                                        NSURLVolumeIsLocalKey,
                                        NSURLVolumeAvailableCapacityForImportantUsageKey,
                                        NSURLVolumeAvailableCapacityKey,
                                        NSURLVolumeTotalCapacityKey];
    NSArray<NSURL *> *urls = [[NSFileManager defaultManager] mountedVolumeURLsIncludingResourceValuesForKeys:keys
                                                                                                       options:0];
    for (NSURL *url in urls) {
        NSString *path = url.path;
        if (!path.length) continue;
        if (![path hasPrefix:@"/Volumes/"]) continue;   // skip temp mounts (PlayCover wrappers, disk images in /private/var)
        if ([path hasPrefix:@"/System/Volumes/"]) continue;
        NSDictionary *v = [url resourceValuesForKeys:keys error:NULL];
        BOOL isInternal = [v[NSURLVolumeIsInternalKey] boolValue];
        BOOL isLocal = [v[NSURLVolumeIsLocalKey] boolValue];
        if (isInternal || !isLocal) continue;
        NSString *vName = v[NSURLVolumeNameKey] ?: path.lastPathComponent;
        NSString *vUUID = v[NSURLVolumeUUIDStringKey] ?: vName;
        // Skip ESFMA's own data volumes (mounted at app data paths or waiting to be remounted).
        if ([vName hasPrefix:@"ESFMA "]) continue;
        BOOL ownVolume = NO;
        for (ESFMARecord *r in self.records) {
            for (NSDictionary *m in r.mounts.allValues) {
                if ([m[@"uuid"] isEqual:vUUID]) { ownVolume = YES; break; }
            }
            if (ownVolume) break;
        }
        if (ownVolume) continue;
        ESFMAVolume *vol = [ESFMAVolume new];
        vol.url = url;
        vol.path = path;
        vol.name = vName;
        vol.uuid = vUUID;
        NSNumber *free = v[NSURLVolumeAvailableCapacityForImportantUsageKey] ?: v[NSURLVolumeAvailableCapacityKey];
        vol.freeBytes = free ? free.unsignedLongLongValue : 0;
        vol.totalBytes = [v[NSURLVolumeTotalCapacityKey] unsignedLongLongValue];
        [result addObject:vol];
    }
    [result sortUsingComparator:^NSComparisonResult(ESFMAVolume *a, ESFMAVolume *b) {
        return [a.name localizedCaseInsensitiveCompare:b.name];
    }];
    self.volumes = result;
}

- (nullable ESFMAVolume *)volumeMatchingURL:(NSURL *)url {
    NSString *path = url.path;
    for (ESFMAVolume *v in self.volumes) {
        if ([v.path isEqualToString:path] || [v.url isEqual:url]) return v;
    }
    return nil;
}

- (BOOL)volume:(ESFMAVolume *)vol matchesRecord:(ESFMARecord *)record {
    if (record.volumeUUID.length && [record.volumeUUID isEqualToString:vol.uuid]) return YES;
    // Fall back to the name when the drive got a new UUID, but only when the name is unique.
    if (record.volumeName.length && [record.volumeName isEqualToString:vol.name]) {
        int matches = 0;
        for (ESFMAVolume *v in self.volumes) {
            if ([v.name isEqualToString:record.volumeName]) matches++;
        }
        return matches == 1;
    }
    return NO;
}

- (nullable ESFMAVolume *)volumeForRecord:(ESFMARecord *)record {
    NSArray<ESFMAVolume *> *volumes = [self.volumes copy];
    for (ESFMAVolume *v in volumes) {
        if ([self volume:v matchesRecord:record]) return v;
    }
    return nil;
}

- (unsigned long long)freeSpaceOnVolume:(ESFMAVolume *)vol {
    NSNumber *n = nil;
    [vol.url getResourceValue:&n forKey:NSURLVolumeAvailableCapacityForImportantUsageKey error:NULL];
    if (!n) [vol.url getResourceValue:&n forKey:NSURLVolumeAvailableCapacityKey error:NULL];
    return n ? n.unsignedLongLongValue : 0;
}

#pragma mark App scanning

- (NSArray<NSString *> *)bundlePathsSyncWithVolumes:(NSArray<ESFMAVolume *> *)volumes {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *home = NSHomeDirectory();

    NSMutableArray<NSString *> *roots = [NSMutableArray arrayWithObjects:@"/Applications",
                                         [home stringByAppendingPathComponent:@"Applications"], nil];
    for (ESFMAVolume *v in volumes) {
        NSString *applications = [v.path stringByAppendingPathComponent:@"Applications"];
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:applications isDirectory:&isDir] && isDir) [roots addObject:applications];
        // Apps placed at the top level of the drive.
        for (NSString *entry in [fm contentsOfDirectoryAtPath:v.path error:NULL] ?: @[]) {
            if (![entry.pathExtension.lowercaseString isEqualToString:@"app"]) continue;
            NSString *p = [v.path stringByAppendingPathComponent:entry];
            [out addObject:p];
        }
    }

    for (NSString *root in roots) {
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:root isDirectory:&isDir] || !isDir) continue;
        [self collectBundlesUnder:root depth:2 into:out];
    }
    return out;
}

- (void)collectBundlesUnder:(NSString *)dir depth:(NSInteger)depth into:(NSMutableArray<NSString *> *)out {
    if (depth <= 0) return;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray<NSString *> *entries = [fm contentsOfDirectoryAtPath:dir error:NULL];
    for (NSString *entry in entries) {
        if ([entry hasPrefix:@"."]) continue;
        NSString *p = [dir stringByAppendingPathComponent:entry];
        if ([entry.pathExtension.lowercaseString isEqualToString:@"app"]) {
            if (![out containsObject:p]) [out addObject:p];
            continue;
        }
        if (ESFMAIsRealDirectory(p)) [self collectBundlesUnder:p depth:depth - 1 into:out];
    }
}

- (NSDictionary *)infoPlistForBundlePath:(NSString *)path {
    NSMutableArray<NSString *> *candidates = [NSMutableArray arrayWithObjects:
        [path stringByAppendingPathComponent:@"Contents/Info.plist"],
        [path stringByAppendingPathComponent:@"Info.plist"], nil];
    // Wrapped iOS apps (PlayCover and similar) keep the real app in Wrapper/<name>.app.
    NSString *wrapper = [path stringByAppendingPathComponent:@"Wrapper"];
    for (NSString *entry in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:wrapper error:NULL] ?: @[]) {
        if ([entry.pathExtension.lowercaseString isEqualToString:@"app"]) {
            [candidates addObject:[[wrapper stringByAppendingPathComponent:entry] stringByAppendingPathComponent:@"Info.plist"]];
        }
    }
    for (NSString *plistPath in candidates) {
        NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:plistPath];
        if (plist.count) return plist;
    }
    return @{};
}

- (ESFMAAppInfo *)appInfoForPath:(NSString *)path volumes:(NSArray<ESFMAVolume *> *)volumes {
    ESFMAAppInfo *app = [ESFMAAppInfo new];
    app.path = path;
    NSDictionary *plist = [self infoPlistForBundlePath:path];
    NSString *bid = [plist[@"CFBundleIdentifier"] isKindOfClass:[NSString class]] ? plist[@"CFBundleIdentifier"] : @"";
    NSString *name = [plist[@"CFBundleDisplayName"] isKindOfClass:[NSString class]] ? plist[@"CFBundleDisplayName"] : nil;
    if (!name.length && [plist[@"CFBundleName"] isKindOfClass:[NSString class]]) name = plist[@"CFBundleName"];
    if (!name.length) name = path.lastPathComponent.stringByDeletingPathExtension;
    app.name = name;
    app.bundleID = bid;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray<NSString *> *storeMarks = @[
        [path stringByAppendingPathComponent:@"Contents/_MASReceipt/receipt"],
        [path stringByAppendingPathComponent:@"_MASReceipt/receipt"],
        [path stringByAppendingPathComponent:@"Wrapper/iTunesMetadata.plist"],
        [path stringByAppendingPathComponent:@"iTunesMetadata.plist"],
        [path stringByAppendingPathComponent:@"Contents/iTunesMetadata.plist"],
    ];
    for (NSString *mark in storeMarks) {
        if ([fm fileExistsAtPath:mark]) { app.appStore = YES; break; }
    }
    // Sandboxed apps (for example iPhone/iPad apps run with PlayCover) have a container
    // named by the bundle ID. A link out of that container opens, but the app cannot
    // write or delete its data through it.
    if (bid.length) {
        NSString *container = [NSHomeDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"Library/Containers/%@", bid]];
        if ([fm fileExistsAtPath:container]) app.sandboxed = YES;
    }
    // Wrapped iPhone/iPad apps keep the real app in Wrapper/<name>.app.
    NSString *wrapperDir = [path stringByAppendingPathComponent:@"Wrapper"];
    if ([fm fileExistsAtPath:[wrapperDir stringByAppendingPathComponent:@"iTunesMetadata.plist"]]) app.wrappedIOS = YES;
    for (NSString *entry in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:wrapperDir error:NULL] ?: @[]) {
        if ([entry.pathExtension.lowercaseString isEqualToString:@"app"]) { app.wrappedIOS = YES; break; }
    }
    for (ESFMAVolume *v in volumes) {
        if ([path hasPrefix:[v.path stringByAppendingString:@"/"]]) {
            app.location = v.name;
            return app;
        }
    }
    NSString *home = NSHomeDirectory();
        if ([path hasPrefix:[home stringByAppendingPathComponent:@"Applications/"]] ) app.location = ESFMATr(@"User Applications");
    else if ([path hasPrefix:@"/Applications/"]) app.location = ESFMATr(@"Applications");
    else app.location = path.stringByDeletingLastPathComponent;
    return app;
}

- (NSArray<ESFMAAppInfo *> *)scanBundlesSyncWithVolumes:(NSArray<ESFMAVolume *> *)volumes {
    NSMutableArray<ESFMAAppInfo *> *apps = [NSMutableArray array];
    for (NSString *path in [self bundlePathsSyncWithVolumes:volumes]) {
        [apps addObject:[self appInfoForPath:path volumes:volumes]];
    }
    return apps;
}

- (unsigned long long)cachedBundleSizeForPath:(NSString *)path stat:(struct stat)st {
    NSString *key = [NSString stringWithFormat:@"%@|%lld|%lld", path, (long long)st.st_mtimespec.tv_sec, (long long)st.st_size];
    NSNumber *cached = self.bundleSizeCache[key];
    if (cached) return cached.unsignedLongLongValue;
    unsigned long long size = ESFMASizeOfDirectory(path);
    // Drop old entries for this path.
    for (NSString *k in [self.bundleSizeCache.allKeys copy]) {
        if ([k hasPrefix:[path stringByAppendingString:@"|"]]) [self.bundleSizeCache removeObjectForKey:k];
    }
    self.bundleSizeCache[key] = @(size);
    return size;
}

- (void)refreshAppsWithCompletion:(void (^)(void))completion {
    if (self.scanning) { if (completion) completion(); return; }
    self.scanning = YES;
    NSArray<ESFMAVolume *> *volumes = [self.volumes copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray<ESFMAAppInfo *> *apps = [NSMutableArray array];
        for (ESFMAAppInfo *app in [self scanBundlesSyncWithVolumes:volumes]) {
            struct stat st;
            unsigned long long size = 0;
            if (lstat(app.path.fileSystemRepresentation, &st) == 0) {
                size = [self cachedBundleSizeForPath:app.path stat:st];
            }
            app.size = size;
            [apps addObject:app];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self.scanning = NO;
            for (ESFMAAppInfo *app in apps) {
                ESFMARecord *rec = [self recordForApp:app];
                app.movedToUSB = (ESFMAIsSymlink(app.path) && rec != nil);
            }
            self.apps = apps;
            if (completion) completion();
            [[NSNotificationCenter defaultCenter] postNotificationName:ESFMAManagerAppsDidChangeNotification object:self];
        });
    });
}

- (void)pollForNewApps {
    if (self.polling) return;
    self.polling = YES;
    NSArray<ESFMAVolume *> *volumes = [self.volumes copy];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSMutableArray<ESFMAAppInfo *> *bundles = [NSMutableArray array];
        for (NSString *path in [weakSelf bundlePathsSyncWithVolumes:volumes]) {
            [bundles addObject:[weakSelf appInfoForPath:path volumes:volumes]];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            ESFMAManager *strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.polling = NO;
            [strongSelf processNewAppScan:bundles volumes:volumes];
        });
    });
}

- (void)processNewAppScan:(NSArray<ESFMAAppInfo *> *)bundles volumes:(NSArray<ESFMAVolume *> *)volumes {
    NSMutableArray<ESFMAAppInfo *> *newApps = [NSMutableArray array];
    BOOL changed = NO;
    for (ESFMAAppInfo *app in bundles) {
        if ([self.knownApps containsObject:app.path]) continue;
        [self.knownApps addObject:app.path];
        changed = YES;
        // Only ask about apps installed on this Mac, not apps already living on a USB drive.
        BOOL onUSB = NO;
        for (ESFMAVolume *v in volumes) {
            if ([app.path hasPrefix:[v.path stringByAppendingString:@"/"]]) { onUSB = YES; break; }
        }
        if (!onUSB) [newApps addObject:app];
    }
    if (changed) [self saveConfig];
    if (newApps.count) {
        [[NSNotificationCenter defaultCenter] postNotificationName:ESFMAManagerNewAppsNotification
                                                            object:self
                                                          userInfo:@{@"apps": newApps}];
    }
}

#pragma mark Records

- (nullable ESFMARecord *)recordForApp:(ESFMAAppInfo *)app {
    if (app.path.length) {
        for (ESFMARecord *r in self.records) {
            if ([r.paths containsObject:app.path]) return r;
        }
    }
    if (app.bundleID.length) {
        for (ESFMARecord *r in self.records) {
            if (r.bundleID.length && [r.bundleID isEqualToString:app.bundleID]) return r;
        }
    }
    for (ESFMARecord *r in self.records) {
        if (!r.bundleID.length && [r.appName isEqualToString:app.name]) return r;
    }
    return nil;
}

- (ESFMARecord *)ensureRecordForApp:(ESFMAAppInfo *)app {
    ESFMARecord *rec = [self recordForApp:app];
    if (rec) return rec;
    rec = [ESFMARecord new];
    rec.appName = app.name;
    rec.bundleID = app.bundleID ?: @"";
    rec.state = @"active";
    [self.records addObject:rec];
    return rec;
}

- (void)removeRecordIfEmpty:(ESFMARecord *)rec {
    if (rec.paths.count == 0 && rec.mounts.count == 0 && ![rec.state isEqualToString:@"pending"]) {
        [self.records removeObject:rec];
    }
}

- (BOOL)appIsRunning:(ESFMAAppInfo *)app {
    if (!app.bundleID.length) return NO;
    for (NSRunningApplication *ra in NSWorkspace.sharedWorkspace.runningApplications) {
        if ([ra.bundleIdentifier isEqualToString:app.bundleID]) return YES;
    }
    return NO;
}

- (BOOL)runningBundleID:(NSString *)bundleID {
    if (!bundleID.length) return NO;
    for (NSRunningApplication *ra in NSWorkspace.sharedWorkspace.runningApplications) {
        if ([ra.bundleIdentifier isEqualToString:bundleID]) return YES;
    }
    return NO;
}

- (void)keepAppOnMac:(ESFMAAppInfo *)app {
    [self.knownApps addObject:app.path];
    [self saveConfig];
}

- (void)assignPendingDataForApp:(ESFMAAppInfo *)app toVolume:(ESFMAVolume *)volume {
    ESFMARecord *existing = [self recordForApp:app];
    if (existing.paths.count > 0) {
        // Data already lives on a drive. Do not move the record to a different drive.
        return;
    }
    NSString *folder = [self appFolderForName:app.name volumePath:volume.path];
    NSError *error = nil;
    if (![[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:&error]) {
        return;   // drive is read-only or full: do not save a pending record
    }
    ESFMARecord *rec = existing ?: [self ensureRecordForApp:app];
    rec.appName = app.name;
    rec.bundleID = app.bundleID ?: @"";
    rec.volumeUUID = volume.uuid;
    rec.volumeName = volume.name;
    rec.state = @"pending";
    [self saveConfig];
    [[NSNotificationCenter defaultCenter] postNotificationName:ESFMAManagerDidChangeNotification object:self];
}

- (void)processPendingRecords {
    if (self.busy) return;
    if (self.pendingRetryAfter && [self.pendingRetryAfter timeIntervalSinceNow] > 0) return;
    for (ESFMARecord *rec in [self.records copy]) {
        if (![rec.state isEqualToString:@"pending"]) continue;
        if (!rec.bundleID.length) continue;   // cannot tell when this app is running
        ESFMAVolume *vol = [self volumeForRecord:rec];
        if (!vol) continue;
        if ([self runningBundleID:rec.bundleID]) continue;   // wait until the app quits
        NSMutableArray<NSString *> *existing = [NSMutableArray array];
        for (NSString *p in [self candidateDataPathsForBundleID:rec.bundleID appName:rec.appName]) {
            if (ESFMAIsRealDirectory(p) && !ESFMAIsSymlink(p)) [existing addObject:p];
        }
        if (existing.count == 0) continue;

        self.busy = YES;
        NSString *volumePath = vol.path;
        NSString *appName = rec.appName;
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSMutableArray<NSString *> *moved = [NSMutableArray array];
            NSError *firstError = nil;
            for (NSString *p in existing) {
                NSError *err = nil;
                if ([weakSelf moveDirectoryAtPath:p appName:appName volumePath:volumePath error:&err]) {
                    [moved addObject:p];
                } else if (!firstError) {
                    firstError = err;
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                ESFMAManager *strongSelf = weakSelf;
                if (!strongSelf) return;
                [rec.paths addObjectsFromArray:moved];
                if (moved.count) rec.state = @"active";
                if (firstError) {
                    // Wait before the next try so a full or read-only drive is not hammered.
                    strongSelf.pendingRetryAfter = [NSDate dateWithTimeIntervalSinceNow:120];
                }
                strongSelf.busy = NO;
                [strongSelf.dataSizeCache removeAllObjects];
                [strongSelf saveConfig];
                [[NSNotificationCenter defaultCenter] postNotificationName:ESFMAManagerDidChangeNotification object:strongSelf];
            });
        });
        return;
    }
}

#pragma mark Data items for the UI

// Real subfolders of a container's Data folder (Documents, Library, ...).
- (NSArray<NSString *> *)dataSubfoldersOfContainer:(NSString *)container {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    NSString *data = [container stringByAppendingPathComponent:@"Data"];
    NSError *error = nil;
    NSArray<NSString *> *entries = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:data error:&error];
    if (!entries) {
        // macOS refused to list the folder: ESFMA needs Full Disk Access.
        if (ESFMAIsPermissionError(error)) self.dataPermissionDenied = YES;
        return out;
    }
    for (NSString *entry in entries) {
        if ([entry hasPrefix:@"."]) continue;
        NSString *child = [data stringByAppendingPathComponent:entry];
        if (ESFMAIsRealDirectory(child)) [out addObject:child];
    }
    return out;
}

- (NSArray<NSString *> *)candidateDataPathsForBundleID:(NSString *)bundleID appName:(NSString *)name {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    NSString *lib = [NSHomeDirectory() stringByAppendingPathComponent:@"Library"];
    void (^add)(NSString *) = ^(NSString *p) {
        if (p.length && ![out containsObject:p]) [out addObject:p];
    };
    if (bundleID.length) {
        // macOS will not let anything replace a container folder or its Data folder with a
        // symlink, and the container metadata file cannot be read. So list the real subfolders
        // inside Data (Documents, Library, ...) and link those one by one.
        NSString *container = [lib stringByAppendingPathComponent:[@"Containers" stringByAppendingPathComponent:bundleID]];
        [out addObjectsFromArray:[self dataSubfoldersOfContainer:container]];
        // Mac App Store iOS apps (iPhone/iPad apps on Apple silicon) keep their data in a
        // container named by a UUID, not by the bundle ID. Find it by bundle-ID markers
        // inside its Library (Caches/<id>, HTTPStorages/<id>, Preferences/<id>.plist).
        NSString *containersDir = [lib stringByAppendingPathComponent:@"Containers"];
        NSCharacterSet *hex = [NSCharacterSet characterSetWithCharactersInString:@"0123456789ABCDEFabcdef-"];
        NSError *listError = nil;
        NSArray<NSString *> *containerEntries = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:containersDir error:&listError];
        if (!containerEntries && ESFMAIsPermissionError(listError)) self.dataPermissionDenied = YES;
        for (NSString *entry in containerEntries ?: @[]) {
            if (entry.length != 36 || [entry rangeOfCharacterFromSet:[hex invertedSet]].location != NSNotFound) continue;
            NSString *uuidData = [[containersDir stringByAppendingPathComponent:entry] stringByAppendingPathComponent:@"Data"];
            NSArray *markers = @[
                [NSString stringWithFormat:@"Library/Caches/%@", bundleID],
                [NSString stringWithFormat:@"Library/HTTPStorages/%@", bundleID],
                [NSString stringWithFormat:@"Library/Preferences/%@.plist", bundleID],
                [NSString stringWithFormat:@"Library/Application Support/%@", bundleID],
            ];
            BOOL match = NO;
            for (NSString *m in markers) {
                if (ESFMAExists([uuidData stringByAppendingPathComponent:m])) { match = YES; break; }
            }
            if (match) [out addObjectsFromArray:[self dataSubfoldersOfContainer:[containersDir stringByAppendingPathComponent:entry]]];
        }
        add([lib stringByAppendingPathComponent:[@"Application Support" stringByAppendingPathComponent:bundleID]]);
        add([lib stringByAppendingPathComponent:[@"Caches" stringByAppendingPathComponent:bundleID]]);
        add([lib stringByAppendingPathComponent:[@"HTTPStorages" stringByAppendingPathComponent:bundleID]]);
        add([lib stringByAppendingPathComponent:[@"WebKit" stringByAppendingPathComponent:bundleID]]);
    }
    if (name.length) {
        add([lib stringByAppendingPathComponent:[@"Application Support" stringByAppendingPathComponent:name]]);
        add([lib stringByAppendingPathComponent:[@"Caches" stringByAppendingPathComponent:name]]);
    }
    if (bundleID.length) {
        NSString *gc = [lib stringByAppendingPathComponent:@"Group Containers"];
        for (NSString *entry in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:gc error:NULL] ?: @[]) {
            if ([entry containsString:bundleID]) add([gc stringByAppendingPathComponent:entry]);
        }
    }
    return out;
}

- (NSString *)displayPathForPath:(NSString *)path {
    NSString *home = NSHomeDirectory();
    if ([path hasPrefix:[home stringByAppendingString:@"/"]]) {
        return [@"~" stringByAppendingString:[path substringFromIndex:home.length]];
    }
    return path;
}

- (NSString *)statusForPath:(NSString *)path {
    NSString *dest = ESFMALinkDestination(path);
    if (!dest) return @"Not linked";
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm fileExistsAtPath:dest]) {
        // Find the drive name from the records for a nicer label.
        for (ESFMARecord *r in self.records) {
            if ([r.paths containsObject:path]) {
                return [NSString stringWithFormat:@"%@ not connected", r.volumeName.length ? r.volumeName : @"USB drive"];
            }
        }
        return @"Drive not connected";
    }
    for (ESFMAVolume *v in self.volumes) {
        if ([dest hasPrefix:[v.path stringByAppendingString:@"/"]]) {
            return [NSString stringWithFormat:@"On USB: %@", v.name];
        }
    }
    return @"Linked";
}

- (unsigned long long)cachedDataSizeForPath:(NSString *)path {
    NSNumber *cached = self.dataSizeCache[path];
    return cached ? cached.unsignedLongLongValue : 0;
}

- (void)invalidateSizeCache {
    [self.dataSizeCache removeAllObjects];
}

// Folder sizes can take seconds on big games. Compute them off the main thread and
// tell the UI when they are ready.
- (void)scheduleSizeFillForPaths:(NSArray<NSString *> *)paths {
    NSMutableArray<NSString *> *missing = [NSMutableArray array];
    for (NSString *p in paths) {
        if (!self.dataSizeCache[p]) [missing addObject:p];
    }
    if (missing.count == 0) return;
    for (NSString *p in missing) self.dataSizeCache[p] = @0;   // mark as in progress
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSMutableDictionary<NSString *, NSNumber *> *sizes = [NSMutableDictionary dictionary];
        for (NSString *p in missing) {
            NSString *dest = ESFMALinkDestination(p);
            sizes[p] = @(ESFMASizeOfDirectory(dest ?: p));
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            ESFMAManager *strongSelf = weakSelf;
            if (!strongSelf) return;
            [strongSelf.dataSizeCache addEntriesFromDictionary:sizes];
            [[NSNotificationCenter defaultCenter] postNotificationName:ESFMAManagerAppsDidChangeNotification object:strongSelf];
        });
    });
}

- (NSArray<ESFMADataItem *> *)dataItemsForApp:(ESFMAAppInfo *)app {
    NSMutableArray<ESFMADataItem *> *items = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    ESFMARecord *rec = [self recordForApp:app];
    self.dataPermissionDenied = NO;

    // Data folders mounted from USB volumes (App Store apps). Checked before links so a
    // mounted path is never shown as a plain local folder.
    for (NSString *p in [rec.mounts.allKeys copy]) {
        if (!ESFMAExists(p) && !ESFMAIsMountPoint(p)) continue;
        ESFMADataItem *item = [ESFMADataItem new];
        item.path = p;
        item.displayPath = [self displayPathForPath:p];
        item.managed = YES;
        item.mounted = YES;
        item.local = NO;
        NSString *volName = rec.mounts[p][@"volume"];
        if (ESFMAIsMountPoint(p)) {
            item.reachable = YES;
            item.status = [NSString stringWithFormat:ESFMATr(@"Mounted: %@"), volName.length ? volName : @"USB volume"];
        } else {
            item.reachable = NO;
            BOOL driveHere = [self volumeForRecord:rec] != nil;
            BOOL localData = NO;
            if (ESFMAIsRealDirectory(p)) {
                localData = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:p error:NULL].count > 0;
            }
            if (!driveHere) item.status = ESFMATr(@"Not mounted (plug in drive)");
            else if (localData) {
                item.status = ESFMATr(@"Not mounted (new data on this Mac)");
                item.localDataBlocking = YES;
            } else item.status = ESFMATr(@"Not mounted (drive connected)");
        }
        item.size = [self cachedDataSizeForPath:p];
        [items addObject:item];
        [seen addObject:p];
    }

    // Linked paths from the record (this includes an app bundle moved to USB).
    for (NSString *p in [rec.paths copy]) {
        if (!ESFMAExists(p)) continue;
        if (!ESFMAIsSymlink(p) && ESFMAIsRealDirectory(p)) {
            // The app recreated a real folder locally. Show it as local so it can be moved again.
            ESFMADataItem *item = [ESFMADataItem new];
            item.path = p;
            item.displayPath = [self displayPathForPath:p];
            item.managed = NO;
            item.local = YES;
            item.reachable = YES;
            item.status = ESFMATr(@"On this Mac");
            item.size = [self cachedDataSizeForPath:p];
            [items addObject:item];
            [seen addObject:p];
            continue;
        }
        ESFMADataItem *item = [ESFMADataItem new];
        item.path = p;
        item.displayPath = [self displayPathForPath:p];
        item.managed = YES;
        item.local = NO;
        NSString *dest = ESFMALinkDestination(p);
        item.reachable = dest ? [[NSFileManager defaultManager] fileExistsAtPath:dest] : NO;
        item.status = [self statusForPath:p];
        item.size = [self cachedDataSizeForPath:p];
        [items addObject:item];
        [seen addObject:p];
    }
    if (ESFMAIsSymlink(app.path) && ![seen containsObject:app.path]) {
        ESFMADataItem *item = [ESFMADataItem new];
        item.path = app.path;
        item.displayPath = [self displayPathForPath:app.path];
        item.managed = YES;
        item.status = [self statusForPath:app.path];
        NSString *dest = ESFMALinkDestination(app.path);
        item.reachable = dest ? [[NSFileManager defaultManager] fileExistsAtPath:dest] : NO;
        item.size = 0;
        [items addObject:item];
        [seen addObject:app.path];
    }

    for (NSString *p in [self candidateDataPathsForBundleID:app.bundleID appName:app.name]) {
        if ([seen containsObject:p]) continue;
        if (!ESFMAExists(p)) continue;
        ESFMADataItem *item = [ESFMADataItem new];
        item.path = p;
        item.displayPath = [self displayPathForPath:p];
        if (ESFMAIsSymlink(p)) {
            item.managed = YES;
            item.local = NO;
            item.status = [self statusForPath:p];
            NSString *dest = ESFMALinkDestination(p);
            item.reachable = dest ? [[NSFileManager defaultManager] fileExistsAtPath:dest] : NO;
        } else if (ESFMAIsRealDirectory(p)) {
            item.managed = NO;
            item.local = YES;
            item.reachable = YES;
            item.status = ESFMATr(@"On this Mac");
        } else {
            continue;
        }
        item.size = [self cachedDataSizeForPath:p];
        [items addObject:item];
        [seen addObject:p];
    }
    NSMutableArray<NSString *> *allPaths = [NSMutableArray array];
    for (ESFMADataItem *item in items) if (item.path.length) [allPaths addObject:item.path];
    [self scheduleSizeFillForPaths:allPaths];
    return items;
}

#pragma mark ESFMA folder layout

- (NSString *)appFolderForName:(NSString *)appName volumePath:(NSString *)volumePath {
    return [NSString stringWithFormat:@"%@/ESFMA/%@", volumePath, ESFMASafeName(appName)];
}

- (NSString *)targetPathForOriginal:(NSString *)original appName:(NSString *)appName volumePath:(NSString *)volumePath {
    return [[self appFolderForName:appName volumePath:volumePath] stringByAppendingString:original];
}

#pragma mark Copy and link

- (BOOL)copyDirectory:(NSString *)src to:(NSString *)dst error:(NSError **)error {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (ESFMAExists(dst)) {
        // Remove a stale or partial copy inside the ESFMA folder.
        if (![fm removeItemAtPath:dst error:error]) return NO;
    }
    NSString *parent = dst.stringByDeletingLastPathComponent;
    if (![fm createDirectoryAtPath:parent withIntermediateDirectories:YES attributes:nil error:error]) return NO;

    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/ditto"];
    task.arguments = @[src, dst];
    NSPipe *errPipe = [NSPipe pipe];
    task.standardError = errPipe;
    NSError *launchError = nil;
    if (![task launchAndReturnError:&launchError]) {
        if (error) *error = launchError;
        return NO;
    }
    [task waitUntilExit];
    if (task.terminationStatus != 0) {
        NSData *errData = [errPipe.fileHandleForReading readDataToEndOfFile];
        NSString *detail = [[NSString alloc] initWithData:errData encoding:NSUTF8StringEncoding];
        if (error) *error = ESFMAError([NSString stringWithFormat:@"Copy failed (%@). %@", src.lastPathComponent, detail ?: @""]);
        [fm removeItemAtPath:dst error:NULL];
        return NO;
    }
    if (!ESFMAContentEquals(src, dst)) {
        [fm removeItemAtPath:dst error:NULL];
        if (error) *error = ESFMAError([NSString stringWithFormat:@"The copy of %@ did not match the original. Nothing was changed.", src.lastPathComponent]);
        return NO;
    }
    return YES;
}

- (BOOL)moveDirectoryAtPath:(NSString *)original appName:(NSString *)appName volumePath:(NSString *)volumePath error:(NSError **)error {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (!ESFMAIsRealDirectory(original)) {
        if (error) *error = ESFMAError([NSString stringWithFormat:@"%@ is not a local folder.", [self displayPathForPath:original]]);
        return NO;
    }
    NSString *target = [self targetPathForOriginal:original appName:appName volumePath:volumePath];
    NSString *backup = [original stringByAppendingString:@".esfma-backup"];
    if (ESFMAExists(backup)) {
        if (error) *error = ESFMAError([NSString stringWithFormat:@"A backup folder from an earlier transfer exists at %@. Remove it first.", [self displayPathForPath:backup]]);
        return NO;
    }
    if (!ESFMAIsRealDirectory(volumePath)) {
        if (error) *error = ESFMAError(@"The USB drive is not connected.");
        return NO;
    }
    unsigned long long need = ESFMASizeOfDirectory(original);
    NSURL *volURL = [NSURL fileURLWithPath:volumePath];
    NSNumber *freeNum = nil;
    [volURL getResourceValue:&freeNum forKey:NSURLVolumeAvailableCapacityForImportantUsageKey error:NULL];
    if (!freeNum) [volURL getResourceValue:&freeNum forKey:NSURLVolumeAvailableCapacityKey error:NULL];
    unsigned long long free = freeNum ? freeNum.unsignedLongLongValue : 0;
    if (free > 0 && free < need + ESFMASpaceMargin) {
        if (error) *error = ESFMAError([NSString stringWithFormat:@"Not enough free space on %@. Need %@, free %@.", volumePath.lastPathComponent, ESFMAFormatBytes(need), ESFMAFormatBytes(free)]);
        return NO;
    }
    if (![self copyDirectory:original to:target error:error]) return NO;

    NSError *moveError = nil;
    if (![fm moveItemAtPath:original toPath:backup error:&moveError]) {
        [fm removeItemAtPath:target error:NULL];
        if (error) *error = moveError ?: ESFMAError(@"Could not move the original folder aside.");
        return NO;
    }
    NSError *linkError = nil;
    if (![fm createSymbolicLinkAtPath:original withDestinationPath:target error:&linkError]) {
        [fm moveItemAtPath:backup toPath:original error:NULL];
        [fm removeItemAtPath:target error:NULL];
        if (error) *error = linkError ?: ESFMAError(@"Could not create the link.");
        return NO;
    }
    if (![fm fileExistsAtPath:original]) {
        unlink(original.fileSystemRepresentation);
        [fm moveItemAtPath:backup toPath:original error:NULL];
        [fm removeItemAtPath:target error:NULL];
        if (error) *error = ESFMAError(@"The new link did not work. Nothing was changed.");
        return NO;
    }
    [fm removeItemAtPath:backup error:NULL];
    return YES;
}

- (BOOL)restoreDirectoryAtPath:(NSString *)original appName:(NSString *)appName volumePath:(NSString *)volumePath error:(NSError **)error {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (!ESFMAIsSymlink(original)) {
        if (error) *error = ESFMAError([NSString stringWithFormat:@"%@ is not linked to a USB drive.", [self displayPathForPath:original]]);
        return NO;
    }
    NSString *appFolder = [self appFolderForName:appName volumePath:volumePath];
    NSString *target = [self targetPathForOriginal:original appName:appName volumePath:volumePath];
    NSString *dest = ESFMALinkDestination(original);
    if (dest.length && ESFMAIsRealDirectory(dest)) {
        if (![dest hasPrefix:[appFolder stringByAppendingString:@"/"]]) {
            if (error) *error = ESFMAError([NSString stringWithFormat:@"%@ is linked outside the ESFMA folder on the drive. ESFMA will not change it.", [self displayPathForPath:original]]);
            return NO;
        }
        target = dest;
    }
    if (!ESFMAIsRealDirectory(target)) {
        if (error) *error = ESFMAError([NSString stringWithFormat:@"The USB copy for %@ was not found. Plug in the drive first.", [self displayPathForPath:original]]);
        return NO;
    }
    NSString *tmp = [original stringByAppendingString:@".esfma-restore"];
    if (ESFMAExists(tmp)) {
        if (error) *error = ESFMAError([NSString stringWithFormat:@"A restore folder from an earlier attempt exists at %@. Remove it first.", [self displayPathForPath:tmp]]);
        return NO;
    }
    if (![self copyDirectory:target to:tmp error:error]) return NO;
    if (unlink(original.fileSystemRepresentation) != 0) {
        [fm removeItemAtPath:tmp error:NULL];
        if (error) *error = ESFMAError(@"Could not remove the old link.");
        return NO;
    }
    NSError *moveError = nil;
    if (![fm moveItemAtPath:tmp toPath:original error:&moveError]) {
        [fm createSymbolicLinkAtPath:original withDestinationPath:target error:NULL];
        [fm removeItemAtPath:tmp error:NULL];
        if (error) *error = moveError ?: ESFMAError(@"Could not put the folder back.");
        return NO;
    }
    // Remove the USB copy and empty folders above it, up to ESFMA/<AppName>.
    [fm removeItemAtPath:target error:NULL];
    NSString *dir = target.stringByDeletingLastPathComponent;
    while (dir.length > appFolder.length && [dir hasPrefix:appFolder]) {
        NSArray *left = [fm contentsOfDirectoryAtPath:dir error:NULL];
        if (left.count != 0) break;
        if (![fm removeItemAtPath:dir error:NULL]) break;
        dir = dir.stringByDeletingLastPathComponent;
    }
    return YES;
}

- (NSString *)errorSummaryForErrors:(NSArray<NSError *> *)errors {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSError *e in errors) {
        if (e.localizedDescription.length) [lines addObject:e.localizedDescription];
    }
    return [lines componentsJoinedByString:@"\n"];
}

#pragma mark Transfer, restore and move

// Local folders to move: every local data folder when paths is nil/empty, or the chosen
// folders when paths is set. Chosen folders must be a local data folder or a folder
// inside one. A folder inside another chosen folder is skipped.
- (NSArray<ESFMADataItem *> *)localItemsForApp:(ESFMAAppInfo *)app paths:(NSArray<NSString *> *)paths {
    NSArray<ESFMADataItem *> *all = [self dataItemsForApp:app];
    NSMutableArray<ESFMADataItem *> *roots = [NSMutableArray array];
    for (ESFMADataItem *item in all) {
        if (item.local && !item.mounted && item.path.length) [roots addObject:item];
    }
    if (paths.count == 0) return roots;
    NSMutableArray<NSString *> *accepted = [NSMutableArray array];
    for (NSString *p in paths) {
        if (![p isKindOfClass:[NSString class]] || p.length == 0) continue;
        if (ESFMAIsSymlink(p) || !ESFMAIsRealDirectory(p)) continue;
        BOOL inside = NO;
        for (ESFMADataItem *root in roots) {
            if ([p isEqualToString:root.path] || [p hasPrefix:[root.path stringByAppendingString:@"/"]]) { inside = YES; break; }
        }
        if (inside && ![accepted containsObject:p]) [accepted addObject:p];
    }
    [accepted sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        if (a.length < b.length) return NSOrderedAscending;
        if (a.length > b.length) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    NSMutableArray<ESFMADataItem *> *out = [NSMutableArray array];
    for (NSString *p in accepted) {
        BOOL nested = NO;
        for (ESFMADataItem *kept in out) {
            if ([p isEqualToString:kept.path] || [p hasPrefix:[kept.path stringByAppendingString:@"/"]]) { nested = YES; break; }
        }
        if (nested) continue;
        ESFMADataItem *item = [ESFMADataItem new];
        item.path = p;
        item.local = YES;
        [out addObject:item];
    }
    return out;
}

- (void)transferDataForApp:(ESFMAAppInfo *)app
                  toVolume:(ESFMAVolume *)volume
                completion:(void (^)(NSError *, NSString *))completion {
    [self transferDataForApp:app toVolume:volume paths:nil completion:completion];
}

- (void)transferDataForApp:(ESFMAAppInfo *)app
                  toVolume:(ESFMAVolume *)volume
                     paths:(NSArray<NSString *> *)paths
                completion:(void (^)(NSError *, NSString *))completion {
    if (self.busy) { completion(ESFMAError(@"Another transfer is running. Wait for it to finish."), @""); return; }
    if ([self appIsRunning:app]) {
        completion(ESFMAError([NSString stringWithFormat:@"Quit %@ before you transfer its data.", app.name]), @"");
        return;
    }
    NSArray<ESFMADataItem *> *local = [self localItemsForApp:app paths:paths];
    if (local.count == 0) {
        completion(ESFMAError(paths.count ? @"None of the chosen folders can be moved." : @"This app has no local data folders to transfer."), @"");
        return;
    }
    self.busy = YES;
    NSString *appName = app.name;
    NSString *volumePath = volume.path;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray<NSString *> *moved = [NSMutableArray array];
        NSMutableArray<NSError *> *errors = [NSMutableArray array];
        for (ESFMADataItem *item in local) {
            NSError *err = nil;
            if ([weakSelf moveDirectoryAtPath:item.path appName:appName volumePath:volumePath error:&err]) {
                [moved addObject:item.path];
            } else if (err) {
                [errors addObject:err];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            ESFMAManager *strongSelf = weakSelf;
            if (!strongSelf) return;
            if (moved.count) {
                ESFMARecord *rec = [strongSelf ensureRecordForApp:app];
                rec.appName = appName;
                rec.bundleID = app.bundleID ?: @"";
                rec.volumeUUID = volume.uuid;
                rec.volumeName = volume.name;
                rec.state = @"active";
                for (NSString *p in moved) if (![rec.paths containsObject:p]) [rec.paths addObject:p];
            }
            strongSelf.busy = NO;
            [strongSelf.dataSizeCache removeAllObjects];
            [strongSelf saveConfig];
            [[NSNotificationCenter defaultCenter] postNotificationName:ESFMAManagerDidChangeNotification object:strongSelf];
            NSError *resultError = errors.count ? ESFMAError([strongSelf errorSummaryForErrors:errors]) : nil;
            NSString *summary = [NSString stringWithFormat:@"Moved %lu folder%@ to %@.", (unsigned long)moved.count, moved.count == 1 ? @"" : @"s", volume.name];
            completion(resultError, summary);
        });
    });
}

#pragma mark Mounted APFS volumes (App Store apps)

- (NSString *)mountVolumeBaseNameForApp:(NSString *)appName folder:(NSString *)folderPath useFolder:(BOOL)useFolder {
    NSString *base = [@"ESFMA " stringByAppendingString:ESFMASafeName(appName)];
    if (useFolder) base = [base stringByAppendingFormat:@" %@", ESFMASafeName(folderPath.lastPathComponent)];
    if (base.length > 60) base = [base substringToIndex:60];
    return base;
}

// Creates a new APFS volume on the drive. Returns {name, device} or nil with an error.
- (NSDictionary * _Nullable)createAPFSVolumeInContainer:(NSString *)containerRef baseName:(NSString *)baseName error:(NSError **)error {
    NSString *name = nil;
    for (int i = 1; i <= 50; i++) {
        NSString *candidate = i == 1 ? baseName : [NSString stringWithFormat:@"%@-%d", baseName, i];
        if (!ESFMAAPFSContainerHasVolumeNamed(containerRef, candidate)) { name = candidate; break; }
    }
    if (!name) {
        if (error) *error = ESFMAError(@"Could not find a free name for the USB volume.");
        return nil;
    }
    NSString *out = nil;
    if (!ESFMARunTool(@"/usr/sbin/diskutil", @[@"apfs", @"addVolume", containerRef, @"APFS", name], &out)) {
        if (error) *error = ESFMAError([NSString stringWithFormat:@"Could not create the USB volume. %@", ESFMACleanToolOutput(out)]);
        return nil;
    }
    NSString *device = nil;
    for (NSString *line in [out componentsSeparatedByString:@"\n"]) {
        NSRange r1 = [line rangeOfString:@"Created new APFS Volume "];
        NSRange r2 = [line rangeOfString:@"Disk from APFS operation: "];
        if (r1.location != NSNotFound) {
            device = [[line substringFromIndex:NSMaxRange(r1)] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        } else if (r2.location != NSNotFound) {
            device = [[line substringFromIndex:NSMaxRange(r2)] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        }
    }
    if (!device.length) {
        if (error) *error = ESFMAError([NSString stringWithFormat:@"The drive did not report the new USB volume. %@", ESFMACleanToolOutput(out)]);
        return nil;
    }
    return @{@"name": name, @"device": device};
}

// Copies the contents of src into an existing folder (a mounted volume or restore folder)
// and checks the visible file count and size.
- (BOOL)copyContentsFrom:(NSString *)src intoExistingDirectory:(NSString *)dst error:(NSError **)error {
    NSString *out = nil;
    if (!ESFMARunTool(@"/usr/bin/ditto", @[src, dst], &out)) {
        if (error) *error = ESFMAError([NSString stringWithFormat:@"Copy failed. %@", ESFMACleanToolOutput(out)]);
        return NO;
    }
    if (!ESFMASameVisibleContent(src, dst)) {
        if (error) *error = ESFMAError([NSString stringWithFormat:@"The copy in %@ did not match the original.", dst.lastPathComponent]);
        return NO;
    }
    return YES;
}

- (void)mountDataForApp:(ESFMAAppInfo *)app
               toVolume:(ESFMAVolume *)volume
             completion:(void (^)(NSError *, NSString *))completion {
    [self mountDataForApp:app toVolume:volume paths:nil completion:completion];
}

- (void)mountDataForApp:(ESFMAAppInfo *)app
               toVolume:(ESFMAVolume *)volume
                  paths:(NSArray<NSString *> *)paths
             completion:(void (^)(NSError *, NSString *))completion {
    if (self.busy) { completion(ESFMAError(@"Another transfer is running. Wait for it to finish."), @""); return; }
    if ([self appIsRunning:app]) {
        completion(ESFMAError([NSString stringWithFormat:@"Quit %@ before you mount its data.", app.name]), @"");
        return;
    }
    NSArray<ESFMADataItem *> *local = [self localItemsForApp:app paths:paths];
    if (local.count == 0) {
        completion(ESFMAError(paths.count ? @"None of the chosen folders can be mounted." : @"This app has no local data folders to mount."), @"");
        return;
    }
    self.busy = YES;
    NSString *appName = app.name;
    NSString *volumePath = volume.path;
    ESFMAVolume *vol = volume;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        ESFMAManager *strongSelf = weakSelf;
        if (!strongSelf) return;
        NSMutableArray<NSError *> *errors = [NSMutableArray array];
        NSMutableDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *mounted = [NSMutableDictionary dictionary];
        NSString *containerRef = nil;
        NSDictionary *volInfo = ESFMADiskInfo(volumePath);
        if ([volInfo[@"APFSContainerReference"] isKindOfClass:[NSString class]]) containerRef = volInfo[@"APFSContainerReference"];
        if (!containerRef.length) {
            [errors addObject:ESFMAError([NSString stringWithFormat:@"Mount on USB needs an APFS drive. %@ is not APFS.", volumePath.lastPathComponent])];
        } else {
            BOOL useFolderName = local.count > 1;
            for (ESFMADataItem *item in local) {
                NSString *orig = item.path;
                NSString *backup = [orig stringByAppendingString:@".esfma-backup"];
                NSString *restoreTmp = [orig stringByAppendingString:@".esfma-restore"];
                if (ESFMAExists(backup) || ESFMAExists(restoreTmp)) {
                    [errors addObject:ESFMAError([NSString stringWithFormat:@"A leftover ESFMA folder exists next to %@. Remove it first.", [strongSelf displayPathForPath:orig]])];
                    continue;
                }
                if (!ESFMAIsRealDirectory(orig)) {
                    [errors addObject:ESFMAError([NSString stringWithFormat:@"%@ is not a local folder.", [strongSelf displayPathForPath:orig]])];
                    continue;
                }
                unsigned long long need = ESFMASizeOfDirectory(orig);
                unsigned long long free = ESFMAFreeBytesAtPath(volumePath);
                if (free > 0 && free < need + ESFMASpaceMargin) {
                    [errors addObject:ESFMAError([NSString stringWithFormat:@"Not enough free space on %@. Need %@, free %@.", vol.name, ESFMAFormatBytes(need), ESFMAFormatBytes(free)])];
                    continue;
                }
                NSString *baseName = [strongSelf mountVolumeBaseNameForApp:appName folder:orig useFolder:useFolderName];
                NSError *workError = nil;
                NSDictionary *created = [strongSelf createAPFSVolumeInContainer:containerRef baseName:baseName error:&workError];
                if (!created) {
                    [errors addObject:workError ?: ESFMAError(@"Could not create the USB volume.")];
                    continue;
                }
                NSString *device = created[@"device"];
                NSString *volName = created[@"name"];
                NSDictionary *vinfo = ESFMADiskInfo(device);
                NSString *tempMount = [vinfo[@"MountPoint"] isKindOfClass:[NSString class]] ? vinfo[@"MountPoint"] : nil;
                NSString *volUUID = [vinfo[@"DiskUUID"] isKindOfClass:[NSString class]] ? vinfo[@"DiskUUID"] : nil;
                if (!tempMount.length || !volUUID.length) {
                    [errors addObject:ESFMAError([NSString stringWithFormat:@"The new USB volume %@ did not mount.", volName])];
                    ESFMARunTool(@"/usr/sbin/diskutil", @[@"apfs", @"deleteVolume", device], NULL);
                    continue;
                }
                // 1. Copy the data into the volume while it is mounted at /Volumes/<name>.
                NSError *copyErr = nil;
                if (![strongSelf copyContentsFrom:orig intoExistingDirectory:tempMount error:&copyErr]) {
                    [errors addObject:copyErr ?: ESFMAError(@"Copy failed.")];
                    ESFMARunTool(@"/usr/sbin/diskutil", @[@"unmount", tempMount], NULL);
                    ESFMARunTool(@"/usr/sbin/diskutil", @[@"apfs", @"deleteVolume", device], NULL);
                    continue;
                }
                // 2. Unmount, move the local folder aside, and mount the volume at the same path.
                if (!ESFMARunTool(@"/usr/sbin/diskutil", @[@"unmount", tempMount], NULL)) {
                    [errors addObject:ESFMAError([NSString stringWithFormat:@"Could not unmount the new USB volume %@.", volName])];
                    ESFMARunTool(@"/usr/sbin/diskutil", @[@"apfs", @"deleteVolume", device], NULL);
                    continue;
                }
                struct stat st;
                mode_t mode = 0755;
                if (stat(orig.fileSystemRepresentation, &st) == 0) mode = st.st_mode & 0777;
                if (rename(orig.fileSystemRepresentation, backup.fileSystemRepresentation) != 0) {
                    [errors addObject:ESFMAError([NSString stringWithFormat:@"Could not move %@ aside.", [strongSelf displayPathForPath:orig]])];
                    ESFMARunTool(@"/usr/sbin/diskutil", @[@"apfs", @"deleteVolume", device], NULL);
                    continue;
                }
                BOOL mountOK = (mkdir(orig.fileSystemRepresentation, mode) == 0);
                NSString *diskOut = nil;
                if (mountOK) {
                    mountOK = ESFMARunTool(@"/usr/sbin/diskutil", @[@"mount", @"-mountPoint", orig, device], &diskOut);
                }
                if (!mountOK || !ESFMAIsMountPoint(orig) || !ESFMASameVisibleContent(orig, backup)) {
                    // Put the local folder back and remove the new volume.
                    if (ESFMAIsMountPoint(orig)) ESFMARunTool(@"/usr/sbin/diskutil", @[@"unmount", orig], NULL);
                    rmdir(orig.fileSystemRepresentation);
                    rename(backup.fileSystemRepresentation, orig.fileSystemRepresentation);
                    ESFMARunTool(@"/usr/sbin/diskutil", @[@"apfs", @"deleteVolume", device], NULL);
                    NSString *detail = ESFMACleanToolOutput(diskOut);
                    [errors addObject:ESFMAError([NSString stringWithFormat:@"Could not mount %@ at %@. %@", volName, [strongSelf displayPathForPath:orig], detail])];
                    continue;
                }
                mounted[orig] = @{@"volume": volName, @"uuid": volUUID};
                // 3. Remove the old local copy.
                NSError *removeErr = nil;
                if (![[NSFileManager defaultManager] removeItemAtPath:backup error:&removeErr]) {
                    [errors addObject:ESFMAError([NSString stringWithFormat:@"%@ is mounted, but the old local copy at %@ could not be removed. Remove it by hand.", [strongSelf displayPathForPath:orig], [strongSelf displayPathForPath:backup]])];
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            ESFMAManager *mainSelf = weakSelf;
            if (!mainSelf) return;
            if (mounted.count) {
                ESFMARecord *rec = [mainSelf ensureRecordForApp:app];
                rec.appName = appName;
                rec.bundleID = app.bundleID ?: @"";
                rec.volumeUUID = vol.uuid;
                rec.volumeName = vol.name;
                rec.state = @"active";
                [rec.mounts addEntriesFromDictionary:mounted];
            }
            mainSelf.busy = NO;
            [mainSelf.dataSizeCache removeAllObjects];
            [mainSelf saveConfig];
            [mainSelf refreshVolumes];
            [[NSNotificationCenter defaultCenter] postNotificationName:ESFMAManagerDidChangeNotification object:mainSelf];
            NSError *resultError = errors.count ? ESFMAError([mainSelf errorSummaryForErrors:errors]) : nil;
            NSString *summary = mounted.count
                ? [NSString stringWithFormat:@"Mounted %lu folder%@ on %@.", (unsigned long)mounted.count, mounted.count == 1 ? @"" : @"s", vol.name]
                : @"";
            completion(resultError, summary);
        });
    });
}

// Brings one mounted volume's data back to a normal local folder and deletes the volume.
- (BOOL)restoreMountedPath:(NSString *)path info:(NSDictionary *)info error:(NSError **)error {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *uuid = info[@"uuid"];
    NSString *volName = info[@"volume"] ?: @"USB volume";
    NSDictionary *vinfo = uuid.length ? ESFMADiskInfo(uuid) : nil;
    NSString *device = [vinfo[@"DeviceIdentifier"] isKindOfClass:[NSString class]] ? vinfo[@"DeviceIdentifier"] : nil;
    if (!device.length) {
        if (error) *error = ESFMAError([NSString stringWithFormat:@"Plug in the USB drive that holds %@ first.", volName]);
        return NO;
    }
    if (!ESFMAIsMountPoint(path)) {
        NSString *current = [vinfo[@"MountPoint"] isKindOfClass:[NSString class]] ? vinfo[@"MountPoint"] : nil;
        if (current.length) ESFMARunTool(@"/usr/sbin/diskutil", @[@"unmount", current], NULL);
        NSString *asidePath = nil;
        if (ESFMAExists(path)) {
            if (!ESFMAIsRealDirectory(path)) {
                if (error) *error = ESFMAError([NSString stringWithFormat:@"%@ is not a folder anymore.", [self displayPathForPath:path]]);
                return NO;
            }
            NSArray<NSString *> *left = [fm contentsOfDirectoryAtPath:path error:NULL];
            if (left.count > 0) {
                // The app made new local data while the drive was away. Keep that data next to the
                // folder, then put the old USB data back at the original path.
                NSString *aside = [path stringByAppendingString:@".esfma-local"];
                for (int i = 2; ESFMAExists(aside) && i < 100; i++) aside = [NSString stringWithFormat:@"%@.esfma-local-%d", path, i];
                NSError *moveErr = nil;
                if (ESFMAExists(aside) || ![fm moveItemAtPath:path toPath:aside error:&moveErr]) {
                    if (error) *error = ESFMAError([NSString stringWithFormat:@"Could not move the new local data at %@ aside. %@", [self displayPathForPath:path], moveErr.localizedDescription ?: @""]);
                    return NO;
                }
                asidePath = aside;
                [fm createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:NULL];
            }
        } else if (![fm createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:NULL]) {
            if (error) *error = ESFMAError([NSString stringWithFormat:@"Could not create the folder %@.", [self displayPathForPath:path]]);
            return NO;
        }
        NSString *out = nil;
        if (!ESFMARunTool(@"/usr/sbin/diskutil", @[@"mount", @"-mountPoint", path, device], &out) || !ESFMAIsMountPoint(path)) {
            if (asidePath.length) {
                rmdir(path.fileSystemRepresentation);
                [fm moveItemAtPath:asidePath toPath:path error:NULL];
            }
            if (error) *error = ESFMAError([NSString stringWithFormat:@"Could not mount %@ at %@. %@", volName, [self displayPathForPath:path], ESFMACleanToolOutput(out)]);
            return NO;
        }
    }
    NSString *tmp = [path stringByAppendingString:@".esfma-restore"];
    if (ESFMAExists(tmp)) {
        if (error) *error = ESFMAError([NSString stringWithFormat:@"A restore folder from an earlier attempt exists at %@. Remove it first.", [self displayPathForPath:tmp]]);
        return NO;
    }
    if (![fm createDirectoryAtPath:tmp withIntermediateDirectories:NO attributes:nil error:NULL]) {
        if (error) *error = ESFMAError(@"Could not create a temporary restore folder.");
        return NO;
    }
    NSError *copyErr = nil;
    if (![self copyContentsFrom:path intoExistingDirectory:tmp error:&copyErr]) {
        [fm removeItemAtPath:tmp error:NULL];
        if (error) *error = copyErr ?: ESFMAError(@"Copy failed.");
        return NO;
    }
    ESFMARemoveVolumeSystemItems(tmp);
    NSString *out = nil;
    if (!ESFMARunTool(@"/usr/sbin/diskutil", @[@"unmount", path], &out)) {
        [fm removeItemAtPath:tmp error:NULL];
        if (error) *error = ESFMAError([NSString stringWithFormat:@"Could not unmount %@. %@", volName, ESFMACleanToolOutput(out)]);
        return NO;
    }
    if (ESFMAIsMountPoint(path)) {
        [fm removeItemAtPath:tmp error:NULL];
        if (error) *error = ESFMAError([NSString stringWithFormat:@"%@ is still mounted.", volName]);
        return NO;
    }
    rmdir(path.fileSystemRepresentation);
    NSError *moveErr = nil;
    if (![fm moveItemAtPath:tmp toPath:path error:&moveErr]) {
        // Put the volume back at the path so the data stays reachable.
        ESFMARunTool(@"/usr/sbin/diskutil", @[@"mount", @"-mountPoint", path, device], NULL);
        if (error) *error = moveErr ?: ESFMAError(@"Could not put the folder back.");
        return NO;
    }
    // The USB volume now holds only the copy that was just restored.
    if (!ESFMARunTool(@"/usr/sbin/diskutil", @[@"apfs", @"deleteVolume", device], NULL)) {
        ESFMARunTool(@"/usr/sbin/diskutil", @[@"unmount", device], NULL);
    }
    return YES;
}

- (void)restoreDataForApp:(ESFMAAppInfo *)app completion:(void (^)(NSError *, NSString *))completion {
    if (self.busy) { completion(ESFMAError(@"Another transfer is running. Wait for it to finish."), @""); return; }
    if ([self appIsRunning:app]) {
        completion(ESFMAError([NSString stringWithFormat:@"Quit %@ before you bring its data back.", app.name]), @"");
        return;
    }
    ESFMARecord *rec = [self recordForApp:app];
    if (!rec || (rec.paths.count == 0 && rec.mounts.count == 0)) {
        completion(ESFMAError(@"This app has no data on a USB drive."), @"");
        return;
    }
    NSArray<NSString *> *paths = [rec.paths copy];
    NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *mounts = [rec.mounts copy];
    NSString *appName = rec.appName;
    NSString *volumeName = rec.volumeName;
    ESFMAVolume *mounted = [self volumeForRecord:rec];
    NSString *mountedPath = mounted.path;   // snapshot on main; the drive may change later
    __weak typeof(self) weakSelf = self;
    self.busy = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray<NSString *> *restored = [NSMutableArray array];
        NSMutableArray<NSString *> *restoredMounts = [NSMutableArray array];
        NSMutableArray<NSError *> *errors = [NSMutableArray array];
        for (NSString *p in paths) {
            NSString *dest = ESFMALinkDestination(p);
            if (!dest.length) continue;   // no longer a link
            if (!mountedPath || !ESFMAIsRealDirectory(mountedPath)) {
                [errors addObject:ESFMAError([NSString stringWithFormat:@"Plug in %@ to bring back %@.", volumeName, p.lastPathComponent])];
                continue;
            }
            NSError *err = nil;
            if ([weakSelf restoreDirectoryAtPath:p appName:appName volumePath:mountedPath error:&err]) {
                [restored addObject:p];
            } else if (err) {
                [errors addObject:err];
            }
        }
        for (NSString *p in mounts) {
            NSError *err = nil;
            if ([weakSelf restoreMountedPath:p info:mounts[p] error:&err]) {
                [restoredMounts addObject:p];
            } else if (err) {
                [errors addObject:err];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            ESFMAManager *strongSelf = weakSelf;
            if (!strongSelf) return;
            for (NSString *p in restored) [rec.paths removeObject:p];
            for (NSString *p in restoredMounts) [rec.mounts removeObjectForKey:p];
            [strongSelf removeRecordIfEmpty:rec];
            strongSelf.busy = NO;
            [strongSelf.dataSizeCache removeAllObjects];
            [strongSelf saveConfig];
            [strongSelf refreshVolumes];
            [[NSNotificationCenter defaultCenter] postNotificationName:ESFMAManagerDidChangeNotification object:strongSelf];
            NSError *resultError = errors.count ? ESFMAError([strongSelf errorSummaryForErrors:errors]) : nil;
            NSUInteger total = restored.count + restoredMounts.count;
            NSString *summary = [NSString stringWithFormat:@"Brought %lu item%@ back to this Mac.", (unsigned long)total, total == 1 ? @"" : @"s"];
            completion(resultError, summary);
        });
    });
}

// Mounts the old USB volume at path. New local data is kept aside as <folder>.esfma-local,
// or permanently deleted when deleteLocal is YES.
- (BOOL)useUSBVolumeAtPath:(NSString *)path info:(NSDictionary *)info deleteLocal:(BOOL)deleteLocal error:(NSError **)error {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *uuid = info[@"uuid"];
    NSString *volName = info[@"volume"] ?: @"USB volume";
    NSDictionary *vinfo = uuid.length ? ESFMADiskInfo(uuid) : nil;
    NSString *device = [vinfo[@"DeviceIdentifier"] isKindOfClass:[NSString class]] ? vinfo[@"DeviceIdentifier"] : nil;
    if (!device.length) {
        if (error) *error = ESFMAError([NSString stringWithFormat:@"Plug in the USB drive that holds %@ first.", volName]);
        return NO;
    }
    if (ESFMAIsMountPoint(path)) return YES;
    NSString *current = [vinfo[@"MountPoint"] isKindOfClass:[NSString class]] ? vinfo[@"MountPoint"] : nil;
    if (current.length) ESFMARunTool(@"/usr/sbin/diskutil", @[@"unmount", current], NULL);
    NSString *asidePath = nil;
    if (ESFMAExists(path)) {
        if (!ESFMAIsRealDirectory(path)) {
            if (error) *error = ESFMAError([NSString stringWithFormat:@"%@ is not a folder anymore.", [self displayPathForPath:path]]);
            return NO;
        }
        NSArray<NSString *> *left = [fm contentsOfDirectoryAtPath:path error:NULL];
        if (left.count > 0) {
            if (deleteLocal) {
                NSError *rmErr = nil;
                if (![fm removeItemAtPath:path error:&rmErr]) {
                    if (error) *error = ESFMAError([NSString stringWithFormat:@"Could not delete the new local data at %@. %@", [self displayPathForPath:path], rmErr.localizedDescription ?: @""]);
                    return NO;
                }
                [fm createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:NULL];
            } else {
                NSString *aside = [path stringByAppendingString:@".esfma-local"];
                for (int i = 2; ESFMAExists(aside) && i < 100; i++) aside = [NSString stringWithFormat:@"%@.esfma-local-%d", path, i];
                NSError *moveErr = nil;
                if (ESFMAExists(aside) || ![fm moveItemAtPath:path toPath:aside error:&moveErr]) {
                    if (error) *error = ESFMAError([NSString stringWithFormat:@"Could not move the new local data at %@ aside. %@", [self displayPathForPath:path], moveErr.localizedDescription ?: @""]);
                    return NO;
                }
                asidePath = aside;
                [fm createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:NULL];
            }
        }
    } else if (![fm createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:NULL]) {
        if (error) *error = ESFMAError([NSString stringWithFormat:@"Could not create the folder %@.", [self displayPathForPath:path]]);
        return NO;
    }
    NSString *out = nil;
    if (!ESFMARunTool(@"/usr/sbin/diskutil", @[@"mount", @"-mountPoint", path, device], &out) || !ESFMAIsMountPoint(path)) {
        if (asidePath.length) {
            rmdir(path.fileSystemRepresentation);
            [fm moveItemAtPath:asidePath toPath:path error:NULL];
        }
        if (error) *error = ESFMAError([NSString stringWithFormat:@"Could not mount %@ at %@. %@", volName, [self displayPathForPath:path], ESFMACleanToolOutput(out)]);
        return NO;
    }
    return YES;
}

- (void)useUSBFilesForApp:(ESFMAAppInfo *)app
                    paths:(NSArray<NSString *> *)paths
              deleteLocal:(BOOL)deleteLocal
               completion:(void (^)(NSError *, NSString *))completion {
    if (self.busy) { completion(ESFMAError(@"Another transfer is running. Wait for it to finish."), @""); return; }
    if ([self appIsRunning:app]) {
        completion(ESFMAError([NSString stringWithFormat:@"Quit %@ before you use the USB files.", app.name]), @"");
        return;
    }
    ESFMARecord *rec = [self recordForApp:app];
    if (!rec) {
        completion(ESFMAError(@"This app has no data on a USB drive."), @"");
        return;
    }
    NSMutableArray<NSDictionary *> *jobs = [NSMutableArray array];
    for (NSString *p in [rec.mounts.allKeys copy]) {
        if (ESFMAIsMountPoint(p)) continue;
        if (paths.count && ![paths containsObject:p]) continue;
        NSDictionary *info = rec.mounts[p];
        if (info[@"uuid"]) [jobs addObject:@{@"path": p, @"info": info}];
    }
    if (jobs.count == 0) {
        completion(ESFMAError(@"No folders of this app need the USB files."), @"");
        return;
    }
    self.busy = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        ESFMAManager *strongSelf = weakSelf;
        if (!strongSelf) return;
        NSMutableArray<NSError *> *errors = [NSMutableArray array];
        NSUInteger done = 0;
        for (NSDictionary *job in jobs) {
            NSError *err = nil;
            if ([strongSelf useUSBVolumeAtPath:job[@"path"] info:job[@"info"] deleteLocal:deleteLocal error:&err]) done++;
            else if (err) [errors addObject:err];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            ESFMAManager *mainSelf = weakSelf;
            if (!mainSelf) return;
            mainSelf.busy = NO;
            [mainSelf.dataSizeCache removeAllObjects];
            [mainSelf refreshVolumes];
            [[NSNotificationCenter defaultCenter] postNotificationName:ESFMAManagerDidChangeNotification object:mainSelf];
            NSError *resultError = errors.count ? ESFMAError([mainSelf errorSummaryForErrors:errors]) : nil;
            NSString *summary = done
                ? [NSString stringWithFormat:deleteLocal ? @"Now using the USB files for %lu folder%@. The new local folders were deleted." : @"Now using the USB files for %lu folder%@. New local folders are kept as <name>.esfma-local.", (unsigned long)done, done == 1 ? @"" : @"s"]
                : @"";
            completion(resultError, summary);
        });
    });
}

// Permanently deletes local folders on this Mac. Blocked mount paths mount their USB volume again.
- (void)deleteLocalDataForApp:(ESFMAAppInfo *)app
                        paths:(NSArray<NSString *> *)paths
                   completion:(void (^)(NSError *, NSString *))completion {
    if (self.busy) { completion(ESFMAError(@"Another transfer is running. Wait for it to finish."), @""); return; }
    if ([self appIsRunning:app]) {
        completion(ESFMAError([NSString stringWithFormat:@"Quit %@ before you delete its local files.", app.name]), @"");
        return;
    }
    NSMutableArray<NSString *> *targets = [NSMutableArray array];
    if (paths.count) {
        for (NSString *p in paths) if ([p isKindOfClass:[NSString class]] && p.length) [targets addObject:p];
    } else {
        for (ESFMADataItem *item in [self dataItemsForApp:app]) {
            if (!item.path.length) continue;
            if (item.local && !item.mounted) [targets addObject:item.path];
            else if (item.localDataBlocking) [targets addObject:item.path];
        }
    }
    if (targets.count == 0) {
        completion(ESFMAError(@"No local folders to delete for this app."), @"");
        return;
    }
    ESFMARecord *rec = [self recordForApp:app];
    NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *mounts = rec ? [rec.mounts copy] : @{};
    self.busy = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        ESFMAManager *strongSelf = weakSelf;
        if (!strongSelf) return;
        NSFileManager *fm = NSFileManager.defaultManager;
        NSMutableArray<NSError *> *errors = [NSMutableArray array];
        NSUInteger done = 0;
        for (NSString *p in targets) {
            NSDictionary *info = mounts[p];
            if (info && !ESFMAIsMountPoint(p)) {
                NSError *err = nil;
                if ([strongSelf useUSBVolumeAtPath:p info:info deleteLocal:YES error:&err]) done++;
                else if (err) [errors addObject:err];
                continue;
            }
            if (ESFMAIsMountPoint(p)) continue;
            if (!ESFMAExists(p)) continue;
            if (!ESFMAIsRealDirectory(p)) {
                [errors addObject:ESFMAError([NSString stringWithFormat:@"%@ is not a folder.", [strongSelf displayPathForPath:p]])];
                continue;
            }
            NSError *rmErr = nil;
            if ([fm removeItemAtPath:p error:&rmErr]) done++;
            else [errors addObject:ESFMAError([NSString stringWithFormat:@"Could not delete %@. %@", [strongSelf displayPathForPath:p], rmErr.localizedDescription ?: @""])];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            ESFMAManager *mainSelf = weakSelf;
            if (!mainSelf) return;
            mainSelf.busy = NO;
            [mainSelf.dataSizeCache removeAllObjects];
            [mainSelf refreshVolumes];
            [[NSNotificationCenter defaultCenter] postNotificationName:ESFMAManagerDidChangeNotification object:mainSelf];
            NSError *resultError = errors.count ? ESFMAError([mainSelf errorSummaryForErrors:errors]) : nil;
            NSString *summary = done
                ? [NSString stringWithFormat:@"Deleted %lu local folder%@.", (unsigned long)done, done == 1 ? @"" : @"s"]
                : @"";
            completion(resultError, summary);
        });
    });
}

#pragma mark Re-sign

// The bundle to sign: for wrapped iPhone/iPad apps that is Wrapper/<name>.app.
- (NSString *)resignTargetPathForApp:(ESFMAAppInfo *)app {
    if (app.wrappedIOS) {
        NSString *wrapper = [app.path stringByAppendingPathComponent:@"Wrapper"];
        for (NSString *entry in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:wrapper error:NULL] ?: @[]) {
            if ([entry.pathExtension.lowercaseString isEqualToString:@"app"]) {
                return [wrapper stringByAppendingPathComponent:entry];
            }
        }
        return nil;
    }
    return ESFMALinkDestination(app.path) ?: app.path;
}

- (BOOL)appCanBeResigned:(ESFMAAppInfo *)app {
    if (!app.path.length) return NO;
    NSString *target = [self resignTargetPathForApp:app];
    if (!target.length) return NO;
    NSFileManager *fm = NSFileManager.defaultManager;
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:target isDirectory:&isDir] || !isDir) return NO;
    return [fm fileExistsAtPath:[target stringByAppendingPathComponent:@"Contents/Info.plist"]] ||
           [fm fileExistsAtPath:[target stringByAppendingPathComponent:@"Info.plist"]];
}

// A free path for a user-owned copy in ~/Applications, e.g. "Name ESFMA.app".
- (NSString *)availableCopyPathForAppName:(NSString *)appName {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Applications"];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *base = [ESFMASafeName(appName) stringByAppendingString:@" ESFMA"];
    for (int i = 1; i <= 100; i++) {
        NSString *name = i == 1 ? [base stringByAppendingString:@".app"] : [NSString stringWithFormat:@"%@ %d.app", base, i];
        NSString *p = [dir stringByAppendingPathComponent:name];
        if (!ESFMAExists(p)) return p;
    }
    return nil;
}

- (void)resignApp:(ESFMAAppInfo *)app completion:(void (^)(NSError *, NSString *))completion {
    if (self.busy) { completion(ESFMAError(@"Another operation is running. Wait for it to finish."), @""); return; }
    if ([self appIsRunning:app]) {
        completion(ESFMAError([NSString stringWithFormat:@"Quit %@ before you re-sign it.", app.name]), @"");
        return;
    }
    if (![self appCanBeResigned:app]) {
        completion(ESFMAError(@"This app cannot be re-signed."), @"");
        return;
    }
    self.busy = YES;
    NSString *sourcePath = ESFMALinkDestination(app.path) ?: app.path;
    NSString *targetPath = [self resignTargetPathForApp:app];
    NSString *innerName = targetPath.lastPathComponent;
    NSString *appName = app.name;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *out = nil;
        BOOL ok = NO;
        BOOL copied = NO;
        NSString *copyPath = nil;
        // A plain local (ad-hoc) signature without the original entitlements: the sandbox flag is dropped.
        BOOL writable = (access(targetPath.fileSystemRepresentation, W_OK) == 0);
        if (writable) {
            ok = ESFMARunTool(@"/usr/bin/codesign", @[@"--sign", @"-", @"--force", @"--deep", targetPath], &out);
        }
        BOOL protected = !ok && (out.length == 0 || [out containsString:@"Permission denied"] || [out containsString:@"Operation not permitted"]);
        if (!ok && protected) {
            // App Store apps in /Applications belong to root and are also protected by macOS
            // App Management, which blocks even admin changes. Make a user-owned copy and sign that.
            NSString *dest = [weakSelf availableCopyPathForAppName:appName];
            NSString *copyOut = nil;
            if (dest.length && ESFMARunTool(@"/usr/bin/ditto", @[sourcePath, dest], &copyOut)) {
                ESFMARunTool(@"/bin/chmod", @[@"-R", @"u+w", dest], NULL);
                NSString *copyTarget = app.wrappedIOS
                    ? [[dest stringByAppendingPathComponent:@"Wrapper"] stringByAppendingPathComponent:innerName]
                    : dest;
                if (copyTarget.length && access(copyTarget.fileSystemRepresentation, W_OK) == 0) {
                    NSString *signOut = nil;
                    if (ESFMARunTool(@"/usr/bin/codesign", @[@"--sign", @"-", @"--force", @"--deep", copyTarget], &signOut)) {
                        ok = YES; copied = YES; copyPath = dest; out = signOut;
                    } else {
                        out = signOut.length ? signOut : (copyOut.length ? copyOut : @"codesign failed on the copy.");
                    }
                } else {
                    out = @"The copy could not be prepared for signing.";
                }
                if (!ok) [[NSFileManager defaultManager] removeItemAtPath:dest error:NULL];
            } else if (dest.length) {
                out = copyOut.length ? copyOut : @"Could not copy the app.";
            } else {
                out = @"No free name in ~/Applications for the copy.";
            }
        }
        NSString *signedPath = targetPath;
        if (ok) {
            if (copied) {
                signedPath = app.wrappedIOS
                    ? [[copyPath stringByAppendingPathComponent:@"Wrapper"] stringByAppendingPathComponent:innerName]
                    : copyPath;
            }
            NSString *verifyOut = nil;
            ok = ESFMARunTool(@"/usr/bin/codesign", @[@"--verify", @"--deep", signedPath], &verifyOut);
            if (!ok) out = verifyOut ?: out;
            if (!ok && copied) [[NSFileManager defaultManager] removeItemAtPath:copyPath error:NULL];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            ESFMAManager *strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.busy = NO;
            NSString *detail = ESFMACleanToolOutput(out);
            if (!ok) {
                completion(ESFMAError([NSString stringWithFormat:@"Could not re-sign %@. %@", appName, detail.length ? detail : @"codesign failed."]), @"");
            } else if (copied) {
                completion(nil, [NSString stringWithFormat:@"%@ is protected by macOS, so ESFMA left it as it is and made a re-signed copy at %@. Open the copy instead, then try Transfer to USB.", appName, [strongSelf displayPathForPath:copyPath]]);
            } else {
                completion(nil, [NSString stringWithFormat:@"Re-signed %@ without the sandbox. Open it to test, then try Transfer to USB.", appName]);
            }
        });
    });
}

- (void)moveAppBundleToUSB:(ESFMAAppInfo *)app
                    volume:(ESFMAVolume *)volume
                completion:(void (^)(NSError *, NSString *))completion {
    if (self.busy) { completion(ESFMAError(@"Another transfer is running. Wait for it to finish."), @""); return; }
    if ([self appIsRunning:app]) {
        completion(ESFMAError([NSString stringWithFormat:@"Quit %@ before you move the app.", app.name]), @"");
        return;
    }
    if (ESFMAIsSymlink(app.path) || ![app.path hasPrefix:@"/Applications/"] && ![app.path hasPrefix:[NSHomeDirectory() stringByAppendingString:@"/Applications/"]]) {
        completion(ESFMAError(@"Only apps installed in Applications or User Applications can be moved to USB."), @"");
        return;
    }
    self.busy = YES;
    NSString *appName = app.name;
    NSString *bundlePath = app.path;
    NSString *volumePath = volume.path;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *err = nil;
        // Do not use moveDirectoryAtPath's stats for the bundle: the app size was already cached.
        BOOL ok = [weakSelf moveDirectoryAtPath:bundlePath appName:appName volumePath:volumePath error:&err];
        dispatch_async(dispatch_get_main_queue(), ^{
            ESFMAManager *strongSelf = weakSelf;
            if (!strongSelf) return;
            if (ok) {
                ESFMARecord *rec = [strongSelf ensureRecordForApp:app];
                rec.appName = appName;
                rec.bundleID = app.bundleID ?: @"";
                rec.volumeUUID = volume.uuid;
                rec.volumeName = volume.name;
                rec.state = @"active";
                if (![rec.paths containsObject:bundlePath]) [rec.paths addObject:bundlePath];
            }
            strongSelf.busy = NO;
            [strongSelf.dataSizeCache removeAllObjects];
            [strongSelf saveConfig];
            [[NSNotificationCenter defaultCenter] postNotificationName:ESFMAManagerDidChangeNotification object:strongSelf];
            NSString *summary = ok ? [NSString stringWithFormat:@"Moved %@ to %@. It stays linked in Applications.", appName, volume.name] : @"";
            completion(ok ? nil : err, summary);
        });
    });
}

#pragma mark Link repair

- (void)ensureSymlinksForVolume:(ESFMAVolume *)vol {
    if (self.busy) return;   // a transfer is writing links; it repairs them itself
    NSFileManager *fm = NSFileManager.defaultManager;
    BOOL changed = NO;
    for (ESFMARecord *rec in self.records) {
        if (![rec.state isEqualToString:@"active"]) continue;
        if (![self volume:vol matchesRecord:rec]) continue;
        for (NSString *orig in [rec.paths copy]) {
            NSString *target = [self targetPathForOriginal:orig appName:rec.appName volumePath:vol.path];
            if (!ESFMAIsRealDirectory(target)) continue;
            if (ESFMAIsSymlink(orig)) {
                NSString *dest = ESFMALinkDestination(orig);
                if (dest && ![dest isEqualToString:target]) {
                    // Point the link at the new mount path. Build the new link first so the old
                    // one is never lost if creation fails, then swap it in with rename().
                    NSString *tmpLink = [orig stringByAppendingString:@".esfma-link"];
                    [fm removeItemAtPath:tmpLink error:NULL];
                    if ([fm createSymbolicLinkAtPath:tmpLink withDestinationPath:target error:NULL]) {
                        if (rename(tmpLink.fileSystemRepresentation, orig.fileSystemRepresentation) == 0) changed = YES;
                        else [fm removeItemAtPath:tmpLink error:NULL];
                    }
                }
            } else if (!ESFMAExists(orig)) {
                // The link was removed (for example by an uninstaller). Put it back.
                NSString *parent = orig.stringByDeletingLastPathComponent;
                if ([fm createDirectoryAtPath:parent withIntermediateDirectories:YES attributes:nil error:NULL] &&
                    [fm createSymbolicLinkAtPath:orig withDestinationPath:target error:NULL]) changed = YES;
            }
        }
    }
    if (changed) [self saveConfig];
}

// Runs mount repair jobs: {path, uuid, volume}. Keeps new local data visible and never
// unmounts an old data volume while new data sits at its mount path.
- (void)runMountRepairJobs:(NSArray<NSDictionary *> *)jobs {
    if (jobs.count == 0) return;
    static dispatch_queue_t queue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = dispatch_queue_create("local.esfma.mount-repair", DISPATCH_QUEUE_SERIAL);
    });
    __weak typeof(self) weakSelf = self;
    dispatch_async(queue, ^{
        BOOL changed = NO;
        for (NSDictionary *job in jobs) {
            NSString *p = job[@"path"];
            if (ESFMAIsMountPoint(p)) continue;
            NSDictionary *vinfo = ESFMADiskInfo(job[@"uuid"]);
            NSString *device = [vinfo[@"DeviceIdentifier"] isKindOfClass:[NSString class]] ? vinfo[@"DeviceIdentifier"] : nil;
            if (!device.length) continue;
            NSString *current = [vinfo[@"MountPoint"] isKindOfClass:[NSString class]] ? vinfo[@"MountPoint"] : nil;
            if (ESFMAExists(p)) {
                if (!ESFMAIsRealDirectory(p)) continue;
                NSArray<NSString *> *left = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:p error:NULL];
                if (left.count > 0) {
                    // New local data: do not hide it under a mount. Mount the old USB data
                    // under /Volumes so the user can see it in Finder.
                    if (!current.length) {
                        NSString *backupMount = [@"/Volumes" stringByAppendingPathComponent:job[@"volume"] ?: @"USB volume"];
                        if (!ESFMAExists(backupMount) &&
                            [[NSFileManager defaultManager] createDirectoryAtPath:backupMount withIntermediateDirectories:NO attributes:nil error:NULL]) {
                            ESFMARunTool(@"/usr/sbin/diskutil", @[@"mount", @"-mountPoint", backupMount, device], NULL);
                        }
                    }
                    continue;
                }
            }
            if (current.length && ![current isEqualToString:p]) {
                ESFMARunTool(@"/usr/sbin/diskutil", @[@"unmount", current], NULL);
            }
            if (!ESFMAExists(p) && ![[NSFileManager defaultManager] createDirectoryAtPath:p withIntermediateDirectories:YES attributes:nil error:NULL]) {
                continue;
            }
            if (ESFMARunTool(@"/usr/sbin/diskutil", @[@"mount", @"-mountPoint", p, device], NULL) && ESFMAIsMountPoint(p)) {
                changed = YES;
            }
        }
        if (changed) {
            dispatch_async(dispatch_get_main_queue(), ^{
                ESFMAManager *strongSelf = weakSelf;
                if (!strongSelf) return;
                [strongSelf.dataSizeCache removeAllObjects];
                [[NSNotificationCenter defaultCenter] postNotificationName:ESFMAManagerDidChangeNotification object:strongSelf];
            });
        }
    });
}

// Puts volumes that were mounted at app data paths back after the drive is plugged in
// or when ESFMA starts. Skips folders that already hold new local data.
- (void)ensureMountsForVolume:(ESFMAVolume *)vol {
    if (self.busy) return;
    NSMutableArray<NSDictionary *> *jobs = [NSMutableArray array];
    for (ESFMARecord *rec in [self.records copy]) {
        if (![rec.state isEqualToString:@"active"]) continue;
        if (![self volume:vol matchesRecord:rec]) continue;
        for (NSString *p in rec.mounts) {
            if (ESFMAIsMountPoint(p)) continue;
            NSDictionary *info = rec.mounts[p];
            if (info[@"uuid"]) [jobs addObject:@{@"path": p, @"uuid": info[@"uuid"], @"volume": info[@"volume"] ?: @"USB volume"}];
        }
    }
    [self runMountRepairJobs:jobs];
}

// macOS mounts ESFMA's own data volumes under /Volumes when the drive is plugged in.
// Put them back at their app data paths (or leave them alone if new local data is there).
- (void)ensureMountsForMountedURL:(NSURL *)url {
    if (self.busy) return;
    NSString *uuid = nil;
    [url getResourceValue:&uuid forKey:NSURLVolumeUUIDStringKey error:NULL];
    if (!uuid.length) return;
    NSMutableArray<NSDictionary *> *jobs = [NSMutableArray array];
    for (ESFMARecord *rec in [self.records copy]) {
        if (![rec.state isEqualToString:@"active"]) continue;
        for (NSString *p in rec.mounts) {
            if (ESFMAIsMountPoint(p)) continue;
            NSDictionary *info = rec.mounts[p];
            if (![info[@"uuid"] isEqual:uuid]) continue;
            [jobs addObject:@{@"path": p, @"uuid": info[@"uuid"], @"volume": info[@"volume"] ?: @"USB volume"}];
        }
    }
    [self runMountRepairJobs:jobs];
}

@end
