import Foundation

// No transcript crosses this boundary. This second opinion cannot execute a request.
enum TurnVerdict:Equatable {
    case empty, stop, open, speech, unavailable

    // Silent recognition can also mean a missed stop word. Check the actual
    // signal span as well as the number of voiced VAD frames. A noisy floor
    // deliberately favors stopping over talking across the user.
    static func briefSound(_ audio:Data,frames:Int)->Bool{
        guard (3...7).contains(frames),audio.count%2==0 else{return false}
        return audio.withUnsafeBytes{bytes in
            let pcm=bytes.bindMemory(to:Int16.self)
            let peak=pcm.reduce(0){max($0,abs(Int($1)))}
            let threshold=max(90,peak/32)
            guard let first=pcm.firstIndex(where:{abs(Int($0))>=threshold}),
                  let last=pcm.lastIndex(where:{abs(Int($0))>=threshold}) else{return false}
            return last-first<3840
        }
    }

    // Apply only to a held Personal reply. A mixed microphone window can
    // contain the tail of playback followed by the user's stop command.
    static func interruption(_ initial:TurnVerdict, _ transcript:String?,
                             frames:Int, playing:String, question:String)->TurnVerdict {
        guard initial == .speech || initial == .open, let transcript else{return initial}
        let words=Finding.normalized(transcript).split(separator:" ")
        guard !words.isEmpty,words.count<=12 else{return initial}
        let command=words.filter{!["por","favor","lola","ya"].contains($0)}
        guard let last=command.last else{return .stop}
        let addressed=words.suffix(2).elementsEqual(["por","favor"]) || words.dropLast().last=="lola"
        if addressed && ["para","parate","basta","alto","silencio","detente","callate","pausa","pausate",
                         "frena","cancelar","cancela","stop"].contains(last) {
            return .stop
        }
        // Look for a playback fragment followed by a complete stop.
        // Repeating a whole question or starting a new one is not a stop.
        guard words.count>=2 else{return initial}
        let recent=[String(playing.prefix(384)),String(playing.suffix(384)),String(question.prefix(384))]
        let context=recent.map{" "+Finding.normalized($0)+" "}
        for count in stride(from:words.count-1,through:1,by:-1) {
            let prefix=words.prefix(count).drop(while:{["de","la","el","un","una","en","que"].contains($0)}).joined(separator:" ")
            guard prefix.count>=5,context.contains(where:{$0.contains(" "+prefix+" ")}) else{continue}
            let rest=words.dropFirst(count)
            if classify(rest.joined(separator:" ")) == .stop {return .stop}
            // Short ASR confusions are only stop candidates after a verified
            // overlap. Do not normalize them in ordinary dictation or requests.
            if frames<=30,rest.count==2,rest.first=="al",
               let end=rest.last,["to","do","dos"].contains(end) {return .stop}
            if rest.count==1,let tail=rest.first,["vasta","vasca"].contains(tail) && frames<=36 {return .stop}
            break
        }
        return initial
    }

    static func classify(_ transcript:String?)->TurnVerdict{
        let text=Finding.normalized(transcript ?? "")
        guard !text.isEmpty else{return .empty}
        let words=text.split(separator:" ")
        let command=words.filter{!["lola","por","favor","ya"].contains($0)}.joined(separator:" ")
        if ["para","parate","no","alto","basta","espera","detente","calla","callate","silencio","pausa","pausate","frena","cancelar","cancela","stop","no sigas","deja de hablar","no continues","un momento"].contains(command){return .stop}
        guard words.count>=2,let last=words.last else{return .speech}
        // Only explicit continuations. A question mark or a trailing ellipsis alone
        // is not reliable evidence that the speaker has finished.
        if ["que","de","del","al","con","en","para","por","porque","pero","aunque","entre","sobre","desde","hasta","una","un","el","la","los","las","y","o","entonces","segun"].contains(last){return .open}
        if ["quiero saber si","puedes decirme","podrias decirme","quiero que me cuentes","quiero que me digas","me puedes explicar","necesito saber si","me gustaria saber","me gustaria que"].contains(where:{text==$0 || text.hasSuffix(" "+$0)}){return .open}
        if ["mas","menos","dividido","multiplicado"].contains(last),
           words.contains(where:{$0.first?.isNumber==true || ["uno","dos","tres","cuatro","cinco","seis","siete","ocho","nueve","diez","cuanto"].contains($0)}){return .open}
        return .speech
    }
}

// A pause result is usable only in its original panel. The recognizer
// lives only for the decision. Late decisions require a matching turn ticket.
final class TurnCheck {
    private let queue=DispatchQueue(label:"lola.turncheck",qos:.userInitiated)
    private var running=false
    func start(_ samples:Data,done:@escaping(TurnVerdict,String?)->Void)->Bool{
        guard !running,(2048...224000).contains(samples.count) else{return false}
        running=true
        let root=Access.assets
        queue.async { [weak self] in
            let reader=Dictation(root)
            let verdict:TurnVerdict
            let text:String?
            do{
                try reader.start()
                let words=try reader.recognize(samples)
                text=words
                verdict=TurnVerdict.classify(words)
            }catch{text=nil;verdict = .unavailable}
            reader.stop()
            DispatchQueue.main.async{
                self?.running=false
                done(verdict,text)
            }
        }
        return true
    }
}
