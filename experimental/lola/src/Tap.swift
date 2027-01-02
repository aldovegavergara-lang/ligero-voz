import CoreAudio
import AVFoundation

func property(_ id:AudioObjectID,_ prop:AudioObjectPropertySelector,_ buf:UnsafeMutableRawPointer,_ n:UInt32)->OSStatus {
    var addr=AudioObjectPropertyAddress(mSelector:prop,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
    var size=n
    return AudioObjectGetPropertyData(id,&addr,0,nil,&size,buf)
}
func ownedOutput(_ selected:pid_t)->[AudioObjectID] {
    guard selected>1,selected != getpid() else{return []}
    var addr=AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyProcessObjectList,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
    var n:UInt32=0
    guard AudioObjectGetPropertyDataSize(1,&addr,0,nil,&n)==0,n>0,n<65536 else{return []}
    var ids=[UInt32](repeating:0,count:Int(n/4))
    guard property(1,kAudioHardwarePropertyProcessObjectList,&ids,n)==0 else{return []}
    return ids.filter{id in
        var owner:pid_t=0,on:UInt32=0
        guard property(id,kAudioProcessPropertyPID,&owner,4)==0,owner>1,
              property(id,kAudioProcessPropertyIsRunningOutput,&on,4)==0,on==1 else{return false}
        if owner==selected{return true}
        var info=proc_bsdinfo()
        let size=Int32(MemoryLayout.size(ofValue:info))
        return proc_pidinfo(owner,PROC_PIDTBSDINFO,0,&info,size)==size && info.pbi_ppid==UInt32(selected)
    }.sorted()
}

final class ProcessAudio {
    private var tap=AudioObjectID(0),device=AudioObjectID(0)
    private var proc:AudioDeviceIOProcID?
    private let q=DispatchQueue(label:"lola.audio.process")
    let ids:[AudioObjectID]
    init(ids:[AudioObjectID]){self.ids=ids}
    func start(_ receive:@escaping(Data)->Void)throws {
        guard !ids.isEmpty,device==0,tap==0 else{throw MeetingError.unavailable}
        let desc=CATapDescription(monoMixdownOfProcesses:ids)
        desc.name="Lola Reuniones";desc.isPrivate=true;desc.muteBehavior = .unmuted
        let status=AudioHardwareCreateProcessTap(desc,&tap)
        guard status==0 else{throw NSError(domain:"tap",code:Int(status))}
        var format=AudioStreamBasicDescription()
        guard property(tap,kAudioTapPropertyFormat,&format,UInt32(MemoryLayout.size(ofValue:format)))==0,
              format.mFormatID==kAudioFormatLinearPCM,format.mChannelsPerFrame==1,format.mBitsPerChannel==32,format.mFormatFlags & kAudioFormatFlagIsFloat != 0,format.mSampleRate>0,
              let source=AVAudioFormat(streamDescription:&format),
              let convert=PCM16(source) else{throw MeetingError.format}
        let cfg:[String:Any]=[kAudioAggregateDeviceNameKey:"Lola · captura temporal",kAudioAggregateDeviceUIDKey:UUID().uuidString,kAudioAggregateDeviceIsPrivateKey:true,kAudioAggregateDeviceTapAutoStartKey:true,kAudioAggregateDeviceTapListKey:[[kAudioSubTapUIDKey:desc.uuid.uuidString,kAudioSubTapDriftCompensationKey:true]]]
        let make=AudioHardwareCreateAggregateDevice(cfg as CFDictionary,&device)
        guard make==0 else{throw NSError(domain:"aggregate",code:Int(make))}
        let io=AudioDeviceCreateIOProcIDWithBlock(&proc,device,q){_,inbuf,_,_,_ in
            guard inbuf.pointee.mNumberBuffers==1 else{return}
            let a=inbuf.pointee.mBuffers
            guard let ptr=a.mData,a.mNumberChannels==1,a.mDataByteSize>=4,a.mDataByteSize<=65536 else{return}
            let frames=a.mDataByteSize/4
            guard a.mDataByteSize%4==0 else{return}
            guard let pcm=convert.inputBuffer(frames),let dst=pcm.floatChannelData else{return}
            memcpy(dst[0],ptr,Int(a.mDataByteSize))
            if let bytes=convert.convert(pcm),!bytes.isEmpty{receive(bytes)}
        }
        guard io==0,let proc else{throw NSError(domain:"io",code:Int(io))}
        let start=AudioDeviceStart(device,proc)
        guard start==0 else{throw NSError(domain:"start",code:Int(start))}
    }
    func stop(){
        if let proc{AudioDeviceStop(device,proc);AudioDeviceDestroyIOProcID(device,proc);self.proc=nil}
        if device != 0 {AudioHardwareDestroyAggregateDevice(device);device=0}
        if tap != 0 {AudioHardwareDestroyProcessTap(tap);tap=0}
    }
    deinit {stop()}
}
