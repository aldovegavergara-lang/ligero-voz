import AppKit
import AVFoundation
@_silgen_name("lite_filter") func liteFilter(_ x:UnsafePointer<Int16>,_ n:Int32,_ y:UnsafeMutablePointer<Int16>,_ k:Float)->Int32
func filtered(_ pcm:Data,_ k:Float)->Data{
 guard pcm.count>=16384,pcm.count<=928000,pcm.count%2==0 else{return pcm}
 var out=Data(count:pcm.count)
 let ok=pcm.withUnsafeBytes{x in out.withUnsafeMutableBytes{y in liteFilter(x.bindMemory(to:Int16.self).baseAddress!,Int32(pcm.count/2),y.bindMemory(to:Int16.self).baseAddress!,k)}}
 return ok==1 ? out:pcm
}
signal(SIGPIPE,SIG_IGN)
func now()->Double{ProcessInfo.processInfo.systemUptime}
func log(_ values:Any...){print(now(),values.map{String(describing:$0)}.joined(separator:" "));fflush(stdout)}
let service=try EngineService(Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Engine"))
guard restrictUI()==0 else{exit(77)}
let app=NSApplication.shared
let root=MainActor.assumeIsolated{Lola(service)}
app.setActivationPolicy(.regular);app.delegate=root
@MainActor func wait(_ duration:Double,_ f:()->Bool={false}) async ->Bool {
    let deadline=now()+duration
    while now()<deadline{if f(){return true};try? await Task.sleep(nanoseconds:10_000_000)}
    return f()
}
func play(_ path:String,_ gain:Float,_ looping:Bool=false)throws->AVAudioPlayer{
    let player=try AVAudioPlayer(contentsOf:URL(fileURLWithPath:path))
    player.volume=gain;player.numberOfLoops=looping ? -1:0
    player.prepareToPlay()
    guard player.play() else{throw NSError(domain:"fixture",code:1)}
    return player
}
func clean(_ str:String)->String{
    Finding.normalized(str.replacingOccurrences(of:"+",with:" mas ")).replacingOccurrences(of:"ñ",with:"n").replacingOccurrences(of:"2",with:"dos").replacingOccurrences(of:"3",with:"tres").replacingOccurrences(of:"5",with:"cinco").replacingOccurrences(of:"6",with:"seis")
}
let examples=[("dos","cuanto es dos mas dos","cuatro"),("tres","cuanto es tres mas cinco","ocho"),("cinco","cuanto es cinco mas seis","once"),("cuento","cuentame una historia de aventuras en la montana",""),("long","cuentame una historia de mas de mil palabras","")]
Task { @MainActor in
    do {
    _=await wait(0.55)
    guard ProcessInfo.processInfo.environment["LOLA_ROOM_TEST"]=="1" else{root.shutdown();exit(2)}
    log("auth",AVCaptureDevice.authorizationStatus(for:.audio).rawValue)
    root.show(.personal)
    guard let v=root.voice,await wait(15,{v.timing.isEnabled}) else{root.shutdown();exit(11)}
    v.listen()
    guard await wait(10,{v.rec != nil}) else{
        log("no-device",AVCaptureDevice.authorizationStatus(for:.audio).rawValue);root.shutdown();exit(12)
    }
    let helper=Dictation(Access.assets)
    try helper.start()
    var expected="",extra=0,matched=0
    v.onTestTurn={pcm in
        guard !expected.isEmpty else{extra+=1;return}
        let want=expected
        expected=""
        matched+=1
        log("lowContrast",Clarity.lowContrast(pcm))
        var exact=[Int]()
        let cropped=Data(pcm.dropFirst(min(6144,pcm.count/4)))
        func emphasis(_ input:Data,_ factor:Float)->Data {
            var output=input
            var previous:Float=0
            output.withUnsafeMutableBytes { bytes in
                let data=bytes.bindMemory(to:Int16.self)
                for i in data.indices {
                    let value=Float(data[i])
                    data[i]=Int16(clamping:Int(value-factor*previous))
                    previous=value
                }
            }
            return output
        }
        let reduced=Data(filtered(pcm,0.85).dropFirst(min(6144,pcm.count/4)))
        let variants=[pcm,cropped,reduced,emphasis(pcm,0.83),emphasis(cropped,0.83),emphasis(reduced,0.83),emphasis(cropped,0.55),emphasis(cropped,0.96),Data(cropped.dropLast(3072))]
        var semantic=[Int](),prefix=[Int](),suffix=[Int]()
        for version in variants {
            let text=clean((try? helper.recognize(version)) ?? "")
            exact.append(text==want ? 1:0)
            semantic.append(text.contains(want.split(separator:" ").dropFirst(2).joined(separator:" ")) ? 1:0)
            prefix.append(text.hasPrefix("cuanto es ") ? 1:0)
            suffix.append(text.hasSuffix(String(want.split(separator:" ").last!)) ? 1:0)
        }
        log("variants",pcm.count,exact.map(String.init).joined())
        log("containsTail",pcm.count,semantic.map(String.init).joined())
        log("prefix",pcm.count,prefix.map(String.init).joined())
        log("suffix",pcm.count,suffix.map(String.init).joined())
    }
    let level:Float=ProcessInfo.processInfo.environment["NEAR"]=="1" ? 0.19:0.16
    let noiseGain:Float=ProcessInfo.processInfo.environment["LOW"]=="1" ? 0.012:
        ProcessInfo.processInfo.environment["MODERATE"]=="1" ? 0.035:0.055
    let rounds=[0,1,2,0,3,0,2,1,0,1,2,0,3,0,1,2]
    var noise:AVAudioPlayer?
    _=await wait(1.5)
    for (j,index) in rounds.enumerated(){
        if j==1 {
            noise=try play("web/noise.wav",noiseGain,true)
            _=await wait(2.5)
        }
        guard !v.paused,!v.finished,await wait(10,{!v.busy && !v.gate.active}) else{break}
        _=await wait(0.8)
        let (name,target,_)=examples[index]
        let file=name=="dos" && ProcessInfo.processInfo.environment["SLOW"]=="1" ? "slow":name
        let src=try play("web/"+file+".wav",level)
        expected=target
        log("fixture",name)
        _=await wait(src.duration+0.4,{!src.isPlaying})
        _=await wait(2.6,{expected.isEmpty})
        if !expected.isEmpty {log("miss",name);expected=""}
    }
    noise?.stop()
    helper.stop()
    v.onTestTurn=nil
    v.pause()
    log("detected",matched,rounds.count,"extra",extra)
    root.shutdown()
    exit(matched==rounds.count && extra==0 ? 0:1)
    }catch{root.shutdown();log("fixture failure");exit(21)}
}
app.run()
