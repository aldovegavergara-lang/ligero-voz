import AppKit
import AVFoundation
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
final class Probe:AudioDevice{
    let real:AudioDevice
    weak var v:VoicePanel?
    var playing:Bool{real.playing}
    var inFlight:Int{real.inFlight}
    var onData:((Data)->Void)?{get{real.onData} set{real.onData=newValue}}
    var submittedBytes=0,finishedBytes=0
    var expected="",spoken="",began=0.0,cut=0.0,hold=0.0,continued=0,blocked=false
    init(_ device:AudioDevice,_ v:VoicePanel){real=device;self.v=v}
    func start()throws{try real.start()}
    func stop(){real.stop()}
    func loudspeakerActive(_ t:Double)->Bool{real.loudspeakerActive(t)}
    func likelyEcho(_ data:Data,_ t:Double)->Bool{real.likelyEcho(data,t)}
    func suspendPlayback()->Bool{
        guard real.suspendPlayback() else{return false}
        hold=now();log("hold");return true
    }
    func resumePlayback()->Bool{continued+=1;log("resume");return real.resumePlayback()}
    func interrupt(){if playing{cut=now();log("cut")};real.interrupt()}
    func play(_ data:Data,done:@escaping ()->Void)->Bool{
        guard let v,!expected.isEmpty else{return false}
        let q=clean(v.latest).replacingOccurrences(of:"1000 palabras",with:"mil palabras")
        guard q==expected || q=="¿"+expected ||
              (!spoken.isEmpty && q==String(expected.dropFirst(10))) else{
            if !blocked{
                log("answer matched",!spoken.isEmpty && clean(v.answer.stringValue).contains(spoken),"word lengths",q.split(separator:" ").prefix(8).map{$0.count})
                log("blocked nonfixture")
                blocked=true
                DispatchQueue.main.async{[weak v] in v?.forgetTurn()}
            }
            return true
        }
        let bytes=data.count
        let r=real.play(data,done:{[weak self] in self?.finishedBytes+=bytes;done()})
        if r{submittedBytes+=bytes}
        if r && began==0 {began=now();log("playing",spoken.isEmpty || clean(v.answer.stringValue).contains(spoken))}
        return r
    }
}
let examples=[("dos","cuanto es dos mas dos","cuatro"),("tres","cuanto es tres mas cinco","ocho"),("cinco","cuanto es cinco mas seis","once"),("cuento","cuentame una historia de aventuras en la montana",""),("long","cuentame una historia de mas de mil palabras","")]
Task { @MainActor in
    do {
    _=await wait(0.55)
    log("auth",AVCaptureDevice.authorizationStatus(for:.audio).rawValue)
    root.show(.personal)
    guard let v=root.voice,await wait(15,{v.timing.isEnabled}) else{root.shutdown();exit(11)}
    v.listen()
    guard await wait(10,{v.rec != nil}),let real=v.rec else{
        log("no-device",AVCaptureDevice.authorizationStatus(for:.audio).rawValue);root.shutdown();exit(12)
    }
    let r=Probe(real,v);v.rec=r
    v.onTestInterruption={log("decision",$0,$1,$2)}
    var helper:Dictation?
    var active=false,extraneous=0,signal=0,frames=0
    let mic=real.onData
    real.onData={pcm in
        frames+=pcm.count/2
        signal=max(signal,pcm.withUnsafeBytes{$0.bindMemory(to:Int16.self).reduce(0){max($0,abs(Int($1)))}})
        mic?(pcm)
    }
    let windows=ProcessInfo.processInfo.environment["WINDOWS"]=="1"
    func submit(_ pcm:Data){
        guard active else{extraneous+=1;log("unsolicited",pcm.count,v.gate.lastVoiceFrames);return}
        active=false
        if let helper{
            if windows {
                var exact=[Int]()
                for k in [0,2,4,6,8,12] {
                    let text=(try? helper.recognize(pcm+Data(count:1024*k))) ?? ""
                    exact.append(clean(text)==r.expected ? 1:0)
                }
                log("variants",pcm.count,exact)
                return
            }
            let text=(try? helper.recognize(pcm)) ?? ""
            log("parallelASR",pcm.count,clean(text)==r.expected)
        }
        v.onTestTurn=nil;v.submit(pcm);v.onTestTurn=submit
    }
    v.onTestTurn=submit
    let level=Float(ProcessInfo.processInfo.environment["ROOM_GAIN"] ?? "0.10") ?? 0.10
    let noiseGain=Float(ProcessInfo.processInfo.environment["ROOM_NOISE"] ?? "0.022") ?? 0.022
    let compare=ProcessInfo.processInfo.environment["COMPARE"]=="1"
    let long=ProcessInfo.processInfo.environment["LONG"]=="1"
    let rounds=windows ? [0,1,2,2,0,1,2,3,2,1,0,2,2,3,2,1] : long ? [4] : compare ? [0,0,0,1,2,0] : ProcessInfo.processInfo.environment["ROOM_SHORT"]=="1" ? [0,3]:[0,1,2,3,0]
    if compare || windows{
        let d=Dictation(Access.assets)
        try d.start()
        helper=d
    }
    var noise:AVAudioPlayer?
    var success=0
    log("mic",level,noiseGain)
    _=await wait(1.5)
    log("baseline",frames,signal)
    for (j,index) in rounds.enumerated(){
        if j==(long ? 0:compare ? 3:1) && noiseGain>0{
            noise=try play("../acoustic/noise.wav",min(noiseGain,0.055),true)
            signal=0;_=await wait(2.5);log("noise",signal,noise!.isPlaying,extraneous)
        }
        if v.paused || v.finished{break}
        guard await wait(10,{!v.busy && !v.gate.active && !r.playing}) else{break}
        _=await wait(0.8)
        let (name,expected,spoken)=examples[index]
        r.blocked=false;r.expected=expected;r.spoken=spoken;r.began=0;r.hold=0;r.cut=0;r.continued=0
        let before=v.count
        signal=0;active=true
        let file=long ? "long" : compare ? ["regular","slow","careful","tres","cinco","regular"][j] : name=="dos" && ProcessInfo.processInfo.environment["SLOW"]=="1" ? "slow":name
        let src=try play("web/"+file+".wav",min(0.19,level))
        log("fixture",name)
        _=await wait(src.duration+0.4,{!src.isPlaying})
        let end=now()
        log("fixtureEnd",name,signal)
        if windows{_=await wait(2.6,{!active});active=false;continue}
        _=await wait(2.6,{v.count>before || v.paused})
        active=false
        if v.count>before {_=await wait(17,{r.playing || !v.busy || v.paused})}
        let ok=r.began>0 && !r.blocked && (spoken.isEmpty || clean(v.answer.stringValue).contains(spoken))
        log("turn",name,ok,"gap",ok ? r.began-end:-1,"count",v.count)
        if ok {success+=1}
        if index==4 && ok{
            for _ in 0..<18{
                let done=await wait(30,{(!v.busy && !r.playing) || v.paused || v.finished})
                log("progress",Double(r.finishedBytes)/48000, r.continued,extraneous)
                if done{break}
            }
            let text=v.answer.stringValue
            let words=text.split(whereSeparator:{$0.isWhitespace}).count
            let full=words>1000 && r.finishedBytes==r.submittedBytes && r.finishedBytes>0 && !v.busy && !v.paused && !r.playing && r.cut==0 && extraneous==0
            log("full",full,words,Double(r.finishedBytes)/48000,now()-r.began,r.continued,extraneous)
            if !full{success-=1}
        }
        if index==3 && ok{
            _=await wait(0.75)
            let at=now()
            log("interrupting",r.playing,v.busy)
            let stop=try play(ProcessInfo.processInfo.environment["SHORT_STOP"]=="1" ? "web/cmd.wav":"web/stop.wav",min(0.19,level*1.45))
            _=await wait(stop.duration+0.4,{!stop.isPlaying})
            _=await wait(2.5,{!v.busy && !r.playing})
            log("stop",r.hold>=at && r.cut>=at && !v.busy && !r.playing && r.continued==0 && extraneous==0,r.hold>=at ? r.hold-at:-1,r.cut>=at ? r.cut-at:-1,r.continued,extraneous)
            if v.busy || r.playing{v.forgetTurn();_=await wait(3,{!v.busy})}
        }
    }
    noise?.stop();helper?.stop()
    _=await wait(1)
    log("bridged",v.gate.bridgedFrames)
    v.onTestTurn=nil;v.pause()
    log("reused",v.reused)
    log("paused",success,rounds.count,extraneous,Double(frames)/16000)
    _=await wait(1.2)
    root.show(.home);log("home")
    _=await wait(2.5)
    root.shutdown();log("end");exit(0)
    }catch{root.shutdown();log("fixture failure");exit(21)}
}
app.run()
