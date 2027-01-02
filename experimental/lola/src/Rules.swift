import Foundation
func voiceKey(_ text:String)->String{
    text.lowercased().trimmingCharacters(in:.whitespacesAndNewlines.union(CharacterSet(charactersIn:".!¡¿?, ")))
}
func voiceDecision(_ words:String)->Bool?{
    switch voiceKey(words){
    case "sí","si","sí lola","sí, lola":return true
    case "no","no lola","no, lola":return false
    default:return nil
    }
}
func shortName(_ title:String)->String{
    String(title.components(separatedBy:" · ").dropFirst(3).joined(separator:" ").prefix(65))
}
func canRead(_ s:String)->Bool{
    s.range(of:#"(?i)https?://|/Users/|@|contraseña|api.key|password|secret|token|[a-z0-9_-]{30,}"#,options:.regularExpression)==nil
}
func voiceDraft(_ s:String)->String?{
    let pattern = #"(?i)^\s*(?:lola[, ]+)?(?:dile|p[ií]dele|env[ií]ale|manda) (?:a (?:c[oó]dex|c[oó]de[cs]|c[oó]d[eé]x)|al coordinador)[, :]+(?:que )?"#
    let short = #"(?i)^\s*(?:lola[, ]+)?(?:dile|p[ií]dele) que +"#
    guard let m=s.range(of:pattern,options:.regularExpression) ?? s.range(of:short,options:.regularExpression) else{return nil}
    let d=String(s[m.upperBound...]).trimmingCharacters(in:.whitespacesAndNewlines)
    guard !d.isEmpty,d.count<=240,canRead(d) else{return nil}
    return d
}
func spokenCommand(_ detail:String)->String?{
    let parts=detail.components(separatedBy:"\n\nComando solicitado\n")
    guard parts.count==2,parts[0].hasPrefix("Carpeta\n") else{return nil}
    var cmd=parts[1]
    for shell in ["/bin/zsh -lc '","/bin/bash -lc '","/bin/sh -c '"] where cmd.hasPrefix(shell) && cmd.hasSuffix("'"){
        cmd=String(cmd.dropFirst(shell.count).dropLast());break
    }
    let known=["pwd":"mostrar la carpeta actual","/bin/pwd":"mostrar la carpeta actual","ls":"listar los nombres de la carpeta actual","/bin/ls":"listar los nombres de la carpeta actual","/bin/date":"consultar la fecha","date":"consultar la fecha","/usr/bin/whoami":"mostrar el usuario actual"]
    if let meaning=known[cmd]{return meaning}
    let queries=["git status":"consultar el estado de Git","git status --short":"consultar el estado breve de Git","git diff --stat":"ver las estadísticas de cambios de Git","git branch --show-current":"consultar la rama activa de Git","git rev-parse HEAD":"consultar la revisión actual de Git","ls -la":"listar también archivos ocultos","/bin/ls -la":"listar también archivos ocultos","sw_vers":"consultar la versión del sistema","/usr/bin/sw_vers":"consultar la versión del sistema","uname -m":"consultar la arquitectura del equipo"]
    if let summary=queries[cmd]{
        let name=URL(fileURLWithPath:String(parts[0].dropFirst(8))).lastPathComponent
        guard canRead(name),name.count<=45 else{return nil}
        return summary+" en la carpeta "+name
    }
    if cmd.range(of:#"^/usr/bin/printf [a-zA-Z0-9_]{1,25}$"#,options:.regularExpression) != nil{return "imprimir en la terminal el texto "+cmd.dropFirst(16).replacingOccurrences(of:"_",with:" guion bajo ")}
    return nil
}
