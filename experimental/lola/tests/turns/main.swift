import AppKit
import AVFoundation
signal(SIGPIPE,SIG_IGN)
func log(_ items:Any...){print(items.map{String(describing:$0)}.joined(separator:" "));fflush(stdout)}
let service=try EngineService(Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Engine"))
guard restrictUI()==0 else{exit(77)}
let app=NSApplication.shared
let root=MainActor.assumeIsolated{Lola(service)}
app.setActivationPolicy(.regular);app.delegate=root
final class Speaker:AudioDevice{
    var onData:((Data)->Void)?
    var playing=false,inFlight=0,holds=0,resumes=0,cuts=0,paused=false,bytes=0
    var callbacks=[()->Void]()
    func start()throws{}
    func stop(){interrupt()}
    func loudspeakerActive(_ now:Double)->Bool{playing}
    func likelyEcho(_ data:Data,_ now:Double)->Bool{false}
    func suspendPlayback()->Bool{guard playing,!paused else{return false};paused=true;holds+=1;return true}
    func resumePlayback()->Bool{guard paused else{return false};resumes+=1;paused=false;return true}
    func interrupt(){if playing{cuts+=1};paused=false;playing=false;callbacks=[];inFlight=0}
    func play(_ data:Data,done:@escaping ()->Void)->Bool{
        bytes+=data.count;playing=true;inFlight+=1;callbacks.append(done);return true
    }
    func drain(){if !paused,!callbacks.isEmpty{inFlight-=1;playing=inFlight>0;callbacks.removeFirst()()}}
}
let clips=(0..<31).map{try! Data(contentsOf:URL(fileURLWithPath:"web/p\($0).pcm"))}
let lead=Data(count:16384),tail=Data(count:48000)
func sleepMS(_ n:Int) async {try? await Task.sleep(nanoseconds:UInt64(n)*1_000_000)}
@MainActor func wait(_ steps:Int=160,_ f:()->Bool) async ->Bool {
    for _ in 0..<steps{if f(){return true};await sleepMS(10)}
    return false
}
@MainActor func panel(_ adaptive:Bool,_ active:Bool=false)->(VoicePanel,Speaker){
    let v=VoicePanel(root.window,.personal,false,nil)
    v.mode.addItems(withTitles:["Voice","Text"])
    v.timing.addItems(withTitles:["Normal","Short","Long","Auto"])
    v.timing.selectItem(at:adaptive ? 3:0)
    v.change(v.timing)
    let r=Speaker()
    v.rec=r;v.paused=false;v.busy=active;r.playing=active;r.inFlight=active ? 1:0
    return (v,r)
}
// Manual rendering exercises the player cursor without opening a microphone or speaker.
func render(_ apple:Bool)throws->Bool{
    let a=Recording(),c=ClassicRecording()
    let dev:AudioDevice=apple ? a:c
    let engine=apple ? a.engine:c.engine
    let player=apple ? a.player:c.player
    let fmt=apple ? a.playback:c.playback
    try engine.enableManualRenderingMode(.offline,format:fmt,maximumFrameCount:512)
    engine.attach(player);engine.connect(player,to:engine.mainMixerNode,format:fmt)
    engine.prepare();try engine.start()
    defer{dev.stop()}
    let buf=AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:512)!
    func block()throws->Float{
        guard try engine.renderOffline(512,to:buf) == .success else{return -1}
        return buf.floatChannelData![0][255]
    }
    let values=(0..<8192).map{Int16(($0/512+1)*1000)}
    guard dev.play(values.withUnsafeBytes{Data($0)},done:{}) else{return false}
    _=try block();let before=try block()
    guard dev.suspendPlayback() else{return false}
    let silence=try block()
    _=try block()
    guard dev.resumePlayback() else{return false}
    let after=try block()
    log("cursor",apple,before,silence,after)
    return before>0 && abs(silence)<0.00001 && abs(after/before-1.5)<0.01
}
Task { @MainActor in
    await sleepMS(330)
    var failures=0
    func check(_ ok:Bool,_ msg:String){log(ok ? "PASS":"FAIL",msg);if !ok{failures+=1}}
    var onsetOK=true
    for mask in 0..<256 {
        var tracking=Endpoint.Onset()
        for bit in 0..<8 {
            let voiced=(mask >> bit) & 1 == 1
            let n=(max(0,bit-3)...bit).filter{mask >> $0 & 1 == 1}.count
            if tracking.push(voiced) != (voiced && n>=3) {onsetOK=false}
        }
    }
    check(onsetOK,"all 256 playback onset patterns")
    for profile in [true,false]{
        do{check(try render(profile),"manual rendering "+String(profile))}
        catch{log("render error",error);failures+=1}
    }
    for n in [0,1,3,4,5,6,7,8]{
        var triggered=0,unsafe=0
        for pad in [16,48,100] {
            for off in stride(from:0,to:1024,by:128){
                var gate=Endpoint()
                for case let .ended(pcm) in gate.feed(Data(count:pad*1024+off)+clips[n]+tail,playing:true){
                    triggered+=1
                    if TurnVerdict.briefSound(pcm,frames:gate.lastVoiceFrames){unsafe+=1}
                }
            }
        }
        log("offset",n,triggered,unsafe)
        check(triggered==24 && unsafe==0,"never auto-resume a stop "+String(n))
    }
    for n in [26,27,0,1,3,4,5,6,7,8,2,29,30] {
        let (v,r)=panel(true,true)
        let cut=lead+clips[n]+tail
        let t=ProcessInfo.processInfo.systemUptime
        v.process(cut)
        _=await wait{r.resumes+r.cuts>0}
        let elapsed=Int((ProcessInfo.processInfo.systemUptime-t)*1000)
        log("interruption",n,r.holds,r.resumes,r.cuts,v.queued != nil,elapsed)
        let ok=n==26 || n==27 ? r.resumes==1 && r.cuts==0 : r.cuts==1 && r.resumes==0
        check(r.holds==1 && ok && (n==2 || n==29 || n==30 || v.queued==nil),"interruption "+String(n))
        if n==26 {
            v.process(lead+clips[0]+tail)
            _=await wait{r.cuts>0}
            check(r.cuts==1 && r.resumes==1 && v.queued==nil,"stop after recovery")
        }
        v.close()
    }
    for action in 0..<3 {
        let (v,r)=panel(true,true)
        v.process(lead+clips[26]+tail)
        if action==0 {v.pause()} else if action==1{v.close()} else {v.reject.isEnabled=true;v.forgetTurn()}
        await sleepMS(450)
        check(r.holds==1 && r.resumes==0 && v.queued==nil,"stale hold "+String(action))
        v.close()
    }
    for n in [9,11,13,15,17,24,19,20,21,22,23,30] {
        var counts=[Int](),ends=[Int]()
        let split=[9,11,13,15,17,24].contains(n)
        for adaptive in [false,true]{
            let (v,_)=panel(adaptive)
            let first=lead+clips[n]
            let input=first+(split ? Data(count:23040)+clips[n+1]:Data())+tail
            var turnEnds=[Int](),position=0
            v.onTestTurn={_ in turnEnds.append(position)}
            var paced=0
            while position<input.count {
                let prev=position
                position=min(input.count,position+1024)
                v.process(input.subdata(in:prev..<position))
                if adaptive && v.gate.pauseID != nil && paced<34 {await sleepMS(32);paced+=1}
            }
            counts.append(turnEnds.count)
            ends.append(turnEnds.last ?? 0)
            v.close()
        }
        log("pause",n,counts[0],counts[1],(ends[1]-ends[0])/32)
        check(counts==[split ? 2:1,1] && (split || ends[0]==ends[1]),"endpoint "+String(n))
    }
    for n in [9,13,20,21]{
        let (v,_)=panel(true)
        var end=[Int](),pos=0
        v.onTestTurn={_ in end.append(pos)}
        let split=n<19
        let data=lead+clips[n]+(split ? Data(count:23040)+clips[n+1] : Data())+tail
        let t=ProcessInfo.processInfo.systemUptime
        while pos<data.count {
            let first=pos
            pos=min(data.count,pos+2048)
            let interval=t+Double(pos)/32000-ProcessInfo.processInfo.systemUptime
            if interval>0{await sleepMS(Int(interval*1000))}
            v.process(data.subdata(in:first..<pos))
            if !end.isEmpty && pos>data.count-tail.count+30000 {break}
        }
        log("paced",n,end,(end.last ?? 0)/32-(data.count-tail.count)/32)
        check(end.count==1 && end[0]>data.count-tail.count,"paced "+String(n))
        v.close()
    }
    root.show(.personal)
    if let v=root.voice {
        let ready=await wait(1800){v.timing.isEnabled}
        let r=Speaker()
        v.rec=r;v.paused=false;v.silentUntil=0
        v.process(lead+clips[20]+tail)
        let playing=await wait(1800){r.playing}
        check(ready && playing && v.answer.stringValue.lowercased().contains("cuatro"),"real voice engine")
        if playing{
            v.process(lead+clips[26]+tail)
            log("first real burst",r.holds,r.resumes,r.cuts,v.gate.lastVoiceFrames,v.count)
            // Sweep offsets rather than assume any sound must trigger VAD.
            var offset=(lead.count*2+clips[20].count+clips[26].count+tail.count*2)%1024
            for phase in stride(from:0,to:1024,by:128) where r.holds==0 {
                let pad=16384+(1024+phase-offset)%1024
                let more=Data(count:pad)+clips[27]+tail
                v.process(more)
                offset=(offset+more.count)%1024
                log("phase",phase,r.holds,v.gate.lastVoiceFrames)
            }
            _=await wait{r.resumes>0 || r.cuts>0}
            let done=await wait(1200){r.drain();return !v.busy}
            log("real drained",done,r.holds,r.resumes,r.cuts,v.count,v.finished,r.bytes,v.gate.lastVoiceFrames)
            check(done && r.resumes==1 && r.cuts==0 && v.count==1 && !v.finished,"real engine recovered and drained")
            v.process(lead+clips[20]+tail)
            _=await wait(1200){r.playing}
            v.process(lead+clips[0]+tail)
            let stopped=await wait(500){!v.busy}
            check(stopped && r.cuts==1 && v.count==2 && !v.finished,"real engine stop without extra request")
            if stopped {
                v.mode.selectItem(at:1)
                let split=lead+clips[9]+Data(count:23040)+clips[10]+tail
                var i=0
                let before=v.count
                while i<split.count{
                    let j=min(split.count,i+1024)
                    v.process(split.subdata(in:i..<j))
                    if v.gate.pauseID != nil{await sleepMS(32)}
                    i=j
                }
                let answered=await wait(1800){!v.busy}
                log("real split",v.count-before,v.latest,v.answer.stringValue.prefix(80))
                check(answered && v.count==before+1 && v.answer.stringValue.lowercased().contains("cuatro"),"one combined spoken question with written answer")
                // Keep final text and turn count under test even when a partial
                // recognition completes before the last quiet frame.
                for scenario in 0..<3 {
                    let data=lead+clips[20]+tail
                    let previous=v.count,hits=v.reused
                    var j=0,checked=false
                    while j<data.count {
                        let k=min(data.count,j+1024)
                        v.process(data.subdata(in:j..<k));j=k
                        if !checked && v.gate.pauseID != nil {
                            checked=true
                            await sleepMS(550)
                            if scenario==1{v.setPressure(true)}
                            if scenario==2{v.timing.selectItem(at:0);v.change(v.timing)}
                        }
                    }
                    let done=await wait(1800){!v.busy}
                    log("cache",scenario,checked,v.count-previous,v.reused-hits)
                    check(checked && done && v.count==previous+1 && v.reused-hits==(scenario==0 ? 1:0)
                          && v.answer.stringValue.lowercased().contains("cuatro"),"preview identity and invalidation "+String(scenario))
                    v.setPressure(false)
                }
            }
        }
    }else{failures+=1}
    root.show(.home);root.shutdown();log("FAILURES",failures);exit(failures==0 ? 0:1)
}
app.run()
