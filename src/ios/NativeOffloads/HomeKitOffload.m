//
//  HomeKitOffload.m
//  MinisApp
//
//  Native offload handler for `apple-homekit`.
//  Subcommands: list, search, get, set, lights, scenes, trigger
//
//  Progressive disclosure:
//    list   → compact overview (name, room, reachable, category)
//    search → filter by name/type/room, compact results
//    get    → fresh values for an accessory or room
//    set    → write one characteristic on one accessory
//    lights → set room lights with individual confirmation
//    scenes → list available scenes
//    trigger→ execute a scene
//

#import <Foundation/Foundation.h>
#import <HomeKit/HomeKit.h>
#import "HomeKitOffload.h"
#import "NativeOffloadUtils.h"
#include "kernel/native_offload.h"
#include <unistd.h>

static NSString *const TOOL_NAME = @"apple-homekit";

static NSString *const HELP_TEXT =
    @"apple-homekit - Control HomeKit accessories\n"
     "\n"
     "USAGE:\n"
     "  apple-homekit <command> [options]\n"
     "\n"
     "COMMANDS:\n"
     "  list       List all homes, rooms, and accessories (compact)\n"
     "  search     Search accessories by name, type, or room\n"
     "  get        Read an accessory or room, optionally just one characteristic\n"
     "  set        Set one characteristic on one accessory\n"
     "  lights     Set power or brightness on all lights in one exact --room\n"
     "  scenes     List available scenes\n"
     "  trigger    Execute a scene\n"
     "\n"
     "COMMON OPTIONS:\n"
     "  --help, -h                    Show this help message\n"
     "  --compact                     Minimize JSON output\n"
     "  -q, --quiet                   Output only data field\n"
     "  --home <home>                 Exact home name\n"
     "\n"
     "SEARCH OPTIONS:\n"
     "  --query <name>                Search by accessory name (fuzzy)\n"
     "  --type <category>             Filter by type: light, fan, thermostat,\n"
     "                                lock, door, sensor, switch, outlet, camera,\n"
     "                                speaker, blind, sprinkler, other\n"
     "  --room <room>                 Filter by room name (fuzzy)\n"
     "\n"
     "GET OPTIONS:\n"
     "  --name <accessory>            Exact or unique partial name, or use --room\n"
     "  --room <room>                 Exact room name (also scopes --name)\n"
     "  --type <category>             Restrict room readings to this category\n"
     "  --characteristic <type>       Read only this value, e.g. power or brightness\n"
     "  --service <name>              Exact service name on a multi-service accessory\n"
     "\n"
     "SET OPTIONS:\n"
     "  --name <accessory>            Exact name, or use --room and --type for one match\n"
     "  --room <room>                 Exact room name\n"
     "  --service <name>              Exact service name\n"
     "  --characteristic <type>       Characteristic type (required)\n"
     "  --value <val>                 Value, e.g. on/off, 75 for brightness, Celsius for temperature\n"
     "\n"
     "TRIGGER OPTIONS:\n"
     "  --name <scene>                Exact scene name (required)\n"
     "\n"
     "EXAMPLES:\n"
     "  apple-homekit list\n"
     "  apple-homekit search --query \"lamp\"\n"
     "  apple-homekit search --type light --room \"bedroom\"\n"
     "  apple-homekit search --room \"Kitchen\"\n"
     "  apple-homekit get --room \"Living Room\" --characteristic power\n"
     "  apple-homekit set --room Office --name \"Desk Lamp\" --characteristic power --value on\n"
     "  apple-homekit set --name \"Desk Lamp\" --characteristic brightness --value 75\n"
     "  apple-homekit lights --room Kitchen --characteristic power --value off\n"
     "  apple-homekit scenes\n"
     "  apple-homekit trigger --name \"Good Night\"\n";

// Start on the first permitted request. All callers wait on the same group,
// so concurrent workers are released together when HomeKit finishes loading.
@interface NoffHomeManagerDelegate : NSObject <HMHomeManagerDelegate>
@property (nonatomic, strong) dispatch_group_t loading;
@property (nonatomic, strong) HMHomeManager *manager;
@end

@implementation NoffHomeManagerDelegate
- (instancetype)init {
    if ((self = [super init])) {
        _loading = dispatch_group_create();
        dispatch_group_enter(_loading);
    }
    return self;
}
- (void)finishLoading {
    if (self.loading) {
        dispatch_group_leave(self.loading);
        self.loading = nil;
    }
}
- (void)homeManagerDidUpdateHomes:(HMHomeManager *)manager {
    [self finishLoading];
}
- (void)homeManager:(HMHomeManager *)manager didUpdateAuthorizationStatus:(HMHomeManagerAuthorizationStatus)status {
    if ((status & (HMHomeManagerAuthorizationStatusDetermined | HMHomeManagerAuthorizationStatusRestricted)) &&
        !(status & HMHomeManagerAuthorizationStatusAuthorized)) [self finishLoading];
}
@end

