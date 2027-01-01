#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

BOOL MacToolsMenuBarVisibilityAvailable(void);

// Returns the pending assertion, so the caller can release it even before completion.
id _Nullable MacToolsBeginMenuBarVisibility(
    NSArray<NSNumber *> *systemItems,
    NSArray<NSString *> *bundles,
    void (^completion)(id _Nullable assertion, BOOL active)
);

void MacToolsEndMenuBarVisibility(id _Nullable assertion);

NS_ASSUME_NONNULL_END
