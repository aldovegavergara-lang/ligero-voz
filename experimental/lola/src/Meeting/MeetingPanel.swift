import AppKit
import AVFoundation

@MainActor final class MeetingPanel:NSObject {
    let w:NSWindow
    init(_ window:NSWindow){w=window}
    private(set) var closed=false
    let source=NSPopUpButton(frame:.zero)
    let reload=NSButton(title:"Actualizar",target:nil,action:nil)
    let local=NSButton(checkboxWithTitle:"Incluir mi micrófono con audio de Apple",target:nil,action:nil)
    let toggle=NSButton(title:"Iniciar escucha",target:nil,action:nil)
    let state=NSTextField(labelWithString:"En pausa")
    let detail=NSTextField(wrappingLabelWithString:"Recomendado para Meet en Chrome. Detén la escucha al salir de la reunión.")
    let output=NSTextView()
    var session:MeetingSession?
    let cloud=NSButton(checkboxWithTitle:"Consultar a Codex automáticamente durante esta reunión",target:nil,action:nil)
    let pin=NSButton(checkboxWithTitle:"Siempre visible",target:nil,action:nil)
    private var advisor:Advisor?
    private struct Row {
        let id:UUID, title:String, quote:String, kind:Finding
        var reply:Reply?
        var tint:NSColor{
            switch kind{
            case .issue,.both:return .systemOrange
            case .question:return .systemBlue
            case .action:return .systemGreen
            case .pending,.correction:return .systemPurple
            }
        }
    }
    private let scroll=NSScrollView()
    private let filter=NSSegmentedControl(labels:["Todo","Preguntas","Acciones","Pendientes","Fallas"],trackingMode:.selectOne,target:nil,action:nil)
    private let localOnly=NSButton(title:"Pasar a local",target:nil,action:nil)
    private let activity=NSTextField(labelWithString:"")
    private var setup=[NSView]()
    private var dirty=Set<UUID>()
    private var ranges=[UUID:NSRange]()
    private var rebuild=true
    private var offline=false
    private var selection=0
    private var rows=[Row]()
    private var painting=false
    var apps=[NSRunningApplication]()
    func mount(){
        w.title="Lola · Reuniones";w.isRestorable=false
        func add(_ v:NSView,_ x:Int,_ y:Int,_ width:Int,_ h:Int){
            v.frame=NSRect(x:x,y:y,width:width,height:h);w.contentView!.addSubview(v)
        }
        let title=NSTextField(labelWithString:"Asistente de reunión")
        title.font = .systemFont(ofSize:22,weight:.semibold)
        add(title,22,569,376,32);add(state,400,573,205,22);state.alignment = .right
        add(source,20,522,456,32);add(reload,480,522,130,32)
        reload.target=self;reload.action=#selector(refresh)
        let hint=NSTextField(wrappingLabelWithString:"Se escucha toda la aplicación, incluidas otras pestañas. Usa un navegador dedicado y avisa a los participantes. Comparte solo la pestaña de la reunión, no tu pantalla.")
        hint.textColor = .secondaryLabelColor
        add(hint,24,467,583,49);add(local,22,435,385,27)
        add(pin,453,435,162,27);pin.target=self;pin.action=#selector(pinChanged)
        add(cloud,22,405,584,26);cloud.state = .off;Access.advice=false
        let notice=NSTextField(wrappingLabelWithString:"Al activar Codex, los avisos en texto pueden salir de la Mac y procesarse en la nube. El filtro de datos sensibles es parcial. No se envía audio.")
        notice.textColor = .secondaryLabelColor
        add(notice,24,352,582,50)
        setup=[source,reload,hint,local,cloud,notice]
        add(filter,19,526,590,32)
        filter.segmentDistribution = .fillEqually
        filter.selectedSegment=0;filter.target=self;filter.action=#selector(filterChanged)
        add(activity,24,494,304,22)
        activity.textColor = .secondaryLabelColor;activity.font = .systemFont(ofSize:13,weight:.medium)
        add(localOnly,465,488,144,32)
        localOnly.target=self;localOnly.action=#selector(disconnect)
        add(scroll,24,83,582,263)
        scroll.hasVerticalScroller=true;scroll.borderType = .noBorder
        output.frame=NSRect(x:0,y:0,width:550,height:260)
        output.textContainer?.widthTracksTextView=true;output.autoresizingMask = .width
        output.isEditable=false;output.isSelectable=true;output.isRichText=false
        output.isAutomaticLinkDetectionEnabled=false;output.isAutomaticDataDetectionEnabled=false
        output.font = .systemFont(ofSize:15);output.textContainerInset=NSSize(width:12,height:12)
        output.isVerticallyResizable=true;output.maxSize=NSSize(width:582,height:CGFloat.greatestFiniteMagnitude)
        scroll.documentView=output
        add(detail,24,12,300,60)
        let clear=NSButton(title:"Limpiar",target:self,action:#selector(clear))
        add(clear,318,27,98,34);add(toggle,420,25,190,38)
        toggle.target=self;toggle.action=#selector(tap);toggle.controlSize = .large
        layout(false);refresh();w.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
    }
    @objc func refresh(){
        guard session==nil else{return}
        source.removeAllItems()
        source.addItem(withTitle:"Selecciona un navegador o una aplicación…")
        apps=NSWorkspace.shared.runningApplications.filter{$0.activationPolicy == .regular && $0.processIdentifier != getpid() && !$0.isTerminated}
        for a in apps {source.addItem(withTitle:"\(a.localizedName ?? "Aplicación") · \(a.processIdentifier)")}
    }
    @objc func pinChanged(){w.level=pin.state == .on ? .floating:.normal}
    private func layout(_ active:Bool){
        guard !closed else{return}
        setup.forEach{$0.isHidden=active}
        if active,let session,let app=NSRunningApplication(processIdentifier:session.pid){
            w.title="Lola · "+(app.localizedName ?? "Reunión")+(local.state == .on ? " · Micrófono activo":" · Solo audio de la app")
        }else{w.title="Lola · Reuniones"}
        filter.isHidden = !active;activity.isHidden = !active
        localOnly.isHidden = !active || cloud.state != .on
        pin.setFrameOrigin(NSPoint(x:active ? 308:453,y:active ? 491:435))
        scroll.frame.size.height=active ? 397:263
        output.minSize=NSSize(width:0,height:scroll.contentSize.height)
        output.sizeToFit()
    }
    private func matches(_ kind:Finding)->Bool{
        switch selection{
        case 1:return kind == .question || kind == .both
        case 2:return kind == .action
        case 3:return kind == .pending || kind == .correction
        case 4:return kind == .issue || kind == .both
        default:return true
        }
    }
    @objc func filterChanged(){
        selection=filter.selectedSegment;rebuild=true;render()
    }
    @objc func disconnect(){
        cloud.state = .off;Access.advice=false
        advisor?.stop();advisor=nil;offline=false
        localOnly.isHidden=true
        state.stringValue="● Solo local";render()
    }
    private func label(_ row:Row)->NSAttributedString{
        let text=NSMutableAttributedString()
        func line(_ s:String,_ size:CGFloat,_ weight:NSFont.Weight,_ color:NSColor){
            let style=NSMutableParagraphStyle()
            style.lineSpacing=2;style.paragraphSpacing=3
            text.append(NSAttributedString(string:s,attributes:[.font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:color,.paragraphStyle:style]))
        }
        line(row.title+"\n",13,.semibold,row.tint)
        line(row.quote,15,.regular,.labelColor)
        if let reply=row.reply {
            switch reply {
            case .streaming,.done:line("\n"+reply.line,16,.medium,.labelColor)
            case .offline,.busy:line("\n"+reply.line,14,.medium,.systemOrange)
            default:line("\n"+reply.line,14,.regular,.secondaryLabelColor)
            }
        }
        return text
    }
    private func render(){
        guard !painting else{return}
        painting=true
        DispatchQueue.main.asyncAfter(deadline:.now()+0.033){[weak self] in self?.paint()}
    }
    private func paint(){
        painting=false
        guard let storage=output.textStorage else{return}
        let follow=rebuild || (output.visibleRect.maxY>=output.bounds.maxY-24 && output.selectedRange().length==0)
        let visible=rows.filter{matches($0.kind)}
        let load=advisor?.load ?? 0
        let summary=selection==0 ? "\(rows.count) avisos":"\(visible.count) de \(rows.count) avisos"
        activity.stringValue=summary+(offline ? "   ·   Codex sin conexión":load>0 ? "   ·   \(load) en curso":"")
        storage.beginEditing()
        if rebuild{
            ranges.removeAll()
            storage.deleteCharacters(in:NSRange(location:0,length:storage.length))
        }
        var shift=0
        for row in visible{
            if var r=ranges[row.id]{
                r.location+=shift
                if dirty.contains(row.id){
                    let updated=label(row)
                    storage.replaceCharacters(in:r,with:updated)
                    shift+=updated.length-r.length;r.length=updated.length
                }
                ranges[row.id]=r
            }else{
                if storage.length>0{storage.append(NSAttributedString(string:"\n\n"))}
                let updated=label(row)
                ranges[row.id]=NSRange(location:storage.length,length:updated.length)
                storage.append(updated)
            }
        }
        storage.endEditing()
        if visible.isEmpty && session != nil{
            if storage.length==0{
                let info=selection==0 ? "Escuchando… Los avisos aparecerán aquí." : "Todavía no hay avisos en esta categoría."
                storage.setAttributedString(NSAttributedString(string:info,attributes:[.font:NSFont.systemFont(ofSize:15),.foregroundColor:NSColor.secondaryLabelColor]))
            }
        }
        rebuild=visible.isEmpty;dirty.removeAll(keepingCapacity:true)
        if follow{output.scrollToEndOfDocument(nil)}
    }
    private func prepareAdvisor(){
        guard !closed,Access.current == .meeting,cloud.state == .on,advisor==nil,session != nil else{return}
        Access.advice=true
        let a=Advisor{[weak self] key,reply in
            guard let self,let i=self.rows.firstIndex(where:{$0.id==key}) else{return}
            self.rows[i].reply=reply;self.dirty.insert(key);self.render()
        }
        a.unavailable={ [weak self] in
            guard let self else{return}
            Access.advice=false;self.offline=true;self.state.stringValue="● Solo local";self.localOnly.title="Reconectar"
            self.localOnly.action=#selector(self.reconnect);self.render()
        }
        advisor=a;a.prepare()
    }
    @objc func reconnect(){
        guard session != nil,offline else{return}
        advisor=nil;offline=false
        localOnly.title="Pasar a local";localOnly.action=#selector(disconnect)
        state.stringValue="● Audio + Codex";prepareAdvisor();render()
    }
    private func addFinding(_ channel:String,_ kind:Finding,_ text:String,_ t:Int){
        let id=UUID()
        let title=String(format:"%02d:%02d",t/60,t%60)+"  ·  "+channel+"  ·  "+kind.rawValue
        rows.append(Row(id:id,title:title,quote:text,kind:kind))
        if rows.count>50{rows.removeFirst();rebuild=true}
        if offline {
            rows[rows.count-1].reply = .offline
        }else if cloud.state == .on{
            prepareAdvisor()
            advisor?.submit(id,kind,text)
        }
        render()
    }
    @objc func clear(){
        advisor?.stop();advisor=nil;Access.advice=false
        session?.resetFindings()
        rows.removeAll();ranges.removeAll();dirty.removeAll();rebuild=true
        selection=0;filter.selectedSegment=0;output.string=""
        if session != nil{
            if offline{disconnect()}
            offline=false;localOnly.title="Pasar a local";localOnly.action=#selector(disconnect)
            state.stringValue=cloud.state == .on ? "● Audio + Codex":"● Solo local"
            render()
        }
    }
    func update(_ active:Bool){
        cloud.isEnabled = !active
        if !active{
            advisor?.stop();advisor=nil;cloud.state = .off;Access.advice=false;offline=false
            selection=0;filter.selectedSegment=0;rebuild=true;render()
        }
        source.isEnabled = !active;local.isEnabled = !active;reload.isEnabled = !active
        toggle.title=active ? "Detener":"Iniciar escucha"
        state.stringValue=active ? (cloud.state == .on && !offline ? "● Audio + Codex":"● Solo local"):"En pausa"
        state.textColor=active ? .systemRed:.secondaryLabelColor
        localOnly.title="Pasar a local";localOnly.action=#selector(disconnect)
        layout(active)
        if active{render()}
    }
    @objc func tap(){
        guard !closed else{return}
        if let session {session.stop("Escucha detenida. Puedes limpiar los avisos.");return}
        let i=source.indexOfSelectedItem-1
        guard apps.indices.contains(i),!apps[i].isTerminated else{detail.stringValue="Selecciona una aplicación activa.";return}
        guard MeetingSession.requiresTap(apps[i].bundleIdentifier) || CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else{
            detail.stringValue="Autoriza la grabación de pantalla y audio del sistema en Privacidad y seguridad. Luego vuelve a abrir Lola.";return
        }
        clear()
        let root=Access.assets
        let s=MeetingSession(pid:apps[i].processIdentifier,folder:root)
        s.onLine={ [weak self] channel,kind,text,t in
            self?.addFinding(channel,kind,text,t)
        }
        s.onClose={ [weak self] message in self?.session=nil;self?.update(false);self?.detail.stringValue=message }
        s.onStatus={ [weak self] message in self?.detail.stringValue=message }
        session=s;update(true);state.stringValue="Preparando…";detail.stringValue="Abriendo el audio seleccionado…"
        Task { @MainActor in
            do {try await s.start(includeLocal:local.state == .on);if !closed && session === s {update(true);prepareAdvisor()}}
            catch{s.stop("No se pudo iniciar. Verifica los permisos, la aplicación y los modelos.")}
        }
    }
    func close(){
        closed=true
        session?.stop("Fin")
        clear()
        w.level = .normal
    }
}
