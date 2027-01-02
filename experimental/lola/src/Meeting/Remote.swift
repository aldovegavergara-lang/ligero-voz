import Foundation

// Skip whole VAD frames only after a full second of digital zeroes.
// Preserve sample alignment, pre-roll, noise, and the end of any active utterance.
struct RemoteGate {
    private var gate=Endpoint()
    private var zeros=0, remainder=0
    mutating func feed(_ data:Data,playing:Bool)->[Endpoint.Event]{
        if !gate.active && data.withUnsafeBytes({raw in !raw.contains(where:{$0 != 0})}) {
            zeros=min(32000,zeros+data.count)
            if zeros==32000 {
                remainder=(remainder+data.count)%1024
                return []
            }
        }else{zeros=0}
        if remainder>0{
            let aligned=Data(count:remainder)+data
            remainder=0
            return gate.feed(aligned,playing:playing)
        }
        return gate.feed(data,playing:playing)
    }
}
