// MenuBarClientCore bridge adapted from Hidden Bar.
// Copyright (c) 2019 Dwarves Foundation and (c) 2026 Console Labs. MIT.
#import "MenuBarVisibilityBridge.h"
#import <dispatch/dispatch.h>
#import <dlfcn.h>
#import <objc/message.h>

static Class configurationClass(void) { return NSClassFromString(@"MBAssessmentModeConfiguration"); }
static Class assertionClass(void) { return NSClassFromString(@"MBAssessmentModeAssertion"); }
static SEL configureSelector(void) { return sel_registerName("initWithAllowedSystemItems:allowedBundleIdentifiers:"); }
static SEL activateSelector(void) { return sel_registerName("activateWithConfiguration:completionHandler:"); }
static SEL invalidateSelector(void) { return sel_registerName("invalidate"); }

BOOL MacToolsMenuBarVisibilityAvailable(void) {
    if (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion < 27) { return NO; }
    static void *framework;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        framework = dlopen("/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore",
                           RTLD_NOW | RTLD_LOCAL);
    });
    return framework && [configurationClass() instancesRespondToSelector:configureSelector()]
        && [assertionClass() instancesRespondToSelector:activateSelector()]
        && [assertionClass() instancesRespondToSelector:invalidateSelector()];
}

id MacToolsBeginMenuBarVisibility(NSArray<NSNumber *> *systemItems, NSArray<NSString *> *bundles,
                                  void (^completion)(id, BOOL)) {
    if (!MacToolsMenuBarVisibilityAvailable()) { return nil; }
    id assertion = nil;
    @try {
        // An init-family call consumes its allocated receiver and returns an owned object.
        typedef id __attribute__((ns_returns_retained)) (*RetainedInit)(id __attribute__((ns_consumed)), SEL,
                                                                        NSArray *, NSArray *);
        RetainedInit initialize = (RetainedInit)objc_msgSend;
        id configuration = initialize([configurationClass() alloc], configureSelector(), [systemItems copy], [bundles copy]);
        assertion = [[assertionClass() alloc] init];
        if (!configuration || !assertion) { return nil; }
        typedef void (*Activate)(id, SEL, id, void (^)(NSError *));
        __weak id pendingAssertion = assertion;
        ((Activate)objc_msgSend)(assertion, activateSelector(), configuration, ^(NSError *error) {
            id completedAssertion = pendingAssertion;
            dispatch_async(dispatch_get_main_queue(), ^{ completion(completedAssertion, completedAssertion && error == nil); });
        });
        return assertion;
    } @catch (NSException *exception) {
        MacToolsEndMenuBarVisibility(assertion);
        return nil;
    }
}

void MacToolsEndMenuBarVisibility(id assertion) {
    @try {
        if ([assertion respondsToSelector:invalidateSelector()]) {
            ((void (*)(id, SEL))objc_msgSend)(assertion, invalidateSelector());
        }
    } @catch (NSException *exception) {
        // Releasing the process-bound assertion is still the caller's recovery path.
    }
}
