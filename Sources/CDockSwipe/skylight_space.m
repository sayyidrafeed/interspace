#import "include/dockswipe.h"

#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <pthread.h>

@protocol DSSkyLightSpacesOperation <NSObject>
- (instancetype)initWithSpaces:(NSArray<NSNumber *> *)spaces;
@end

@protocol DSSkyLightSetCurrentSpaceOperation <NSObject>
- (instancetype)initWithDisplayIdentifier:(NSString *)displayIdentifier
                                  spaceID:(uint64_t)spaceID;
@end

@protocol DSSkyLightFallbackBridge <NSObject>
- (void)performAsynchronousBridgedWindowManagementOperation:(id)operation;
- (void)performWindowManagementBridgeTransactionUsingBlock:(void (^)(void))block;
@end

typedef struct {
    Class showClass;
    Class hideClass;
    Class setCurrentClass;
    bool available;
} SkyLightSpaceState;

static SkyLightSpaceState gSkyLight;
static id<DSSkyLightFallbackBridge> gSkyLightBridge;
static pthread_once_t gSkyLightOnce = PTHREAD_ONCE_INIT;

static void init_skylight_bridge(void) {
    dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);

    Class bridgeClass = NSClassFromString(@"SLSWindowManagementFallbackBridge");
    Class showClass = NSClassFromString(@"SLSBridgedShowSpacesOperation");
    Class hideClass = NSClassFromString(@"SLSBridgedHideSpacesOperation");
    Class setCurrentClass = NSClassFromString(@"SLSBridgedManagedDisplaySetCurrentSpaceOperation");
    if (!bridgeClass || !showClass || !hideClass || !setCurrentClass) {
        return;
    }

    if (![showClass instancesRespondToSelector:@selector(initWithSpaces:)] ||
        ![hideClass instancesRespondToSelector:@selector(initWithSpaces:)] ||
        ![setCurrentClass instancesRespondToSelector:@selector(initWithDisplayIdentifier:spaceID:)] ||
        ![bridgeClass instancesRespondToSelector:@selector(performAsynchronousBridgedWindowManagementOperation:)] ||
        ![bridgeClass instancesRespondToSelector:@selector(performWindowManagementBridgeTransactionUsingBlock:)]) {
        return;
    }

    id<DSSkyLightFallbackBridge> bridge = [[bridgeClass alloc] init];
    if (!bridge) {
        return;
    }

    gSkyLightBridge = bridge;
    gSkyLight.showClass = showClass;
    gSkyLight.hideClass = hideClass;
    gSkyLight.setCurrentClass = setCurrentClass;
    gSkyLight.available = true;
}

bool ds_skylight_jump_available(void) {
    pthread_once(&gSkyLightOnce, init_skylight_bridge);
    return gSkyLight.available;
}

bool ds_skylight_jump_to_space(const char *display_uuid, uint64_t target_space,
                               const uint64_t *hide_spaces, size_t hide_count) {
    pthread_once(&gSkyLightOnce, init_skylight_bridge);
    if (!gSkyLight.available || !display_uuid || target_space == 0 || (hide_count > 0 && !hide_spaces)) {
        return false;
    }

    @autoreleasepool {
        NSString *displayID = [NSString stringWithUTF8String:display_uuid];
        if (!displayID) {
            return false;
        }

        NSArray<NSNumber *> *showList = @[ @(target_space) ];
        NSMutableArray<NSNumber *> *hideList = [NSMutableArray arrayWithCapacity:hide_count];
        for (size_t i = 0; i < hide_count; i++) {
            if (hide_spaces[i] != 0 && hide_spaces[i] != target_space) {
                [hideList addObject:@(hide_spaces[i])];
            }
        }

        id showOp = [(id<DSSkyLightSpacesOperation>)[gSkyLight.showClass alloc] initWithSpaces:showList];
        id setOp = [(id<DSSkyLightSetCurrentSpaceOperation>)[gSkyLight.setCurrentClass alloc]
            initWithDisplayIdentifier:displayID
                              spaceID:target_space];
        id hideOp = hideList.count > 0
            ? [(id<DSSkyLightSpacesOperation>)[gSkyLight.hideClass alloc] initWithSpaces:hideList]
            : nil;

        if (!showOp || !setOp || (hideList.count > 0 && !hideOp)) {
#if !__has_feature(objc_arc)
            [showOp release];
            [setOp release];
            [hideOp release];
#endif
            return false;
        }

        // Plain SLSShowSpaces/SLSHideSpaces are refused under SIP; bridged WindowManager ops are accepted.
        [gSkyLightBridge performWindowManagementBridgeTransactionUsingBlock:^{
            [gSkyLightBridge performAsynchronousBridgedWindowManagementOperation:showOp];
            [gSkyLightBridge performAsynchronousBridgedWindowManagementOperation:setOp];
            if (hideOp) {
                [gSkyLightBridge performAsynchronousBridgedWindowManagementOperation:hideOp];
            }
        }];

#if !__has_feature(objc_arc)
        [showOp release];
        [setOp release];
        [hideOp release];
#endif
        return true;
    }
}
