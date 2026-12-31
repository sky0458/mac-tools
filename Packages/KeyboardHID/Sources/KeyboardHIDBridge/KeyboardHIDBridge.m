#import "KeyboardHIDBridge.h"
#import <IOKit/hid/IOHIDLib.h>
#import <IOKit/hid/IOHIDUsageTables.h>
#import <IOKit/hidsystem/IOHIDEventSystemClient.h>
#import <IOKit/hidsystem/IOHIDServiceClient.h>
#include <sys/sysctl.h>

static NSString *const MappingProperty = @"UserKeyMapping";
static NSString *const SourceKey = @"HIDKeyboardModifierMappingSrc";
static NSString *const DestinationKey = @"HIDKeyboardModifierMappingDst";

BOOL MKInputMonitoringGranted(void) {
    return IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted;
}

BOOL MKRequestInputMonitoring(void) {
    return IOHIDRequestAccess(kIOHIDRequestTypeListenEvent);
}

NSString *MKBootID(void) {
    char bytes[128] = {0};
    size_t length = sizeof(bytes);
    if (sysctlbyname("kern.bootsessionuuid", bytes, &length, NULL, 0) != 0 ||
        length < 2 || length > sizeof(bytes) || bytes[length - 1] != '\0') {
        return nil;
    }
    return [NSString stringWithUTF8String:bytes];
}

static IOHIDEventSystemClientRef CreateAuthorizedClient(void) {
    if (!MKInputMonitoringGranted()) {
        return NULL;
    }
    return IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault);
}

static BOOL IsKeyboard(IOHIDServiceClientRef service) {
    return IOHIDServiceClientConformsTo(service, kHIDPage_GenericDesktop, kHIDUsage_GD_Keyboard);
}

static NSNumber *KeyboardRegistryID(IOHIDServiceClientRef service) {
    // GetRegistryID is borrowed, and the retained services array keeps the service alive.
    CFTypeRef value = IOHIDServiceClientGetRegistryID(service);
    if (value == NULL || CFGetTypeID(value) != CFNumberGetTypeID()) {
        return nil;
    }
    NSNumber *number = (__bridge NSNumber *)value;
    if ([number compare:@0] != NSOrderedDescending) {
        return nil;
    }
    return @(number.unsignedLongLongValue);
}

static id ServiceProperty(IOHIDServiceClientRef service, NSString *key) {
    CFTypeRef value = IOHIDServiceClientCopyProperty(service, (__bridge CFStringRef)key);
    if (value == NULL) {
        return nil;
    }
#if __has_feature(objc_arc)
    return CFBridgingRelease(value);
#else
    return [(id)value autorelease];
#endif
}