static HMHomeManager *get_home_manager_sync(void) {
    if (NSThread.isMainThread) return nil;
    static dispatch_once_t onceToken;
    static NoffHomeManagerDelegate *delegate;
    static dispatch_group_t ready;
    dispatch_once(&onceToken, ^{
        delegate = [NoffHomeManagerDelegate new];
        ready = delegate.loading;
        dispatch_async(dispatch_get_main_queue(), ^{
            delegate.manager = [HMHomeManager new];
            delegate.manager.delegate = delegate;
            [delegate homeManager:delegate.manager didUpdateAuthorizationStatus:delegate.manager.authorizationStatus];
        });
    });
    if (dispatch_group_wait(ready, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC))) return nil;
    return delegate.manager;
}

// ── Characteristic type maps ──

static NSString *characteristic_type_name(NSString *type) {
    static NSDictionary *map = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        map = @{
            HMCharacteristicTypePowerState:          @"power",
            HMCharacteristicTypeBrightness:          @"brightness",
            HMCharacteristicTypeHue:                 @"hue",
            HMCharacteristicTypeSaturation:          @"saturation",
            HMCharacteristicTypeCurrentTemperature:  @"current_temperature",
            HMCharacteristicTypeTargetTemperature:   @"target_temperature",
            HMCharacteristicTypeCurrentRelativeHumidity: @"humidity",
            HMCharacteristicTypeCurrentLockMechanismState:    @"lock_state",
            HMCharacteristicTypeTargetLockMechanismState:     @"lock_target",
            HMCharacteristicTypeObstructionDetected: @"obstruction",
            HMCharacteristicTypeCurrentDoorState:    @"door_state",
            HMCharacteristicTypeTargetDoorState:     @"door_target",
            HMCharacteristicTypeCurrentPosition:     @"position",
            HMCharacteristicTypeTargetPosition:      @"target_position",
            HMCharacteristicTypeRotationSpeed:       @"speed",
            HMCharacteristicTypeActive:              @"active",
            HMCharacteristicTypeContactState:        @"contact",
            HMCharacteristicTypeOccupancyDetected:   @"occupancy",
            HMCharacteristicTypeCurrentLightLevel:   @"light_level",
            HMCharacteristicTypeLeakDetected:        @"leak",
            HMCharacteristicTypeMotionDetected:      @"motion",
            HMCharacteristicTypeBatteryLevel:        @"battery_level",
        };
    });
    return map[type] ?: type;
}

// ── Accessory category classification ──

static NSString *service_category(HMService *svc) {
    NSString *t = svc.serviceType;
    if ([t isEqualToString:HMServiceTypeLightbulb])        return @"light";
    if ([t isEqualToString:HMServiceTypeFan])              return @"fan";
    if ([t isEqualToString:HMServiceTypeThermostat])       return @"thermostat";
    if ([t isEqualToString:HMServiceTypeLockMechanism])    return @"lock";
    if ([t isEqualToString:HMServiceTypeGarageDoorOpener]) return @"door";
    if ([t isEqualToString:HMServiceTypeDoor])             return @"door";
    if ([t isEqualToString:HMServiceTypeWindow])           return @"blind";
    if ([t isEqualToString:HMServiceTypeWindowCovering])   return @"blind";
    if ([t isEqualToString:HMServiceTypeMotionSensor])     return @"sensor";
    if ([t isEqualToString:HMServiceTypeTemperatureSensor])return @"sensor";
    if ([t isEqualToString:HMServiceTypeHumiditySensor])   return @"sensor";
    if ([t isEqualToString:HMServiceTypeContactSensor])    return @"sensor";
    if ([t isEqualToString:HMServiceTypeSmokeSensor])      return @"sensor";
    if ([t isEqualToString:HMServiceTypeCarbonMonoxideSensor]) return @"sensor";
    if ([t isEqualToString:HMServiceTypeCarbonDioxideSensor])  return @"sensor";
    if ([t isEqualToString:HMServiceTypeLightSensor])      return @"sensor";
    if ([t isEqualToString:HMServiceTypeOccupancySensor])  return @"sensor";
    if ([t isEqualToString:HMServiceTypeLeakSensor])       return @"sensor";
    if ([t isEqualToString:HMServiceTypeSwitch])           return @"switch";
    if ([t isEqualToString:HMServiceTypeOutlet])           return @"outlet";
    if ([t isEqualToString:HMServiceTypeSpeaker])          return @"speaker";
    if ([t isEqualToString:HMServiceTypeValve] ||
        [t isEqualToString:HMServiceTypeIrrigationSystem]) return @"sprinkler";
    if ([t isEqualToString:HMServiceTypeCameraControl] ||
        [t isEqualToString:HMServiceTypeCameraRTPStreamManagement]) return @"camera";
    return @"other";
}

