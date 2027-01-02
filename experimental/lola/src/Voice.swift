import AVFoundation
final class Recording {
    private var tapping=false
    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    let playback = AVAudioFormat(standardFormatWithSampleRate:24000,channels:1)!
    var onData: ((Data)->Void)?
    var inFlight=0
    var ticket = 0
    var playing=false
    var echoUntil=0.0
    func loudspeakerActive(_ now:Double) -> Bool {playing || now<echoUntil}
    func start() throws {
        let mic=engine.inputNode
        _ = engine.outputNode
        _ = mic.outputFormat(forBus:0)
        do {
            try mic.setVoiceProcessingEnabled(true)
            guard mic.isVoiceProcessingEnabled,engine.outputNode.isVoiceProcessingEnabled else {
                throw NSError(domain:"VoiceProcessing",code:1)
            }
            mic.isVoiceProcessingBypassed=false
            mic.isVoiceProcessingAGCEnabled=true
            if #available(macOS 14,*) {
                mic.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking:false,duckingLevel:.min)
            }
        }
        engine.attach(player)
        let format=mic.outputFormat(forBus:0)
        let mixer=engine.mainMixerNode
        engine.connect(player,to:mixer,format:playback)
        do {
            let rate=format.sampleRate
            guard rate>0,let output=AVAudioFormat(standardFormatWithSampleRate:rate,channels:1) else{throw NSError(domain:"audio",code:2)}
            engine.connect(mixer,to:engine.outputNode,format:output)
        }
        try mic.installPCM16Tap(format:format,firstChannel:true){[weak self] bytes in self?.onData?(bytes)}
        tapping=true
        do {try engine.start()} catch {stop();throw error}
    }
    private var suspended=false
    func suspendPlayback()->Bool {
        guard engine.isRunning,playing,inFlight>0,!suspended else{return false}
        suspended=true
        player.pause()
        return true
    }
    func resumePlayback()->Bool {
        guard engine.isRunning,suspended else{return false}
        suspended=false
        if inFlight>0{player.play()}
        return true
    }
    func interrupt() {
        suspended=false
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
            player.volume=0.13
        }
        let id=ticket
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
        if tapping {engine.inputNode.removeTap(onBus:0);tapping=false}
        engine.stop()
    }
}
