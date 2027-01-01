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
    private var hits=0,quiet=0
    var active:Bool {!speech.isEmpty}
    mutating func feed(_ data:Data,playing:Bool)->[Event] {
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
                if hits >= (playing ? 3 : 2) {
                    speech=history;history=Data();hits=0
                    events.append(.began)
                }
            } else {
                speech.append(frame)
                quiet = p < 0.34 ? quiet+1 : 0
                if quiet>=quietFrames || speech.count>=28*32000 {
                    events.append(.ended(Data(speech.dropLast(max(0,quiet-6)*1024))))
                    speech=Data();quiet=0
                    state=[Float](repeating:0,count:320)
                }
            }
        }
        return events
    }
}
