import AVFoundation
import ScreenCaptureKit
import AppKit

enum MeetingError:Error {case unavailable,format,engine}
final class MeetingFeed:NSObject,SCStreamDelegate,SCStreamOutput {
    let pid:pid_t
    let onAudio:(Data)->Void
    let onStop:()->Void
    let q=DispatchQueue(label:"meeting.capture")
    private var stream:SCStream?
    private var converter:PCM16?
    private var stopped=false
    init(pid:pid_t,onAudio:@escaping(Data)->Void,onStop:@escaping()->Void){
        self.pid=pid;self.onAudio=onAudio;self.onStop=onStop
    }
    // Include only the selected running application. No display audio fallback.
    @MainActor func start() async throws {
        let content=try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:false)
        guard !stopped,pid != getpid(),let chosen=content.applications.first(where:{$0.processID==pid}),
              let screen=content.displays.first else{throw MeetingError.unavailable}
        let filter=SCContentFilter(display:screen,including:[chosen],exceptingWindows:[])
        let conf=SCStreamConfiguration()
        conf.capturesAudio=true
        conf.excludesCurrentProcessAudio=true
        conf.channelCount=1;conf.sampleRate=48000
        conf.width=2;conf.height=2
        conf.minimumFrameInterval=CMTime(value:1,timescale:1)
        conf.showsCursor=false
        let s=SCStream(filter:filter,configuration:conf,delegate:self)
        try s.addStreamOutput(self,type:.audio,sampleHandlerQueue:q)
        stream=s
        try await s.startCapture()
        if stopped {try? await s.stopCapture();throw MeetingError.unavailable}
    }
    @MainActor func stop(){
        stopped=true
        if let s=stream{stream=nil;s.stopCapture(completionHandler:{_ in})}
    }
    func stream(_ stream:SCStream,didStopWithError error:Error){onStop()}
    func stream(_ stream:SCStream,didOutputSampleBuffer sample:CMSampleBuffer,of type:SCStreamOutputType){
        guard type == .audio else{return}
        guard let d=convert(sample) else {onStop();return}
        if !d.isEmpty {onAudio(d)}
    }
    func convert(_ sample:CMSampleBuffer)->Data? {
        guard sample.isValid,sample.dataReadiness == .ready,let desc=sample.formatDescription else{return nil}
              let fmt=AVAudioFormat(cmAudioFormatDescription:desc)
        guard
              fmt.channelCount>0,fmt.channelCount<=8,fmt.sampleRate>=8000,fmt.sampleRate<=192000,
              (1...16384).contains(sample.numSamples) else{return nil}
        let n=AVAudioFrameCount(sample.numSamples)
        if converter?.source != fmt {converter=PCM16(fmt)}
        guard let converter,let pcm=converter.inputBuffer(n) else{return nil}
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample,at:0,frameCount:Int32(sample.numSamples),into:pcm.mutableAudioBufferList)==noErr else{return nil}
        return converter.convert(pcm)
    }
}
