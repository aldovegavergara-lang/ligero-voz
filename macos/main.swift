import AppKit
import AVFoundation
@_silgen_name("restrictUI") func restrictUI() -> Int32
signal(SIGPIPE, SIG_IGN)
let folder = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("motor", isDirectory:true)
let task = Process(), input = Pipe(), output = Pipe()
task.executableURL = folder.appendingPathComponent("iniciar")
task.arguments = ["--vivo"]
task.standardInput = input
task.standardOutput = output
task.environment = ["PATH":"/usr/bin:/bin","LANG":"en_US.UTF-8"]
task.currentDirectoryURL = folder
try task.run()
guard restrictUI() == 0 else {task.terminate(); exit(1)}

@_silgen_name("coherence") func coherence(_ x:UnsafePointer<Int16>,_ n:Int32,_ y:UnsafePointer<Float>,_ length:Int32,_ cursor:Int32)->Float
func packet(_ bytes: Data,_ mode:Int) -> Data {
    var size = (UInt32(bytes.count) | (UInt32(mode)<<30) | (mode==0 ? UInt32(0x20000000) : 0)).littleEndian
    return Data(bytes:&size,count:4) + bytes
}
final class Recording {
    let engine = AVAudioEngine()
    let player = AVAudioPlayerNode()
    let playback = AVAudioFormat(standardFormatWithSampleRate:24000,channels:1)!
    var onData: ((Data)->Void)?
    var inFlight=0
    var ticket = 0
    var duckUntil=0.0
    var playing=false
    var echoUntil=0.0
    var playbackStart=0.0
    var reference=[Double]()
    var waveform=[Float]()
    func loudspeakerActive(_ now:Double) -> Bool {playing || now<echoUntil}
    func likelyEcho(_ data:Data,_ now:Double) -> Bool {
        guard loudspeakerActive(now), !reference.isEmpty else{return false}
        let end=min(reference.count,Int((now-playbackStart)*50)+2)
        let start=max(0,end-16)
        guard end>start else{return true}
        let ref=reference[start..<end].max() ?? 0
        let power=data.withUnsafeBytes { raw -> Double in
            var sum=0.0
            for x in raw.bindMemory(to:Int16.self){sum+=Double(x)*Double(x)}
            return sqrt(sum/Double(data.count/2))
        }
        if playing {player.volume=now<duckUntil ? 0.032 : 0.13}
        if power<210 {return true}
        guard !waveform.isEmpty else{return false}
        let cursor=Int32(clamping:Int((now-playbackStart)*16000))
        let match=data.withUnsafeBytes{coherence($0.bindMemory(to:Int16.self).baseAddress!,Int32(data.count/2),waveform,Int32(waveform.count),cursor)}
        if playing && power>360 && (match<0.42 || power>max(950,ref*0.44)) {
            duckUntil=now+0.32
            player.volume=0.032
        }
        if now<duckUntil && power>320 && match<0.53 {return false}
        return match>0.38 || (match>0.24 && power<max(680,ref*0.54))
    }
    func start() throws {
        let mic=engine.inputNode
        _ = engine.outputNode
        engine.attach(player)
        let format=mic.outputFormat(forBus:0)
        let mixer=engine.mainMixerNode
        engine.connect(player,to:mixer,format:playback)
        guard format.sampleRate>0,format.channelCount>0,
              let target=AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:16000,channels:1,interleaved:false),
              let converter=AVAudioConverter(from:format,to:target) else {throw NSError(domain:"audio",code:1)}
        mic.installTap(onBus:0,bufferSize:1024,format:nil) { [weak self] buf,_ in
            guard let dest=AVAudioPCMBuffer(pcmFormat:target,frameCapacity:AVAudioFrameCount(Double(buf.frameLength)*16000/format.sampleRate+64)) else{return}
            var consumed=false
            let status=converter.convert(to:dest,error:nil) { _,flag in
                if consumed {flag.pointee = .noDataNow;return nil}
                consumed=true;flag.pointee = .haveData;return buf
            }
            guard status != .error,let ptr=dest.int16ChannelData else{return}
            let bytes=Data(bytes:ptr[0],count:Int(dest.frameLength)*2)
            DispatchQueue.main.async { [weak self] in self?.onData?(bytes) }
        }
        do {try engine.start()} catch {mic.removeTap(onBus:0);throw error}
    }
    func interrupt() {
        ticket+=1;inFlight=0
        if playing {player.stop()}
        playing=false
    }
    func play(_ data:Data,done:@escaping ()->Void) -> Bool {
        guard engine.isRunning, data.count>0,data.count%2==0,
              let buffer=AVAudioPCMBuffer(pcmFormat:playback,frameCapacity:AVAudioFrameCount(data.count/2)),
              let dst=buffer.floatChannelData?[0] else{return false}
        buffer.frameLength=buffer.frameCapacity
        data.withUnsafeBytes { bytes in
            for (i,x) in bytes.bindMemory(to:Int16.self).enumerated(){dst[i]=Float(x)/32768}
        }
        let fresh=inFlight==0
        if fresh {
            reference.removeAll(keepingCapacity:true)
            waveform.removeAll(keepingCapacity:true)
            duckUntil=0
            player.volume=0.13
            playbackStart=ProcessInfo.processInfo.systemUptime
        }
        let id=ticket
        reference += data.withUnsafeBytes { raw in
            let x=raw.bindMemory(to:Int16.self)
            return stride(from:0,to:x.count,by:480).map { offset in
                let segment=x[offset..<min(x.count,offset+480)]
                var total=0.0
                for v in segment {total+=Double(v)*Double(v)}
                return sqrt(total/Double(segment.count))
            }
        }
        waveform += data.withUnsafeBytes { raw in
            let x=raw.bindMemory(to:Int16.self)
            var ref=[Float]()
            ref.reserveCapacity(x.count/3)
            for i in stride(from:0,to:x.count-2,by:3){
                ref.append((Float(x[i])+Float(x[i+1])+Float(x[i+2]))/3)
            }
            return ref
        }
        if reference.count>120 {
            let drop=reference.count-80
            reference.removeFirst(drop)
            waveform.removeFirst(min(waveform.count,drop*160))
            playbackStart+=Double(drop)/50
        }
        inFlight+=1
        playing=true
        player.scheduleBuffer(buffer,completionCallbackType:.dataRendered){ [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                guard let self,self.ticket==id else{return}
                self.inFlight-=1
                if self.inFlight==0 {
                    self.echoUntil=ProcessInfo.processInfo.systemUptime+0.40
                    self.playing=false
                }
                done()
            }
        }
        if fresh {player.play()}
        return true
    }
    func stop() {
        onData=nil
        interrupt()
        engine.inputNode.removeTap(onBus:0)
        engine.stop()
    }
}
struct Message: Decodable {
    let ready,segment,drained,done:Bool?
    let question,answer,error,pcm:String?
}
let decoder=JSONDecoder()
func readMessage() throws -> Message {
    var line=Data()
    while line.count < 4_000_000 {
        let chunk=output.fileHandleForReading.availableData
        if chunk.isEmpty {break}
        line.append(chunk)
        if line.last == 10 {return try decoder.decode(Message.self,from:line)}
    }
    throw NSError(domain:"protocol",code:1)
}
final class UI: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:520,height:424),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
    let status=NSTextField(wrappingLabelWithString:"Preparando los modelos locales…")
    let question=NSTextField(wrappingLabelWithString:"Habla y haz una pausa. Puedes interrumpirme con tu voz.")
    let answer=NSTextField(wrappingLabelWithString:"Aquí verás la respuesta y escucharás a Lola.")
    let button=NSButton(title:"Pausar micrófono",target:nil,action:nil)
    let meter=NSTextField(labelWithString:"Sin señal todavía")
    let mode=NSPopUpButton(frame:NSRect(x:28,y:369,width:260,height:30))
    let timing=NSPopUpButton(frame:NSRect(x:300,y:369,width:192,height:30))
    var lastSample=0.0, lastMeter=0.0, peak=0, highest=0
    var watchdog:Timer?
    var rec:Recording?
    var count=0
    func applicationDidFinishLaunching(_ note:Notification) {
        window.title="Ligero Voz"
        window.isRestorable=false;window.delegate=self
        let title=NSTextField(labelWithString:"Conversar con Lola")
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
        mode.addItems(withTitles:["Conversar con voz","Respuesta escrita","Solo transcripción"])
        timing.addItems(withTitles:["Pausa normal","Pausa corta","Pausa larga"])
        for choice in [mode,timing] {
            choice.target=self;choice.action=#selector(change(_:));choice.isEnabled=false
            window.contentView!.addSubview(choice)
        }
        reject.target=self;reject.action=#selector(forgetTurn)
        reject.frame=NSRect(x:325,y:328,width:166,height:32)
        reject.isEnabled=false
        window.contentView!.addSubview(reject)
        let clear=NSButton(title:"Borrar sesión",target:self,action:#selector(clearContext))
        clear.frame=NSRect(x:346,y:22,width:146,height:46)
        button.frame=NSRect(x:28,y:22,width:310,height:46)
        window.contentView!.addSubview(clear)
        window.center();window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
        task.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self,self.count<24 else{return}
                self.finished=true
                self.pause("Sesión terminada · Abre de nuevo Ligero Voz.")
            }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+1800) { [weak self] in self?.finished=true;self?.pause("Sesión terminada · Abre de nuevo Ligero Voz.") }
        receive(nil)
    }
    let reject=NSButton(title:"Descartar turno",target:nil,action:nil)
    var forget=false
    @objc func forgetTurn() {
        guard busy,reject.isEnabled,!discard,!paused else{return}
        reject.isEnabled=false
        forget=true;discard=true;queued=nil
        rec?.interrupt()
        question.stringValue=""
        answer.stringValue=""
        status.stringValue="Descartando turno…"
        dropPending()
    }
    @objc func clearContext() {
        pause("En pausa · Contexto borrado")
        question.stringValue="Pulsa Reanudar para conversar."
        answer.stringValue=""
        resetPending=true
        resetIfIdle()
    }
    var resetPending=false
    func resetIfIdle() {
        guard resetPending,!busy,!finished,task.isRunning else{return}
        do {
            try input.fileHandleForWriting.write(contentsOf:Data(count:4))
            resetPending=false
        } catch {finished=true;pause("Vuelve a abrir Ligero Voz.")}
    }
    @objc func change(_ sender:NSPopUpButton) {
        if sender === timing {
            gate.quietFrames=[14,10,23][timing.indexOfSelectedItem]
            return
        }
        resetPending=true
        resetIfIdle()
        pause("Modo actualizado · Pulsa Reanudar para escuchar")
        question.stringValue="El cambio de modo reinicia el contexto."
        answer.stringValue=mode.indexOfSelectedItem==2 ? "Solo se mostrará la última intervención, sin responder ni guardar audio." : "Di una frase y haz una pausa."
    }
    func receive(_ audio:Data?) {
        let selected=mode.indexOfSelectedItem
        DispatchQueue.global().async {
            do {
                if let audio {try input.fileHandleForWriting.write(contentsOf:packet(audio,selected))}
                let msg=try readMessage()
                DispatchQueue.main.async {self.show(msg)}
            } catch {
                DispatchQueue.main.async {self.finished=true; self.pause("El motor se cerró. Vuelve a abrir Ligero Voz.")}
            }
        }
    }
    var waiting:Message?
    var completed=false
    func acknowledge(_ ok:Bool) {
        do {
            try input.fileHandleForWriting.write(contentsOf:Data([ok ? 49 : (forget ? 68 : 48)]))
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
        generation+=1
        paused=true
        watchdog?.invalidate();watchdog=nil
        meter.stringValue="Micrófono apagado"
        rec?.stop();rec=nil
        gate=Endpoint();queued=nil
        reject.isEnabled=false;discard=busy;dropPending()
        status.stringValue=statusText
        button.title="Reanudar";button.isEnabled = !finished && count<24
    }
    @objc func tap() {
        if paused {listen()} else {pause()}
    }
    func listen() {
        guard !finished,count<24,window.isVisible,!window.isMiniaturized,!NSApp.isHidden else{return}
        gate.quietFrames=[14,10,23][timing.indexOfSelectedItem]
        paused=false;generation+=1
        let id=generation
        button.isEnabled=true;button.title="Pausar micrófono"
        status.stringValue="Preparando el micrófono…"
        AVCaptureDevice.requestAccess(for:.audio) { [self] allowed in
            DispatchQueue.main.async {
                guard self.generation==id,!self.paused else{return}
                guard allowed else {self.pause("Autoriza Ligero Voz en Ajustes del Sistema → Privacidad y seguridad → Micrófono.");return}
                let r=Recording()
                r.onData={ [weak self] data in self?.process(data) }
                do {try r.start()} catch {self.pause("No pude activar el audio. Revisa la entrada y salida de sonido.");return}
                self.rec=r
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
        let filtered=r.likelyEcho(data,lastSample) ? Data(count:data.count) : data
        for event in gate.feed(filtered,playing:r.loudspeakerActive(lastSample)) {
            switch event {
            case .began:
                r.interrupt()
                if count>=24 {end();return}
                if busy {discard=true;reject.isEnabled=false};dropPending()
                queued=nil
                status.stringValue="●  Te escucho…"
            case .ended(let audio):
                status.stringValue="●  Preparando respuesta · Puedes interrumpir"
                if busy {queued=audio} else {submit(audio)}
            }
        }
    }
    func submit(_ data:Data) {
        guard count<24 else {end();return}
        forget=false;reject.isEnabled=mode.indexOfSelectedItem==0
        busy=true;discard=false;completed=false;count+=1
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
        pause("Fin de los 24 turnos · Abre de nuevo la app para seguir.")
    }
    func show(_ m:Message) {
        if m.ready==true {
            if resetPending {resetIfIdle();mode.isEnabled=true;timing.isEnabled=true;return}
            mode.isEnabled=true;timing.isEnabled=true
            if !window.isVisible || window.isMiniaturized || NSApp.isHidden {pause()} else {listen()}
            return
        }
        if m.drained==true {
            guard !paused,!discard,!gate.active,let r=rec else {acknowledge(false);return}
            if r.playing {waiting=m;return}
            reject.isEnabled=false
            acknowledge(true)
            return
        }
        if m.segment==true {
            guard !paused,!discard,!gate.active,let r=rec else {acknowledge(false);return}
            if r.inFlight>=3 {waiting=m;return}
            question.stringValue="Tú  ·  "+(m.question ?? "")
            answer.stringValue=m.answer ?? ""
            status.stringValue="●  Lola está hablando · Habla para interrumpirla"
            guard let pcm=m.pcm.flatMap({Data(base64Encoded:$0)}),
                  r.play(pcm,done:{[weak self] in
                    guard let self else{return}
                    if let next=self.waiting {self.waiting=nil;self.show(next)}
                    else if self.completed {self.readyForNext()}
                    else if self.rec?.playing==false {self.status.stringValue="●  Preparando la siguiente frase…"}
                  }) else {pause("Revisa la salida de sonido y pulsa Reanudar.");acknowledge(false);return}
            acknowledge(true)
            return
        }
        reject.isEnabled=false;busy=false;completed=true;resetIfIdle()
        guard !paused,let r=rec else{return}
        if let next=queued {queued=nil;submit(next);return}
        if forget && !gate.active && m.error==nil {readyForNext();return}
        if discard && m.error==nil || gate.active {if count>=24 {end()};return}
        if count>=24 && m.error != nil {end();return}
        if let error=m.error {status.stringValue="●  "+error;return}
        if let words=m.question {
            question.stringValue=mode.indexOfSelectedItem==2 ? "Última intervención" : "Tú  ·  "+words
            answer.stringValue=mode.indexOfSelectedItem==2 ? words : (m.answer ?? "")
        }
        if !r.playing {readyForNext()}
    }
    func readyForNext() {
        if count>=24 {end()} else {status.stringValue="●  Escuchando · Habla cuando quieras"}
    }
    func windowWillMiniaturize(_ notification:Notification) {if !paused {pause()} }
    func applicationWillHide(_ notification:Notification) {if !paused {pause()} }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {true}
    func applicationWillTerminate(_ n:Notification) {
        pause()
        input.fileHandleForWriting.closeFile()
        output.fileHandleForReading.closeFile()
    }
}
let app=NSApplication.shared
let ui=UI()
app.setActivationPolicy(.regular)
app.delegate=ui
app.run()
