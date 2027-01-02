#if LOLA_CLARITY_TRIAL || TESTING
import Foundation

// Personal's endpoint retains six trailing unvoiced frames. Compare their
// median energy with sustained speech instead of reacting to a single tap.
// This is a capture-quality heuristic, not an ASR confidence estimate.
enum Clarity {
    static func lowContrast(_ pcm: Data) -> Bool {
        let frameBytes = 1024
        guard pcm.count % frameBytes == 0, (16...875).contains(pcm.count / frameBytes) else { return false }
        return pcm.withUnsafeBytes { bytes in
            func energy(_ frame: Int) -> Int64 {
                var sum: Int64 = 0
                let start = frame * frameBytes
                for i in stride(from: start, to: start + frameBytes, by: 2) {
                    let x = Int64(bytes.loadUnaligned(fromByteOffset: i, as: Int16.self))
                    sum += x * x
                }
                return sum
            }
            let tail = bytes.count / frameBytes - 6
            let floor = (tail..<(tail + 6)).map(energy).sorted()[2]
            guard floor >= 512 * 120 * 120 else { return false }
            var clearFrames = 0
            for frame in 0..<tail where energy(frame) >= 10 * floor {
                clearFrames += 1
                if clearFrames == 4 { return false }
            }
            return true
        }
    }
}
#endif
