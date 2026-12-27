import CoreGraphics
import Foundation
// Prints "<unix ms> <x> <y>" each time the pointer moves, for the seconds given.
let end = Date().addingTimeInterval(Double(CommandLine.arguments[1])!)
setvbuf(stdout, nil, _IOLBF, 0)
var last = CGPoint(x: -1, y: -1)
while Date() < end {
    if let p = CGEvent(source: nil)?.location, p != last { last = p; print(String(format: "%.1f %.1f %.1f", Date().timeIntervalSince1970 * 1000, p.x, p.y)) }
    usleep(500)
}
