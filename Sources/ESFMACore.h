#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString * const ESFMAManagerDidChangeNotification;      // volumes, records or links changed
extern NSString * const ESFMAManagerAppsDidChangeNotification;  // app list changed
extern NSString * const ESFMAManagerNewAppsNotification;        // userInfo[@"apps"] = new apps to ask about

@interface ESFMAVolume : NSObject
@property (nonatomic, strong) NSURL *url;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *uuid;
@property (nonatomic, copy) NSString *path;
@property (nonatomic) unsigned long long freeBytes;
@property (nonatomic) unsigned long long totalBytes;
@end

@interface ESFMAAppInfo : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSString *location;
@property (nonatomic) BOOL movedToUSB;
@property (nonatomic) BOOL appStore;   // came from the App Store (sandboxed)
@property (nonatomic) BOOL sandboxed;  // macOS sandbox (container at ~/Library/Containers/<bundle ID>)
@property (nonatomic) BOOL wrappedIOS; // iPhone/iPad app wrapped to run on a Mac (encrypted code)
@property (nonatomic) unsigned long long size;
@end

@interface ESFMADataItem : NSObject
@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSString *displayPath;
@property (nonatomic, copy) NSString *status;
@property (nonatomic) unsigned long long size;
@property (nonatomic) BOOL managed;    // a link to a USB folder, or mounted from a USB volume
@property (nonatomic) BOOL mounted;    // a USB volume mounted at this path
@property (nonatomic) BOOL local;      // a real folder on this Mac
@property (nonatomic) BOOL reachable;  // link target exists now, or volume is mounted
@property (nonatomic) BOOL localDataBlocking;  // drive is connected, but a new local folder blocks the mount
@end

@interface ESFMARecord : NSObject
@property (nonatomic, copy) NSString *appName;
@property (nonatomic, copy) NSString *bundleID;
@property (nonatomic, copy) NSString *volumeUUID;
@property (nonatomic, copy) NSString *volumeName;
@property (nonatomic, copy) NSString *state;   // "active" or "pending"
@property (nonatomic, strong) NSMutableArray<NSString *> *paths;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *mounts;   // original path -> {volume, uuid}
@end

@interface ESFMAManager : NSObject

@property (nonatomic, readonly) NSArray<ESFMAVolume *> *volumes;
@property (nonatomic, readonly) NSArray<ESFMAAppInfo *> *apps;
@property (nonatomic, readonly) BOOL dataPermissionDenied;   // macOS blocks ESFMA from reading some app data

+ (instancetype)sharedManager;

- (void)start;

- (void)refreshVolumes;
- (void)refreshAppsWithCompletion:(nullable void (^)(void))completion;
- (void)invalidateSizeCache;

- (NSArray<ESFMADataItem *> *)dataItemsForApp:(ESFMAAppInfo *)app;
- (nullable ESFMAVolume *)volumeForRecord:(ESFMARecord *)record;
- (BOOL)appIsRunning:(ESFMAAppInfo *)app;

// Data only: move local data folders for the app to <USB>/ESFMA/<AppName>/<original path>
// and put links at the original paths.
- (void)transferDataForApp:(ESFMAAppInfo *)app
                  toVolume:(ESFMAVolume *)volume
                completion:(void (^)(NSError * _Nullable error, NSString *summary))completion;

// Same, but moves only the chosen folders (top-level data folders or folders inside them).
// paths = nil or empty moves every local data folder. A chosen folder inside another
// chosen folder is skipped, because the outer folder already moves it.
- (void)transferDataForApp:(ESFMAAppInfo *)app
                  toVolume:(ESFMAVolume *)volume
                     paths:(nullable NSArray<NSString *> *)paths
                completion:(void (^)(NSError * _Nullable error, NSString *summary))completion;

// For App Store apps: put each local data folder on its own APFS volume on the USB
// drive and mount that volume at the original folder path (the path stays the same).
- (void)mountDataForApp:(ESFMAAppInfo *)app
               toVolume:(ESFMAVolume *)volume
             completion:(void (^)(NSError * _Nullable error, NSString *summary))completion;

// Same, but mounts only the chosen folders. paths = nil or empty mounts every local folder.
- (void)mountDataForApp:(ESFMAAppInfo *)app
               toVolume:(ESFMAVolume *)volume
                  paths:(nullable NSArray<NSString *> *)paths
             completion:(void (^)(NSError * _Nullable error, NSString *summary))completion;

// Replace the app's signature with a local one and drop the App Store sandbox entitlement.
// Only Mac apps: iPhone/iPad wrapper apps have encrypted code and cannot be re-signed.
- (BOOL)appCanBeResigned:(ESFMAAppInfo *)app;
- (void)resignApp:(ESFMAAppInfo *)app
       completion:(void (^)(NSError * _Nullable error, NSString *summary))completion;

// Data only: copy the data back from the USB folder (or mounted volume) and remove the USB copy.
- (void)restoreDataForApp:(ESFMAAppInfo *)app
               completion:(void (^)(NSError * _Nullable error, NSString *summary))completion;

// For mounted folders whose path now holds new local data: mount the existing USB volume at
// the original path again. New local folders are kept aside as <folder>.esfma-local, or
// permanently deleted when deleteLocal is YES. paths = nil or empty handles every folder.
- (void)useUSBFilesForApp:(ESFMAAppInfo *)app
                    paths:(nullable NSArray<NSString *> *)paths
              deleteLocal:(BOOL)deleteLocal
               completion:(void (^)(NSError * _Nullable error, NSString *summary))completion;

// Permanently deletes local data folders of the app on this Mac. paths = nil or empty
// deletes every local folder shown for the app. A folder that is a blocked mount path
// also mounts its USB volume again. Cannot be undone.
- (void)deleteLocalDataForApp:(ESFMAAppInfo *)app
                        paths:(nullable NSArray<NSString *> *)paths
                   completion:(void (^)(NSError * _Nullable error, NSString *summary))completion;

// Move the .app bundle itself to the USB folder and link it back.
- (void)moveAppBundleToUSB:(ESFMAAppInfo *)app
                    volume:(ESFMAVolume *)volume
                completion:(void (^)(NSError * _Nullable error, NSString *summary))completion;

// Pre-assign a new app: create ESFMA/<AppName> now. Data found later is moved to the USB
// automatically (after the app quits) and linked back.
- (void)assignPendingDataForApp:(ESFMAAppInfo *)app toVolume:(ESFMAVolume *)volume;

// Mark a newly installed app as "keep everything on this Mac".
- (void)keepAppOnMac:(ESFMAAppInfo *)app;

@end

NS_ASSUME_NONNULL_END
