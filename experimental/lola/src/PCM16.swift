import AVFoundation

// One instance per serial capture stream. Only the copied PCM leaves its queue.
final class PCM16 {
    private let converter:AVAudioConverter
    private var scratch:AVAudioPCMBuffer?
    private var staging:AVAudioPCMBuffer?
    let source:AVAudioFormat

    init?(_ source:AVAudioFormat,firstChannel:Bool=false){
        guard source.sampleRate.isFinite,source.sampleRate>0,source.channelCount>0,
              let target=AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:16000,channels:1,interleaved:false),
              let converter=AVAudioConverter(from:source,to:target) else{return nil}
        if firstChannel && source.channelCount>1{converter.channelMap=[0]}
        self.source=source
        self.converter=converter
    }

    // Core Audio and ScreenCaptureKit supply borrowed samples. Never retain the borrowed pointer.
    func inputBuffer(_ frames:AVAudioFrameCount)->AVAudioPCMBuffer?{
        guard (1...16384).contains(frames) else{return nil}
        if staging?.frameCapacity != frames{
            staging=AVAudioPCMBuffer(pcmFormat:source,frameCapacity:frames)
        }
        staging?.frameLength=frames
        return staging
    }

    func convert(_ input:AVAudioPCMBuffer)->Data?{
        guard input.frameLength>0,input.format==source else{return nil}
        let frames=Double(input.frameLength)*16000/source.sampleRate+64
        guard frames<=Double(UInt32.max) else{return nil}
        let capacity=AVAudioFrameCount(frames)
        if scratch?.frameCapacity != capacity{
            scratch=AVAudioPCMBuffer(pcmFormat:converter.outputFormat,frameCapacity:capacity)
        }
        guard let dest=scratch else{return nil}
        dest.frameLength=0
        var consumed=false
        let status=converter.convert(to:dest,error:nil){_,flag in
            if consumed{flag.pointee = .noDataNow;return nil}
            consumed=true;flag.pointee = .haveData;return input
        }
        guard status != .error,let ptr=dest.int16ChannelData else{return nil}
        return Data(bytes:ptr[0],count:Int(dest.frameLength)*2)
    }
}

extension AVAudioInputNode {
    func installPCM16Tap(format:AVAudioFormat,firstChannel:Bool,receive:@escaping (Data)->Void)throws{
        guard let pcm=PCM16(format,firstChannel:firstChannel) else{throw NSError(domain:"audio",code:1)}
        installTap(onBus:0,bufferSize:1024,format:nil){buf,_ in
            guard let bytes=pcm.convert(buf),!bytes.isEmpty else{return}
            DispatchQueue.main.async{receive(bytes)}
        }
    }
}