static NSString *accessory_category(HMAccessory *acc) {
    for (HMService *svc in acc.services) {
        NSString *category = service_category(svc);
        if (![category isEqual:@"other"]) return category;
    }
    return @"other";
}

static BOOL has_category(HMAccessory *acc, NSString *category) {
    for (HMService *svc in acc.services) {
        if (![svc.serviceType isEqual:HMServiceTypeAccessoryInformation] &&
            [service_category(svc) caseInsensitiveCompare:category] == NSOrderedSame) return YES;
    }
    return NO;
}

// ── Compact accessory dict (for list/search) ──

static NSDictionary *accessory_to_compact_dict(HMAccessory *acc, HMHome *home) {
    return @{
        @"home":      home.name ?: @"",
        @"name":      acc.name ?: @"",
        @"room":      acc.room.name ?: @"Default Room",
        @"category":  accessory_category(acc),
        @"reachable": @(acc.isReachable),
    };
}

// ── Full accessory dict (for get) ──

static id json_safe_value(id value) {
    if (!value) return [NSNull null];
    if ([value isKindOfClass:[NSString class]] ||
        [value isKindOfClass:[NSNumber class]]) return value;
    if ([value isKindOfClass:[NSData class]])
        return [(NSData *)value base64EncodedStringWithOptions:0];
    return [value description];
}

// Shared by chat and the command line. Names from HomeKit are data only.
typedef NSDictionary<NSString *, NSString *> *HomeOptions;

static BOOL same_name(NSString *a, NSString *b) {
    return a.length && b.length && [a caseInsensitiveCompare:b] == NSOrderedSame;
}

static BOOL matches_type(HMCharacteristic *c, NSString *type) {
    return !type || same_name(type, characteristic_type_name(c.characteristicType)) ||
           same_name(type, c.characteristicType);
}

static NSDictionary *invalid(NSString *action, NSString *message) {
    return noff_json_error(TOOL_NAME, action, NOFF_ERR_INVALID_ARGS, message);
}

static NSDictionary *ambiguous(NSString *action, NSArray *matches) {
    NSUInteger limit = MIN(matches.count, 8);
    return noff_json_error(TOOL_NAME, action, @"ambiguous",
        [NSString stringWithFormat:@"Nothing changed. Ask which of %lu matches the user means. %@",
         (unsigned long)matches.count, [[matches subarrayWithRange:NSMakeRange(0, limit)] componentsJoinedByString:@"; "]]);
}

static id write_value(NSString *raw, HMCharacteristic *c) {
    if ([c.characteristicType isEqual:HMCharacteristicTypeBrightness] ||
        [c.characteristicType isEqual:HMCharacteristicTypeTargetPosition]) {
        if ([raw hasSuffix:@"%"]) raw = [raw substringToIndex:raw.length - 1];
    }
    HMCharacteristicMetadata *meta = c.metadata;
    NSString *format = meta.format;
    if ([format isEqual:HMCharacteristicMetadataFormatString]) return raw;
    if ([format isEqual:HMCharacteristicMetadataFormatBool] ||
        [c.characteristicType isEqual:HMCharacteristicTypePowerState]) {
        if ([@[@"on", @"true", @"1"] containsObject:raw.lowercaseString]) return @YES;
        if ([@[@"off", @"false", @"0"] containsObject:raw.lowercaseString]) return @NO;
        return nil;
    }
    if ([c.characteristicType isEqual:HMCharacteristicTypeActive]) {
        if (same_name(raw, @"on")) raw = @"1";
        if (same_name(raw, @"off")) raw = @"0";
    }
    // Never accept a numeric prefix (e.g. 22F) or treat brightness 1 as Boolean.
    NSScanner *scanner = [NSScanner scannerWithString:raw];
    scanner.charactersToBeSkipped = nil;
    double number;
    if (![scanner scanDouble:&number] || !scanner.isAtEnd || !isfinite(number)) return nil;
    if (([c.characteristicType isEqual:HMCharacteristicTypeBrightness] ||
         [c.characteristicType isEqual:HMCharacteristicTypeTargetPosition]) && (number < 0 || number > 100)) return nil;
    if (format && ![format isEqual:HMCharacteristicMetadataFormatFloat] && floor(number) != number) return nil;
    if ((meta.minimumValue && number < meta.minimumValue.doubleValue) ||
        (meta.maximumValue && number > meta.maximumValue.doubleValue) ||
        (meta.validValues.count && ![meta.validValues containsObject:@(number)])) return nil;
    if (meta.stepValue.doubleValue > 0) {
        double steps = (number - meta.minimumValue.doubleValue) / meta.stepValue.doubleValue;
        if (fabs(steps - round(steps)) > 0.00001) return nil;
    }
    return @(number);
}

