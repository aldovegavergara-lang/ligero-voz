import Foundation
import CryptoKit
import Darwin

enum Finding:String {
    case correction="Rectificación",action="Acción",pending="Pendiente",question="Pregunta",issue="Posible falla",both="Pregunta y posible falla"
    private static let questionWords=Pattern(#"^(?:(?:y|pero|entonces|bueno|oye|ahora|una pregunta|una duda) )*(?:que|quien|quienes|donde|cuando|como|cual|cuales|cuant[oa]s?|por que|para que|a que hora|para cuando|podemos|puedes|pueden|alguien (?:sabe|(?:me |nos )?puede)|me podrias|nos puedes|me confirmas)\b"#)
    private static let opening=Pattern(#"^(?:como (?:acordamos|les decia|comentamos|ya|vimos|dije|te decia|siempre)|cuando (?:termine|tenga|este|llegue|puedas|terminemos|termine[sn])|que (?:tengas?|tengan|bueno|bien|genial|quede|pena|lastima|lindo)|podemos (?:seguir|continuar) con la reunion)\b"#)
    private static let fault=Pattern(#"\b(?:fallas?|fallando|fallo|fallaron|problemas?|errores?|error|bloqueo|bloquead[oa]s?|no (?:esta[n]? funcionando|funciona[n]?|anda[n]?|carga[n]?|abre[n]?|responde[n]?|llega[n]?|podemos|se puede)|se (?:cayo|rompio|corta|corto|queda(?:ron)? (?:pegad[oa]s?|colgad[oa]s?))|caid[oa]s?|sin acceso|no hay acceso|tiempo de espera agotado)\b"#)
    private static let resolved=Pattern(#"\b(?:(?:no (?:hay|tenemos|hubo|detectamos|existe[n]?|presenta[n]?|tiene[n]?)|sin) (?:ningun[ao]? )?(?:problemas?|fallas?|errores?|error|bloqueos?)|(?:ya )?no (?:esta[n]? fallando|falla[n]?|se (?:cae|corta)|existe[n]?)|resuelt[oa]s?|solucionad[oa]s?|corregid[oa]s?|se resolvio|se soluciono|ya funciona[n]?|dejo de fallar)\b"#)
    private static let unresolved=Pattern(#"\b(?:no (?:se (?:resolvio|soluciono)|(?:esta[n]? |quedo |ha sido )?(?:resuelt|corregid|solucionad)[oa]s?)|sigue[n]? fallando|volvio a fallar)\b"#)
    private static let missing=Pattern(#"\b(?:pendientes?|por (?:confirmar|definir|resolver|validar)|falta(?:n)? (?:que |la |el |los |las |[a-z]+r\b)|esperando (?:a |la |el |que |respuesta|confirmacion|aprobacion)|a la espera de|queda (?:por|definir|decidir|confirmar|acordar)|sin (?:resolver|confirmar|asignar|fecha|respuesta)|(?:aun |todavia )?no se ha (?:aprobado|confirmado|definido|asignado|resuelto))\b"#)
    private static let closed=Pattern(#"\b(?:no (?:hay|queda[n]?|tenemos|esta[n]?|falta[n]?)|sin pendientes|nada pendiente|ni un pendiente|pendientes? (?:resueltos?|cerrados?)|ya no)\b"#)
    private static let task=Pattern(#"\b(?:hay que|tenemos que|debes|debemos|necesitamos|acordamos|quedamos en|(?:yo )?(?:voy|vamos) a|me (?:toca|comprometo a|encargo de|hago cargo de)|se encarga de|tienes que|necesito que|por favor (?:revisa|envia|manda|prepara|comparte)|(?:te|les|le) (?:envio|confirmo|mando|comparto)|revisemos|enviemos|preparemos|hagamos|coordinemos|agendemos|validemos)\b"#)
    private static let cancel=Pattern(#"\b(?:no (?:hay que|tenemos que|debemos|necesitamos|voy a|vamos a|tienes que|hace falta)|ya no|hay que ver si|como acordamos|vamos a (?:ver|seguir|continuar|empezar|terminar|pasar al))\b"#)
    static func normalized(_ text:String)->String{
        text.folding(options:[.caseInsensitive,.diacriticInsensitive],locale:Locale(identifier:"es")).split{!$0.isLetter && !$0.isNumber}.joined(separator:" ")
    }
    static func classify(_ text:String)->Finding?{
        classify(text,normalized:normalized(text))
    }
    fileprivate static func classify(_ text:String,normalized t:String)->Finding?{
        guard !t.isEmpty else{return nil}
        let q=text.contains("¿") || text.contains("?") || (questionWords(t) && !opening(t))
        // Keep negations scoped to their clause. A resolved issue may precede a new one.
        let parts=t.contains(" pero ") ? t.components(separatedBy:" pero ") : [t]
        var todo=false,waiting=false
        for part in parts {
            if fault(part) && (!resolved(part) || unresolved(part)) {return q ? .both:.issue}
            if !q {
                if missing(part) && !closed(part){waiting=true}
                if task(part) && !cancel(part){todo=true}
            }
        }
        if q{return .question}
        return waiting ? .pending : todo ? .action:nil
    }
}
struct Pattern {
    private let expression:NSRegularExpression
    init(_ pattern:String){expression=try! NSRegularExpression(pattern:pattern)}
    func callAsFunction(_ text:String)->Bool{
        expression.firstMatch(in:text,range:NSRange(location:0,length:text.utf16.count)) != nil
    }
}
private let controls=try! NSRegularExpression(pattern:#"[\p{Cc}\p{Cf}]"#)
private let sensitive=Pattern(#"(?i)\b(?:rut|dni|c[oó]digo de (?:acceso|seguridad)|tarjeta|cuenta bancaria|arroba|confidencial|tel[eé]fono|direcci[oó]n personal|credenciales?|pin)\b|(?:\d[\s.\-]*){6,}|contrase[nñ]a|clave|secreto|api.?key|passwor[d]|token|/Users/|https?://|@|[0-9]{6,}|[A-Za-z0-9_-]{32,}"#)
func protectedText(_ raw:String)->String {
    let s=controls.stringByReplacingMatches(in:raw,range:NSRange(location:0,length:raw.utf16.count),withTemplate:" ")
    if sensitive(s){return "Contenido sensible omitido"}
    return s.count>480 ? "Fragmento demasiado largo" : s
}
@_silgen_name("startASR") private func startASR(_ path:UnsafePointer<CChar>,_ pid:UnsafeMutablePointer<Int32>)->Int32
@_silgen_name("stopASR") private func stopASR(_ child:Int32)
final class Dictation {
    private var fd:Int32 = -1,child:Int32 = 0
    private let folder:URL
    init(_ folder:URL){self.folder=folder}
    func start()throws{
        let file=Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Recognizer")
        guard fd<0,folder.path==Access.assets.path,
              SHA256.hash(data:try Data(contentsOf:file)).map({String(format:"%02x",$0)}).joined()==recognizerDigest else{throw MeetingError.engine}
        fd=startASR(file.path,&child)
        guard fd>=0 else{throw MeetingError.engine}
        do{
            guard try Packet.receive(fd,limit:1)==Data([1]) else{throw MeetingError.engine}
        }catch{stop();throw error}
    }
    func recognize(_ audio:Data)throws->String?{
        guard fd>=0,(2048...928000).contains(audio.count),audio.count%2==0 else{return nil}
        do{
            try Packet.send(fd,audio)
            let bytes=try Packet.receive(fd,limit:16384)
            if bytes.isEmpty{return nil}
            guard let text=String(data:bytes,encoding:.utf8) else{throw MeetingError.engine}
            return text
        }catch{stop();throw error}
    }
    func stop(){
        guard fd>=0 else{return}
        Darwin.close(fd);fd = -1
        stopASR(child);child=0
    }
    deinit{stop()}
}

// Retain a short window of normalized findings, never a transcript.
struct FindingTracker {
    private var seen=[String:Double]()
    private var prior:(local:Bool,time:Double)?
    private static let fix=Pattern(#"^(?:perdon|corrijo|rectifico|me corrijo|correccion|quise decir) (?:es |era |seria |para |mejor )?(?:el |este |la |las |a las )?(?:lunes|martes|miercoles|jueves|viernes|sabado|domingo|manana|hoy|proxima semana|[0-9]{1,2}|una|dos|tres|cuatro|cinco|seis|siete|ocho|nueve|diez|once|doce)\b"#)
    mutating func accept(_ raw:String,local:Bool,end:Double)->(Finding,String)? {
        let display=protectedText(raw)
        let normalized=Finding.normalized(raw)
        let key=display==raw ? normalized:Finding.normalized(display)
        let recent=prior.map{$0.local==local && (0...20).contains(end-$0.time)} ?? false
        prior=nil
        guard let kind=Finding.classify(raw,normalized:normalized) ?? (recent && Self.fix(key) ? Finding.correction:nil) else{return nil}
        seen=seen.filter{end-$0.value<6}
        guard !key.isEmpty,seen[key]==nil else{return nil}
        seen[key]=end
        if [.pending,.action,.correction].contains(kind), AdvisoryPolicy.permits(display){prior=(local,end)}
        return (kind,display)
    }
}
