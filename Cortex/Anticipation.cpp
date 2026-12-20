#include "Anticipation.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <new>

namespace {
constexpr int Regions=95,Classes=4,Capacity=48;
constexpr float Window=0.340f,MatchRadius=0.125f,Forget=0.978f;
constexpr uint32_t Visual=1,Auditory=2;
using Rates=std::array<float,Regions>;
struct Feature {
    Rates rate{};
    std::array<float,3> role{};  // left screen, right screen, auditory-only
};
struct Context {Feature current,previous;};
struct Node {
    Context center;
    std::array<float,Classes> count{};
    float reliability=0.82f;
    uint64_t touched=0;
    bool used=false;
    float support() const {
        float a=0;for(float c:count)a+=c;return a;
    }
};
float unit(float x){return std::clamp(x,0.f,1.f);}
Feature makeFeature(const Rates& raw,const CortexRegion *regions){
    Feature f;
    int left=0,right=0,audio=0;
    for(int i=0;i<Regions;++i){
        f.rate[i]=std::min(1.5f,std::log1p(raw[i])/3.f);
        // The atlas hemisphere side codes are ipsilateral regions.
        if(regions[i].roles==Visual){
            if(regions[i].side==2){f.role[0]+=raw[i];++left;}
            if(regions[i].side==1){f.role[1]+=raw[i];++right;}
        }
        if(regions[i].roles==Auditory){f.role[2]+=raw[i];++audio;}
    }
    if(left)f.role[0]/=left;
    if(right)f.role[1]/=right;
    if(audio)f.role[2]/=audio;
    return f;
}
int observed(const Feature &f){
    const float l=f.role[0],r=f.role[1],a=f.role[2];
    const float v=std::abs(l-r);
    const bool directional=v>2.4f && std::max(l,r)>3.2f;
    const bool heard=a>3.3f;
    // Simultaneous channels and symmetric bright activity are uncertain
    // supervision. A low distribution on all three channels is quiet.
    if(heard && (directional || std::max(l,r)>3.8f))return AnticipationUnknown;
    if(directional)return l>r?AnticipationLeft:AnticipationRight;
    if(heard)return AnticipationSpeech;
    if(std::max(l,r)>3.8f || v>1.7f || a>2.75f)return AnticipationUnknown;
    return AnticipationQuiet;
}
float featureDistance(const Feature& a,const Feature& b){
    float d=0;
    for(int i=0;i<Regions;++i){const float diff=a.rate[i]-b.rate[i];d+=diff*diff;}
    float roles=0;
    for(int i=0;i<3;++i){const float diff=std::log1p(a.role[i])-std::log1p(b.role[i]);roles+=diff*diff/9.f;}
    return 0.74f*std::sqrt(d/Regions)+0.26f*std::sqrt(roles/3);
}
float distance(const Context& a,const Context& b){
    return 0.57f*featureDistance(a.current,b.current)+0.43f*featureDistance(a.previous,b.previous);
}
void moveToward(Feature& a,const Feature& b,float gain){
    for(int i=0;i<Regions;++i)a.rate[i]+=(b.rate[i]-a.rate[i])*gain;
    for(int i=0;i<3;++i)a.role[i]+=(b.role[i]-a.role[i])*gain;
}
struct Learner {
    std::array<Node,Capacity> nodes{};
    std::array<float,Classes> prior{};
    Rates windowSum{};
    float elapsed=0;
    Feature previous{};
    Context pending{};
    bool previousValid=false,pendingValid=false;
#ifdef ANTICIPATION_QA
    bool ignoreHistory=false;
#endif
    AnticipationReport out={AnticipationUnknown,AnticipationUnknown,0,0,0,0,0};