typedef void (^HomeCompletion)(NSError *);
static NSDictionary *perform_change(NSString *action, int seconds, NSDictionary *receipt,
                                    void (^start)(HomeCompletion)) {
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block NSError *failure;
    start(^(NSError *error) {
        failure = error;
        dispatch_semaphore_signal(done);
    });
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)seconds * NSEC_PER_SEC))) {
        return noff_json_error(TOOL_NAME, action, @"unconfirmed",
            @"HomeKit did not confirm the change. It may still complete. Check the state before trying again.");
    }
    if (failure) return noff_json_error(TOOL_NAME, action, NOFF_ERR_INTERNAL_ERROR, failure.localizedDescription);
    return noff_json_envelope(TOOL_NAME, action, receipt);
}

static NSDictionary *set_accessory(HMAccessory *acc, HMHome *home, HomeOptions options) {
    NSString *type = options[@"characteristic"];
    NSMutableArray<NSString *> *services = [NSMutableArray array];
    HMCharacteristic *target = nil;
    for (HMService *service in acc.services) {
        if (options[@"type"] && !same_name(service_category(service), options[@"type"])) continue;
        if (options[@"service"] && !same_name(service.name, options[@"service"])) continue;
        for (HMCharacteristic *c in service.characteristics) {
            if (!matches_type(c, type) || ![c.properties containsObject:HMCharacteristicPropertyWritable]) continue;
            target = c;
            [services addObject:service.name ?: @"Unnamed service"];
        }
    }
    if (!target) return invalid(@"set", @"No matching writable characteristic. Check the accessory and service with get.");
    if (services.count != 1) return ambiguous(@"set", services);
    if (acc.isBlocked || !acc.isReachable) {
        return noff_json_error(TOOL_NAME, @"set", NOFF_ERR_NOT_AVAILABLE, @"The accessory is blocked or offline. Nothing changed.");
    }
    id value = write_value(options[@"value"], target);
    if (!value) return invalid(@"set", @"Invalid value. Check the units, range and step with get. Use on or off for power.");
    NSDictionary *receipt = @{@"accessory": acc.name, @"home": home.name, @"room": acc.room.name ?: @"Default Room",
                              @"service": services.firstObject, @"characteristic": type, @"value": value, @"success": @YES};
    return perform_change(@"set", 10, receipt, ^(HomeCompletion done) {
        [target writeValue:value completionHandler:done];
    });
}

// A room costs one read deadline. Capture each successful value at completion,
// never a stale cached value for a failed, pending or unreadable characteristic.
static NSDictionary *read_accessories(NSArray<HMAccessory *> *accessories, HMHome *home, HomeOptions options) {
    NSMutableArray *rows = [NSMutableArray array];
    dispatch_group_t reads = dispatch_group_create();
    NSObject *gate = [NSObject new];
    __block BOOL closed = NO;
    __block NSUInteger failures = 0;

    for (HMAccessory *acc in accessories) {
        NSMutableDictionary *row = [accessory_to_compact_dict(acc, home) mutableCopy];
        row[@"blocked"] = @(acc.isBlocked);
        if (!options[@"characteristic"]) {
            row[@"model"] = acc.model ?: NSNull.null;
            row[@"manufacturer"] = acc.manufacturer ?: NSNull.null;
            row[@"firmware_version"] = acc.firmwareVersion ?: NSNull.null;
        }
        NSMutableArray *services = [NSMutableArray array];
        for (HMService *svc in acc.services) {
            if ([svc.serviceType isEqual:HMServiceTypeAccessoryInformation]) continue;
            if (options[@"type"] && !same_name(service_category(svc), options[@"type"])) continue;
            if (options[@"service"] && !same_name(svc.name, options[@"service"])) continue;
            NSMutableArray *chars = [NSMutableArray array];
            for (HMCharacteristic *c in svc.characteristics) {
                if (!matches_type(c, options[@"characteristic"])) continue;
                NSMutableDictionary *entry = [NSMutableDictionary dictionary];
                entry[@"type"] = characteristic_type_name(c.characteristicType);
                entry[@"value"] = NSNull.null;
                BOOL readable = [c.properties containsObject:HMCharacteristicPropertyReadable];
                NSMutableArray *properties = [NSMutableArray array];
                if (readable) [properties addObject:@"readable"];
                if ([c.properties containsObject:HMCharacteristicPropertyWritable]) [properties addObject:@"writable"];
                entry[@"properties"] = properties;
                HMCharacteristicMetadata *meta = c.metadata;
                NSMutableDictionary *bounds = [NSMutableDictionary dictionary];
                bounds[@"min"] = meta.minimumValue;
                bounds[@"max"] = meta.maximumValue;
                bounds[@"step"] = meta.stepValue;
                bounds[@"units"] = meta.units;
                if (bounds.count) entry[@"metadata"] = bounds;
                [chars addObject:entry];
                if (!readable) continue;
                if (acc.isBlocked || !acc.isReachable) {
                    entry[@"error"] = @"unavailable";
                    @synchronized (gate) { failures++; }
                    continue;
                }
                entry[@"error"] = @"timeout";
                dispatch_group_enter(reads);
                [c readValueWithCompletionHandler:^(NSError *error) {
                    @synchronized (gate) {
                        if (!closed) {
                            id value = error ? nil : c.value;
                            entry[@"value"] = json_safe_value(value);
                            entry[@"error"] = value ? nil : @"read_failed";
                            if (!value) failures++;
                        }
                    }
                    dispatch_group_leave(reads);
                }];
            }
            if (chars.count) [services addObject:@{@"name": svc.name ?: @"", @"type": svc.serviceType, @"characteristics": chars}];
        }
        row[@"services"] = services;
        if (services.count) [rows addObject:row];
    }
    if (!rows.count) return noff_json_error(TOOL_NAME, @"get", NOFF_ERR_NO_DATA, @"No matching services or characteristics.");
    BOOL timedOut = dispatch_group_wait(reads, dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC)) != 0;
    @synchronized (gate) { closed = YES; }
    NSMutableDictionary *data = options[@"name"] ? rows.firstObject :
        [@{@"room": options[@"room"], @"home": home.name, @"accessories": rows, @"count": @(rows.count)} mutableCopy];
    if (timedOut || failures) {
        data[@"incomplete"] = @YES;
        // Keep capabilities and any fresh partial readings available for follow-up.
        data[@"warning"] = @"Some states are unknown. Do not infer them from missing readings.";
    }
    return noff_json_envelope(TOOL_NAME, @"get", data);
}

