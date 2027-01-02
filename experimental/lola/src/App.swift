import AppKit
import AVFoundation

@MainActor final class Lola:NSObject,NSApplicationDelegate,NSWindowDelegate{
    let window=NSWindow(contentRect:.init(x:0,y:0,width:590,height:560),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
    let service:EngineService
    private(set) var voice:VoicePanel?
    private(set) var meeting:MeetingPanel?
    private(set) var space=Workspace.home
    private var switching=false,exiting=false
    private let apple=NSButton(checkboxWithTitle:"Procesamiento de voz de Apple",target:nil,action:nil)
    init(_ service:EngineService){self.service=service}
    func applicationDidFinishLaunching(_ note:Notification){
        window.delegate=self;window.isReleasedWhenClosed=false;window.isRestorable=false
        menu()
        show(.home)
    }
    private func menu(){
        let bar=NSMenu()
        let app=NSMenu(title:"Lola")
        bar.addItem(withTitle:"",action:nil,keyEquivalent:"").submenu=app
        app.addItem(withTitle:"Ocultar Lola",action:#selector(NSApp.hide(_:)),keyEquivalent:"h")
        app.addItem(withTitle:"Cerrar ventana",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        app.addItem(withTitle:"Salir de Lola",action:#selector(NSApp.terminate(_:)),keyEquivalent:"q")
        let modes=NSMenu(title:"Modos")
        bar.addItem(withTitle:"",action:nil,keyEquivalent:"").submenu=modes
        for m in Workspace.allCases{
            let item=modes.addItem(withTitle:m.label,action:#selector(go(_:)),keyEquivalent:String(m.rawValue))
            item.tag=m.rawValue;item.target=self
        }
        let edit=NSMenu(title:"Edición")
        bar.addItem(withTitle:"",action:nil,keyEquivalent:"").submenu=edit
        for (title,action,key) in [("Cortar","cut:","x"),("Copiar","copy:","c"),("Pegar","paste:","v"),("Seleccionar todo","selectAll:","a")]{
            edit.addItem(withTitle:title,action:Selector((action)),keyEquivalent:key)
        }
        NSApp.mainMenu=bar
    }
    @objc func go(_ sender:AnyObject){
        let tag=(sender as? NSMenuItem)?.tag ?? (sender as? NSButton)?.tag ?? -1
        if let next=Workspace(rawValue:tag){show(next)}
    }
    @objc func switchMode(_ sender:NSSegmentedControl){
        if let next=Workspace(rawValue:sender.selectedSegment){show(next)}
    }
    private func title(_ s:String,_ y:Int,_ height:Int,_ size:CGFloat,_ bold:Bool=false){
        let text=NSTextField(wrappingLabelWithString:s)
        text.font = .systemFont(ofSize:size,weight:bold ? .semibold:.regular)
        text.textColor=bold ? .labelColor:.secondaryLabelColor
        text.frame=NSRect(x:30,y:y,width:532,height:height)
        window.contentView?.addSubview(text)
    }
    private func home(_ error:String?=nil){
        window.title="Lola"
        title("Lola",493,44,32,true)
        title(error ?? "Elige un modo. Al cambiar, se detiene la escucha y se borra el contexto.",450,37,14)
        for item in Workspace.allCases.dropFirst(){
            window.contentView?.addSubview(ModeButton(item,453-item.rawValue*81,self,#selector(go(_:))))
        }
        apple.frame=NSRect(x:29,y:86,width:525,height:26)
        window.contentView?.addSubview(apple)
        title("Personal, Codex y Dictado activan el micrófono al entrar. Reuniones empieza en pausa. Codex puede enviar texto a la nube.",20,52,13)
    }
    private func reset(_ target:Workspace){
        let size:NSSize
        switch target {
        case .home:size=NSSize(width:590,height:560)
        case .personal,.dictation:size=NSSize(width:520,height:464)
        case .codex:size=NSSize(width:520,height:746)
        case .meeting:size=NSSize(width:630,height:680)
        }
        window.contentView=NSView()
        window.setContentSize(size)
        window.level = .normal
        if target != .home{
            let nav=NSSegmentedControl(labels:Workspace.allCases.map(\.label),trackingMode:.selectOne,target:self,action:#selector(switchMode(_:)))
            nav.segmentDistribution = .fillEqually;nav.selectedSegment=target.rawValue
            nav.frame=NSRect(x:19,y:size.height-44,width:size.width-38,height:32)
            nav.setAccessibilityLabel("Modo de Lola")
            window.contentView?.addSubview(nav)
        }
        window.center()
    }
    private func shutdownMode()->Bool{
        Access.enter(.home)
        voice?.close();voice=nil
        meeting?.close();meeting=nil
        let stopped=service.stop()
        if space != .home{_ = malloc_zone_pressure_relief(nil,0)}
        return stopped
    }
    func show(_ target:Workspace){
        guard !switching,!exiting,NSApp.modalWindow==nil else{return}
        if target==space,voice != nil || meeting != nil{return}
        switching=true
        defer{switching=false}
        let running=shutdownMode()
        reset(target);space=target;Access.enter(target)
        do{
            guard running else{throw BridgeError.invalid}
            switch target{
            case .home:home()
            case .meeting:
                let m=MeetingPanel(window);meeting=m;m.mount()
            default:
                let stream=target == .dictation ? nil:try service.start(target)
                let v=VoicePanel(window,target,apple.state == .on,stream)
                voice=v;v.mount()
            }
        }catch{
            _=shutdownMode();space = .home;reset(.home)
            home("El motor no respondió. Cierra y vuelve a abrir Lola para verificarlo.")
        }
        window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool{
        if !flag{window.makeKeyAndOrderFront(nil)}
        return true
    }
    func windowWillMiniaturize(_ notification:Notification){if let v=voice,!v.paused{v.pause()}}
    func applicationWillHide(_ notification:Notification){if let v=voice,!v.paused{v.pause()}}
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool{true}
    func shutdown(){
        guard !exiting else{return}
        exiting=true;_=shutdownMode();service.close()
    }
    func windowWillClose(_ note:Notification){shutdown()}
    func applicationWillTerminate(_ note:Notification){shutdown()}
}
