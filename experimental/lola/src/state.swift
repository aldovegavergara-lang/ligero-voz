import Foundation
import SQLite3
struct SessionInfo {
    let id:String
    let title:String
}
func queryDB(_ name:String,_ sql:String,_ id:String?=nil)->[[String]] {
    guard Access.current == .codex else{return []}
    let path=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/"+name).path
    var db:OpaquePointer?, stmt:OpaquePointer?
    defer{sqlite3_finalize(stmt);sqlite3_close(db)}
    guard sqlite3_open_v2(path,&db,SQLITE_OPEN_READONLY|SQLITE_OPEN_NOFOLLOW,nil)==SQLITE_OK,
          sqlite3_prepare_v2(db,sql,-1,&stmt,nil)==SQLITE_OK else{return []}
    if let id {
        guard UUID(uuidString:id) != nil,sqlite3_bind_text(stmt,1,id,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))==SQLITE_OK else{return []}
    }
    var rows=[[String]]()
    while sqlite3_step(stmt)==SQLITE_ROW {
        rows.append((0..<sqlite3_column_count(stmt)).map { i in
            guard let p=sqlite3_column_text(stmt,i) else{return ""}
            return String(cString:p)
        })
    }
    return rows
}
func listSessions()->[SessionInfo] {
    queryDB("state_5.sqlite","SELECT id,substr(title,1,65),source FROM threads WHERE archived=0 AND source IN ('cli','exec','vscode') ORDER BY updated_at DESC LIMIT 60").compactMap{ row in
        guard UUID(uuidString:row[0]) != nil else{return nil}
        let clean=row[1].split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")
        return SessionInfo(id:row[0],title:"\(row[0].suffix(6)) · \(row[2]) · \(clean)")
    }
}
func codeFor(_ raw:String)->String {
    ["completed":"CD","failed":"CF","inProgress":"CW","interrupted":"CS"][raw] ?? "CU"
}
func codexState(_ id:String)->String {
    if id.isEmpty{return "CX"}
    let data=queryDB("thread_history_1.sqlite","SELECT status FROM thread_turns WHERE thread_id=?1 ORDER BY rollout_ordinal DESC LIMIT 1",id)
    return codeFor(data.first?.first ?? "")
}
func transcript(_ id:String,_ event:String,_ snapshot:[String:String]=[:])->Data {
    var live=snapshot
    let head=queryDB("thread_history_1.sqlite","SELECT turn_id,status FROM thread_turns WHERE thread_id=?1 ORDER BY rollout_ordinal DESC LIMIT 1",id).first
    var state=head.map{codeFor($0[1])} ?? "CU"
    let target=live["turn"] ?? ""
    if live["phase"]=="finished" && (!target.isEmpty && head?[0] != target || state != "CD"){live["phase"]="sync"}

    let sql="""
    SELECT item_type, CASE WHEN item_type='plan' THEN 'Propuesta sin ejecutar: ' || substr(json_extract(item_json,'$.text'),1,1400)
    WHEN item_type='commandExecution' THEN 'Registro de comando. Estado: ' || coalesce(json_extract(item_json,'$.status'),'desconocido') || '. Código de salida: ' || coalesce(json_extract(item_json,'$.exitCode'),'sin dato')
    WHEN item_type='agentMessage' THEN substr(json_extract(item_json,'$.text'),1,3000)
    ELSE (SELECT group_concat(substr(json_extract(value,'$.text'),1,1600),' ') FROM json_each(item_json,'$.content') WHERE json_extract(value,'$.type')='text') END,turn_id,json_extract(item_json,'$.phase')
    FROM thread_items WHERE thread_id=?1 AND item_type IN ('userMessage','agentMessage','plan','commandExecution') ORDER BY rollout_ordinal DESC LIMIT 24
    """
    let rows=queryDB("thread_history_1.sqlite",sql,id)
    var finalKind=""
    var remaining=5200, msgs=[[String]]()
    for r in rows where remaining>0 {
        if r[2]==head?[0],finalKind.isEmpty, (r[0]=="plan" || r[0]=="agentMessage" && r[3] != "commentary"),!r[1].isEmpty{finalKind=r[0]}
        let text=r[1].trimmingCharacters(in:.whitespacesAndNewlines)
        if text.isEmpty || text.hasPrefix("<environment_context>") || text.hasPrefix("# AGENTS.md") {continue}
        let part=String(text.prefix(min(remaining,1500)))
        msgs.append([r[0]=="userMessage" ? "Usuario":"Codex",part])
        remaining-=part.count
    }
    if head==nil{state="CU"}
    let json:[String:Any]=["live":live,"planOnly":finalKind=="plan","hasResult": !finalKind.isEmpty,"event":event,"session":id,"messages":Array(msgs.reversed()),"state":state]
    let body=(try? JSONSerialization.data(withJSONObject:json)) ?? Data()
    var n=UInt32(body.count).littleEndian
    return Data(bytes:&n,count:4)+body
}
func informalQuestion(_ id:String)->String{
    let sql="""
    SELECT item_type,substr(json_extract(item_json,'$.text'),-900) FROM thread_items
    WHERE thread_id=?1 AND item_type IN ('userMessage','agentMessage') ORDER BY rollout_ordinal DESC LIMIT 1
    """
    guard let row=queryDB("thread_history_1.sqlite",sql,id).first,row[0]=="agentMessage" else{return ""}
    let text=row[1].trimmingCharacters(in:.whitespacesAndNewlines)
    guard text.hasSuffix("?"),let start=text.lastIndex(of:"¿") else{return ""}
    let question=String(text[start...])
    guard question.count<=250,!question.contains("\n"),question.range(of:#"(?i)contraseña|token|password|secreto|@|https?://|/Users/|[a-z0-9_-]{24,}"#,options:.regularExpression)==nil else{return ""}
    return question
}