// A plural request targets only lightbulb services in one explicitly named
// room. A fan and its light can expose independent power characteristics.
static NSDictionary *room_lights(NSArray<HMAccessory *> *accessories, HMHome *home, HomeOptions options) {
    NSString *type = options[@"characteristic"];
    if (!same_name(type, @"power") && !same_name(type, @"brightness"))
        return invalid(@"lights", @"Room lights support power and brightness only.");
    NSMutableArray *targets = [NSMutableArray array], *values = [NSMutableArray array];
    NSMutableArray *results = [NSMutableArray array];
    for (HMAccessory *acc in accessories) {
        for (HMService *svc in acc.services) {
            if (![svc.serviceType isEqual:HMServiceTypeLightbulb]) continue;
            NSMutableDictionary *row = [@{@"name": acc.name, @"service": svc.name ?: @""} mutableCopy];
            [results addObject:row];
            HMCharacteristic *target = nil;
            for (HMCharacteristic *c in svc.characteristics) {
                if (!matches_type(c, type) || ![c.properties containsObject:HMCharacteristicPropertyWritable]) continue;
                if (target) return invalid(@"lights", @"A light has multiple matching controls. Nothing changed.");
                target = c;
            }
            if (!target || acc.isBlocked || !acc.isReachable) {
                row[@"error"] = target ? @"unavailable" : @"unsupported";
                continue;
            }
            id value = write_value(options[@"value"], target);
            if (!value) return invalid(@"lights", @"Invalid light value. Nothing changed. Use on/off or brightness 0–100.");
            [targets addObject:target];
            [values addObject:value];
        }
    }
    if (!results.count) return noff_json_error(TOOL_NAME, @"lights", NOFF_ERR_NO_DATA, @"No lights found in that room.");
    dispatch_group_t group = dispatch_group_create();
    NSObject *gate = [NSObject new];
    __block BOOL closed = NO;
    __block NSUInteger confirmed = 0;
    NSUInteger index = 0;
    for (NSMutableDictionary *row in results) {
        if (row[@"error"]) continue;
        HMCharacteristic *target = targets[index];
        id value = values[index++];
        row[@"error"] = @"unconfirmed";
        dispatch_group_enter(group);
        [target writeValue:value completionHandler:^(NSError *error) {
            @synchronized (gate) {
                if (!closed) {
                    row[@"error"] = error.localizedDescription;
                    if (!error) confirmed++;
                }
            }
            dispatch_group_leave(group);
        }];
    }
    dispatch_group_wait(group, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));
    @synchronized (gate) { closed = YES; }
    if (confirmed != results.count) {
        NSMutableArray *failed = [NSMutableArray array];
        for (NSDictionary *row in results) {
            if (row[@"error"]) [failed addObject:[NSString stringWithFormat:@"%@ (%@): %@", row[@"name"], row[@"service"], row[@"error"]]];
        }
        return noff_json_error(TOOL_NAME, @"lights", @"incomplete",
            [NSString stringWithFormat:@"%lu of %lu lights confirmed. Do not repeat the group command. %@",
             (unsigned long)confirmed, (unsigned long)results.count, [failed componentsJoinedByString:@"; "]]);
    }
    return noff_json_envelope(TOOL_NAME, @"lights", @{@"home": home.name, @"room": options[@"room"],
                              @"confirmed": @(confirmed), @"characteristic": type, @"value": values.firstObject});
}

