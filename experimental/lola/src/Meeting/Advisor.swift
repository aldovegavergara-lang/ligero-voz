import Foundation

// Only these messages can be emitted. No terminal interaction or approval path.
protocol AdvisoryLink:AnyObject {
    var listener:((Obj?)->Void)? {get set}
    func run()
    func send(_ obj:Obj)
    func finish()
}
extension Channel:AdvisoryLink {
    func finish(){listener=nil;output.async{self.stop()}}
}
enum Reply {
    case waiting, streaming(String), done(String), withheld, busy, offline, stopped
    var line:String {
        switch self {
        case .waiting:return "Codex · En espera…"
        case .streaming(let s):return "Codex · "+s+" …"
        case .done(let s):return "Codex · "+s
        case .withheld:return "Solo local · Fragmento omitido por el filtro"
        case .busy:return "Solo local · Cola llena o aviso vencido"
        case .offline:return "Sin respuesta · Codex desconectado"
        case .stopped:return "Consulta interrumpida"
        }
    }
}
@MainActor final class Advisor {
    private struct Request {
        let id:UUID,quote:String
        let created=ProcessInfo.processInfo.systemUptime
    }
    private let open:()throws->AdvisoryLink
    private let report:(UUID,Reply)->Void
    private var link:AdvisoryLink?
    private var timer:DispatchWorkItem?
    private var thread:String?
    private var ready=false
    var unavailable:(()->Void)?
    var load:Int {pending.count+(current==nil ? 0 : 1)}
    func prepare(){
        guard link==nil,!closed else{return}
        do{
            let c=try open();link=c
            c.listener={ [weak self] m in self?.receive(m) }
            deadline(15);c.run()
        }catch{stop(.offline)}
    }
    private var pending=[Request]()
    private var current:Request?
    private var turn:String?
    private var item:String?
    private var answer=""
    private var closed=false
    init(open:@escaping ()throws->AdvisoryLink={try Channel()},report:@escaping (UUID,Reply)->Void){
        self.open=open;self.report=report
    }
    func submit(_ id:UUID,_ kind:Finding,_ text:String){
        guard let body=AdvisoryPolicy.quote(kind,text) else{report(id,.withheld);return}
        guard !closed else{report(id,.offline);return}
        guard pending.count<8 else{report(id,.busy);return}
        pending.append(Request(id:id,quote:body));report(id,.waiting)
        prepare();pump()
    }
    private func deadline(_ seconds:Int){
        timer?.cancel()
        let t=DispatchWorkItem{ [weak self] in self?.stop(.offline) }
        timer=t;DispatchQueue.main.asyncAfter(deadline:.now()+Double(seconds),execute:t)
    }
    private func pump(){
        guard !closed,ready,current==nil,let thread else{return}
        while !pending.isEmpty {
            let next=pending.removeFirst()
            if ProcessInfo.processInfo.systemUptime-next.created>30{report(next.id,.busy);continue}
            current=next
            let input:Obj=["type":"text","text":next.quote,"text_elements":[]]
            let p:Obj=["threadId":thread,"input":[input],"environments":[],"effort":"low"]
            deadline(25)
            link?.send(["method":"turn/start","id":next.id.uuidString,"params":p])
            break
        }
    }
    private func receive(_ m:Obj?){
        guard !closed else{return}
        guard let m else{stop(.offline);return}
        if let id=m["id"] as? String, m["method"]==nil {
            guard let result=m["result"] as? Obj else{stop(.offline);return}
            if id=="init",thread==nil{
                link?.send(["method":"initialized"])
                link?.send(["method":"thread/start","id":"start","params":AdvisoryPolicy.start])
            }else if id=="start",thread==nil{
                guard let t=AdvisoryPolicy.valid(result) else{stop(.offline);return}
                thread=t;timer?.cancel()
                // Let startup notifications (especially MCP) arrive before offering any quotes.
                DispatchQueue.main.asyncAfter(deadline:.now()+0.25){[weak self] in
                    guard let self,!self.closed else{return}
                    self.ready=true;self.pump()
                }
            }else if id==current?.id.uuidString{
                guard let t=result["turn"] as? Obj,let key=t["id"] as? String,!key.isEmpty else{stop(.offline);return}
                turn=key
            }
            return
        }
        guard let thread,let p=m["params"] as? Obj,p["threadId"] as? String==thread,
              let method=m["method"] as? String else{return}
        if m["id"] != nil || method=="thread/closed" || method.hasPrefix("mcpServer/"){stop(.offline);return}
        guard let task=current,let turn else{return}
        if method=="turn/completed" {
            guard let t=p["turn"] as? Obj,t["id"] as? String==turn else{return}
            guard t["status"] as? String=="completed",!answer.isEmpty else{stop(.offline);return}
            timer?.cancel()
            let final=answer
            current=nil;self.turn=nil;item=nil;answer=""
            report(task.id,.done(final));pump();return
        }
        guard p["turnId"] as? String==turn else{return}
        if method=="item/started" || method=="item/completed" {
            guard let obj=p["item"] as? Obj,let type=obj["type"] as? String else{return}
            guard ["userMessage","reasoning","agentMessage","contextCompaction"].contains(type) else{stop(.offline);return}
            if type=="agentMessage",let key=obj["id"] as? String{
                if item != key{answer="";item=key}
                if let full=obj["text"] as? String,!full.isEmpty{answer=clean(full)}
            }
        }else if method=="item/agentMessage/delta",let d=p["delta"] as? String,let key=p["itemId"] as? String {
            if item==nil{item=key}
            guard key==item,answer.count<800 else{return}
            answer+=clean(String(d.prefix(800-answer.count)))
            report(task.id,.streaming(answer))
        }
    }
    private func clean(_ text:String)->String{
        String(String.UnicodeScalarView(text.unicodeScalars.prefix(800).map{CharacterSet.controlCharacters.contains($0) ? " " : $0}))
    }
    func stop(_ reason:Reply = .stopped){
        guard !closed else{return}
        closed=true;timer?.cancel()
        if let thread {
            if let turn{link?.send(["id":"cancel","method":"turn/interrupt","params":["threadId":thread,"turnId":turn]])}
            link?.send(["id":"end","method":"thread/unsubscribe","params":["threadId":thread]])
        }
        link?.finish();link=nil
        if let current{report(current.id,reason)}
        for task in pending{report(task.id,reason)}
        current=nil;pending=[];thread=nil;turn=nil;item=nil;answer=""
        if case .offline=reason{unavailable?()}
        unavailable=nil
    }
}
