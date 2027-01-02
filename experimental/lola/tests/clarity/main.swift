import Foundation

func block(_ amplitude: Int16, frames: Int) -> Data {
    Array(repeating: amplitude, count: 512 * frames).withUnsafeBytes { Data($0) }
}

let noisy = block(720, frames: 20)
let quiet = block(13, frames: 20)
let clean = block(3000, frames: 4) + noisy
let clipped = block(-32768, frames: 4) + noisy
let weak = block(1200, frames: 7) + noisy
let spike = block(30000, frames: 1) + noisy
let tapInTail = block(720, frames: 19) + block(32000, frames: 1)
let quietWithTaps = quiet + block(31000, frames: 2)
let checks: [(Data, Bool)] = [
    (Data(), false), (noisy.dropLast(), false), (block(720, frames: 15), false),
    (block(720, frames: 876), false), (quiet, false), (noisy, true), (clean, false),
    (clipped, false), (weak, true), (spike, true), (tapInTail, true), (quietWithTaps, false),
    (block(3100, frames: 3) + noisy, true), (block(450, frames: 875), true)
]
for (input, expected) in checks {
    precondition(Clarity.lowContrast(input) == expected)
}
let sample = block(1100, frames: 60) + noisy
let start = ProcessInfo.processInfo.systemUptime
var flagged = 0
for _ in 0..<5000 { if Clarity.lowContrast(sample) { flagged += 1 } }
precondition(flagged == 5000)
let seconds = ProcessInfo.processInfo.systemUptime - start
print(checks.count, "checks passed. Mean microseconds per 2.56 s window", seconds * 200)
