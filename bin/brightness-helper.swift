#!/usr/bin/env swift
import Foundation
import CoreGraphics

// Display brightness via the private DisplayServices framework.
//
// This is the only API that works on Apple Silicon built-in panels: the public
// IODisplay path (what the Homebrew `brightness` tool uses) fails with
// -536870201, and CoreDisplay_Display_GetUserBrightness reports a stale 1.0.
// Values are exchanged as 0-100 percent to match nightshift-helper's `temp`.

let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
guard handle != nil,
      let getSym = dlsym(handle, "DisplayServicesGetBrightness"),
      let setSym = dlsym(handle, "DisplayServicesSetBrightness") else {
    fputs("error: cannot load DisplayServices\n", stderr)
    exit(1)
}

typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
typealias SetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32

let getFn = unsafeBitCast(getSym, to: GetBrightness.self)
let setFn = unsafeBitCast(setSym, to: SetBrightness.self)

// Main display only. External displays go through DDC, which DisplayServices
// does not drive reliably; restoring a value we never read would be worse.
let display = CGMainDisplayID()

func getPercent() -> Int {
    var value: Float = 0
    guard getFn(display, &value) == 0 else {
        fputs("error: cannot read brightness\n", stderr)
        exit(1)
    }
    return Int((value * 100).rounded())
}

func setPercent(_ percent: Int) {
    let value = Float(max(0, min(100, percent))) / 100.0
    guard setFn(display, value) == 0 else {
        fputs("error: cannot set brightness\n", stderr)
        exit(1)
    }
}

let args = CommandLine.arguments
switch args.count > 1 ? args[1] : "get" {
case "get":
    print(getPercent())
case "set":
    guard args.count > 2, let v = Int(args[2]), (0...100).contains(v) else {
        fputs("usage: brightness-helper set [0-100]\n", stderr)
        exit(1)
    }
    setPercent(v)
    print(v)
default:
    fputs("usage: brightness-helper [get|set [0-100]]\n", stderr)
    exit(1)
}
