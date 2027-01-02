import AppKit
import AVFoundation
final class VoicePanel:NSObject {
    let space:Workspace
    let window:NSWindow
    let useApple:Bool
    private let stream:VoiceStream?
    private let dictation:Dictation?
    private let io=DispatchQueue(label:"lola.voice",qos:.userInitiated)
    private(set) var closed=false
    var limit:Int {space == .personal ? 24:180}
    init(_ root:NSWindow,_ profile:Workspace,_ apple:Bool,_ backend:VoiceStream?){
        window=root;space=profile;useApple=apple;stream=backend
        dictation=profile == .dictation ? Dictation(Access.assets):nil
    }
    func close(){
        guard !closed else{return}
        closed=true;finished=true;monitor?.invalidate();monitor=nil
        pressure?.cancel();idleTimer?.invalidate()
        waiting=nil;disconnect();pause()
        chosen="";latest="";question.stringValue="";answer.stringValue=""
        stream?.close()
        if let dictation {io.sync{dictation.stop()}}
    }

    let sessions=NSPopUpButton(frame:NSRect(x:26,y:508,width:464,height:32))
    let live=NSTextField(labelWithString:"Elige una sesión local reciente")
    let copyButton=NSButton(title:"Copiar dictado",target:nil,action:nil)
    var chosen=""
    var latest=""
    var monitor:Timer?
    func setupSessions(){
        sessions.addItem(withTitle:"Selecciona una sesión de Codex…")
        for session in listSessions(){
            sessions.addItem(withTitle:String(sessions.numberOfItems)+" · "+session.title)
            sessions.lastItem?.representedObject=session.id
        }
        sessions.target=self;sessions.action=#selector(selectSession)
        live.frame=NSRect(x:28,y:475,width:460,height:24)
        live.font = .systemFont(ofSize:13,weight:.medium)
        copyButton.target=self;copyButton.action=#selector(copyWords)
        copyButton.frame=NSRect(x:324,y:432,width:167,height:32)
        copyButton.isEnabled=false
        let hint=NSTextField(labelWithString:"Di «Conecta sesión uno».")
        hint.frame=NSRect(x:28,y:437,width:293,height:21)
        for v in [sessions,live,copyButton,hint] as [NSView]{window.contentView!.addSubview(v)}
        question.isSelectable=true
    }
    private func monitorSelection(){
        monitor?.invalidate();monitor=nil
        guard !closed,!chosen.isEmpty else{return}
        monitor=Timer.scheduledTimer(withTimeInterval:3,repeats:true){[weak self] _ in
            guard let self,!self.closed,!self.chosen.isEmpty else{return}
            self.refreshState()
        }
        monitor?.tolerance=0.2
    }
    func refreshState(){
        let code=codexState(chosen)
        let possible = code=="CD" && events?.ready==true && (events?.phase=="finished" || events?.phase=="unknown") ? informalQuestion(chosen) : ""
        if possible != chatAsk {chatAsk=possible;updateLive()}
        live.stringValue=["CX":"Elige una sesión para consultar su último turno","CU":"Sin estado verificable","CW":"Último turno registrado en curso","CD":"Último turno completado","CS":"Último turno interrumpido","CF":"Último turno con error"][code] ?? "Sin datos"
    }
    @objc func selectSession(){
        if busy || gate.active || rec?.playing==true {pause()}
        disconnect();chosen=sessions.selectedItem?.representedObject as? String ?? ""
        latest="";copyButton.isEnabled=false;question.stringValue="Pregunta «¿Cómo va la sesión?»"
        answer.stringValue="Pregunta qué hizo Codex, qué falta o pide que lea la última respuesta."
        monitorSelection();refreshState();updateLive()
    }
    @objc func copyWords(){
        guard !latest.isEmpty else{return}
        let pb=NSPasteboard.general
        _ = pb.prepareForNewContents(with: .currentHostOnly)
        if pb.setString(latest,forType:.string){copyButton.title="Copiado ✓"}
    }
    func capture(_ words:String){
        latest=words;copyButton.title="Copiar dictado";copyButton.isEnabled = !words.isEmpty
    }
    var wire:Channel?
    var events:Events?
    let connectButton=NSButton(title:"Conectar en vivo",target:nil,action:nil)
    let reviewButton=NSButton(title:"Revisar",target:nil,action:nil)
    let sendButton=NSButton(title:"Nueva petición",target:nil,action:nil)
    let badge=NSTextField(labelWithString:"Solo lectura")
    let info=NSTextField(wrappingLabelWithString:"Conecta la sesión activa para recibir preguntas y aprobaciones.")
    var chatAsk=""
    var lastNotice=""
    // One writer on the main queue. No control frame may interrupt a pending
    // transcript or a playback acknowledgement. Higher levels free more RAM.
    private var pendingLevel = 0
    private var parkedLevel = 0
    private var idleTimer: Timer?
    private var pressure: DispatchSourceMemoryPressure?
    private var constrained = false
    private let delays: [TimeInterval] = [45, 75, 180]
    func setupEviction() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self, let event = self.pressure?.data else {return}
            self.setPressure(!event.intersection([.warning, .critical]).isEmpty)
        }
        pressure = source
        source.resume()
    }
    func setPressure(_ enabled:Bool) {
        constrained = enabled
        if enabled { preview=nil;gate.cancelExtension();requestLevel(3) }
    }
    func sendControl(_ level:Int) {
        guard space == .codex,!busy,!finished,let stream else{return}
        var value = (UInt32.max - UInt32(level-1)).littleEndian
        do {try stream.input.write(contentsOf:withUnsafeBytes(of:&value){ Data($0) })}
        catch {finished=true;pause("Vuelve a entrar al modo.")}
    }
    func scheduleLevel(_ level:Int) {
        idleTimer?.invalidate()
        // A cold restart costs seconds. Stay at light sleep while listening.
        guard level<=3,!finished,(paused ? level==3 : level<3) else{return}
        idleTimer = Timer.scheduledTimer(withTimeInterval:delays[level-1],repeats:false){ [weak self] _ in
            guard let self, !self.busy else{return}
            if self.gate.active || self.rec?.playing==true {
                self.scheduleLevel(1)
            } else {self.requestLevel(level)}
        }
    }
    func requestLevel(_ level:Int) {
        guard space == .codex else{return}
        idleTimer?.invalidate()
        guard !finished else{return}
        if busy {pendingLevel=max(level,pendingLevel);return}
        let target=max(level,pendingLevel)
        pendingLevel=0
        sendControl(target)
        parkedLevel=max(target,parkedLevel)
        scheduleLevel(target+1)
    }
    func evictPrefix() {requestLevel(constrained ? 3 : (paused ? 2 : 1))}
    func settlePrefix() {
        guard space == .codex else{return}
        if paused || constrained {requestLevel(constrained ? 3 : 2);return}
        if pendingLevel>0 || discard || forget {requestLevel(1);return}
        scheduleLevel(1)
    }
    func anticipateSpeech() {
        guard space == .codex else{return}
        guard !paused,!busy,!finished else{return}
        // Only restore components previously used. No speculative load on
        // startup, while memory is constrained or during an approval reply.
        if parkedLevel>=2 && !constrained && captured==nil && mode.indexOfSelectedItem != 2 {
            sendControl(4)
            parkedLevel=0
        }
        scheduleLevel(1)
    }
    func setupEvents(){
        setupEviction()

        for (b,x,w,a) in [(connectButton,26,165,#selector(connectLive)),(reviewButton,194,119,#selector(reviewLive)),(sendButton,316,178,#selector(requestLive))] {
            b.target=self;b.action=a;b.frame=NSRect(x:x,y:557,width:w,height:34)
            window.contentView!.addSubview(b)
            b.isEnabled=false
        }
        badge.frame=NSRect(x:28,y:657,width:464,height:22);badge.font = .boldSystemFont(ofSize:14)
        info.frame=NSRect(x:28,y:596,width:464,height:56)
        window.contentView!.addSubview(badge);window.contentView!.addSubview(info)
    }
    func disconnect(){
        evictPrefix()
        resetVoice()
        wire?.listener=nil;wire?.stop();wire=nil;events=nil;lastNotice="";chatAsk=""
        updateLive()
    }
    func updateLive(){
        connectButton.isEnabled = !chosen.isEmpty
        connectButton.title=wire==nil ? "Conectar en vivo":"Desconectar"
        let t=events?.tickets.first
        reviewButton.isEnabled=events?.ready==true && t?.sent==false
        sendButton.isEnabled=events?.ready==true && t==nil && events?.flags.isEmpty==true && events?.outbox.isEmpty==true
        let pending = !(events?.queuedID ?? "").isEmpty
        sendButton.title=pending ? "Iniciar en cola":"Nueva petición"
        if events?.starting.isEmpty==false || (pending && events?.activeTurn != nil){sendButton.isEnabled=false}
        badge.stringValue=events?.label ?? "Solo lectura"
        var summary=events?.receipt ?? ""
        if let ticket=t, !ticket.sent{
            summary=ticket.question==nil ? "Pulsa Revisar para ver la carpeta y el comando completo.":ticket.detail
        }
        let chatOnly = !chatAsk.isEmpty && t==nil && events?.flags.isEmpty==true && events?.ready==true
        if chatOnly && events?.outbox.isEmpty==true{badge.stringValue="Pregunta en el chat · No es una autorización";summary=chatAsk}
        info.stringValue=summary.isEmpty ? "Los mensajes se envían a Codex solo tras revisarlos.":summary
        let key=chatOnly ? chatAsk : (t?.token.uuidString ?? events?.flags.joined() ?? "")
        if !hands && !key.isEmpty && key != lastNotice {NSSound.beep();NSApp.requestUserAttention(.informationalRequest)}
        lastNotice=key
    }
    func eventText()->String{
        guard let e=events,e.ready else{return "No tengo conexión en vivo. Pulsa conectar para comprobarlo."}
        if let t=e.tickets.first{
            if t.sent{return "Ya respondimos. Falta confirmar el cierre en Codex."}
            if t.question != nil{return "Codex pregunta lo siguiente. "+t.detail+(t.options.isEmpty ? "" : " Opciones. "+t.options.joined(separator:", ").replacingOccurrences(of:" (Recommended)",with:""))}
            return "Codex pide permiso para ejecutar un comando. Pulsa revisar para decidir."
        }
        if !e.flags.isEmpty{return e.label}
        if !chatAsk.isEmpty{return "Sin solicitud formal. En el chat Codex preguntó: "+chatAsk}
        return "No detecto solicitudes activas en este canal."
    }
    @objc func connectLive(){
        if wire != nil{disconnect();return}
        guard UUID(uuidString:chosen) != nil else{return}
        guard let c=try? Channel() else{badge.stringValue="Servicio local no disponible";return}
        let e=Events(chosen){[weak c] m in c?.send(m)}
        wire=c;events=e
        e.notify={[weak self] in self?.updateLive()}
        c.listener={[weak self,weak e] m in
            guard let self,let e,self.events===e else{return}
            if let m{e.receive(m)}else if !e.ended{e.finish("Conexión perdida. Revisa Codex.")}
            if e.ended{self.evictPrefix();c.stop();c.listener=nil;self.wire=nil;self.updateLive()}
        }
        updateLive();c.run()
        DispatchQueue.main.asyncAfter(deadline:.now()+9){[weak self,weak e] in
            guard let self,let e,self.events===e,!e.ready,!e.ended else{return}
            self.disconnect();self.badge.stringValue="Sin respuesta del servicio local"
        }
    }
    func reviewBox(_ title:String,_ detail:String)->NSAlert{
        let a=NSAlert()
        a.messageText=title
        a.informativeText=(sessions.selectedItem?.title ?? "")+"\n"+chosen+"\n\n"+detail
        a.addButton(withTitle:"Cancelar")
        return a
    }
    @objc func reviewLive(){
        guard let e=events,e.ready,let t=e.tickets.first,!t.sent else{return}
        pause()
        if t.question != nil {
            compose(e,t)
            return
        }
        let a=reviewBox("¿Permitir este comando una vez?",t.detail)
        a.alertStyle = .warning
        a.buttons.first?.title="Volver"
        a.addButton(withTitle:t.negative=="cancel" ? "Cancelar turno":"Rechazar")
        a.addButton(withTitle:"Aprobar una vez")
        let choice=a.runModal()
        guard events===e else{return}
        if choice == .alertSecondButtonReturn {e.respond(t.token,t.negative)}
        if choice == .alertThirdButtonReturn {e.respond(t.token,"accept")}
    }
    @objc func requestLive(){
        guard let e=events,e.ready else{return}
        pause()
        if !e.queuedID.isEmpty{
            let id=e.queuedID
            let dialog=reviewBox("¿Iniciar esta petición en cola?",e.lastQueued)
            dialog.addButton(withTitle:"Iniciar")
            if dialog.runModal() == .alertSecondButtonReturn && events===e {e.startQueued(id)}
            return
        }
        compose(e,nil)
    }
    func compose(_ e:Events,_ t:Ticket?){
        let a=reviewBox(t==nil ? "Nueva petición a Codex":"Responder a Codex",t?.detail ?? "La sesión puede ejecutar la petición con sus permisos actuales.")
        let field=NSTextField(frame:NSRect(x:0,y:0,width:390,height:80))
        field.stringValue=latest;field.cell?.wraps=true
        let menu=NSPopUpButton(frame:NSRect(x:0,y:0,width:390,height:30))
        let options=t?.options ?? []
        if options.isEmpty{a.accessoryView=field;a.window.initialFirstResponder=field}
        else{menu.addItems(withTitles:options);menu.select(nil);if let i=suggestedOption(latest,options){menu.selectItem(at:i)};a.accessoryView=menu}
        a.addButton(withTitle:"Continuar")
        guard a.runModal() == .alertSecondButtonReturn,events===e else{return}
        let text=(options.isEmpty ? field.stringValue:menu.selectedItem?.title ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty,text.count<=1000 else{info.stringValue="Elige una respuesta o escribe hasta mil caracteres.";return}
        if t==nil && (text==e.lastQueued || !e.queuedID.isEmpty){info.stringValue="Petición repetida. Comprueba la cola.";return}
        let confirm=reviewBox(t==nil ? "¿Poner en cola en Codex?":"¿Enviar esta respuesta?",(t.map{$0.detail+"\n\n"} ?? "")+text)
        confirm.addButton(withTitle:"Enviar")
        guard confirm.runModal() == .alertSecondButtonReturn,events===e else{return}
        if let t{e.respond(t.token,text)}else{
            guard e.ready,e.flags.isEmpty,e.tickets.isEmpty,e.queuedID.isEmpty else{return}
            e.queue(text)
        }
        capture("")
    }
    enum Act {
        case link(Int,String),order(String),approve(UUID),ask(UUID),answer(UUID,String),start(String)
    }
    struct Pending {
        let action:Act
        let session:String
        let owner:Events?
        let deadline:Double
    }
    var ackDue:Double?
    var hands=false {didSet{syncPump()}}
    var announcing=false, completedAudio=false
    var nextAction:Act?, captured:Pending?
    var armed:Pending? {didSet{syncPump()}}
    // An unlinked session can still have an outstanding voice confirmation.
    private func syncPump(){
        guard space == .codex,!closed,!paused,!finished,hands || armed != nil else{
            pump?.invalidate();pump=nil
            return
        }
        if pump==nil {
            pump=Timer.scheduledTimer(withTimeInterval:0.18,repeats:true){[weak self] _ in self?.tickHands()}
        }
    }
    var lastTicket:UUID?,previousLive="",silentUntil=0.0
    var pump:Timer?
    var clock:Double { ProcessInfo.processInfo.systemUptime }
    func resetVoice(){
        ackDue=nil;hands=false;lastTicket=nil;previousLive="";nextAction=nil;armed=nil;captured=nil
        silentUntil=clock+0.45
    }
    func speakLocal(_ line:String,_ action:Act?=nil){
        guard !paused,!busy,!finished,rec != nil,!gate.active,count<limit else{return}
        nextAction=action;armed=nil;captured=nil;announcing=true;completedAudio=false
        busy=true;discard=false;completed=false;forget=false;queued=nil
        reject.isEnabled=false;answer.stringValue=line.hasPrefix("\u{1e}") ? "Preparando el resultado de Codex…":line
        gate=Endpoint();status.stringValue="Lola · Escucha la solicitud"
        receive(Data(line.utf8))
    }
    func stillValid(_ a:Act)->Bool{
        if case let .link(i,id)=a {return sessions.item(at:i)?.representedObject as? String==id}
        guard hands,let e=events,e.ready,e.thread==chosen else{return false}
        let t=e.tickets.first
        switch a{
        case .approve(let token),.ask(let token),.answer(let token,_):return t?.token==token && t?.sent==false
        case .order:return t==nil && e.flags.isEmpty && e.outbox.isEmpty && e.queuedID.isEmpty && e.starting.isEmpty
        case .start(let key):return t==nil && e.flags.isEmpty && e.activeTurn==nil && e.queuedID==key
        default:return false
        }
    }
    func current(_ p:Pending)->Bool {
        !paused && !finished && p.session==chosen && p.owner===events && clock<=p.deadline && stillValid(p.action)
    }
    func spokenDone(){
        announcing=false;silentUntil=clock+0.45;gate=Endpoint();selectPause()
        defer{nextAction=nil}
        if !paused {status.stringValue="● Escuchando"}
        guard completedAudio,!discard,!paused,!finished,let a=nextAction,stillValid(a) else{return}
        armed=Pending(action:a,session:chosen,owner:events,deadline:silentUntil+12)
        status.stringValue="Responde después de la pausa · 12 segundos"
    }
    func tickHands(){
        guard space == .codex,!closed else{return}
        guard !paused,!finished,mode.indexOfSelectedItem==0,!busy,!gate.active,rec?.playing==false,clock>=silentUntil else{return}
        if let p=armed{
            if current(p){return}
            armed=nil;gate=Endpoint();speakLocal("La confirmación venció. No se envió nada.");return
        }
        guard hands,let e=events else{return}
        if !e.ready {
            if e.ended {hands=false;speakLocal("No pude mantener la conexión. Abre la sesión en Codex.")}
            return
        }
        if let note=e.reportReady,e.tickets.isEmpty,e.flags.isEmpty {
            e.reportReady=nil;ackDue=nil
            if e.receipt=="Petición interrumpida" || e.receipt=="Falló el turno de tu petición" {speakLocal(e.receipt);return}
            guard canRead(note),let payload=try? JSONSerialization.data(withJSONObject:["order":e.lastQueued,"text":note]),payload.count<4000 else{
                speakLocal("Codex respondió. Revisa los detalles en la sesión.");return
            }
            speakLocal("\u{1e}"+String(decoding:payload,as:UTF8.self));return
        }
        if let due=ackDue {
            if e.receipt=="Codex recibió la petición" || e.receipt=="Codex inició la petición" || e.receipt=="Turno de tu petición finalizado" {
                ackDue=nil;speakLocal("Codex recibió tu petición.");return
            }
            if clock>=due{
                ackDue=nil
                if !e.queuedID.isEmpty {speakLocal("En cola. Puedes decir inicia la petición.")}
                else{speakLocal("No pude confirmar la recepción. Comprueba la sesión antes de repetir.")}
                return
            }
        }
        if let t=e.tickets.first,!t.sent{
            if t.token==lastTicket{return}
            lastTicket=t.token
            if t.question != nil{
                let line=eventText()
                guard line.count<=430,canRead(line) else{speakLocal("Hay una pregunta larga o privada. Revísala en Codex.");return}
                speakLocal(line+". ¿Qué respondes?",.ask(t.token))
            }else if let info=spokenCommand(t.detail){
                let no=t.negative=="cancel" ? "Si rechazas, se cancela el turno." : ""
                speakLocal("Codex solicita permiso para "+info+". "+no+" ¿Lo autorizas una sola vez?",.approve(t.token))
            }else{speakLocal("El comando requiere revisión en pantalla. Puedes decir no para rechazarlo.",.approve(t.token))}
            return
        }
        let flag=e.flags.joined()
        if !flag.isEmpty {
            if previousLive != flag{previousLive=flag;speakLocal(e.label)}
            return
        }
        if previousLive != "online"{previousLive="online";speakLocal("Sesión conectada. Manos libres activo.")}
    }
    func voiceReply(_ p:Pending,_ words:String){
        guard current(p) else{speakLocal("La solicitud cambió. No se envió nada.");return}
        let value=voiceKey(words)
        if value=="repite" || value=="repite la solicitud" {lastTicket=nil;if events?.tickets.isEmpty != false{speakLocal("Repite tu instrucción para empezar de nuevo.")};return}
        if value=="cancelar" || value=="cancela" {speakLocal("Dejé la solicitud sin responder.");return}
        if case let .ask(token)=p.action,let t=events?.tickets.first {
            let answer:String
            if t.options.isEmpty{answer=words}
            else if let i=suggestedOption(words,t.options){answer=t.options[i]}
            else{speakLocal("No reconocí la opción. Elige una de las indicadas.",p.action);return}
            guard canRead(answer),answer.count<=240 else{speakLocal("No leí la respuesta. Revísala en pantalla.");return}
            speakLocal("Voy a responder: "+answer+". ¿Confirmas?",.answer(token,answer));return
        }
        guard let yes=voiceDecision(words) else{
            speakLocal("No entendí la decisión. No envié nada. Di repite la solicitud si quieres volver a oírla.");return
        }
        if case let .approve(token)=p.action,let e=events,let ticket=e.tickets.first{
            guard !yes || spokenCommand(ticket.detail) != nil else{speakLocal("Este permiso necesita revisión en pantalla. No lo aprobé.");return}
            e.respond(token,yes ? "accept":ticket.negative)
            speakLocal(yes ? "Envié la aprobación puntual." : "Envié el rechazo.");return
        }
        guard yes else{speakLocal("Cancelado.");return}
        switch p.action {
        case let .link(i,_):
            sessions.selectItem(at:i);selectSession();hands=true;connectLive()
        case let .order(s):
            guard let e=events,e.lastQueued != s else{speakLocal("Esa petición ya se envió.");return}
            ackDue=clock+3;e.queue(s);status.stringValue="Esperando confirmación de Codex…"
        case let .answer(token,s):events?.respond(token,s);speakLocal("Respuesta enviada.")
        case let .start(id):events?.startQueued(id);speakLocal("Pedí iniciar la petición.")
        default:break
        }
    }
    func voiceControl(_ words:String){
        let key=voiceKey(words).replacingOccurrences(of:"^lola[, ]+",with:"",options:.regularExpression)
        if key.hasPrefix("desconect") || key=="desactivar manos libres" {disconnect();speakLocal("Desconectada.");return}
        if key=="sesiones" || key=="lista de sesiones" {
            var list=[String]()
            for i in 1..<min(sessions.numberOfItems,4){
                if let title=sessions.item(at:i)?.title,canRead(title){list.append("Sesión "+String(i)+". "+shortName(title))}
            }
            speakLocal(list.isEmpty ? "No tengo sesiones para leer.":list.joined(separator:". "));return
        }
        if key.hasPrefix("conect") || key=="activar manos libres" {
            let names=["uno","dos","tres","cuatro","cinco","seis","siete","ocho","nueve","diez"]
            let end=String(key.split(separator:" ").last ?? "")
            let i=Int(end) ?? names.firstIndex(of:end).map{$0+1} ?? (end=="una" ? 1:sessions.indexOfSelectedItem)
            guard i>0,i<sessions.numberOfItems,let item=sessions.item(at:i),let id=item.representedObject as? String,canRead(item.title) else{speakLocal("Di conecta sesión uno, o el número que prefieras.");return}
            speakLocal("Sesión "+String(i)+". "+shortName(item.title)+". ¿Activo el control por voz?",.link(i,id));return
        }
        guard hands,let e=events,e.ready else{speakLocal("Di conecta sesión uno, o el número de la sesión.");return}
        if key=="repite la solicitud"{lastTicket=nil;if e.tickets.isEmpty{speakLocal(eventText())};return}
        if key=="inicia la petición" || key=="inicia la peticion" {
            if !e.queuedID.isEmpty && e.activeTurn==nil{speakLocal("¿Inicio esta petición? "+e.lastQueued,.start(e.queuedID))}
            else{speakLocal("No hay una petición detenida que pueda iniciar.")};return
        }
        if let draft=voiceDraft(words),stillValid(.order(draft)){
            speakLocal("A Codex le enviaré: "+draft+" ¿Confirmas?",.order(draft));return
        }
        speakLocal("No envié nada. No hay una confirmación válida.")
    }
    let status=NSTextField(wrappingLabelWithString:"Preparando los modelos locales…")
    let question=NSTextField(wrappingLabelWithString:"Habla y haz una pausa. Puedes interrumpirme con tu voz.")
    let answer=NSTextField(wrappingLabelWithString:"No se envía nada automáticamente.")
    private var answerPane:NSScrollView?
    private func presentAnswer(_ text:String){
        answer.stringValue=text
        guard let pane=answerPane else{return}
        let width=max(120,pane.contentSize.width-14)
        let height=answer.cell?.cellSize(forBounds:NSRect(x:0,y:0,width:width,height:1000000)).height ?? 110
        answer.setFrameSize(NSSize(width:width,height:max(pane.contentSize.height,ceil(height)+4)))
        pane.contentView.scroll(to:NSPoint(x:0,y:answer.isFlipped ? 0:max(0,answer.frame.height-pane.contentSize.height)))
        pane.reflectScrolledClipView(pane.contentView)
    }
    let button=NSButton(title:"Pausar micrófono",target:nil,action:nil)
    let meter=NSTextField(labelWithString:"Sin señal todavía")
    let mode=NSPopUpButton(frame:NSRect(x:28,y:369,width:260,height:30))
    let timing=NSPopUpButton(frame:NSRect(x:300,y:369,width:192,height:30))
    var lastSample=0.0, lastMeter=0.0, peak=0, highest=0
    var watchdog:Timer?
    var rec:AudioDevice?
    #if TESTING
    var syntheticInput=true
    var onTestTurn:((Data)->Void)?
    var onTestInterruption:((TurnVerdict,TurnVerdict,Int)->Void)?
    #endif
    var count=0
    func mount() {
        window.title="Lola · "+space.label
        window.isRestorable=false
        let title=NSTextField(labelWithString:space == .codex ? "Lola · Codex":(space == .personal ? "Asistente personal":"Dictado local"))
        title.font = .systemFont(ofSize:24,weight:.semibold)
        question.textColor = .secondaryLabelColor
        answer.font = .systemFont(ofSize:16,weight:.medium)
        answer.isSelectable=true
        status.textColor = .secondaryLabelColor
        button.target=self;button.action=#selector(tap);button.controlSize = .large
        button.keyEquivalent="\r";button.isEnabled=false
        for (v,y,h) in [(title,324,38),(question,233,78),(answer,121,110),(status,73,45),(button,22,46)] as [(NSView,Int,Int)] {
            v.frame=NSRect(x:28,y:y,width:464,height:h)
            window.contentView!.addSubview(v)
        }
        meter.frame=NSRect(x:27,y:69,width:465,height:19)
        meter.font = .monospacedDigitSystemFont(ofSize:12,weight:.regular)
        meter.textColor = .secondaryLabelColor
        window.contentView!.addSubview(meter)
        mode.addItems(withTitles:["Conversar con voz","Respuesta escrita","Dictado sin asistente"])
        timing.addItems(withTitles:["Pausa normal","Pausa corta","Pausa larga"])
        if space == .personal {
            timing.addItem(withTitle:"Pausa adaptativa")
            timing.selectItem(at:3)
            setupEviction()
        }
        for choice in [mode,timing] {
            choice.target=self;choice.action=#selector(change(_:));choice.isEnabled=false
            window.contentView!.addSubview(choice)
        }
        reject.target=self;reject.action=#selector(forgetTurn)
        reject.frame=NSRect(x:325,y:328,width:166,height:32)
        reject.isEnabled=false
        window.contentView!.addSubview(reject)
        let clear=NSButton(title:"Limpiar pantalla",target:self,action:#selector(clearContext))
        clear.frame=NSRect(x:346,y:22,width:146,height:46)
        button.frame=NSRect(x:28,y:22,width:310,height:46)
        window.contentView!.addSubview(clear)
        if space == .codex {setupSessions();setupEvents()}
        if space == .dictation {
            mode.selectItem(at:2);mode.isEnabled=false
            question.stringValue="Habla y haz una pausa para ver el texto."
            answer.stringValue="Se conserva solo la última intervención en pantalla."
            copyButton.target=self;copyButton.action=#selector(copyWords)
            copyButton.frame=NSRect(x:326,y:326,width:164,height:33)
            copyButton.isEnabled=false;reject.isHidden=true
            window.contentView!.addSubview(copyButton)
        }
        if space == .personal {
            question.isSelectable=true
            let pane=NSScrollView(frame:answer.frame)
            pane.hasVerticalScroller=true;pane.autohidesScrollers=true
            pane.drawsBackground=false;pane.borderType = .noBorder
            answer.removeFromSuperview()
            answer.frame.origin = .zero
            answer.maximumNumberOfLines=0
            answer.lineBreakMode = .byWordWrapping
            pane.documentView=answer
            window.contentView!.addSubview(pane)
            answerPane=pane
            presentAnswer("Conversación local · Elige voz o texto.")
        }
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline:.now()+1800) { [weak self] in self?.finished=true;self?.pause("Sesión terminada · Vuelve a entrar al modo.") }
        receive(nil)
    }
    let reject=NSButton(title:"Descartar turno",target:nil,action:nil)
    var forget=false
    @objc func forgetTurn() {
        guard busy,reject.isEnabled,!discard,!paused else{return}
        reject.isEnabled=false
        held=nil;forget=true;discard=true;queued=nil
        rec?.interrupt()
        question.stringValue=""
        presentAnswer("");capture("")
        status.stringValue="Descartando turno…"
        dropPending()
    }
    @objc func clearContext() {
        pause("En pausa · Contexto borrado")
        question.stringValue="Pulsa Reanudar para conversar."
        presentAnswer("");capture("")
        resetPending=true
        resetIfIdle()
    }
    var resetPending=false
    func resetIfIdle() {
        if space == .dictation{resetPending=false;return}
        guard resetPending,!busy,!finished,let stream else{return}
        do {
            try stream.input.write(contentsOf:Data(count:4))
            resetPending=false
        } catch {finished=true;pause("Vuelve a entrar al modo.")}
    }
    @objc func change(_ sender:NSPopUpButton) {
        if sender === timing {
            selectPause()
            return
        }
        resetPending=true
        resetIfIdle()
        pause("Modo actualizado · Pulsa Reanudar para escuchar")
        question.stringValue="El cambio de modo reinicia el contexto."
        presentAnswer(mode.indexOfSelectedItem==2 ? "Solo se mostrará la última intervención, sin responder ni guardar audio." : "Di una frase y haz una pausa.")
    }
    func receive(_ audio:Data?,recognized:String?=nil) {
        let session=chosen,event=space == .codex ? eventText():""
        let selected=announcing ? 3 : (captured != nil ? 2 : mode.indexOfSelectedItem)
        guard !closed else{return}
        if let dictation {
            io.async{[weak self] in
                do{
                    if let audio {
                        let words=try dictation.recognize(audio)
                        let msg=Message(ready:nil,segment:nil,drained:nil,done:true,question:words,answer:"",error:words==nil ? "No reconocí voz.":nil,pcm:nil,query:nil)
                        DispatchQueue.main.async{[weak self] in self?.show(msg)}
                    }else{
                        try dictation.start()
                        let ready=Message(ready:true,segment:nil,drained:nil,done:nil,question:nil,answer:nil,error:nil,pcm:nil,query:nil)
                        DispatchQueue.main.async{[weak self] in self?.show(ready)}
                    }
                }catch{DispatchQueue.main.async{[weak self] in self?.failure()}}
            }
            return
        }
        guard let stream else{failure();return}
        let isCodex=space == .codex
        let personal=space == .personal
        io.async{[weak self] in
            do{
                if let audio {
                    if personal {
                        guard (0...2).contains(selected) else{throw BridgeError.invalid}
                        // Reuse the pinned local dictation helper. Drop it before generation.
                        let text:String
                        if let recognized {text=recognized} else {
                            let reader=Dictation(Access.assets)
                            defer{reader.stop()}
                            try reader.start()
                            text=try reader.recognize(audio) ?? ""
                        }
                        if text.utf8.count>2048 || text.unicodeScalars.count>512 {
                            let error=Message(ready:nil,segment:nil,drained:nil,done:true,question:nil,answer:nil,error:"Repite una frase más corta.",pcm:nil,query:nil)
                            DispatchQueue.main.async{[weak self] in self?.show(error)}
                            return
                        }
                        try stream.input.write(contentsOf:packet(Data(text.utf8),selected,personalText:true))
                    } else {
                        try stream.input.write(contentsOf:packet(audio,selected))
                    }
                }
                var msg=try stream.readMessage()
                if msg.query=="transcript" {
                    guard isCodex else{throw BridgeError.invalid}
                    let payload:Data?=DispatchQueue.main.sync{
                        guard let self,!self.closed,session==self.chosen else{return nil}
                        var live=self.events?.snapshot() ?? [:]
                        if let e=self.events {
                            live["event"]=self.eventText()
                            if self.hands && e.ready && (e.activeTurn != nil || e.lastStatus=="active"){
                                e.watching=true;live["watch"]="yes"
                            }
                        }
                        return transcript(session,event,live)
                    }
                    guard let payload else{throw BridgeError.invalid}
                    try stream.input.write(contentsOf:payload)
                    msg=try stream.readMessage()
                }
                let result=msg
                DispatchQueue.main.async{[weak self] in self?.show(result)}
            }catch{DispatchQueue.main.async{[weak self] in self?.failure()}}
        }
    }
    func failure(){
        guard !closed else{return}
        finished=true;pause("Motor detenido · Vuelve a entrar al modo.")
    }
    var waiting:Message?
    var completed=false
    func acknowledge(_ ok:Bool) {
        guard !closed,let stream else{return}
        do {
            try stream.input.write(contentsOf:Data([ok ? 49 : (forget ? 68 : 48)]))
            receive(nil)
        } catch {finished=true;pause("Sesión terminada.")}
    }
    func dropPending() {
        if waiting != nil {waiting=nil;acknowledge(false)}
    }
    var gate=Endpoint()
    var busy=false, discard=false, paused=true, finished=false
    var queued:Data?
    var generation=0
    func pause(_ statusText:String="En pausa · Micrófono apagado") {
        held=nil;resetVoice();generation+=1;pump?.invalidate();pump=nil
        paused=true
        requestLevel(constrained ? 3 : 2)
        watchdog?.invalidate();watchdog=nil
        meter.stringValue="Micrófono apagado"
        rec?.stop();rec=nil
        gate=Endpoint();queued=nil;preview=nil
        reject.isEnabled=false;discard=busy;dropPending()
        status.stringValue=statusText
        button.title="Reanudar";button.isEnabled = !finished && count<limit
    }
    @objc func tap() {
        if paused {listen()} else {pause()}
    }
    func listen() {
        guard !closed,!finished,count<limit,window.isVisible,!window.isMiniaturized,!NSApp.isHidden else{return}
        selectPause()
        paused=false;generation+=1
        let id=generation
        button.isEnabled=true;button.title="Pausar micrófono"
        status.stringValue="Preparando el micrófono…"
        AVCaptureDevice.requestAccess(for:.audio) { [self] allowed in
            DispatchQueue.main.async {
                guard self.generation==id,!self.paused else{return}
                guard allowed else {self.pause("Autoriza Lola en Ajustes del Sistema → Privacidad y seguridad → Micrófono.");return}
                let r:AudioDevice=self.useApple ? Recording():ClassicRecording()
                r.onData={ [weak self] data in self?.process(data) }
                do {try r.start()} catch {r.stop();self.pause("No pude activar el audio. Revisa la entrada y salida de sonido.");return}
                self.rec=r
                self.syncPump()
                self.anticipateSpeech()
                self.lastSample=ProcessInfo.processInfo.systemUptime
                self.peak=0;self.highest=0;self.lastMeter=0
                self.status.stringValue="Esperando señal del micrófono…"
                self.watchdog=Timer.scheduledTimer(withTimeInterval:1,repeats:true){ [weak self] _ in
                    guard let self else{return}
                    if ProcessInfo.processInfo.systemUptime-self.lastSample>3 {self.pause("No llega audio. Revisa el micrófono y pulsa Reanudar.")}
                }
            }
        }
    }
    // Only Personal speech can be held. Codex, dictation, confirmation and
    // meeting audio cannot enter this path.
    // Retained only through the active pause. Never use a partial transcript
    // for a different recording, a new turn, or an external action.
    private var preview:(audio:Data,text:String)?
    #if TESTING
    private(set) var reused=0
    #endif
    private lazy var turnCheck=TurnCheck()
    private var held:UUID?
    private var resumes=0
    private var adaptive:Bool {
        space == .personal && timing.indexOfSelectedItem==3 && mode.indexOfSelectedItem != 2 && !constrained
    }
    private func selectPause(){
        preview=nil
        gate.cancelExtension()
        gate.quietFrames=timing.indexOfSelectedItem==1 ? 10 : timing.indexOfSelectedItem==2 ? 23:14
    }
    private func considerPause(){
        guard adaptive,!busy,!paused,!finished,!closed,held==nil,armed==nil,captured==nil,
              let (id,audio)=gate.pauseSample() else{return}
        _=turnCheck.start(audio){[weak self] verdict,text in
            guard let self,self.adaptive,!self.closed,!self.finished,!self.paused,!self.busy,
                  self.gate.pauseID==id else{return}
            if verdict == .open {self.gate.extend(id)}
            if let text,!text.isEmpty {self.preview=(audio,text)}
        }
    }
    private func cancelPlayback(){
        held=nil
        rec?.interrupt()
        if busy {discard=true;reject.isEnabled=false}
        dropPending()
        queued=nil
    }
    private func holdPlayback(_ device:AudioDevice)->Bool {
        guard space == .personal,mode.indexOfSelectedItem==0,busy,!discard,!forget,!constrained,
              device.playing,!announcing,held==nil,count<limit,
              device.suspendPlayback() else{return false}
        let id=UUID()
        held=id
        status.stringValue="●  Te escucho…"
        DispatchQueue.main.asyncAfter(deadline:.now()+3.0){[weak self] in
            guard let self,self.held==id else{return}
            self.cancelPlayback()
            if !self.gate.active {self.readyForNext()}
        }
        return true
    }
    private func checkInterruption(_ audio:Data)->Bool {
        guard let id=held else{return false}
        let frames=gate.lastVoiceFrames
        // A full address such as “Lola, para por favor” can exceed one second.
        guard frames<=76 else{cancelPlayback();return false}
        let started=turnCheck.start(audio){[weak self] initial,text in
            guard let self,self.held==id,!self.paused,!self.closed,!self.finished,
                  !self.gate.active,let device=self.rec else{return}
            let verdict=TurnVerdict.interruption(initial,text,frames:frames,
                                                playing:self.answer.stringValue,question:self.latest)
            #if TESTING
            self.onTestInterruption?(initial,verdict,frames)
            #endif
            if verdict == .empty && self.resumes<3 && TurnVerdict.briefSound(audio,frames:frames) && !self.constrained && device.resumePlayback(){
                self.held=nil
                self.resumes+=1
                self.status.stringValue="●  Lola continúa · Habla para interrumpirla"
                if let next=self.waiting {self.waiting=nil;self.show(next)}
                return
            }
            self.cancelPlayback()
            if verdict == .speech || verdict == .open {
                if self.busy {self.queued=audio} else {self.submit(audio)}
            }else{
                self.status.stringValue=verdict == .stop ? "●  Me detuve · Te escucho" : "●  Respuesta detenida · Te escucho"
            }
        }
        if !started {
            cancelPlayback()
            status.stringValue="●  Respuesta detenida · Te escucho"
        }
        return true
    }
    func process(_ data:Data) {
        guard let r=rec,!paused else{return}
        guard !data.isEmpty else{return}
        lastSample=ProcessInfo.processInfo.systemUptime
        if lastMeter==0 {status.stringValue="●  Escuchando · Habla cuando quieras"}
        peak=max(peak,data.withUnsafeBytes { $0.bindMemory(to:Int16.self).reduce(0){max($0,abs(Int($1)))} })
        highest=max(peak,highest)
        if lastSample-lastMeter>0.18 {
            let db=Int(20*log10(Double(max(1,peak))/32768))
            let bars=min(14,max(0,(db+72)/4))
            let value=peak==0 ? "Silencio" : "\(db) dBFS"
            meter.stringValue="Entrada  "+String(repeating:"▮",count:bars)+String(repeating:"·",count:14-bars)+"  "+value+"   ·   Turnos  \(count)"
            meter.setAccessibilityHelp("Pico \(highest) · Turnos \(count)")
            lastMeter=lastSample;peak=0
        }
        if announcing || lastSample<silentUntil{return}
        let filtered=r.likelyEcho(data,lastSample) ? Data(count:data.count) : data
        let canHold=space == .personal && mode.indexOfSelectedItem==0 && busy && !discard &&
            !forget && !constrained && r.playing && held==nil && !announcing
        for event in gate.feed(filtered,playing:r.loudspeakerActive(lastSample),interruptible:canHold) {
            switch event {
            case .began:
                preview=nil
                if !busy{captured=armed;armed=nil;anticipateSpeech()}
                if holdPlayback(r){continue}
                cancelPlayback()
                if count>=limit {end();return}
                status.stringValue="●  Te escucho…"
            case .ended(let audio):
                defer{preview=nil}
                if checkInterruption(audio){continue}
                status.stringValue="●  Preparando respuesta · Puedes interrumpir"
                if busy {queued=audio} else {submit(audio)}
            }
        }
        if gate.pauseID==nil {preview=nil}
        if gate.active {considerPause()}
    }
    func submit(_ data:Data) {
        #if TESTING
        if let onTestTurn{onTestTurn(data);return}
        #endif
        status.stringValue="Consultando en la Mac…"
        capture("")
        guard count<limit else {end();return}
        #if LOLA_CLARITY_TRIAL
        // The interruption verdict has already been applied. Do not forward
        // the follow-up or consume a turn when the voice is masked by noise.
        if space == .personal && mode.indexOfSelectedItem != 2 && Clarity.lowContrast(data) {
            preview=nil
            reject.isEnabled=false
            question.stringValue="No distinguí bien tu voz del ruido."
            presentAnswer("Acércate al micrófono y repite la frase, por favor.")
            status.stringValue="●  Mucho ruido · Te escucho"
            return
        }
        #endif
        resumes=0;forget=false;reject.isEnabled=mode.indexOfSelectedItem==0
        busy=true;discard=false;completed=false;count+=1
        if space == .personal {
            let words = adaptive && preview?.audio == data ? preview?.text : nil
            #if TESTING
            if words != nil {reused+=1}
            #endif
            receive(data,recognized:words)
            return
        }
        var boosted=data
        let maxSample=data.withUnsafeBytes { $0.bindMemory(to:Int16.self).reduce(0){max($0,abs(Int($1)))} }
        let gain=min(8,12000/max(1,maxSample))
        if gain>1 {
            boosted.withUnsafeMutableBytes { raw in
                let x=raw.bindMemory(to:Int16.self)
                for i in x.indices {x[i]=Int16(clamping:Int(x[i])*gain)}
            }
        }
        receive(boosted)
    }
    func end() {
        finished=true
        pause("Fin de los turnos · Vuelve a entrar a este modo para seguir.")
    }
    func show(_ m:Message) {
        guard !closed else{return}
        if m.ready==true {
            if resetPending {resetIfIdle();mode.isEnabled=space != .dictation;timing.isEnabled=true;return}
            mode.isEnabled=space != .dictation;timing.isEnabled=true
            if !window.isVisible || window.isMiniaturized || NSApp.isHidden {pause()} else {
            #if TESTING
            if syntheticInput {pause("Preparado");return}
            #endif
            listen()
            }
            return
        }
        if held != nil && (m.drained==true || m.segment==true) {
            waiting=m
            return
        }
        if m.drained==true {
            guard !paused,!discard,!gate.active,let r=rec else {acknowledge(false);return}
            if r.playing {waiting=m;return}
            if announcing{completedAudio=true}
            reject.isEnabled=false
            acknowledge(true)
            return
        }
        if m.segment==true {
            guard !paused,!discard,!gate.active,let r=rec else {acknowledge(false);return}
            if r.inFlight>=3 {waiting=m;return}
            capture(m.question ?? "")
            question.stringValue="Tú  ·  "+(m.question ?? "")
            if answer.stringValue != m.answer {presentAnswer(m.answer ?? "")}
            status.stringValue="●  Lola está hablando · Habla para interrumpirla"
            guard let pcm=m.pcm.flatMap({Data(base64Encoded:$0)}),
                  r.play(pcm,done:{[weak self] in
                    guard let self,self.held==nil,!self.closed else{return}
                    if let next=self.waiting {self.waiting=nil;self.show(next)}
                    else if self.completed {self.readyForNext()}
                    else if self.rec?.playing==false {self.status.stringValue="●  Preparando la siguiente frase…"}
                  }) else {pause("Revisa la salida de sonido y pulsa Reanudar.");acknowledge(false);return}
            acknowledge(true)
            return
        }
        if held != nil {cancelPlayback()}
        reject.isEnabled=false;busy=false;completed=true;resetIfIdle();settlePrefix()
        if announcing{spokenDone();return}
        let decision=captured;captured=nil
        guard !paused,let r=rec else{return}
        if let next=queued {queued=nil;submit(next);return}
        if forget && !gate.active && m.error==nil {readyForNext();return}
        if discard && m.error==nil || gate.active {if count>=limit {end()};return}
        if count>=limit && m.error != nil {end();return}
        if let pending=decision{
            if let words=m.question{voiceReply(pending,words)}else{speakLocal("No reconocí una respuesta. No envié nada.")}
            return
        }
        if let error=m.error {status.stringValue="●  "+error;return}
        if let words=m.question {
            if space == .codex && mode.indexOfSelectedItem==0 && m.answer=="" {voiceControl(words);return}
            capture(words)
            question.stringValue=mode.indexOfSelectedItem==2 ? "Última intervención" : "Tú  ·  "+words
            presentAnswer(mode.indexOfSelectedItem==2 ? words : (m.answer ?? ""))
        }
        if !r.playing {readyForNext()}
    }
    func readyForNext() {
        if count>=limit {end()} else {status.stringValue="●  Escuchando · Habla cuando quieras"}
    }
}
