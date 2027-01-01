import AVFoundation
import Foundation
let pcm = FileHandle.standardInput.readDataToEndOfFile()
let frames = pcm.count / 2
precondition(frames > 48000 && frames < 24000*60)
let format = AVAudioFormat(standardFormatWithSampleRate:24000, channels:1)!
let input = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(frames))!
input.frameLength = input.frameCapacity
pcm.withUnsafeBytes { raw in
    for (i, value) in raw.bindMemory(to:Int16.self).enumerated() {
        input.floatChannelData![0][i] = Float(value) / 32768
    }
}
let engine = AVAudioEngine()
let player = AVAudioPlayerNode()
engine.attach(player)
engine.connect(player, to:engine.mainMixerNode, format:format)
try engine.enableManualRenderingMode(.offline, format:format, maximumFrameCount:240)
precondition(engine.manualRenderingMode == .offline)
try engine.start()
player.scheduleBuffer(input)
player.play()
let output = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:240)!
func render() throws -> Float {
    let status = try engine.renderOffline(240, to:output)
    precondition(status == .success && output.frameLength == 240)
    var peak: Float = 0
    for i in 0..<240 { peak = max(peak, abs(output.floatChannelData![0][i])) }
    return peak
}
var last:Float = 0
var played = 0
while (last < 0.025 || played < 12000) && played < frames/2 {
    last = try render()
    played += 240
}
precondition(last >= 0.025 && played + 4800 < frames)
let start = DispatchTime.now().uptimeNanoseconds
player.stop()
let stopped = DispatchTime.now().uptimeNanoseconds
var peak = try render()
let first = DispatchTime.now().uptimeNanoseconds
for _ in 1..<20 {peak = max(peak, try render())}
engine.stop()
let report: [String:Any] = ["frames":frames,"rendered":played,"peak_before":last,"peak_after":peak,"blocks_after":20,"stop_ms":Double(stopped-start)/1e6,"first_block_ms":Double(first-start)/1e6]
print(String(data:try JSONSerialization.data(withJSONObject:report),encoding:.utf8)!)
if peak != 0 {exit(1)}
