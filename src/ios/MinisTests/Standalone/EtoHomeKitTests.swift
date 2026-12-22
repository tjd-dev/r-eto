// Run with swift EtoHomeKitTests.swift. Compile the shared native command path
// with in-memory HomeKit stand-ins. No entitlement, home or paired device needed.
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let source = try String(contentsOf: root.appendingPathComponent("NativeOffloads/HomeKitOffload.m"), encoding: .utf8)
let utils = try String(contentsOf: root.appendingPathComponent("NativeOffloads/NativeOffloadUtils.m"), encoding: .utf8)
func section(_ text: String, _ start: String, _ end: String) -> String {
    let lower = text.range(of: start)!.lowerBound
    return String(text[lower..<text.range(of: end, range: lower..<text.endIndex)!.lowerBound])
}
let commands = section(source, "static NSString *characteristic_type_name", "void homekit_offload_register")
    .replacingOccurrences(of: "NSEC_PER_SEC", with: "NSEC_PER_MSEC")
let constants = Set(commands.components(separatedBy: CharacterSet.alphanumerics.inverted).filter {
    $0.hasPrefix("HMServiceType") || $0.hasPrefix("HMCharacteristicType") ||
    $0.hasPrefix("HMCharacteristicMetadataFormat") || $0.hasPrefix("HMCharacteristicProperty")
})
let harness = #"""
#import <Foundation/Foundation.h>
#import "NativeOffloadUtils.h"
\#(constants.sorted().map { "static NSString *const \($0) = @\"\($0)\";" }.joined(separator: "\n"))
\#(section(source, "static NSString *const TOOL_NAME", "// Start on the first"))
\#(section(utils, "NSString *const NOFF_ERR_AUTHORIZATION_DENIED", "// ── Date parsing"))
NSString *noff_format_date(NSDate *date) { return @"test"; }
\#(section(utils, "NSDictionary *noff_json_envelope(", "void noff_emit_json("))
static NSDictionary *output;
void noff_emit_json(int fd, NSDictionary *result, BOOL compact, BOOL quiet) { output = result; }
void noff_emit_help(int fd, NSString *text) {}

typedef NSUInteger HMHomeManagerAuthorizationStatus;
enum { HMHomeManagerAuthorizationStatusAuthorized = 4, HMHomeManagerAuthorizationStatusRestricted = 2 };
@interface Fixture : NSObject
@property NSString *name, *model, *manufacturer, *firmwareVersion, *serviceType, *characteristicType, *format, *units, *actionSetType;
@property NSArray *homes, *accessories, *services, *characteristics, *properties, *rooms, *validValues, *actionSets, *actions;
@property Fixture *metadata, *room, *accessory, *service, *characteristic;
@property NSNumber *minimumValue, *maximumValue, *stepValue, *value, *targetValue;
@property BOOL isBlocked, isReachable, isPrimary, timeout, fail;
@property NSUInteger authorizationStatus, writes, reads, runs;
@end
@implementation Fixture
- (void)readValueWithCompletionHandler:(void (^)(NSError *))done {
    self.reads++;
    if (!self.timeout) done(self.fail ? [NSError errorWithDomain:@"fixture" code:1 userInfo:nil] : nil);
}
- (void)writeValue:(id)value completionHandler:(void (^)(NSError *))done {
    self.value = value;
    self.writes++;
    if (!self.timeout) done(nil);
}
- (void)executeActionSet:(Fixture *)scene completionHandler:(void (^)(NSError *))done {
    scene.runs++;
    if (!scene.timeout) done(nil);
}
@end
typedef Fixture HMHomeManager, HMHome, HMRoom, HMService, HMAccessory, HMAction, HMActionSet, HMCharacteristic, HMCharacteristicMetadata;
@compatibility_alias HMCharacteristicWriteAction Fixture;
static Fixture *manager;
static Fixture *get_home_manager_sync(void) { return manager; }
\#(commands)

