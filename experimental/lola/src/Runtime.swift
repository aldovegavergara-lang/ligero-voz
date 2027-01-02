import Foundation
import CryptoKit

@_silgen_name("bootEngineService") private func boot(_ path:UnsafePointer<CChar>)->Int32
@_silgen_name("startEngine") private func launch(_ ctl:Int32,_ personal:Int32,_ ends:UnsafeMutablePointer<Int32>)->Int32
@_silgen_name("endEngine") private func retire(_ ctl:Int32)->Int32
@_silgen_name("finishService") private func finish(_ ctl:Int32)
@_silgen_name("restrictUI") func restrictUI()->Int32
@_silgen_name("trustedLauncher") func trustedLauncher(_ root:UnsafePointer<CChar>)->Int32

enum Workspace:Int,CaseIterable {
    case home, personal, codex, meeting, dictation
    var label:String {["Inicio","Personal","Codex","Reuniones","Dictado"][rawValue]}
    var description:String {
        switch self{
        case .home:return ""
        case .personal:return "Habla con Lola y elige respuesta por voz o escrita."
        case .codex:return "Consulta una sesión, envía instrucciones y revisa permisos."
        case .meeting:return "Detecta preguntas, tareas y fallas. Codex es opcional."
        case .dictation:return "Transcribe y copia tus palabras sin generar respuestas."
        }
    }
    var symbol:String {["house","waveform","terminal","person.2","text.alignleft"][rawValue]}
}
enum Access {
    // Only read and set at mode entry points on the main queue.
    static var current=Workspace.home
    static var advice=false
    static var allowService:Bool {current == .codex || (current == .meeting && advice)}
    static let assets=URL(fileURLWithPath: modelRoot, isDirectory: true)
    static func enter(_ next:Workspace){advice=false;current=next}
}
final class EngineService {
    private var ctl:Int32 = -1
    private var active=false
    private var healthy=true
    init(_ file:URL)throws{
        let bytes=try Data(contentsOf:file)
        guard SHA256.hash(data:bytes).map({String(format:"%02x",$0)}).joined()==engineDigest else{throw BridgeError.invalid}
        ctl=boot(file.path)
        guard ctl>=0 else{throw BridgeError.invalid}
    }
    func start(_ space:Workspace)throws->VoiceStream{
        guard healthy,!active,space == .personal || space == .codex else{throw BridgeError.invalid}
        var f=[Int32](repeating:-1,count:2)
        guard launch(ctl,space == .personal ? 1:0,&f)==1 else{healthy=false;throw BridgeError.invalid}
        active=true
        return VoiceStream(f[0],f[1])
    }
    func stop()->Bool{
        if active {healthy=retire(ctl)==1;active=false}
        return healthy
    }
    func close(){
        if ctl>=0{_ = stop();finish(ctl);ctl = -1}
    }
}
final class VoiceStream {
    let input,output:FileHandle
    init(_ write:Int32,_ read:Int32){
        input=FileHandle(fileDescriptor:write,closeOnDealloc:true)
        output=FileHandle(fileDescriptor:read,closeOnDealloc:true)
    }
    private var buffer=Data()
    private let decoder=JSONDecoder()
    func readMessage()throws->Message{
        while true {
            if let end=buffer.firstIndex(of:10){
                let line=buffer.prefix(upTo:end)
                defer{buffer.removeSubrange(...end)}
                return try decoder.decode(Message.self,from:line)
            }
            guard buffer.count<4_000_000 else{throw BridgeError.invalid}
            var chunk=[UInt8](repeating:0,count:32768)
            let n=Darwin.read(output.fileDescriptor,&chunk,chunk.count)
            if n<0 && errno==EINTR {continue}
            guard n>0 else{throw BridgeError.invalid}
            buffer.append(contentsOf:chunk.prefix(n))
        }
    }
    func close(){try? input.close()}
}

struct Message: Decodable {
    let ready,segment,drained,done:Bool?
    let question,answer,error,pcm,query:String?
}
