import Foundation

struct SpeechPose {
    var jaw:Float=0,round:Float=0,wide:Float=0,seal:Float=0
    var phonetic=false
}

/// Model duration landmarks, already corrected for audio trimming and padding.
/// Evaluation is stateless and uses the current playback clock, so stopping,
/// seeking, chunk transitions and frame-rate changes cannot accumulate drift.
struct SpeechMotion {
    struct Event:Decodable {let s:Double,e:Double,v:[Float]}
    private struct Document:Decodable {
        let version:Int,source:String,rate:Int,samples:Int,events:[Event]
    }
    private let events:[Event]
    init?(_ json:Data,wav:Data) {
        guard let d=try? JSONDecoder().decode(Document.self,from:json),
              d.version==1,d.source=="kokoro-duration",d.rate==24000,
              d.samples>0,d.samples*2+44==wav.count,!d.events.isEmpty,d.events.count<4096 else{return nil}
        var previous=0.0
        for e in d.events {
            guard e.s.isFinite,e.e.isFinite,e.s>=previous-0.00001,e.e>e.s,
                  e.e<=Double(d.samples)/24000+0.0001,e.v.count==4,
                  e.v.allSatisfy({$0.isFinite && $0>=0 && $0<=1}) else{return nil}
            previous=e.e
        }
        var padded=[Event](),edge=0.0
        for e in d.events {
            if e.s>edge+0.00001 {padded.append(Event(s:edge,e:e.s,v:[0,0,0,0]))}
            padded.append(e);edge=e.e
        }
        let end=Double(d.samples)/24000
        if end>edge {padded.append(Event(s:edge,e:end,v:[0,0,0,0]))}
        events=padded
    }
    private func vector(_ i:Int)->[Float] {events.indices.contains(i) ? events[i].v:[0,0,0,0]}
    private func blend(_ a:[Float],_ b:[Float],_ fraction:Double)->[Float] {
        let t=Float(max(0,min(1,fraction))),u=t*t*(3-2*t)
        return zip(a,b).map{$0+($1-$0)*u}
    }
    private func window(_ a:Int,_ b:Int)->Double {
        let left=events.indices.contains(a) ? events[a].e-events[a].s:0.1
        let right=events.indices.contains(b) ? events[b].e-events[b].s:0.1
        return min(0.030,min(left,right)*0.45)
    }
    func at(_ time:TimeInterval,amplitude:Float)->SpeechPose {
        guard time.isFinite,time>=0 else{return SpeechPose()}
        var lo=0,hi=events.count
        while lo<hi {let m=(lo+hi)/2;if events[m].s<=time {lo=m+1}else{hi=m}}
        let i=lo-1
        var value:[Float]
        if i<0 {
            let w=window(-1,0)
            guard time>=events[0].s-w else{return SpeechPose(phonetic:true)}
            value=blend(vector(-1),vector(0),0.5+(time-events[0].s)/(2*w))
        }else {
            let event=events[i]
            guard time<=event.e else{return SpeechPose(phonetic:true)}
            value=event.v
            let ws=window(i-1,i),we=window(i,i+1)
            if time<event.s+ws && (i==0 || event.s-events[i-1].e<0.001) {
                value=blend(vector(i-1),value,0.5+(time-event.s)/(2*ws))
            } else if time>event.e-we && (i+1==events.count || events[i+1].s-event.e<0.001) {
                value=blend(value,vector(i+1),0.5+(time-event.e)/(2*we))
            }
        }
        let energy=max(0,min(1,amplitude)),seal=value[3]
        return SpeechPose(jaw:value[0]*(0.30+0.70*energy)*(1-seal),
                          round:value[1],wide:value[2],seal:seal,phonetic:true)
    }
}

struct SpeechPacket {
    let wav:Data,motion:SpeechMotion?
    let requestID:Int?
    init?(_ packet:Data) {
        if !packet.starts(with:Data("VSM1".utf8)) {wav=packet;motion=nil;requestID=nil;return}
        guard packet.count>=8 else{return nil}
        let n=packet[4..<8].reduce(0){$0*256+Int($1)}
        guard n>0,n<262144,packet.count>n+8+44 else{return nil}
        let audio=packet.subdata(in:n+8..<packet.count)
        guard audio.starts(with:Data("RIFF".utf8)) else{return nil}
        let metadata=packet.subdata(in:8..<8+n)
        requestID=((try? JSONSerialization.jsonObject(with:metadata)) as? [String:Any])?["id"] as? Int
        wav=audio;motion=SpeechMotion(metadata,wav:audio)
    }
}
