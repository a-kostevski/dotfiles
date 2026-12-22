#!/usr/bin/env swift
import Foundation
import ObjectiveC

// Load private framework
let handle = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW)
guard handle != nil,
      let cls = NSClassFromString("CBBlueLightClient") as? NSObject.Type else {
    fputs("error: cannot load CoreBrightness\n", stderr)
    exit(1)
}

let client = cls.init()

// Type aliases for objc_msgSend variants
typealias MsgSendBool = @convention(c) (AnyObject, Selector, Bool) -> Bool
typealias MsgSendFloatPtr = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<Float>) -> Bool
typealias MsgSendFloatBool = @convention(c) (AnyObject, Selector, Float, Bool) -> Bool
typealias MsgSendPtr = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer) -> Bool

// CBBlueLightStatus is 40 bytes and is read through a raw buffer at explicit
// offsets rather than a Swift struct. getBlueLightStatus: writes all 40; a
// mirrored Swift struct that came up short would be overflowed on every call,
// corrupting the heap. The offsets below were confirmed by sentinel-probing
// the real framework:
//
//   +0  active               master gate for the whole effect, normally 1.
//                            NEVER write it: setActive:(false) suppresses Night
//                            Shift everywhere, Control Center included.
//   +1  enabled              the tint itself: what Control Center and the
//                            schedule flip, and what setEnabled: writes
//   +2  sunSchedulePermitted
//   +4  mode                 0 = off, 1 = sunset to sunrise, 2 = custom
//   +8  schedule from        hour, then minute at +12 (custom mode only;
//   +16 schedule to          hour, then minute at +20  stale otherwise)
//   +24 disableFlags
//   +32 available
private let STATUS_SIZE = 64 // generous: never let the framework write past us

struct BlueLightStatus {
    var active = false
    var enabled = false
    var mode: Int32 = 0
    var fromHour: Int32 = 0
    var fromMinute: Int32 = 0
    var toHour: Int32 = 0
    var toMinute: Int32 = 0
    var available = false
}

func readStatus() -> BlueLightStatus {
    let raw = UnsafeMutableRawPointer.allocate(byteCount: STATUS_SIZE, alignment: 16)
    defer { raw.deallocate() }
    memset(raw, 0, STATUS_SIZE)

    let sel = NSSelectorFromString("getBlueLightStatus:")
    let impl = class_getMethodImplementation(type(of: client), sel)
    let fn = unsafeBitCast(impl, to: MsgSendPtr.self)
    _ = fn(client, sel, raw)

    var s = BlueLightStatus()
    s.active = raw.load(fromByteOffset: 0, as: UInt8.self) == 1
    s.enabled = raw.load(fromByteOffset: 1, as: UInt8.self) == 1
    s.mode = raw.load(fromByteOffset: 4, as: Int32.self)
    s.fromHour = raw.load(fromByteOffset: 8, as: Int32.self)
    s.fromMinute = raw.load(fromByteOffset: 12, as: Int32.self)
    s.toHour = raw.load(fromByteOffset: 16, as: Int32.self)
    s.toMinute = raw.load(fromByteOffset: 20, as: Int32.self)
    s.available = raw.load(fromByteOffset: 32, as: UInt8.self) == 1
    return s
}

// Whether the schedule wants the tint right now; nil without a schedule or
// when the daylight state cannot be read.
func scheduledNow(_ s: BlueLightStatus) -> Bool? {
    switch s.mode {
    case 1:
        guard let cls = NSClassFromString("BrightnessSystemClient") as? NSObject.Type else { return nil }
        let system = cls.init()
        let sel = NSSelectorFromString("copyPropertyForKey:")
        guard system.responds(to: sel),
              let sun = system.perform(sel, with: "BlueLightSunSchedule")?.takeRetainedValue() as? [String: Any],
              let daylight = sun["isDaylight"] as? Bool else { return nil }
        return !daylight
    case 2:
        let now = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let minute = now.hour! * 60 + now.minute!
        let from = Int(s.fromHour) * 60 + Int(s.fromMinute)
        let to = Int(s.toHour) * 60 + Int(s.toMinute)
        return from <= to ? (from..<to).contains(minute) : minute >= from || minute < to
    default:
        return nil
    }
}

func setEnabled(_ on: Bool) {
    let sel = NSSelectorFromString("setEnabled:")
    let impl = class_getMethodImplementation(type(of: client), sel)
    let fn = unsafeBitCast(impl, to: MsgSendBool.self)
    _ = fn(client, sel, on)
}

// Report the state read back, not what we asked for, so a call that did not
// take shows up as a mismatch rather than a false success.
func applyAndReport(_ on: Bool) -> String {
    setEnabled(on)
    usleep(300_000)
    return readStatus().enabled ? "on" : "off"
}

func getStrength() -> Int {
    var strength: Float = 0
    let sel = NSSelectorFromString("getStrength:")
    let impl = class_getMethodImplementation(type(of: client), sel)
    let fn = unsafeBitCast(impl, to: MsgSendFloatPtr.self)
    _ = fn(client, sel, &strength)
    return Int(strength * 100)
}

func setStrength(_ percent: Int) {
    let value = Float(max(0, min(100, percent))) / 100.0
    let sel = NSSelectorFromString("setStrength:commit:")
    let impl = class_getMethodImplementation(type(of: client), sel)
    let fn = unsafeBitCast(impl, to: MsgSendFloatBool.self)
    _ = fn(client, sel, value, true)
}

let args = CommandLine.arguments
switch args.count > 1 ? args[1] : "status" {
case "on":     print(applyAndReport(true))
case "off":    print(applyAndReport(false))
case "toggle": print(applyAndReport(!readStatus().enabled))
case "status": print(readStatus().enabled ? "on" : "off")
case "info":
    let s = readStatus()
    print("active=\(s.active ? "on" : "off")")
    print("enabled=\(s.enabled ? "on" : "off")")
    print("mode=\(s.mode)")
    switch s.mode {
    case 1: print("schedule=sunset-sunrise")
    case 2: print("schedule=\(String(format: "%02d:%02d-%02d:%02d", s.fromHour, s.fromMinute, s.toHour, s.toMinute))")
    default: print("schedule=none")
    }
    print("scheduled=\(scheduledNow(s).map { $0 ? "on" : "off" } ?? "none")")
    print("available=\(s.available ? "yes" : "no")")
case "temp":
    if args.count > 2, let v = Int(args[2]), (0...100).contains(v) {
        setStrength(v); print(v)
    } else {
        print(getStrength())
    }
default: fputs("usage: nightshift-helper [on|off|toggle|status|info|temp [0-100]]\n", stderr); exit(1)
}