static Fixture *named(NSString *name) {
    Fixture *obj = [Fixture new];
    obj.name = name;
    obj.isReachable = YES;
    return obj;
}
static Fixture *control(NSString *type) {
    Fixture *c = named(type);
    c.characteristicType = type;
    c.properties = @[HMCharacteristicPropertyReadable, HMCharacteristicPropertyWritable];
    c.metadata = [Fixture new];
    c.metadata.format = @"int";
    c.metadata.minimumValue = @0;
    c.metadata.maximumValue = @100;
    c.value = @45;
    return c;
}
static Fixture *lamp(NSString *name, NSString *room) {
    Fixture *light = named(name), *svc = named(@"Light");
    light.room = named(room);
    light.services = @[svc];
    svc.serviceType = HMServiceTypeLightbulb;
    svc.characteristics = @[control(HMCharacteristicTypePowerState), control(HMCharacteristicTypeBrightness)];
    return light;
}
#define CHECK(test) do { if (!(test)) { NSLog(@"Failed at line %d: %s", __LINE__, #test); return 1; } count++; } while(0)
static NSString *err(NSString *action, NSDictionary *args) { return eto_homekit_run(action,args,nil)[@"error"][@"code"]; }
int main(void) {
    @autoreleasepool {
        int count = 0;
        manager = [Fixture new];
        Fixture *a = named(@"House"), *b = named(@"Cabin");
        Fixture *one = lamp(@"Desk Lamp", @"Kitchen"), *two = lamp(@"Desk Lamp", @"Office");
        Fixture *three = lamp(@"Pendant", @"Kitchen"), *fan = lamp(@"Fan", @"Kitchen");
        Fixture *power = [one.services[0] characteristics][0], *brightness = [one.services[0] characteristics][1];
        Fixture *fanService = fan.services[0];
        fanService.serviceType = HMServiceTypeFan;
        a.accessories = @[one,two,three,fan];
        b.accessories = @[lamp(@"Other", @"Kitchen")];
        Fixture *scene = named(@"Good Night");
        a.actionSets = @[scene]; b.actionSets = @[named(@"Good Night")];
        manager.homes = @[a,b];
        NSMutableDictionary *args = [@{@"name":@"Desk Lamp", @"characteristic":@"power", @"value":@"on"} mutableCopy];
        CHECK([err(@"set",args) isEqual:NOFF_ERR_AUTHORIZATION_DENIED]);
        manager.authorizationStatus = HMHomeManagerAuthorizationStatusAuthorized;
        CHECK([err(@"set",args) isEqual:@"ambiguous"]);
        args[@"room"] = @"Kitchen";
        args[@"name"] = @"Desk";
        CHECK([err(@"set",args) isEqual:NOFF_ERR_NO_DATA]);
        args[@"name"] = @"Desk Lamp";
        CHECK(![eto_homekit_run(@"set",args,^BOOL{ return YES; })[@"ok"] boolValue]);
        CHECK(power.writes == 0);
        CHECK(!err(@"set",args) && power.writes == 1 && power.value.boolValue);
        args[@"value"] = @"toggle";
        CHECK(err(@"set",args) && power.writes == 1);
        args[@"characteristic"] = @"brightness";
        for (NSString *bad in @[@"101",@"-1",@"1%extra",@"1.5",@"1watts"]) {
            args[@"value"] = bad;
            CHECK(err(@"set",args) && !brightness.writes);
        }
        args[@"value"] = @"1";
        CHECK(!err(@"set",args) && [brightness.value isEqual:@1] && CFGetTypeID((__bridge CFTypeRef)brightness.value) != CFBooleanGetTypeID());
        brightness.timeout = YES;
        CHECK([err(@"set",args) isEqual:@"unconfirmed"]);
        brightness.timeout = NO;
        NSDictionary *read = @{@"room":@"Kitchen", @"name":@"desk lamp", @"characteristic":@"power"};
        power.fail = YES;
        NSDictionary *data = eto_homekit_run(@"get",read,nil)[@"data"];
        CHECK([data[@"incomplete"] boolValue] && power.reads == 1 && !brightness.reads);
        CHECK(data[@"services"][0][@"characteristics"][0][@"value"] == NSNull.null);
        power.fail = NO;
        CHECK([eto_homekit_run(@"get",read,nil)[@"data"][@"services"][0][@"characteristics"][0][@"value"] boolValue]);
        NSMutableDictionary *group = [@{@"room":@"Kitchen",@"characteristic":@"brightness",@"value":@"30"} mutableCopy];
        CHECK([err(@"lights",group) isEqual:@"ambiguous"]);
        group[@"home"] = @"house";
        CHECK([eto_homekit_run(@"lights",group,nil)[@"data"][@"confirmed"] integerValue] == 2);
        CHECK([brightness.value isEqual:@30] && ![[fanService characteristics][1] writes]);
        NSDictionary *single = @{@"room":@"Kitchen", @"type":@"light", @"characteristic":@"power", @"value":@"off"};
        CHECK([err(@"set",single) isEqual:@"ambiguous"] && power.writes == 1);
        CHECK([err(@"lights",single) isEqual:NOFF_ERR_INVALID_ARGS] && power.writes == 1);
        NSDictionary *office = @{@"room":@"Office", @"type":@"light", @"characteristic":@"brightness", @"value":@"15%"};
        CHECK(!err(@"set",office) && [[[two.services[0] characteristics][1] value] isEqual:@15]);
        CHECK([err(@"set",@{@"room":@"Office", @"characteristic":@"power", @"value":@"off"}) isEqual:NOFF_ERR_INVALID_ARGS]);
        three.isReachable = NO;
        CHECK([err(@"lights",group) isEqual:@"incomplete"]);
        CHECK([err(@"trigger",@{@"name":@"Good"}) isEqual:NOFF_ERR_NO_DATA]);
        CHECK([err(@"trigger",@{@"name":@"Good Night"}) isEqual:@"ambiguous"] && !scene.runs);
        scene.timeout = YES;
        NSDictionary *trigger = @{@"name":@"Good Night", @"home":@"House"};
        CHECK([err(@"trigger",trigger) isEqual:@"unconfirmed"] && scene.runs == 1);
        scene.timeout = NO;
        CHECK(!err(@"trigger",trigger) && scene.runs == 2);
        char *argv[] = {"apple-homekit","set","--room","Kitchen","--name","Desk Lamp","--characteristic","power","--value","off","--room","Office"};
        CHECK(homekit_handler(12,argv,0,1,2) == NOFF_EXIT_INVALID_ARGS && power.writes == 1);
        CHECK(homekit_handler(10,argv,0,1,2) == NOFF_EXIT_SUCCESS && !power.value.boolValue);
        printf("%d HomeKit checks passed\n",count);
    }
    return 0;
}
"""#
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("EtoHomeKit-\(UUID())")
try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmp) }
let file = tmp.appendingPathComponent("main.m"), exe = tmp.appendingPathComponent("test")
try harness.write(to: file, atomically: true, encoding: .utf8)
func run(_ path: String, _ args: [String]) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = args
    try process.run()
    process.waitUntilExit()
    if process.terminationStatus != 0 { exit(process.terminationStatus) }
}
try run("/usr/bin/xcrun", ["clang", "-fobjc-arc", "-fblocks", "-framework", "Foundation", "-Wno-nullability-completeness",
                         "-I", root.appendingPathComponent("NativeOffloads").path, file.path, "-o", exe.path])
try run(exe.path, [])

// Exercise the real chat adapter and live-tool policy separately from the
// native fixture. Denials and malformed targets must never reach HomeKit.
func swiftSource(_ file: String) throws -> String {
    try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
}
let provider = try swiftSource("Providers/AgentProvider.swift")
let live = try swiftSource("Fork/Threads/EtoLiveAction.swift")
let chat = try swiftSource("Fork/HomeKit/EtoHomeKit.swift")
let adapter = #"""
import Foundation
\#(section(provider, "struct AgentToolDefinition {", "// MARK: - Agent Messages"))
\#(section(live, "enum EtoLiveAction {", "    @MainActor"))
\#(live[live.range(of: "    static func definition(for tool:")!.lowerBound...])
\#(chat)
@MainActor final class OffloadPermissionManager {
    static let shared = OffloadPermissionManager()
    enum Decision { case denied(String), allowed }
    var result = Decision.denied("disabled")
    func checkPermission(for tool: String, sessionId: String?, fullCommand: String) async -> Decision {
        precondition(tool == "apple-homekit" && sessionId == "test")
        return result
    }
}
func eto_homekit_run(_ action: String, _ options: [String:String], _ cancelled: () -> Bool) -> [String:Any] {
    if action == "get" { return ["ok":true, "data":["incomplete":true, "name":"Private device"]] }
    if action == "lights" && options["room"] == nil {
        return ["ok":false, "error":["code":"invalid_args", "message":"Private error"]]
    }
    precondition(!cancelled() && action == "lights")
    precondition(options == ["room":"Kitchen", "characteristic":"brightness", "value":"30"])
    return ["ok":true, "data":["confirmed":2]]
}
@MainActor func verify() async throws {
    let tool = EtoHomeKit.tool
    precondition(EtoLiveAction.definition(for: tool)?.description == tool.description)
    precondition(!EtoLiveAction.permits("homekit", args: [:], tools: []))
    precondition(EtoLiveAction.permits("homekit", args: [:], tools: [tool]))
    precondition(EtoHomeKit.request(["action":"set", "room":["Office"]]) == nil)
    precondition(EtoHomeKit.request(["action":"trigger", "hme":"Cabin"]) == nil)
    var reports: [String] = []
    let denied = try await EtoHomeKit.run(["action":"trigger", "name":"Good Night"], sessionID:"test") { reports.append($0) }
    precondition(denied.0 == "disabled" && !denied.1)
    OffloadPermissionManager.shared.result = .allowed
    let read = try await EtoHomeKit.run(["action":"get", "room":"Kitchen"], sessionID:"test") { reports.append($0) }
    precondition(read.1 && read.0.contains("Private device"))
    let bad = try await EtoHomeKit.run(["action":"lights","value":"off"], sessionID:"test") { reports.append($0) }
    precondition(!bad.1 && bad.0.contains("Private error"))
    let result = try await EtoHomeKit.run(["tool_title":"Dim kitchen lights","action":"lights","room":" Kitchen ",
                                          "characteristic":"brightness","value":30], sessionID:"test") { reports.append($0) }
    precondition(reports == ["permission_denied", "partial_read", "invalid_args"])
    precondition(result.1 && result.0.contains("confirmed"))
    print("HomeKit live routing, permission denial and chat arguments passed")
}
try await verify()
"""#
let swiftFile = tmp.appendingPathComponent("adapter.swift")
try adapter.write(to: swiftFile, atomically: true, encoding: .utf8)
try run("/usr/bin/xcrun", ["swift", swiftFile.path])
