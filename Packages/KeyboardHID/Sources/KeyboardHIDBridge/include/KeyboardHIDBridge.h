#import <Foundation/Foundation.h>
#include <stdint.h>

NS_ASSUME_NONNULL_BEGIN

/// Reports whether Input Monitoring currently permits the keyboard probe.
BOOL MKInputMonitoringGranted(void);

/// Requests Input Monitoring in response to a user action.
BOOL MKRequestInputMonitoring(void);

/// Returns the ID of this boot session, if available.
NSString * _Nullable MKBootID(void);

/// Returns the local metadata for uniquely identifiable writable external keyboards.
NSData * _Nullable MKExternalKeyboardsJSON(void);

/// Reads the complete UserKeyMapping array for one currently eligible service.
NSData * _Nullable MKReadMappingJSON(uint64_t serviceID);

/// Sets UserKeyMapping on one currently eligible service. The caller owns journaling and readback.
BOOL MKWriteMappingJSON(uint64_t serviceID, NSData *data);

/// Reads the descriptor for a unique live external service by its exact registry ID.
NSData * _Nullable MKExactExternalKeyboardJSON(uint64_t serviceID);

/// Reads a mapping only when the live service matches the supplied descriptor.
NSData * _Nullable MKReadExactMappingJSON(uint64_t serviceID, NSString *name, NSString *transport);

/// Rechecks the boot, descriptor, permissions and expected mapping immediately before setting the new value.
BOOL MKReplaceExactMappingJSON(uint64_t serviceID, NSString *boot, NSString *name, NSString *transport,
                               NSData *expected, NSData *replacement);

NS_ASSUME_NONNULL_END