static NSDictionary *scene_command(NSArray<HMHome *> *homes, NSString *action, HomeOptions options) {
    NSMutableArray *scenes = [NSMutableArray array];
    BOOL trigger = [action isEqual:@"trigger"];
    HMActionSet *target = nil;
    HMHome *owner = nil;
    for (HMHome *home in homes) {
        for (HMActionSet *scene in home.actionSets) {
            if (trigger) {
                if (!same_name(scene.name, options[@"name"])) continue;
                [scenes addObject:home.name];
                target = scene;
                owner = home;
                continue;
            }
            NSMutableArray *actions = [NSMutableArray array];
            for (HMAction *item in scene.actions) {
                if (![item isKindOfClass:HMCharacteristicWriteAction.class]) continue;
                HMCharacteristicWriteAction *write = (HMCharacteristicWriteAction *)item;
                [actions addObject:@{@"accessory": write.characteristic.service.accessory.name ?: @"",
                                     @"characteristic": characteristic_type_name(write.characteristic.characteristicType),
                                     @"target_value": json_safe_value(write.targetValue)}];
            }
            [scenes addObject:@{@"name": scene.name, @"home": home.name, @"action_count": @(scene.actions.count),
                                @"type": scene.actionSetType ?: @"", @"actions": actions}];
        }
    }
    if (!trigger) return noff_json_envelope(TOOL_NAME, action, @{@"scenes": scenes, @"count": @(scenes.count)});
    if (!target) return noff_json_error(TOOL_NAME, action, NOFF_ERR_NO_DATA, @"Scene not found. Check the exact scene name with scenes.");
    if (scenes.count > 1) return ambiguous(action, scenes);
    return perform_change(action, 15, @{@"scene": target.name, @"home": owner.name, @"triggered": @YES,
                                     @"action_count": @(target.actions.count)}, ^(HomeCompletion done) {
        [owner executeActionSet:target completionHandler:done];
    });
}