    void reset(){
        *this=Learner{};
    }
    void discontinuity(){
        elapsed=0;windowSum={};previousValid=pendingValid=false;
        out={AnticipationUnknown,AnticipationUnknown,0,0,0,0,out.windows};
    }
    void decay(){
        for(float &p:prior)p*=Forget;
        for(auto &node:nodes)if(node.used){
            for(float &c:node.count)c*=Forget;
            if(node.support()<0.025f)node.used=false;
        }
    }
    Node *find(const Context& key,float &d){
        Node *best=nullptr;d=MatchRadius;
        for(auto &node:nodes)if(node.used){
            const float x=distance(key,node.center);
            if(x<d){d=x;best=&node;}
        }
        return best;
    }
    Node &create(const Context& key){
        Node *candidate=&nodes[0];
        for(auto &node:nodes){
            if(!node.used){candidate=&node;break;}
            if(node.support()<candidate->support())candidate=&node;
        }
        *candidate=Node{};
        candidate->used=true;
        candidate->center=key;
        return *candidate;
    }
    void train(const Context& key,int actual){
        float d=0;
        Node *chosen=find(key,d);
        Node &node=chosen?*chosen:create(key);
        const float before=node.support();
        if(before>1.5f){
            const int prediction=int(std::max_element(node.count.begin(),node.count.end())-node.count.begin());
            const bool right=prediction==actual;
            // An unexpected outcome lowers the same context's reliability
            // much faster than another expected result restores it.
            node.reliability+=(right?0.24f:0.70f)*((right?1.f:0.f)-node.reliability);
        }
        node.count[actual]+=1.f;
        if(chosen){
            const float gain=std::max(0.06f,0.20f/(1.f+before*0.10f));
            moveToward(node.center.current,key.current,gain);
            moveToward(node.center.previous,key.previous,gain);
        }
        node.touched=out.windows;
    }
    void predict(const Context& key){
        float d=0;
        Node *node=find(key,d);
        if(!node)return;
        const float n=node->support();
        if(n<1.0f)return;
        int first=0,second=1;
        if(node->count[second]>node->count[first])std::swap(first,second);
        for(int k=2;k<Classes;++k){
            if(node->count[k]>node->count[first]){second=first;first=k;}
            else if(node->count[k]>node->count[second])second=k;
        }
        const float probability=(node->count[first]+0.16f)/(n+0.64f);
        const float margin=(node->count[first]-node->count[second])/(n+0.64f);
        float global=0;for(float v:prior)global+=v;
        const float baseline=(prior[first]+0.4f)/(global+1.6f);
        const float above=unit((probability-baseline)/std::max(0.10f,1.f-baseline));
        const float diversity=unit((1.f-baseline)/0.35f);
        const float fit=unit(1.f-d/(MatchRadius*1.6f));
        float confidence=margin*(n/(n+2.f))*node->reliability*fit*
                         std::sqrt(above)*diversity;
        if(n<2.f)confidence=0;
        out.kind=uint32_t(first);out.probability=probability;
        out.confidence=unit(confidence);out.support=n;out.distance=d;
    }
    void finish(const CortexRegion *regions){
        Rates average{};
        for(int i=0;i<Regions;++i)average[i]=windowSum[i]/Window;
        const Feature f=makeFeature(average,regions);
        const int actual=observed(f);
        out={AnticipationUnknown,uint32_t(actual),0,0,0,0,out.windows+1};
        decay();
        if(actual!=AnticipationUnknown){
            // This target is the event just observed, after the previous
            // prediction horizon. It trains the prior context, never itself.
            prior[actual]+=1;
            if(pendingValid)train(pending,actual);
        }
        if(previousValid && actual!=AnticipationUnknown){
            Context key={f,previous};
#ifdef ANTICIPATION_QA
            if(ignoreHistory)key.previous={};
#endif
            predict(key);
            pending=key;
            pendingValid=true;
        }else pendingValid=false;
        previous=f;
        previousValid=actual!=AnticipationUnknown;
    }
    int observe(const CortexRegion *r,int n,float seconds,AnticipationReport *report){
        if(!r || n!=Regions || !std::isfinite(seconds) || seconds<=0 || seconds>0.180f){
            discontinuity();if(report)*report=out;return 0;
        }
        int vl=0,vr=0,audio=0;
        for(int i=0;i<Regions;++i){
            if(!std::isfinite(r[i].activity)||r[i].activity<0||r[i].activity>500.f){
                discontinuity();if(report)*report=out;return 0;
            }
            if(r[i].roles==Visual){vl+=(r[i].side==2);vr+=(r[i].side==1);}
            audio+=(r[i].roles==Auditory);
        }
        if(vl<2||vr<2||audio<1){discontinuity();if(report)*report=out;return 0;}
        bool completed=false;
        while(seconds>1e-6f){
            const float span=std::min(seconds,Window-elapsed);
            for(int i=0;i<Regions;++i)windowSum[i]+=r[i].activity*span;
            elapsed+=span;seconds-=span;
            if(elapsed>=Window-1e-5f){
                finish(r);elapsed=0;windowSum={};completed=true;
            }
        }
        if(report)*report=out;
        return completed?1:0;
    }
};
}
extern "C" {
void *anticipation_create(){return new(std::nothrow) Learner;}
void anticipation_close(void *p){delete static_cast<Learner*>(p);}
void anticipation_reset(void *p){if(p)static_cast<Learner*>(p)->reset();}
void anticipation_discontinuity(void *p){if(p)static_cast<Learner*>(p)->discontinuity();}
int anticipation_observe(void *p,const CortexRegion *r,int n,float seconds,AnticipationReport *out){
    if(!p){if(out)*out={AnticipationUnknown,AnticipationUnknown,0,0,0,0,0};return 0;}
    return static_cast<Learner*>(p)->observe(r,n,seconds,out);
}
uint64_t anticipation_bytes(void *p){return p?sizeof(Learner):0;}
#ifdef ANTICIPATION_QA
void anticipation_ablate_history(void *p,int enabled){
    if(p){auto *l=static_cast<Learner*>(p);l->reset();l->ignoreHistory=enabled!=0;}
}
#endif
}
