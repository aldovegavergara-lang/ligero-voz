import Foundation
import Darwin
import CryptoKit
enum MeetingError:Error {case engine}
@_silgen_name("trustedLauncher") func trustedLauncher(_ root:UnsafePointer<CChar>)->Int32
final class Dictation {
    private var model:OpaquePointer?
    private let folder:URL
    init(_ folder:URL){self.folder=folder}
    private func asset(_ name:String,_ size:Int,_ hash:String)throws->String{
        let path=folder.appendingPathComponent("app/"+name).path
        let fd=open(path,O_RDONLY|O_NOFOLLOW_ANY|O_CLOEXEC|O_NONBLOCK)
        guard fd>=0 else{throw MeetingError.engine}
        defer{close(fd)}
        var st=stat()
        guard fstat(fd,&st)==0, st.st_uid==getuid(),(st.st_mode & 0o170000)==0o100000,(st.st_mode & 0o022)==0,st.st_size==size else{throw MeetingError.engine}
        let f=FileHandle(fileDescriptor:fd,closeOnDealloc:false)
        var h=SHA256()
        while let chunk=try f.read(upToCount:65536),!chunk.isEmpty{h.update(data:chunk)}
        guard h.finalize().map({String(format:"%02x",$0)}).joined()==hash else{throw MeetingError.engine}
        return path
    }
    func start()throws{
        guard model==nil,folder.path.withCString({trustedLauncher($0)})==1 else{throw MeetingError.engine}
        let es=try asset("es.tzf",36923569,"93d31b5893148bc52012611ad0075fd84d1b51eee5b32bac8fca39fa1c8afdf3")
        let vad=try asset("silero.onnx",2204103,"f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31")
        var error=[CChar](repeating:0,count:512)
        guard let m=tinyasr_load_file(es,vad,&error,512) else{throw MeetingError.engine}
        model=m;tinyasr_set_threads(m,2)
    }
    func recognize(_ audio:Data)throws->String?{
        guard let model,(2048...928000).contains(audio.count),audio.count%2==0 else{return nil}
        var error=[CChar](repeating:0,count:512)
        guard let f=tinyasr_file_new(model,"es",4,&error,512) else{throw MeetingError.engine}
        defer{tinyasr_file_free(f)}
        let x=audio.withUnsafeBytes{b ->[Float] in
            let a=b.bindMemory(to:Int16.self)
            let peak=a.reduce(0){max($0,abs(Int($1)))}
            let gain=min(Float(8),12000.0/Float(max(1,peak)))/32768.0
            return a.map{Float($0)*gain}
        }
        tinyasr_file_push(f,x,x.count);tinyasr_file_finish(f)
        var text=""
        while let p=tinyasr_file_next(f){
            guard let rows=try JSONSerialization.jsonObject(with:Data(bytes:p,count:strlen(p))) as? [[String:Any]] else{throw MeetingError.engine}
            for word in rows{if let s=word["text"] as? String {text += ((word["join"] as? Bool)==true ? "":" ")+s}}
        }
        return text.isEmpty ? nil:text.trimmingCharacters(in:.whitespacesAndNewlines)
    }
    func stop(){
        if let model{tinyasr_free(model)}
        model=nil
    }
    deinit{stop()}
}


signal(SIGPIPE,SIG_IGN)
do{
    let reader=Dictation(URL(fileURLWithPath:modelRoot))
    try reader.start()
    try Packet.send(1,Data([1]))
    while true {
        let pcm=try Packet.receive(0,limit:928000)
        guard pcm.count>=2048,pcm.count%2==0 else{exit(2)}
        let result=try reader.recognize(pcm) ?? ""
        guard result.utf8.count<=16384 else{exit(3)}
        try Packet.send(1,Data(result.utf8))
    }
}catch{exit(0)}