static NSDictionary *inventory(NSArray<HMHome *> *homes) {
    NSMutableArray *list = [NSMutableArray array];
    for (HMHome *home in homes) {
        NSMutableArray *rooms = [NSMutableArray array];
        NSMutableDictionary<NSString *, NSMutableArray *> *byRoom = [NSMutableDictionary dictionary];
        for (HMRoom *room in home.rooms) byRoom[room.name] = [NSMutableArray array];
        for (HMAccessory *acc in home.accessories) {
            NSString *name = acc.room.name ?: @"Default Room";
            if (!byRoom[name]) byRoom[name] = [NSMutableArray array];
            [byRoom[name] addObject:accessory_to_compact_dict(acc, home)];
        }
        for (NSString *name in [byRoom.allKeys sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
            [rooms addObject:@{@"name": name, @"accessories": byRoom[name], @"accessory_count": @(byRoom[name].count)}];
        }
        [list addObject:@{@"name": home.name, @"is_primary": @(home.isPrimary), @"rooms": rooms,
                          @"room_count": @(rooms.count), @"accessory_count": @(home.accessories.count)}];
    }
    return noff_json_envelope(TOOL_NAME, @"list", @{@"homes": list, @"home_count": @(list.count)});
}

static NSDictionary *accessory_command(NSArray<HMHome *> *homes, NSString *action, HomeOptions options) {
    BOOL search = [action isEqual:@"search"], reading = [action isEqual:@"get"];
    NSString *room = options[@"room"], *name = options[@"name"];
    NSMutableArray *results = [NSMutableArray array], *choices = [NSMutableArray array];
    NSMutableArray<HMAccessory *> *matches = [NSMutableArray array];
    HMHome *owner = nil;
    BOOL exact = NO, multipleHomes = NO;
    for (HMHome *home in homes) {
        for (HMAccessory *acc in home.accessories) {
            NSString *roomName = acc.room.name ?: @"Default Room";
            if (options[@"type"] && !has_category(acc, options[@"type"])) continue;
            if (search) {
                if (options[@"query"] && ![acc.name localizedCaseInsensitiveContainsString:options[@"query"]]) continue;
                if (room && ![roomName localizedCaseInsensitiveContainsString:room]) continue;
                [results addObject:accessory_to_compact_dict(acc, home)];
                continue;
            }
            if (room && !same_name(roomName, room)) continue;
            if (name && !same_name(acc.name, name)) {
                if (!reading || exact || ![acc.name localizedCaseInsensitiveContainsString:name]) continue;
            } else if (name && !exact) {
                [matches removeAllObjects];
                [choices removeAllObjects];
                owner = nil;
                multipleHomes = NO;
                exact = YES;
            }
            if (owner && owner != home) multipleHomes = YES;
            owner = home;
            [matches addObject:acc];
            [choices addObject:[NSString stringWithFormat:@"%@ / %@ / %@", home.name, roomName, acc.name]];
        }
    }
    if (search) {
        NSMutableDictionary *data = [options mutableCopy];
        data[@"accessories"] = results;
        data[@"count"] = @(results.count);
        return noff_json_envelope(TOOL_NAME, action, data);
    }
    if (!matches.count) return noff_json_error(TOOL_NAME, action, NOFF_ERR_NO_DATA,
        @"No matching accessory in that scope. Search for the name or room before trying another target.");
    if (multipleHomes || ((name || [action isEqual:@"set"]) && matches.count != 1)) return ambiguous(action, choices);
    if (reading) return read_accessories(matches, owner, options);
    if ([action isEqual:@"lights"]) return room_lights(matches, owner, options);
    return set_accessory(matches.firstObject, owner, options);
}

// Validate the complete request before prompting for access. In particular,
// never drop a misspelled or unsupported filter from a physical command.
static NSDictionary *validate_request(NSString *action, HomeOptions options) {
    NSDictionary *fields = @{
        @"list": @[], @"scenes": @[], @"trigger": @[@"name"],
        @"search": @[@"query", @"room", @"type"],
        @"get": @[@"name", @"room", @"type", @"service", @"characteristic"],
        @"set": @[@"name", @"room", @"type", @"service", @"characteristic", @"value"],
        @"lights": @[@"room", @"characteristic", @"value"]
    };
    if (!fields[action]) return invalid(action, @"Unknown HomeKit action. Use list, search, get, set, lights, scenes or trigger.");
    for (NSString *key in options) {
        if (![key isEqual:@"home"] && ![fields[action] containsObject:key])
            return invalid(action, [NSString stringWithFormat:@"%@ is not supported for %@.", key, action]);
        if (![options[key] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length)
            return invalid(action, @"Use nonempty HomeKit names and values.");
    }
    if ([action isEqual:@"search"] && !options[@"query"] && !options[@"type"] && !options[@"room"])
        return invalid(action, @"Search by query, type or room.");
    if ([action isEqual:@"get"] && !options[@"name"] && !options[@"room"])
        return invalid(action, @"Specify an accessory name or room.");
    if ([action isEqual:@"trigger"] && !options[@"name"]) return invalid(action, @"Specify the exact scene name.");
    if ([action isEqual:@"set"] && !options[@"name"] &&
        (!options[@"room"] || ![@[@"light", @"thermostat", @"fan", @"blind"] containsObject:options[@"type"].lowercaseString]))
        return invalid(action, @"Specify an exact accessory name or room and one type (light, thermostat, fan or blind).");
    if ([action isEqual:@"lights"] && !options[@"room"]) return invalid(action, @"Specify one room for the lights.");
    if (([action isEqual:@"set"] || [action isEqual:@"lights"]) && (!options[@"characteristic"] || !options[@"value"]))
        return invalid(action, @"Specify a characteristic and value.");
    return nil;
}

NSDictionary *eto_homekit_run(NSString *action, HomeOptions options, BOOL (^cancelled)(void)) {
    NSDictionary *error = validate_request(action, options);
    if (error) return error;
    HMHomeManager *manager = get_home_manager_sync();
    if (!manager) return noff_json_error(TOOL_NAME, action, NOFF_ERR_NOT_AVAILABLE, @"HomeKit is still loading. Check Home access on this device.");
    HMHomeManagerAuthorizationStatus status = manager.authorizationStatus;
    if (!(status & HMHomeManagerAuthorizationStatusAuthorized)) {
        NSString *why = status & HMHomeManagerAuthorizationStatusRestricted ? @"Home access is restricted on this device." :
            @"Home access is off. Enable R. Eto in Settings > Privacy & Security > HomeKit. Do not retry until access changes.";
        return noff_json_error(TOOL_NAME, action, NOFF_ERR_AUTHORIZATION_DENIED, why);
    }
    NSArray *homes = manager.homes;
    if (!homes.count) return noff_json_error(TOOL_NAME, action, NOFF_ERR_NO_DATA, @"No homes found. Check the Home app on this device.");
    if (options[@"home"]) {
        NSMutableArray *filtered = [NSMutableArray array];
        for (HMHome *home in homes) if (same_name(home.name, options[@"home"])) [filtered addObject:home];
        if (filtered.count != 1) return invalid(action, @"Specify a unique, exact home name.");
        homes = filtered;
    }
    if (cancelled && cancelled()) return noff_json_error(TOOL_NAME, action, @"cancelled", @"Cancelled before execution.");
    if ([action isEqual:@"list"]) return inventory(homes);
    if ([action isEqual:@"trigger"] || [action isEqual:@"scenes"]) return scene_command(homes, action, options);
    return accessory_command(homes, action, options);
}

#pragma mark - Handler & Registration

// BEGIN KnownOptions
/// [FEAT-261030-05] Every option this tool reads, from its noff_find_arg /
/// noff_has_flag call sites (helper wrappers and option tables included); "="
/// marks one that takes a value. The handler rejects anything else
/// (noff_reject_unknown_options): add an option here when the tool starts
/// reading one.
static NSArray<NSString *> *known_options(void) {
    return @[@"--characteristic=", @"--home=", @"--name=", @"--query=", @"--room=", @"--service=", @"--type=", @"--value="];
}
// END KnownOptions

static int homekit_handler(int argc, char **argv,
                            int stdin_fd, int stdout_fd, int stderr_fd) {
    if (noff_has_flag(argc, argv, "--help") || noff_has_flag(argc, argv, "-h")) {
        noff_emit_help(stderr_fd, HELP_TEXT);
        return NOFF_EXIT_SUCCESS;
    }

    BOOL compact = noff_has_flag(argc, argv, "--compact");
    BOOL quiet = noff_has_flag(argc, argv, "-q") || noff_has_flag(argc, argv, "--quiet");
    // [FEAT-261030-05] An option this tool does not read is an error, not ignored.
    {
        int bad = noff_reject_unknown_options(argc, argv, TOOL_NAME, noff_get_subcommand(argc, argv) ?: @"unknown",
                                              known_options(), stdout_fd, compact, quiet);
        if (bad >= 0) return bad;
    }

    NSString *subcmd = noff_get_subcommand(argc, argv);
    if (!subcmd) {
        noff_emit_help(stderr_fd, HELP_TEXT);
        NSDictionary *err = noff_json_error(TOOL_NAME, @"unknown",
                                             NOFF_ERR_INVALID_ARGS,
                                             @"No command specified. Use --help for usage.");
        noff_emit_json(stdout_fd, err, compact, quiet);
        return NOFF_EXIT_INVALID_ARGS;
    }

    NSMutableDictionary *options = [NSMutableDictionary dictionary];
    NSDictionary *result = nil;
    BOOL sawAction = NO;
    for (int i = 1; i < argc; i++) {
        NSString *arg = [NSString stringWithUTF8String:argv[i]];
        if (!sawAction && [arg isEqual:subcmd]) { sawAction = YES; continue; }
        if ([noff_common_options() containsObject:arg]) continue;
        if (![arg hasPrefix:@"--"] || ![known_options() containsObject:[arg stringByAppendingString:@"="]] ||
            i + 1 >= argc || !strncmp(argv[i+1], "--", 2) || options[[arg substringFromIndex:2]]) {
            result = invalid(subcmd, @"Use each option once with a value. Quote names containing spaces.");
            break;
        }
        NSString *value = [NSString stringWithUTF8String:argv[++i]];
        if (!value) { result = invalid(subcmd, @"Use valid UTF-8 values."); break; }
        options[[arg substringFromIndex:2]] = value;
    }
    if (!sawAction) result = invalid(subcmd, @"Specify an action first.");
    if (!result) result = eto_homekit_run(subcmd, options, nil);
    noff_emit_json(stdout_fd, result, compact, quiet);
    if ([result[@"ok"] boolValue]) return NOFF_EXIT_SUCCESS;
    NSString *code = result[@"error"][@"code"];
    if ([code isEqual:NOFF_ERR_INVALID_ARGS]) return NOFF_EXIT_INVALID_ARGS;
    if ([code isEqual:NOFF_ERR_AUTHORIZATION_DENIED]) return NOFF_EXIT_AUTH_DENIED;
    if ([code isEqual:NOFF_ERR_NOT_AVAILABLE]) return NOFF_EXIT_NOT_AVAILABLE;
    return NOFF_EXIT_ERROR;
}

void homekit_offload_register(void) {
    int err = native_offload_add_handler("apple-homekit", homekit_handler);
    if (err == 0) {
        noff_ensure_guest_stub("/usr/local/bin/apple-homekit");
        NSLog(@"NativeOffloads: apple-homekit handler registered");
    } else {
        NSLog(@"NativeOffloads: failed to register apple-homekit handler (err=%d)", err);
    }
}
