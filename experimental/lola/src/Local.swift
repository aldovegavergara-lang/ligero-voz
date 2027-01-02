import Foundation
import CryptoKit
import Darwin
typealias Obj=[String:Any]
enum BridgeError:Error {case invalid}
// Build configuration supplies a validated path, or an empty path in offline builds.
final class Channel {
    let fd:Int32
    let output=DispatchQueue(label:"Lola.send")
    var listener:((Obj?)->Void)?
    init() throws {
        guard !socketPath.isEmpty,Thread.isMainThread,Access.allowService else{throw BridgeError.invalid}
        var st=stat()
        guard lstat(socketPath,&st)==0,st.st_uid==getuid(),st.st_mode & S_IFMT == S_IFSOCK,st.st_mode & 0o077==0 else{throw BridgeError.invalid}
        fd=socket(AF_UNIX,SOCK_STREAM,0)
        guard fd>=0 else{throw BridgeError.invalid}
    }
    deinit{close(fd)}
    func stop(){shutdown(fd,SHUT_RDWR)}
    func openChannel() throws {
        var a=sockaddr_un()
        a.sun_family=sa_family_t(AF_UNIX)
        let n=MemoryLayout<sockaddr_un>.size
        guard socketPath.utf8.count<MemoryLayout.size(ofValue:a.sun_path) else{throw BridgeError.invalid}
        withUnsafeMutableBytes(of:&a.sun_path){$0.copyBytes(from:socketPath.utf8)}
        let rc=withUnsafePointer(to:&a){$0.withMemoryRebound(to:sockaddr.self,capacity:1){connect(fd,$0,socklen_t(n))}}
        var uid:uid_t=0,gid:gid_t=0
        guard rc==0,getpeereid(fd,&uid,&gid)==0,uid==getuid() else{throw BridgeError.invalid}
        var tm=timeval(tv_sec:4,tv_usec:0)
        setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&tm,socklen_t(MemoryLayout.size(ofValue:tm)))
        setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&tm,socklen_t(MemoryLayout.size(ofValue:tm)))
        let key=Data((0..<16).map{_ in UInt8.random(in:0...255)}).base64EncodedString()
        try writeAll(Array("GET / HTTP/1.1\r\nHost: localhost\r\nConnection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: \(key)\r\n\r\n".utf8))
        var header=[UInt8]()
        while !header.suffix(4).elementsEqual([13,10,13,10]) && header.count<4096{header+=try take(1)}
        let expected=Data(Insecure.SHA1.hash(data:Data((key+"258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
        let text=String(decoding:header,as:UTF8.self)
        guard text.hasPrefix("HTTP/1.1 101 "),text.contains(": "+expected+"\r\n") else{throw BridgeError.invalid}
        tm.tv_sec=0
        setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&tm,socklen_t(MemoryLayout.size(ofValue:tm)))
    }
    func take(_ n:Int)throws->[UInt8]{
        if n==0{return []}
        var b=[UInt8](repeating:0,count:n)
        guard recv(fd,&b,n,MSG_WAITALL)==n else{throw BridgeError.invalid}
        return b
    }
    func writeAll(_ b:[UInt8]) throws{
        try b.withUnsafeBytes { r in
            var i=0
            while i<b.count {
                let n=Darwin.write(fd,r.baseAddress!.advanced(by:i),b.count-i)
                guard n>0 else{throw BridgeError.invalid}
                i+=n
            }
        }
    }
    func frame(_ body:[UInt8],_ op:UInt8=129) throws {
        guard body.count<65536 else{throw BridgeError.invalid}
        let mask=(0..<4).map{_ in UInt8.random(in:0...255)}
        var b:[UInt8]=[op]
        if body.count<126{b.append(UInt8(body.count)+128)}
        else{b += [254,UInt8(body.count>>8),UInt8(body.count&255)]}
        b+=mask
        for (i,c) in body.enumerated(){b.append(c ^ mask[i%4])}
        try writeAll(b)
    }
    func send(_ obj:Obj){
        output.async{do{try self.frame(Array(JSONSerialization.data(withJSONObject:obj)))}catch{self.stop()}}
    }
    func run(){
        DispatchQueue.global().async{
            defer{self.stop();DispatchQueue.main.async{self.listener?(nil)}}
            do{
                try self.openChannel()
                self.send(["id":"init","method":"initialize","params":["clientInfo":["name":"lola_local","version":"1"],"capabilities":["experimentalApi":true]]])
                while true{
                    let h=try self.take(2)
                    guard h[1]<128 else{return}
                    var n=Int(h[1])
                    if n>=126 {
                        let bytes=try self.take(n==126 ? 2:8)
                        let length=bytes.reduce(UInt64(0)){($0<<8)|UInt64($1)}
                        guard length<=4194304 else{return}
                        n=Int(length)
                    }
                    let data=try self.take(n)
                    if h[0]==137 {self.output.async{try? self.frame(data,138)};continue}
                    if h[0]==138 {continue}
                    guard h[0]==129,let obj=try JSONSerialization.jsonObject(with:Data(data)) as? Obj else{return}
                    DispatchQueue.main.async{self.listener?(obj)}
                }
            }catch{}
        }
    }
}
