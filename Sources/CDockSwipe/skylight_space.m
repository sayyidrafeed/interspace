#import "include/dockswipe.h"

#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <pthread.h>

typedef struct {
    id bridge;
    Class showClass;
    Class hideClass;
    Class setCurrentClass;
    SEL initSpacesSel;
    SEL initSetCurrentSel;
    SEL performAsyncSel;
    SEL performTxSel;
    bool available;
} SkyLightSpaceState;

static SkyLightSpaceState gSkyLight;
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

    SEL initSpacesSel = NSSelectorFromString(@"initWithSpaces:");
    SEL initSetCurrentSel = NSSelectorFromString(@"initWithDisplayIdentifier:spaceID:");
    SEL performAsyncSel = NSSelectorFromString(@"performAsynchronousBridgedWindowManagementOperation:");
    SEL performTxSel = NSSelectorFromString(@"performWindowManagementBridgeTransactionUsingBlock:");

    if (![showClass instancesRespondToSelector:initSpacesSel] ||
        ![hideClass instancesRespondToSelector:initSpacesSel] ||
        ![setCurrentClass instancesRespondToSelector:initSetCurrentSel] ||
        ![bridgeClass instancesRespondToSelector:performAsyncSel] ||
        ![bridgeClass instancesRespondToSelector:performTxSel]) {
        return;
    }

    id bridge = [[bridgeClass alloc] init];
    if (!bridge) {
        return;
    }

    gSkyLight.bridge = bridge;
    gSkyLight.showClass = showClass;
    gSkyLight.hideClass = hideClass;
    gSkyLight.setCurrentClass = setCurrentClass;
    gSkyLight.initSpacesSel = initSpacesSel;
    gSkyLight.initSetCurrentSel = initSetCurrentSel;
    gSkyLight.performAsyncSel = performAsyncSel;
    gSkyLight.performTxSel = performTxSel;
    gSkyLight.available = true;
}

bool ds_skylight_jump_available(void) {
    pthread_once(&gSkyLightOnce, init_skylight_bridge);
    return gSkyLight.available;
}

bool ds_skylight_jump_to_space(const char *display_uuid, uint64_t target_space,
                               const uint64_t *hide_spaces, size_t hide_count) {
    pthread_once(&gSkyLightOnce, init_skylight_bridge);
    if (!gSkyLight.available || !display_uuid || target_space == 0) {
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

        typedef id (*InitSpacesFn)(id, SEL, id);
        typedef id (*InitSetCurrentFn)(id, SEL, id, uint64_t);
        typedef void (*PerformAsyncFn)(id, SEL, id);
        typedef void (*PerformTxFn)(id, SEL, void (^)(void));

        id showOp = ((InitSpacesFn)objc_msgSend)([gSkyLight.showClass alloc], gSkyLight.initSpacesSel, showList);
        id setOp = ((InitSetCurrentFn)objc_msgSend)(
            [gSkyLight.setCurrentClass alloc], gSkyLight.initSetCurrentSel, displayID, target_space
        );
        id hideOp = hideList.count > 0
            ? ((InitSpacesFn)objc_msgSend)([gSkyLight.hideClass alloc], gSkyLight.initSpacesSel, hideList)
            : nil;

        if (!showOp || !setOp) {
#if !__has_feature(objc_arc)
            [showOp release];
            [setOp release];
            [hideOp release];
#endif
            return false;
        }

        // Plain SLSShowSpaces/SLSHideSpaces are refused under SIP; bridged WindowManager ops are accepted.
        ((PerformTxFn)objc_msgSend)(gSkyLight.bridge, gSkyLight.performTxSel, ^{
            ((PerformAsyncFn)objc_msgSend)(gSkyLight.bridge, gSkyLight.performAsyncSel, showOp);
            ((PerformAsyncFn)objc_msgSend)(gSkyLight.bridge, gSkyLight.performAsyncSel, setOp);
            if (hideOp) {
                ((PerformAsyncFn)objc_msgSend)(gSkyLight.bridge, gSkyLight.performAsyncSel, hideOp);
            }
        });

#if !__has_feature(objc_arc)
        [showOp release];
        [setOp release];
        [hideOp release];
#endif
        return true;
    }
}
