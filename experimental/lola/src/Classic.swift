import AVFoundation
protocol AudioDevice:AnyObject {
    var onData:((Data)->Void)?{get set}
    var playing:Bool{get}
    var inFlight:Int{get}
    func start()throws
    func stop()
    func loudspeakerActive(_ now:Double)->Bool
    func likelyEcho(_ data:Data,_ now:Double)->Bool
    func interrupt()
    func suspendPlayback()->Bool
    func resumePlayback()->Bool
    func play(_ data:Data,done:@escaping ()->Void)->Bool
}
extension Recording:AudioDevice {
    func likelyEcho(_ data:Data,_ now:Double)->Bool{false}
}
@_silgen_name("coherence") func coherence(_ x:UnsafePointer<Int16>,_ n:Int32,_ y:UnsafePointer<Float>,_ length:Int32,_ cursor:Int32)->Float
func packet(_ bytes: Data,_ mode:Int,personalText:Bool=false) -> Data {
    var size = (UInt32(bytes.count) | (personalText ? UInt32(0x10000000) : 0) | (UInt32(mode)<<30) | (mode==0 ? UInt32(0x20000000) : 0)).littleEndian
    return Data(bytes:&size,count:4) + bytes
}
final class ClassicRecording:AudioDevice {
    private var tapping=false
    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    let playback = AVAudioFormat(standardFormatWithSampleRate:24000,channels:1)!
    var onData: ((Data)->Void)?
    var inFlight=0
    var ticket = 0
    var duckUntil=0.0
    var playing=false
    var echoUntil=0.0
    var playbackStart=0.0
    var reference=[Double]()
    var waveform=[Float]()
    func loudspeakerActive(_ now:Double) -> Bool {playing || now<echoUntil}
    func likelyEcho(_ data:Data,_ now:Double) -> Bool {
        guard suspendedAt==nil,loudspeakerActive(now), !reference.isEmpty else{return false}
        let end=min(reference.count,Int((now-playbackStart)*50)+2)
        let start=max(0,end-16)
        guard end>start else{return true}
        let ref=reference[start..<end].max() ?? 0
        let power=data.withUnsafeBytes { raw -> Double in
            var sum=0.0
            for x in raw.bindMemory(to:Int16.self){sum+=Double(x)*Double(x)}
            return sqrt(sum/Double(data.count/2))
        }
        if playing {player.volume=now<duckUntil ? 0.032 : 0.13}
        if power<210 {return true}
        guard !waveform.isEmpty else{return false}
        let cursor=Int32(clamping:Int((now-playbackStart)*16000))
        let match=data.withUnsafeBytes{coherence($0.bindMemory(to:Int16.self).baseAddress!,Int32(data.count/2),waveform,Int32(waveform.count),cursor)}
        if playing && power>360 && (match<0.42 || power>max(950,ref*0.44)) {
            duckUntil=now+0.32
            player.volume=0.032
        }
        if now<duckUntil && power>320 && match<0.53 {return false}
        return match>0.38 || (match>0.24 && power<max(680,ref*0.54))
    }
    func start() throws {
        let mic=engine.inputNode
        _ = engine.outputNode
        engine.attach(player)
        let format=mic.outputFormat(forBus:0)
        let mixer=engine.mainMixerNode
        engine.connect(player,to:mixer,format:playback)
        try mic.installPCM16Tap(format:format,firstChannel:false){[weak self] bytes in self?.onData?(bytes)}
        tapping=true
        do {try engine.start()} catch {stop();throw error}
    }
    private var suspendedAt:Double?
    func suspendPlayback()->Bool {
        guard engine.isRunning,playing,inFlight>0,suspendedAt==nil else{return false}
        suspendedAt=ProcessInfo.processInfo.systemUptime
        player.pause()
        return true
    }
    func resumePlayback()->Bool {
        guard engine.isRunning,let start=suspendedAt else{return false}
        suspendedAt=nil
        playbackStart+=ProcessInfo.processInfo.systemUptime-start
        duckUntil=0;player.volume=0.13
        if inFlight>0{player.play()}
        return true
    }
    func interrupt() {
        suspendedAt=nil
        ticket+=1;inFlight=0
        if playing {player.stop()}
        playing=false
    }
    func play(_ data:Data,done:@escaping ()->Void) -> Bool {
        guard engine.isRunning, data.count>0,data.count%2==0,
              let buffer=AVAudioPCMBuffer(pcmFormat:playback,frameCapacity:AVAudioFrameCount(data.count/2)),
              let dst=buffer.floatChannelData?[0] else{return false}
        buffer.frameLength=buffer.frameCapacity
        data.withUnsafeBytes { bytes in
            for (i,x) in bytes.bindMemory(to:Int16.self).enumerated(){dst[i]=Float(x)/32768}
        }
        let fresh=inFlight==0
        if fresh {
            reference.removeAll(keepingCapacity:true)
            waveform.removeAll(keepingCapacity:true)
            duckUntil=0
            player.volume=0.13
            playbackStart=ProcessInfo.processInfo.systemUptime
        }
        let id=ticket
        reference += data.withUnsafeBytes { raw in
            let x=raw.bindMemory(to:Int16.self)
            return stride(from:0,to:x.count,by:480).map { offset in
                let segment=x[offset..<min(x.count,offset+480)]
                var total=0.0
                for v in segment {total+=Double(v)*Double(v)}
                return sqrt(total/Double(segment.count))
            }
        }
        waveform += data.withUnsafeBytes { raw in
            let x=raw.bindMemory(to:Int16.self)
            var ref=[Float]()
            ref.reserveCapacity(x.count/3)
            for i in stride(from:0,to:x.count-2,by:3){
                ref.append((Float(x[i])+Float(x[i+1])+Float(x[i+2]))/3)
            }
            return ref
        }
        if reference.count>120 {
            let drop=reference.count-80
            reference.removeFirst(drop)
            waveform.removeFirst(min(waveform.count,drop*160))
            playbackStart+=Double(drop)/50
        }
        inFlight+=1
        playing=true
        player.scheduleBuffer(buffer,completionCallbackType:.dataRendered){ [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                guard let self,self.ticket==id else{return}
                self.inFlight-=1
                if self.inFlight==0 {
                    self.echoUntil=ProcessInfo.processInfo.systemUptime+0.40
                    self.playing=false
                }
                done()
            }
        }
        if fresh {player.play()}
        return true
    }
    func stop() {
        onData=nil
        interrupt()
        if tapping{engine.inputNode.removeTap(onBus:0);tapping=false}
        engine.stop()
    }
}
