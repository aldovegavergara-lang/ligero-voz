import Foundation

// Fixed 32-bit byte length, bounded before allocation on each side.
enum Packet {
    enum Failure: Error {case invalid}
    static func receive(_ fd:Int32,limit:Int)throws->Data{
        func exact(_ count:Int)throws->Data{
            var data=Data(count:count)
            try data.withUnsafeMutableBytes{(buf:UnsafeMutableRawBufferPointer) in
                var i=0
                while i<count{
                    let n=Darwin.read(fd,buf.baseAddress!.advanced(by:i),count-i)
                    if n<0 && errno==EINTR{continue}
                    guard n>0 else{throw Failure.invalid}
                    i+=n
                }
            }
            return data
        }
        let n=try exact(4).reduce(0){($0<<8) | Int($1)}
        guard n<=limit else{throw Failure.invalid}
        return try exact(n)
    }
    static func send(_ fd:Int32,_ data:Data)throws{
        guard data.count<=928000 else{throw Failure.invalid}
        var length=UInt32(data.count).bigEndian
        for part in [Data(bytes:&length,count:4),data]{
            try part.withUnsafeBytes{(buf:UnsafeRawBufferPointer) in
                var i=0
                while i<buf.count{
                    let n=Darwin.write(fd,buf.baseAddress!.advanced(by:i),buf.count-i)
                    if n<0 && errno==EINTR{continue}
                    guard n>0 else{throw Failure.invalid}
                    i+=n
                }
            }
        }
    }
}
