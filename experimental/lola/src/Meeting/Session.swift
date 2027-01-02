import AppKit
import AVFoundation

@MainActor final class MeetingSession {
    let pid:pid_t
    private let recognizer:Dictation
    private let queue=DispatchQueue(label:"lola.meeting.local",qos:.userInitiated)
    private let slots=DispatchSemaphore(value:4)
    private var appGate=RemoteGate(),micGate=Endpoint()
    private var tap:ProcessAudio?
    private var feed:MeetingFeed?
    private var mic:Recording?
    private(set) var closed=false
    private var tracker=FindingTracker()
    static func requiresTap(_ id:String?)->Bool{
        ["com.google.Chrome","com.microsoft.edgemac","com.brave.Browser"].contains(id ?? "")
    }
    private var startup:Timer?
    private var watchdog:Timer?
    private let opened=ProcessInfo.processInfo.systemUptime
    private(set) var lastPacket=0.0
    private(set) var lastSignal=0.0
    var alerts=0,turns=0
    var onLine:((String,Finding,String,Int)->Void)?
    var onStatus:((String)->Void)?
    var onClose:((String)->Void)?
    init(pid:pid_t,folder:URL){self.pid=pid;recognizer=Dictation(folder)}
    @MainActor func start(includeLocal:Bool) async throws{
        guard !closed,feed==nil,pid>0,pid != getpid() else{throw MeetingError.unavailable}
        if includeLocal {
            guard await AVCaptureDevice.requestAccess(for:.audio),!closed else{throw MeetingError.unavailable}
        }
        try recognizer.start()
        let app=NSRunningApplication(processIdentifier:pid)
        let useProcess=Self.requiresTap(app?.bundleIdentifier)
        if useProcess {
            try updateProcess()
        }else{
            let remote=MeetingFeed(pid:pid,onAudio:{[weak self] data in
                DispatchQueue.main.async{self?.accept(data,local:false)}
            },onStop:{[weak self] in
                DispatchQueue.main.async{self?.stop("Se cortó el audio. Selecciona la aplicación otra vez.")}
            })
            feed=remote
            try await remote.start()
        }
        guard !closed else{throw MeetingError.unavailable}
        if includeLocal {
            let r=Recording()
            r.onData={ [weak self] d in self?.accept(d,local:true) }
            mic=r
            try r.start()
        }
        startWatchdog()
    }
    private func updateProcess()throws{
        guard !closed else{return}
        let ids=ownedOutput(pid)
        guard !ids.isEmpty,tap?.ids != ids else{return}
        tap?.stop()
        let next=ProcessAudio(ids:ids)
        tap=next
        startup?.invalidate();startup=nil
        try next.start{[weak self,weak next] d in DispatchQueue.main.async{
            if let next,self?.tap === next {self?.accept(d,local:false)}
        }}
    }
    private func startWatchdog(){
        if tap==nil && feed==nil {
            startup=Timer.scheduledTimer(timeInterval:0.10,target:self,selector:#selector(firstAudio),userInfo:nil,repeats:true)
        }
        watchdog=Timer.scheduledTimer(timeInterval:1,target:self,selector:#selector(tick),userInfo:nil,repeats:true)}
    @objc private func firstAudio(){
        if ProcessInfo.processInfo.systemUptime-opened>45 {startup?.invalidate();startup=nil;return}
        do{try updateProcess()}catch{stop("Revisa el permiso de audio del sistema.")}
    }
    @objc private func tick(){
            guard !closed else{return}
            guard NSRunningApplication(processIdentifier:self.pid)?.isTerminated==false else{
                self.stop("La aplicación se cerró.");return
            }
            if feed==nil {
                do{try updateProcess()}catch{stop("Revisa el permiso de grabación de audio del sistema.");return}
            }
            let now=ProcessInfo.processInfo.systemUptime
            if now-max(self.lastSignal,self.opened)>=300{self.stop("Cinco minutos sin señal remota. Escucha detenida.");return}
            if now-self.opened>=7200 {self.stop("Fin de la sesión de dos horas.");return}
            let state=now-self.lastPacket>3 ? "Sin flujo remoto" : (now-self.lastSignal>4 ? "Sin señal remota" : "Audio remoto activo")
            self.onStatus?("\(state)  ·  \(self.turns) frases  ·  \(self.alerts) avisos")
    }
    private func accept(_ data:Data,local:Bool){
        guard !closed,!data.isEmpty else{return}
        if !local {
            lastPacket=ProcessInfo.processInfo.systemUptime
            if data.withUnsafeBytes({$0.bindMemory(to:Int16.self).contains{abs(Int($0))>80}}){lastSignal=lastPacket}
        }
        let events=local ? micGate.feed(data,playing:false):appGate.feed(data,playing:false)
        for case let .ended(turn) in events {
            guard slots.wait(timeout:.now()) == .success else{stop("Se acumuló audio. Reinicia la escucha.");return}
            let end=ProcessInfo.processInfo.systemUptime
            queue.async(execute:DispatchWorkItem{[weak self,recognizer,slots] in
                defer{slots.signal()}
                do{
                    let words=try recognizer.recognize(turn) ?? ""
                    DispatchQueue.main.async{[weak self] in self?.present(words,local:local,end:end)}
                }catch{DispatchQueue.main.async{[weak self] in self?.stop("No se pudo procesar el audio local.")}}
            })
        }
    }
    private var cutoff=0.0
    func resetFindings(){
        cutoff=ProcessInfo.processInfo.systemUptime
        appGate=RemoteGate();micGate=Endpoint();tracker=FindingTracker()
    }
    private func present(_ text:String,local:Bool,end:Double){
        guard !closed,end>cutoff,!text.isEmpty else{return}
        turns+=1
        guard let (kind,display)=tracker.accept(text,local:local,end:end) else{return}
        alerts+=1
        onLine?(local ? "Micrófono":"Reunión",kind,display,Int(end-opened))
    }
    @MainActor func stop(_ reason:String){
        guard !closed else{return}
        closed=true;startup?.invalidate();startup=nil;watchdog?.invalidate();watchdog=nil
        tap?.stop();tap=nil;feed?.stop();feed=nil;mic?.stop();mic=nil
        appGate=RemoteGate();micGate=Endpoint();tracker=FindingTracker()
        queue.sync{recognizer.stop()}
        onLine=nil;onStatus=nil;onClose?(reason);onClose=nil
    }
}
