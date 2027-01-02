import Foundation
struct Ticket {
    let id:Any,turn:String,detail:String,question:String?,options:[String]
    let token=UUID()
    var sent=false
    var negative="decline"
    static func parse(_ obj:Obj, _ thread:String)->Ticket? {
        guard let p=obj["params"] as? Obj,p["threadId"] as? String==thread,let turn=p["turnId"] as? String,!turn.isEmpty,
              let id=obj["id"],id is String || id is Int else{return nil}
        func plain(_ text:String)->Bool {
            !text.isEmpty && text.count<=380 && text.unicodeScalars.allSatisfy{!CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .format}
        }
        switch obj["method"] as? String {
        case "item/commandExecution/requestApproval":
            guard p["kind"] as? String=="command",let cmd=p["command"] as? String,let dir=p["cwd"] as? String,
                  plain(cmd),plain(dir),cmd.unicodeScalars.allSatisfy({$0.isASCII}),
                  (p["environmentId"] == nil || p["environmentId"] is NSNull || p["environmentId"] as? String == "local"),
                  ["networkApprovalContext","additionalPermissions"].allSatisfy({p[$0]==nil || p[$0] is NSNull}) else{return nil}
            var negative="decline"
            if let a=p["availableDecisions"] as? [Any]{
                let choices=a.compactMap{$0 as? String}
                guard choices.contains("accept"),choices.contains("decline") || choices.contains("cancel") else{return nil}
                if !choices.contains("decline"){negative="cancel"}
            }
            return Ticket(id:id,turn:turn,detail:"Carpeta\n"+dir+"\n\nComando solicitado\n"+cmd,question:nil,options:[],negative:negative)
        case "item/tool/requestUserInput":
            guard let qs=p["questions"] as? [Obj],qs.count==1,let q=qs.first,q["isSecret"] as? Bool==false,let key=q["id"] as? String,let prompt=q["question"] as? String,plain(prompt) else{return nil}
            let opts=q["options"] as? [Obj] ?? []
            let labels=opts.compactMap{$0["label"] as? String}
            guard opts.count==labels.count,labels.allSatisfy(plain),labels.count<=8 else{return nil}
            return Ticket(id:id,turn:turn,detail:prompt,question:key,options:labels)
        default:return nil
        }
    }
}
final class Events {
    let thread:String
    var write:(Obj)->Void
    var notify:()->Void={}
    var ready=false,ended=false
    var tickets=[Ticket]()
    var seen=Set<String>()
    var flags=[String]()
    var receipt="",outbox="",lastQueued=""
    var notice="Conectando…"
    var queuedID="",client="",running="",starting=""
    var latestReport="",reportReady:String?
    // Session activity contains no command output, arguments or reasoning text.
    var activity="unknown", activeItem="", liveTurn="", doneTurn=""
    var planCount="", lastStatus="", liveAnswer="", lastFinal=""
    var watching=false
    var phase:String {
        if ended{return "offline"}
        if !ready{return "connecting"}
        if tickets.first?.sent==true{return "decisionSent"}
        if !tickets.isEmpty || !flags.isEmpty{return "needsInput"}
        if !outbox.isEmpty || !starting.isEmpty{return "sending"}
        if !queuedID.isEmpty{return "queued"}
        if receipt.hasPrefix("Sin acuse") || receipt.hasPrefix("Inicio sin confirmar"){return "uncertain"}
        if !liveTurn.isEmpty || lastStatus=="active" {return activity=="unknown" ? "working":activity}
        if lastStatus=="systemError"{return "error"}
        if lastStatus=="notLoaded"{return "offline"}
        return activity
    }
    func snapshot()->[String:String]{
        ["phase":phase,"turn":liveTurn.isEmpty ? doneTurn:liveTurn,"plan":planCount]
    }
    func observe(_ method:String,_ p:Obj){
        if method=="thread/status/changed"{
            guard let status=(p["status"] as? Obj)?["type"] as? String else{return}
            lastStatus=status
            if status=="active" && liveTurn.isEmpty {activity="working";doneTurn="";planCount=""}
            if status=="idle" && !liveTurn.isEmpty {activity="finishing"}
            return
        }
        if method=="turn/started" || method=="turn/completed" {
            guard let turn=p["turn"] as? Obj,let id=turn["id"] as? String,!closedTurns.contains(id) else{return}
            if method=="turn/started"{
                liveTurn=id;doneTurn="";lastStatus="active";activity="working";activeItem="";planCount="";liveAnswer=""
            }else if liveTurn.isEmpty || liveTurn==id{
                doneTurn=id;liveTurn="";lastStatus="idle";activeItem=""
                activity=["completed":"finished","failed":"failed","interrupted":"interrupted"][turn["status"] as? String ?? ""] ?? "unknown"
                if watching && running != id && client.isEmpty {
                    reportReady=activity=="finished" ? liveAnswer:""
                    receipt=["failed":"Falló el turno de tu petición","interrupted":"Petición interrumpida"][activity] ?? "Turno finalizado"
                }
                watching=false
            }
            return
        }
        guard let id=p["turnId"] as? String,!closedTurns.contains(id),liveTurn.isEmpty || liveTurn==id else{return}
        if method=="turn/plan/updated",let steps=p["plan"] as? [Obj],!steps.isEmpty{
            let done=steps.filter{$0["status"] as? String=="completed"}.count
            planCount="\(done) de \(steps.count)"
        }
        if method=="error" {activity=p["willRetry"] as? Bool==true ? "retrying":"error";return}
        guard method=="item/started" || method=="item/completed" || method=="turn/plan/updated" else{return}
        liveTurn=id;doneTurn="";lastStatus="active"
        guard let item=p["item"] as? Obj,let kind=item["type"] as? String else{return}
        let key=item["id"] as? String ?? ""
        if method=="item/started" {
            activeItem=key
            activity=["agentMessage":"writing","plan":"planning","fileChange":"editing","commandExecution":"command","mcpToolCall":"tool","dynamicToolCall":"tool","webSearch":"search","contextCompaction":"context","reasoning":"working","subAgentActivity":"tool"][kind] ?? "working"
        }else{
            if kind=="plan" || (kind=="agentMessage" && item["phase"] as? String != "commentary"){
                if let text=item["text"] as? String {liveAnswer=(kind=="plan" ? "Propuesta sin ejecutar. ":"")+String(text.prefix(900))}
            }
            if key==activeItem{activity="working";activeItem=""}
        }
    }
    var closedTurns=Set<String>()
    var activeTurn:String?
    init(_ id:String,_ send:@escaping(Obj)->Void){thread=id;write=send}
    var displayPhase:String? {
        ["working":"Procesando · Sin respuesta final","command":"Ejecutando un comando","editing":"Modificando archivos","writing":"Escribiendo la respuesta","planning":"Preparando un plan","retrying":"Reintentando tras un error","error":"Codex informó un error","finishing":"Esperando cierre","search":"Buscando información","tool":"Usando una herramienta","context":"Compactando el contexto","failed":"Turno fallido","interrupted":"Turno interrumpido","finished":"Turno finalizado","sending":"Esperando acuse","queued":"En cola","uncertain":"Recepción sin confirmar"][phase]
    }
    var label:String {
        if let t=tickets.first{return t.sent ? "Decisión enviada · Esperando cierre" : (t.question==nil ? "Codex solicita aprobar un comando":"Codex tiene una pregunta")}
        if flags.contains("waitingOnApproval"){return "Aprobación pendiente · Revisa Codex"}
        if flags.contains("waitingOnUserInput"){return "Respuesta pendiente · Revisa Codex"}
        if ready,notice.hasPrefix("En vivo"),let summary=displayPhase{return summary}
        return notice
    }
    func finish(_ reason:String){
        ended=true;ready=false;tickets=[];flags=[];notice=reason
        if !outbox.isEmpty{receipt="Sin acuse. Comprueba la cola en Codex."}
        notify()
    }
    func receive(_ m:Obj){
        guard !ended else{return}
        defer{notify()}
        let p=m["params"] as? Obj ?? [:]
        let result=m["result"] as? Obj
        let rid=m["id"] as? String
        func status(_ x:Obj?){
            flags=x?["activeFlags"] as? [String] ?? []
            if x?["type"] as? String=="idle" || x?["type"] as? String=="systemError" {tickets=[];activeTurn=nil}
        }
        if let method=m["method"] as? String{
            guard p["threadId"] as? String==thread else{return}
            observe(method,p)
            switch method{
            case "item/started","item/completed":
                if method=="item/completed",!running.isEmpty,p["turnId"] as? String==running,let item=p["item"] as? Obj,
                   let kind=item["type"] as? String,["agentMessage","plan"].contains(kind),
                   item["phase"] as? String != "commentary",let body=item["text"] as? String{
                    latestReport=(kind=="plan" ? "Propuesta sin ejecutar. ":"")+String(body.prefix(900))
                }
                if let item=p["item"] as? Obj,item["type"] as? String=="userMessage",!client.isEmpty,item["clientId"] as? String==client,let turn=p["turnId"] as? String {
                    queuedID="";running=turn;receipt="Codex recibió la petición"
                }
            case "serverRequest/resolved":
                notice="En vivo · Sin solicitudes detectadas"
                if let i=p["requestId"]{
                    let key=String(reflecting:i)
                    seen.insert(key)
                    tickets.removeAll{String(reflecting:$0.id)==key}
                }
            case "thread/status/changed":status(p["status"] as? Obj)
            case "turn/started","turn/completed":
                guard let turn=(p["turn"] as? Obj)?["id"] as? String else{return}
                if method=="turn/started"{if client.isEmpty && starting.isEmpty {receipt=""};activeTurn=turn;tickets.removeAll{$0.turn != turn}}
                else{
                    notice="En vivo · Sin solicitudes detectadas"
                    if running==turn {
                        let state=(p["turn"] as? Obj)?["status"] as? String
                        receipt=["completed":"Turno de tu petición finalizado","interrupted":"Petición interrumpida","failed":"Falló el turno de tu petición"][state ?? ""] ?? "Turno cerrado"
                        reportReady=state=="completed" ? latestReport : ""
                        running="";client=""
                    }
                    closedTurns.insert(turn);tickets.removeAll{$0.turn==turn};if activeTurn==turn{flags=[];activeTurn=nil}}
            default:
                guard let id=m["id"],seen.insert(String(reflecting:id)).inserted else{return}
                if let t=Ticket.parse(m,thread),!closedTurns.contains(t.turn),activeTurn==nil || t.turn==activeTurn{tickets.append(t)}
                else{notice="Solicitud especial · Revisa Codex"}
            }
            return
        }
        if rid=="init",result != nil{
            write(["method":"initialized"])
            write(["id":"list","method":"thread/loaded/list","params":Obj()])
        }else if rid=="list",let ids=result?["data"] as? [String],ids.contains(thread){
            write(["id":"join","method":"thread/resume","params":["threadId":thread,"excludeTurns":true]])
        }else if rid=="join",let t=result?["thread"] as? Obj,t["id"] as? String==thread{
            ready=true;notice="En vivo · Sin solicitudes detectadas"
            let state=t["status"] as? Obj
            lastStatus=state?["type"] as? String ?? "";if lastStatus=="active"{activity="working";status(state)}
        }else if !starting.isEmpty,rid==starting{
            starting=""
            if let turn=(result?["turn"] as? Obj)?["id"] as? String{
                running=turn;receipt="Codex inició la petición"
            }else if running.isEmpty {receipt="Inicio sin confirmar. Revisa Codex."}
        }else if !outbox.isEmpty,rid==outbox{
            let q=result?["queuedSubmission"] as? Obj
            if q?["clientUserMessageId"] as? String==outbox{
                if running.isEmpty && !client.isEmpty{
                    queuedID=q?["id"] as? String ?? ""
                    receipt="En cola · Ejecución sin confirmar"
                }
            }else{receipt="Sin acuse. Revisa Codex antes de repetir."}
            outbox=""
        }else if !ready{finish("Sesión no disponible en vivo. Ábrela en Codex.")}
    }
    func respond(_ token:UUID, _ value:String){
        guard ready,let t=tickets.first,t.token==token,!t.sent else{return}
        let result:Obj
        if let key=t.question{
            guard !value.isEmpty,value.count<=1000,t.options.isEmpty || t.options.contains(value) else{return}
            result=["answers":[key:["answers":[value]]]]
        }else{
            guard ["accept",t.negative].contains(value) else{return}
            result=["decision":value]
        }
        tickets[0].sent=true
        write(["id":t.id,"result":result]);notify()
    }
    func startQueued(_ expected:String){
        guard ready,!expected.isEmpty,queuedID==expected,activeTurn==nil,tickets.isEmpty,flags.isEmpty,starting.isEmpty else{return}
        queuedID="";starting=UUID().uuidString;receipt="Solicitando inicio…"
        write(["id":starting,"method":"thread/queue/start","params":["threadId":thread,"queuedSubmissionId":expected]])
        notify()
    }
    func queue(_ text:String){
        guard ready,outbox.isEmpty,starting.isEmpty,queuedID.isEmpty,tickets.isEmpty,flags.isEmpty,!text.isEmpty,text.count<=1000,lastQueued != text else{return}
        latestReport="";reportReady=nil;lastQueued=text;outbox=UUID().uuidString.lowercased();receipt="Esperando acuse…";client=outbox;running=""
        let params:Obj=["threadId":thread,"clientUserMessageId":outbox,"input":[["type":"text","text":text,"text_elements":[]] as Obj]]
        write(["id":outbox,"method":"thread/queue/add","params":params])
        notify()
    }
}

func suggestedOption(_ words:String,_ choices:[String])->Int?{
    func clean(_ text:String)->String {
        text.lowercased().replacingOccurrences(of:" (recommended)",with:"").replacingOccurrences(of:" (recomendado)",with:"").trimmingCharacters(in:.punctuationCharacters.union(.whitespacesAndNewlines))
    }
    let target=clean(words)
    let hits=choices.indices.filter{clean(choices[$0])==target}
    return !target.isEmpty && hits.count==1 ? hits[0] : nil
}
