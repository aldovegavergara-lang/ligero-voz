import Foundation
import CryptoKit
@_silgen_name("detect512") private func detect512(_ weights:UnsafePointer<Float>,_ state:UnsafeMutablePointer<Float>,_ audio:UnsafePointer<Int16>)->Float

struct Endpoint {
    enum Event {case began, ended(Data)}
    private static let weights:[Float] = {
        let url=Bundle.main.url(forResource:"vad",withExtension:"bin") ?? Bundle.main.bundleURL.appendingPathComponent("vad.bin")
        guard let data=try? Data(contentsOf:url), data.count==1238532,
              SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()=="cfe2bb46ba2bfd575895340f2d63f62b0487b0d0feb0c81255541d286b6022fe" else {fatalError("Invalid VAD")}
        return data.withUnsafeBytes {Array($0.bindMemory(to:Float.self))}
    }()
    private var state=[Float](repeating:0,count:320)
    private var pending=Data(), history=Data(), speech=Data()
    var quietFrames=14
    private(set) var pauseID:UUID?
    private var extended=false,scans=0,voiceFrames=0
    private(set) var lastVoiceFrames=0
    // A partial transcript may only extend this same pause. Never wait for it
    // beyond the regular endpoint if it is late.
    mutating func pauseSample()->(UUID,Data)?{
        guard active,quiet>=6,voiceFrames>=15,scans<2,pauseID==nil,speech.count<=224000 else{return nil}
        let id=UUID()
        pauseID=id;scans+=1
        return (id,finalWindow())
    }
    // Both recognition paths must see the very same trailing samples.
    private func finalWindow()->Data {
        Data(speech.dropLast(max(0,quiet-6)*1024))
    }
    mutating func extend(_ id:UUID){
        if active && pauseID==id{extended=true}
    }
    mutating func cancelExtension(){pauseID=nil;extended=false}
    // While Lola speaks, echo rejection can blank a 32 ms microphone
    // frame. Count three voiced frames in four, with a voiced last frame.
    // Never carry this evidence into listening, a hold, or the next turn.
    struct Onset {
        private var mask:UInt8=0
        mutating func push(_ voiced:Bool)->Bool {
            mask=((mask << 1) | (voiced ? 1 : 0)) & 15
            return voiced && mask.nonzeroBitCount>=3
        }
    }
    #if TESTING
    private(set) var bridgedFrames=0
    #endif
    private var onset=Onset()
    private var hits=0,quiet=0
    var active:Bool {!speech.isEmpty}
    mutating func feed(_ data:Data,playing:Bool,interruptible:Bool=false)->[Event] {
        let track=playing && interruptible
        if !track {onset=Onset()}
        var events=[Event]()
        pending.append(data)
        while pending.count>=1024 {
            let frame=Data(pending.prefix(1024))
            pending.removeFirst(1024)
            let p=frame.withUnsafeBytes {raw in detect512(Self.weights,&state,raw.bindMemory(to:Int16.self).baseAddress!)}
            if !active {
                history.append(frame)
                if history.count>14*1024 {history.removeFirst(1024)}
                hits = p >= (playing ? 0.64 : 0.46) ? hits+1 : max(0,hits-2)
                let bridged=track && onset.push(p>=0.64)
                if hits >= (playing ? 3 : 2) || bridged {
                    onset=Onset()
                    #if TESTING
                    if bridged && hits<3 {bridgedFrames+=1}
                    #endif
                    voiceFrames=bridged && hits<3 ? 4:hits;scans=0;cancelExtension()
                    speech=history;history=Data();hits=0
                    events.append(.began)
                }
            } else {
                speech.append(frame)
                if p<0.34{quiet+=1}
                else{
                    voiceFrames+=quiet+1
                    quiet=0
                    if pauseID != nil {cancelExtension()}
                }
                if quiet>=(extended ? 42:quietFrames) || speech.count>=28*32000 {
                    lastVoiceFrames=voiceFrames
                    cancelExtension()
                    events.append(.ended(finalWindow()))
                    speech=Data();quiet=0
                    state=[Float](repeating:0,count:320)
                }
            }
        }
        return events
    }
}