static NSDictionary *ExternalDescription(IOHIDServiceClientRef service, NSNumber *identifier) {
    id builtIn = ServiceProperty(service, @"Built-In");
    if (![builtIn isKindOfClass:[NSNumber class]] || ![builtIn isEqualToNumber:@NO]) {
        return nil;
    }

    id transport = ServiceProperty(service, @"Transport");
    if (![transport isKindOfClass:[NSString class]]) {
        return nil;
    }
    if ([transport caseInsensitiveCompare:@"USB"] == NSOrderedSame) {
        transport = @"USB";
    } else if ([transport caseInsensitiveCompare:@"Bluetooth"] == NSOrderedSame) {
        transport = @"Bluetooth";
    } else {
        return nil;
    }

    id product = ServiceProperty(service, @"Product");
    if (![product isKindOfClass:[NSString class]] ||
        [[product stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] == 0) {
        return nil;
    }
    return @{@"id": identifier, @"name": product, @"transport": transport};
}

static NSArray<NSString *> *ExternalLabel(NSDictionary *keyboard) {
    NSString *product = [keyboard[@"name"] stringByTrimmingCharactersInSet:
                         [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return @[product.lowercaseString, keyboard[@"transport"]];
}

static NSArray<NSDictionary *> *UniqueExternalKeyboards(CFArrayRef services) {
    NSMutableArray<NSDictionary *> *candidates = [NSMutableArray array];
    NSCountedSet *identifiers = [NSCountedSet set];
    NSCountedSet *labels = [NSCountedSet set];
    for (CFIndex index = 0; index < CFArrayGetCount(services); index++) {
        IOHIDServiceClientRef service = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(services, index);
        if (!IsKeyboard(service)) {
            continue;
        }
        NSNumber *identifier = KeyboardRegistryID(service);
        if (identifier == nil) {
            continue;
        }
        [identifiers addObject:identifier];
        NSDictionary *candidate = ExternalDescription(service, identifier);
        if (candidate != nil) {
            [candidates addObject:candidate];
            [labels addObject:ExternalLabel(candidate)];
        }
    }

    NSMutableArray<NSDictionary *> *keyboards = [NSMutableArray array];
    for (NSDictionary *candidate in candidates) {
        if ([identifiers countForObject:candidate[@"id"]] == 1 &&
            [labels countForObject:ExternalLabel(candidate)] == 1) {
            [keyboards addObject:candidate];
        }
    }
    return keyboards;
}

static IOHIDServiceClientRef FindExternalKeyboard(CFArrayRef services, NSNumber *identifier,
                                                  NSDictionary **description) {
    if (services == NULL) {
        return NULL;
    }

    for (NSDictionary *candidate in UniqueExternalKeyboards(services)) {
        if (![candidate[@"id"] isEqual:identifier]) {
            continue;
        }
        for (CFIndex index = 0; index < CFArrayGetCount(services); index++) {
            IOHIDServiceClientRef service = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(services, index);
            if (IsKeyboard(service) && [KeyboardRegistryID(service) isEqual:identifier]) {
                *description = candidate;
                return service;
            }
        }
    }
    return NULL;
}

static IOHIDServiceClientRef FindExactExternalKeyboard(CFArrayRef services, NSNumber *identifier,
                                                       NSDictionary **description) {
    if (services == NULL) {
        return NULL;
    }
    IOHIDServiceClientRef found = NULL;
    for (CFIndex index = 0; index < CFArrayGetCount(services); index++) {
        IOHIDServiceClientRef service = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(services, index);
        if (!IsKeyboard(service) || ![KeyboardRegistryID(service) isEqual:identifier]) {
            continue;
        }
        if (found != NULL) {
            return NULL;
        }
        found = service;
    }
    if (found == NULL) {
        return NULL;
    }
    *description = ExternalDescription(found, identifier);
    return *description == nil ? NULL : found;
}

typedef IOHIDServiceClientRef (*KeyboardFinder)(CFArrayRef, NSNumber *, NSDictionary **);

static id ReadLiveMapping(IOHIDEventSystemClientRef client, IOHIDServiceClientRef service,
                          NSDictionary *description, KeyboardFinder find) {
    if (service == NULL || !MKInputMonitoringGranted()) {
        return nil;
    }
    id mapping = ServiceProperty(service, MappingProperty);
    if (mapping == nil && MKInputMonitoringGranted()) {
        // A live service can omit an unset mapping. Recheck its identity and permission before treating it as empty.
        CFArrayRef refreshedServices = IOHIDEventSystemClientCopyServices(client);
        NSDictionary *refreshedDescription = nil;
        IOHIDServiceClientRef refreshed = find(refreshedServices, description[@"id"], &refreshedDescription);
        if (refreshed != NULL && [description isEqual:refreshedDescription] && MKInputMonitoringGranted()) {
            mapping = ServiceProperty(refreshed, MappingProperty) ?: @[];
        }
        if (refreshedServices != NULL) {
            CFRelease(refreshedServices);
        }
    }
    return MKInputMonitoringGranted() ? mapping : nil;
}

static BOOL IsUnsignedInteger(id value) {
    if (![value isKindOfClass:[NSNumber class]]) {
        return NO;
    }
    CFNumberRef number = (__bridge CFNumberRef)value;
    if (CFGetTypeID(number) != CFNumberGetTypeID() || CFNumberIsFloatType(number)) {
        return NO;
    }
    NSNumber *boxed = value;
    return [boxed compare:@0] != NSOrderedAscending &&
           [boxed compare:@(boxed.unsignedLongLongValue)] == NSOrderedSame;
}

static BOOL IsMapping(id value) {
    if (![value isKindOfClass:[NSArray class]]) {
        return NO;
    }
    NSMutableSet<NSNumber *> *sources = [NSMutableSet set];
    for (id row in value) {
        if (![row isKindOfClass:[NSDictionary class]] || [row count] != 2 ||
            !IsUnsignedInteger(row[SourceKey]) || !IsUnsignedInteger(row[DestinationKey])) {
            return NO;
        }
        NSNumber *source = @([row[SourceKey] unsignedLongLongValue]);
        if ([sources containsObject:source]) {
            return NO;
        }
        [sources addObject:source];
    }
    return YES;
}

NSData *MKExternalKeyboardsJSON(void) {
    IOHIDEventSystemClientRef client = CreateAuthorizedClient();
    if (client == NULL) {
        return nil;
    }
    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    NSData *result = nil;
    if (services != NULL) {
        NSArray<NSDictionary *> *keyboards = UniqueExternalKeyboards(services);
        if (MKInputMonitoringGranted()) {
            result = [NSJSONSerialization dataWithJSONObject:keyboards options:0 error:NULL];
        }
        CFRelease(services);
    }
    CFRelease(client);
    return result;
}

NSData *MKReadMappingJSON(uint64_t serviceID) {
    IOHIDEventSystemClientRef client = CreateAuthorizedClient();
    if (client == NULL) {
        return nil;
    }
    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    NSDictionary *description = nil;
    IOHIDServiceClientRef service = FindExternalKeyboard(services, @(serviceID), &description);
    id mapping = ReadLiveMapping(client, service, description, FindExternalKeyboard);
    NSData *result = IsMapping(mapping) ? [NSJSONSerialization dataWithJSONObject:mapping options:0 error:NULL] : nil;
    if (services != NULL) {
        CFRelease(services);
    }
    CFRelease(client);
    return result;
}

NSData *MKExactExternalKeyboardJSON(uint64_t serviceID) {
    IOHIDEventSystemClientRef client = CreateAuthorizedClient();
    if (client == NULL) {
        return nil;
    }
    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    NSDictionary *description = nil;
    IOHIDServiceClientRef service = FindExactExternalKeyboard(services, @(serviceID), &description);
    NSData *result = service != NULL && MKInputMonitoringGranted() ?
        [NSJSONSerialization dataWithJSONObject:description options:0 error:NULL] : nil;
    if (services != NULL) {
        CFRelease(services);
    }
    CFRelease(client);
    return result;
}

NSData *MKReadExactMappingJSON(uint64_t serviceID, NSString *name, NSString *transport) {
    IOHIDEventSystemClientRef client = CreateAuthorizedClient();
    if (client == NULL) {
        return nil;
    }
    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    NSDictionary *description = nil;
    IOHIDServiceClientRef service = FindExactExternalKeyboard(services, @(serviceID), &description);
    NSData *result = nil;
    if (service != NULL && [description[@"name"] isEqual:name] && [description[@"transport"] isEqual:transport]) {
        id mapping = ReadLiveMapping(client, service, description, FindExactExternalKeyboard);
        if (IsMapping(mapping)) {
            result = [NSJSONSerialization dataWithJSONObject:mapping options:0 error:NULL];
        }
    }
    if (services != NULL) {
        CFRelease(services);
    }
    CFRelease(client);
    return result;
}

BOOL MKReplaceExactMappingJSON(uint64_t serviceID, NSString *boot, NSString *name, NSString *transport,
                               NSData *expected, NSData *replacement) {
    if (![MKBootID() isEqual:boot]) {
        return NO;
    }
    id before = [NSJSONSerialization JSONObjectWithData:expected options:0 error:NULL];
    id after = [NSJSONSerialization JSONObjectWithData:replacement options:0 error:NULL];
    if (!IsMapping(before) || !IsMapping(after)) {
        return NO;
    }
    IOHIDEventSystemClientRef client = CreateAuthorizedClient();
    if (client == NULL) {
        return NO;
    }
    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    NSDictionary *description = nil;
    IOHIDServiceClientRef service = FindExactExternalKeyboard(services, @(serviceID), &description);
    BOOL result = NO;
    if (service != NULL && [description[@"name"] isEqual:name] && [description[@"transport"] isEqual:transport]) {
        id current = ReadLiveMapping(client, service, description, FindExactExternalKeyboard);
        if (IsMapping(current) && [[NSSet setWithArray:current] isEqualToSet:[NSSet setWithArray:before]]
            && MKInputMonitoringGranted()) {
            result = IOHIDServiceClientSetProperty(
                service, (__bridge CFStringRef)MappingProperty, (__bridge CFArrayRef)after);
        }
    }
    if (services != NULL) {
        CFRelease(services);
    }
    CFRelease(client);
    return result;
}

BOOL MKWriteMappingJSON(uint64_t serviceID, NSData *data) {
    id mapping = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (!IsMapping(mapping)) {
        return NO;
    }
    IOHIDEventSystemClientRef client = CreateAuthorizedClient();
    if (client == NULL) {
        return NO;
    }
    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    NSDictionary *description = nil;
    IOHIDServiceClientRef service = FindExternalKeyboard(services, @(serviceID), &description);
    BOOL result = service != NULL && MKInputMonitoringGranted() &&
        IOHIDServiceClientSetProperty(service, (__bridge CFStringRef)MappingProperty, (__bridge CFArrayRef)mapping);
    if (services != NULL) {
        CFRelease(services);
    }
    CFRelease(client);
    return result;
}
