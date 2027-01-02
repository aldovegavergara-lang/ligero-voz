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
@MainActor func snapshot(_ label:String){
    let view=root.window.contentView!
    if let img=view.bitmapImageRepForCachingDisplay(in:view.bounds){
        view.cacheDisplay(in:view.bounds,to:img)
        try? img.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:"out/"+label+".png"))
    }
}
@MainActor func waitFor(_ condition:()->Bool) async ->Bool {
    for _ in 0..<1100{
        if condition(){return true}
        try? await Task.sleep(nanoseconds:20_000_000)
    }
    return false
}
@MainActor func stats(_ name:String){
    var info=proc_taskinfo()
    let n=Int32(MemoryLayout.size(ofValue:info))
    let ok=proc_pidinfo(getpid(),PROC_PIDTASKINFO,0,&info,n)==n
    report("RSS",name,ok ? info.pti_resident_size:0)
    var r=rusage();getrusage(RUSAGE_SELF,&r)
    report("SAMPLE",name,ProcessInfo.processInfo.systemUptime,Double(r.ru_utime.tv_sec+r.ru_stime.tv_sec)+Double(r.ru_utime.tv_usec+r.ru_stime.tv_usec)/1e6,r.ru_maxrss)
}
Task { @MainActor in
    try? await Task.sleep(nanoseconds:400_000_000)
    snapshot("home")
    check(root.space == .home && root.voice==nil && root.meeting==nil && !Access.allowService,"home idle")
    stats("idle")
    try? await Task.sleep(nanoseconds:2_000_000_000)
    stats("idle-end")
    let audio=try! (0..<10).map{Data(count:16000)+(try audio("web/\($0).wav"))+Data(count:23040)}
    let startButton=root.window.contentView!.subviews.compactMap{$0 as? ModeButton}.first{$0.tag==4}
    startButton?.performClick(nil)
    for space:Workspace in [.dictation,.personal,.codex,.meeting,.personal,.dictation,.home]{
        if root.space != space{
            let nav=root.window.contentView!.subviews.compactMap{$0 as? NSSegmentedControl}.first!
            nav.selectedSegment=space.rawValue;root.switchMode(nav)
        }
        check(root.space==space && !Access.advice,"select "+space.label)
        if space != .codex{
            check((try? Channel())==nil && listSessions().isEmpty,"session gate")
        }
        if space == .meeting{
            check(root.meeting?.session==nil && root.meeting?.cloud.state == .off && root.meeting?.local.state == .off,"meeting paused")
            snapshot("meet");continue
        }
        guard let v=root.voice else{continue}
        let ready=await waitFor{v.timing.isEnabled || v.finished}
        report("status",v.status.stringValue)
        check(ready && !v.finished,"motor ready")
        let stub=Stub();v.rec=stub;v.paused=false;v.silentUntil=0
        if space == .codex{
            check(v.sessions.numberOfItems>1,"session browser")
            check(v.monitor==nil && v.pump==nil,"no idle polling")
            v.armed=VoicePanel.Pending(action:.link(1,"synthetic"),session:"",owner:nil,deadline:v.clock+12)
            check(v.pump?.isValid==true,"unlinked confirmation timer")
            v.armed=nil
            check(v.pump==nil,"no dormant confirmation timer")
            v.hands=true
            check(v.pump?.isValid==true,"live timer")
            v.hands=false
            check(v.pump==nil,"live timer stopped")
            v.mode.selectItem(at:1)
        }
        if space == .personal{v.mode.selectItem(at:1)}
        let clip=space == .personal ? 8:space == .codex ? 9:1
        v.process(audio[clip])
        check(v.count==1,"speech gate")
        let arrived=await waitFor{!v.busy || v.finished}
        report("result",v.status.stringValue,v.latest,v.answer.stringValue)
        check(arrived && !v.finished && !v.latest.isEmpty && !v.answer.stringValue.isEmpty,"written result")
        if space == .dictation{
            check(v.answer.stringValue.lowercased().contains("informe") && v.copyButton.isEnabled && stub.bytes==0,"local dictation")
            snapshot("dictation")
        }else{
            check(space == .personal ? (v.answer.stringValue.contains("4") || v.answer.stringValue.lowercased().contains("cuatro")) : v.answer.stringValue.contains("Codex"),"answer meaning")
            if space == .personal {
                let text=(try? String(contentsOfFile:"out/long1.txt",encoding:.utf8)) ?? String(repeating:"Una historia larga con final. ",count:220)
                v.show(Message(ready:nil,segment:nil,drained:nil,done:true,question:"Prueba",answer:text,error:nil,pcm:nil,query:nil))
                let pane=v.answer.enclosingScrollView!
                check(v.answer.stringValue==text && v.answer.frame.height>pane.contentSize.height*3 && pane.contentView.bounds.minY<2,"long answer scroll")
                pane.contentView.scroll(to:NSPoint(x:0,y:v.answer.bounds.maxY-pane.contentSize.height))
                pane.reflectScrolledClipView(pane.contentView)
                check(v.answer.visibleRect.maxY>=v.answer.bounds.maxY-3,"last line reachable")
            }
            v.mode.selectItem(at:0);v.process(audio[clip])
            let voice=await waitFor{!v.busy || v.finished}
            check(voice && stub.bytes>0 && !v.finished,"speech synthesis")
            stats("voice")
            v.process(audio[clip])
            let started=await waitFor{stub.playing || !v.busy}
            if started && stub.playing {v.process(audio[1]);check(stub.cuts>0,"barge-in")}
            check(v.busy || stub.cuts>0,"switch during reply")
        }
    }
    check(root.voice==nil && root.meeting==nil,"released")
    for j in 0..<20 {
        root.show(.dictation)
        guard let v=root.voice else{check(false,"cycle start");exit(2)}
        let ok=await waitFor{v.timing.isEnabled}
        check(ok,"cycle")
        root.show(.home)
        try? await Task.sleep(nanoseconds:150_000_000)
        stats("back"+String(j))
    }
    try? await Task.sleep(nanoseconds:4_000_000_000)
    stats("settled")
    root.shutdown();report("PASS complete");exit(0)
}
app.run()
