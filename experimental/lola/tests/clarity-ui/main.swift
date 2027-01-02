import Foundation
import AVFoundation
func audio(_ path:String)throws->Data{
    let f=try AVAudioFile(forReading:URL(fileURLWithPath:path))
    let a=AVAudioPCMBuffer(pcmFormat:f.processingFormat,frameCapacity:AVAudioFrameCount(f.length))!
    try f.read(into:a)
    let target=AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:16000,channels:1,interleaved:false)!
    let converter=AVAudioConverter(from:f.processingFormat,to:target)!
    let out=AVAudioPCMBuffer(pcmFormat:target,frameCapacity:AVAudioFrameCount(f.length))!
    var done=false
    _=converter.convert(to:out,error:nil){_,status in if done{status.pointee = .endOfStream;return nil};done=true;status.pointee = .haveData;return a}
    return Data(bytes:out.int16ChannelData![0],count:Int(out.frameLength)*2)
}
import AppKit
signal(SIGPIPE,SIG_IGN)
func report(_ parts:Any...){print(parts.map{String(describing:$0)}.joined(separator:" "));fflush(stdout)}
final class Stub:AudioDevice {
    var onData:((Data)->Void)?
    var playing=false,inFlight=0,bytes=0,cuts=0
    func start()throws{}
    func stop(){playing=false;onData=nil}
    func loudspeakerActive(_ now:Double)->Bool{playing}
    func likelyEcho(_ data:Data,_ now:Double)->Bool{false}
    func suspendPlayback()->Bool{false}
    func resumePlayback()->Bool{false}
    func interrupt(){if playing{cuts+=1};playing=false}
    func play(_ data:Data,done:@escaping ()->Void)->Bool{
        bytes+=data.count;playing=true
        DispatchQueue.main.asyncAfter(deadline:.now()+0.02){self.playing=false;done()}
        return true
    }
}
let service=try EngineService(Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Engine"))
guard restrictUI()==0 else{exit(77)}
let app=NSApplication.shared
let root=MainActor.assumeIsolated {Lola(service)}
app.setActivationPolicy(.regular);app.delegate=root
@MainActor func check(_ ok:Bool,_ name:String){
    if !ok{report("FAIL",name);root.shutdown();exit(2)}
    report("PASS",name)
}
@MainActor func waitFor(_ condition:()->Bool) async ->Bool {
    for _ in 0..<1100{
        if condition(){return true}
        try? await Task.sleep(nanoseconds:20_000_000)
    }
    return false
}

Task { @MainActor in
    try? await Task.sleep(nanoseconds:500_000_000)
    root.show(.personal)
    guard let v=root.voice,await waitFor({v.timing.isEnabled}) else{root.shutdown();exit(1)}
    let device=Stub()
    v.rec=device
    v.paused=false
    v.silentUntil=0
    let unclear=Array(repeating:Int16(720),count:512*25).withUnsafeBytes{Data($0)}
    for index in [0,1] {
        v.mode.selectItem(at:index)
        v.submit(unclear)
        check(v.count==0 && !v.busy && !v.paused && v.latest.isEmpty,"no request submitted")
        check(v.status.stringValue.contains("Mucho ruido") && device.bytes==0,"retry prompt")
    }
    guard let pcm=try? audio("web/dos.wav") else{root.shutdown();exit(3)}
    v.process(pcm + Data(count:24000))
    check(v.count==1,"accepted next clear turn")
    let done=await waitFor{!v.busy}
    check(done && !v.finished && (v.answer.stringValue.lowercased().contains("cuatro") || v.answer.stringValue.contains("4")),"correct reply")
    root.shutdown()
    exit(0)
}
app.run()
