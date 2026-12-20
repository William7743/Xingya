#include "RewardTransfer.h"
#include "RegionalBrain.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <limits>
#include <memory>
#include <vector>
namespace {
constexpr uint32_t bins=28;
constexpr float preDecay=0.920044415f;
constexpr double ttl=30.0,tau=12.0;
constexpr float eta=1.6f,gateEta=1.1f,structure=0.8f,orientationEta=0.6f;
constexpr float minConfidence=0.65f,minSupport=0.45f,minCompatibility=0.60f;
constexpr uint32_t surpriseWindow=10,minimumConfirms=4;
constexpr float surpriseThreshold=0.65f,distinctCorrelation=0.88f;
struct CoreCloser {void operator()(void *p)const{cortex_close(p);}};
struct Feature {uint32_t cell;float value;};
using Sparse=std::vector<Feature>;
using Row=std::array<float,3>; // routing, side, movement
using PulseSketch=std::array<double,32>;
struct Surprise {PulseSketch trace{};uint64_t feedback=0;};
static float sigmoid(float x){return 1.f/(1.f+std::exp(-std::clamp(x,-12.f,12.f)));}
struct Projection {float role,side,shape,support;};

struct Transfer {
    std::unique_ptr<void,CoreCloser> core;
    const uint32_t count,seed;
    uint64_t random,serial=0,pending=0;
    double started=0,lastTime=-1;
    uint32_t changed=0,spikes=0,resets=0,confirms=0,surpriseCount=0;
    uint64_t feedbackSerial=0;
    float pendingSupport=0;
    std::array<Surprise,3> surprises{};
    int mode=0;
    std::vector<Row> weights;
    std::vector<float> support,trace;
    std::vector<uint32_t> common,active;
    Sparse a,b;
    std::vector<std::pair<uint32_t,Row>> updates;
    float orientation=0.35f;
    float gate=0.5f,qa=0.5f,qb=0.5f,pSide=0.5f,pShape=0.5f;
    float aSide=0,bSide=0,aShape=0,bShape=0,dRole=0;
    int side=0,shape=0;
    std::array<float,bins> decay{};
    Transfer(uint32_t n,uint32_t degree,uint32_t key):core(cortex_create(n,degree,key)),
      count(cortex_trial_cells(core.get())),seed(key?key:912271),random(uint64_t(seed)^0x7139278a5b491fabULL),
      weights(count),support(count),trace(count),common(count,(1u<<bins)-1){
        if(!core||!count)throw std::bad_alloc();
        active.reserve(count);a.reserve(count);b.reserve(count);updates.reserve(size_t(count)*2);
        decay[0]=1.f;for(uint32_t i=1;i<bins;i++)decay[i]=preDecay*decay[i-1];
        std::vector<uint32_t> observed(count);
        for(uint64_t j=0;j<4;j++){
            std::fill(observed.begin(),observed.end(),0u);
            uint64_t code=(0xdaba0ae8e54f2133ULL+0x9e3779b97f4a7c15ULL*j)^uint64_t(seed);
            if(!cortex_sparse_trial(core.get(),code,&Transfer::calibrationSink,&observed))throw std::bad_alloc();
            for(uint32_t i=0;i<count;i++)common[i]&=observed[i];
        }
        initialise();
    }
    uint64_t rng(){uint64_t x=(random+=0x9e3779b97f4a7c15ULL);x=(x^(x>>30))*0xbf58476d1ce4e5b9ULL;x=(x^(x>>27))*0x94d049bb133111ebULL;return x^(x>>31);}
    float uniform(){return float((double(rng()>>11)+0.5)/9007199254740992.0);}
    float gumbel(){return -std::log(-std::log(std::clamp(uniform(),1e-6f,1.f-1e-6f)));}
    void initialise(){
        random=uint64_t(seed)^0x7139278a5b491fabULL;
        // Small label-free initial asymmetry breaks the binary routing
        // symmetry. Side and movement projections have no initial bias.
        for(auto &w:weights)w={(uniform()-0.5f)*0.16f,0,0};
        std::fill(support.begin(),support.end(),0.f);
        orientation=0.35f;changed=0;resets=0;confirms=0;surpriseCount=0;feedbackSerial=0;discard();
    }
    void discard(){pending=0;a.clear();b.clear();}
    uint64_t bytes()const{
        return sizeof(*this)+cortex_bytes(core.get())+weights.capacity()*sizeof(Row)
         +(support.capacity()+trace.capacity())*sizeof(float)+(common.capacity()+active.capacity())*sizeof(uint32_t)
         +(a.capacity()+b.capacity())*sizeof(Feature)+updates.capacity()*sizeof(std::pair<uint32_t,Row>);
    }
    static uint64_t hashCell(uint64_t x){
        x=(x^(x>>30))*0xbf58476d1ce4e5b9ULL;
        x=(x^(x>>27))*0x94d049bb133111ebULL;
        return x^(x>>31);
    }
    PulseSketch pulseSketch()const{
        PulseSketch trace{};
        auto add=[&](const Sparse &features){
            for(auto e:features){
                const uint64_t signs=hashCell(uint64_t(e.cell)+0x9e3779b97f4a7c15ULL);
                for(uint32_t j=0;j<trace.size();j++)trace[j]+=(signs&(1ULL<<j))?e.value:-e.value;
            }
        };
        // Order-independent, compressed geometry of the two actual spike
        // traces. It contains neither input code nor target or output label.
        add(a);add(b);
        double sum=0;for(double v:trace)sum+=v*v;
        if(sum>1e-12){const double scale=1/std::sqrt(sum);for(double &v:trace)v*=scale;}
        return trace;
    }
    void expireSurprises(){
        uint32_t j=0;for(uint32_t i=0;i<surpriseCount;i++)if(feedbackSerial-surprises[i].feedback<=surpriseWindow)surprises[j++]=surprises[i];
        surpriseCount=j;
    }
    bool markSurprise(){
        const auto x=pulseSketch();
        for(uint32_t i=0;i<surpriseCount;i++){
            double correlation=0;for(uint32_t j=0;j<x.size();j++)correlation+=x[j]*surprises[i].trace[j];
            if(correlation>=distinctCorrelation){surprises[i].feedback=feedbackSerial;return false;}
        }
        if(surpriseCount<surprises.size())surprises[surpriseCount++]={x,feedbackSerial};
        return surpriseCount==surprises.size();
    }
    void relearn(){
        // Only this isolated session is affected, and only after distributed
        // contradictory high-confidence feedback. Keep a small residual of
        // the learned projection but re-open both routing orientations.
        changed=0;
        for(auto &w:weights)for(float &value:w){const float next=0.05f*value;if(next!=value){value=next;changed++;}}
        std::fill(support.begin(),support.end(),0.f);
        orientation=0.35f;confirms=0;surpriseCount=0;resets++;
        discard();
    }
    static void calibrationSink(void *p,uint32_t tick,const uint32_t *ids,uint32_t n){
        auto &v=*static_cast<std::vector<uint32_t>*>(p);
        for(uint32_t i=0;i<n;i++)if(ids[i]<v.size())v[ids[i]]|=1u<<tick;
    }
    static void eventSink(void *p,uint32_t t,const uint32_t *ids,uint32_t n){
        auto &x=*static_cast<Transfer*>(p);x.spikes+=n;
        if(x.mode==2)return;
        for(uint32_t j=0;j<n;j++){
            uint32_t i=ids[j];if(i>=x.count)continue;
            if(x.trace[i]==0)x.active.push_back(i);
            const float impulse=(x.common[i]&(1u<<t))?0.08f:1.f;
            x.trace[i]+=impulse*x.decay[bins-1-t];
        }
    }
    bool sense(uint64_t code,Sparse &out){
        active.clear();std::fill(trace.begin(),trace.end(),0.f);out.clear();
        if(!cortex_sparse_trial(core.get(),code,&Transfer::eventSink,this))return false;
        float energy=0;
        for(uint32_t i:active){trace[i]=std::min(1.f,trace[i]);energy+=trace[i]*trace[i];}
        const float den=std::max(1.f,std::sqrt(energy));
        for(uint32_t i:active)if(trace[i]>1e-5f)out.push_back({i,trace[i]/den});
        return !out.empty()||mode==2;
    }
    Projection project(const Sparse &x)const{
        Projection y{};
        for(auto e:x){
            const auto &w=weights[e.cell];y.role+=w[0]*e.value;y.side+=w[1]*e.value;y.shape+=w[2]*e.value;
            y.support+=support[e.cell]*e.value*e.value;
        }
        return y;
    }
    // Two equal LIF cells compete. Gumbel-distributed intrinsic currents
    // realize exploratory binary choice; the monotonically driven membrane
    // threshold crossing determines the actual winning pulse. No label enters.
    int race(float logit,bool explore,uint32_t &postCount){
        const float utility0=-0.5f*logit+(explore?gumbel():0.f);
        const float utility1=+0.5f*logit+(explore?gumbel():0.f);
        const float drive0=1.8f+0.45f*std::tanh(utility0/2.f);
        const float drive1=1.8f+0.45f*std::tanh(utility1/2.f);
        float v0=0.15f,v1=0.15f;
        for(int t=0;t<16;t++){
            const float u0=0.74f*v0+0.26f*drive0,u1=0.74f*v1+0.26f*drive1;
            if(u0>=1||u1>=1){
                const float c0=u0>=1?(1-v0)/std::max(1e-6f,u0-v0):2.f;
                const float c1=u1>=1?(1-v1)/std::max(1e-6f,u1-v1):2.f;
                postCount++;return c1<c0?1:0;
            }
            v0=u0;v1=u1;
        }
        return -1;
    }
    int choose(uint64_t first,uint64_t second,double now,int explore,TransferChoice &out){
        out={};
        if(!std::isfinite(now)||now<0||now<lastTime||serial==std::numeric_limits<uint64_t>::max()||(explore!=0&&explore!=1))return 0;
        if(pending){if(now-started<=ttl)return 0;discard();}
        changed=0;spikes=0;out.corticalCells=count;lastTime=now;
        // Identical tokens offer no reliable two-factor separation.
        if(first==second){out.action=0;return 1;}
        if(!sense(first,a)||!sense(second,b)){discard();return 0;}
        out.corticalSpikes=spikes;out.preCells=uint32_t(a.size()+b.size());
        const auto x=project(a),y=project(b);
        qa=sigmoid(x.role);qb=sigmoid(y.role);dRole=x.role-y.role;
        aSide=x.side;bSide=y.side;aShape=x.shape;bShape=y.shape;
        const float orientationMix=std::tanh(orientation);
        const float gateLogit=orientationMix*dRole;
        gate=sigmoid(gateLogit);
        if(mode==3)gate=1;
        if(mode==4)gate=uniform()<0.5f?0.f:1.f;
        if(mode==5)gate=0.5f;
        // Both token pulse traces feed the selected factor population through
        // complementary learned soft routing. Token position is not a label.
        const float s=gate*aSide+(1-gate)*bSide;
        const float h=gate*bShape+(1-gate)*aShape;
        pSide=sigmoid(s);pShape=sigmoid(h);
        side=race(s,explore,out.actionSpikes);shape=race(h,explore,out.actionSpikes);
        if(side<0||shape<0){discard();return 0;}
        out.action=uint32_t(side+2*shape);
        out.route=gate>=0.5f?0u:1u;
        out.roleConfidence=std::max(gate,1-gate);
        out.roleCompatibility=qa*(1-qb)+(1-qa)*qb;
        out.tokenSupport[0]=x.support;out.tokenSupport[1]=y.support;
        pendingSupport=std::min(x.support,y.support);
        for(uint32_t action=0;action<4;action++)out.actionProbability[action]=
          (action&1?pSide:1-pSide)*(action&2?pShape:1-pShape);
        out.confidence=out.actionProbability[out.action];
        // For explicit training, uncertainty is the very reason to explore.
        // During blind performance, unfamiliar or weakly determined token
        // pairs are declined; evaluation can still inspect the raw candidate.
        const bool compatible=(mode==0||mode==6)?out.roleCompatibility>=minCompatibility:true;
        out.accepted=explore||(compatible&&surpriseCount<2&&confirms>=minimumConfirms&&out.confidence>=minConfidence&&x.support>=minSupport&&y.support>=minSupport);
        if(!out.accepted){discard();return 1;}
        pending=++serial;out.trial=pending;started=now;
        return 1;
    }
    int feedback(uint64_t token,int reward,double now){
        if(!token||token!=pending||(reward!=1&&reward!=-1)||!std::isfinite(now)||now<lastTime||now<started)return 0;
        if(now-started>ttl){discard();return 0;}
        changed=0;lastTime=now;
        if(mode!=1){
            const float decayReward=float(std::exp(-(now-started)/tau));
            const float c=(side?pSide:1-pSide)*(shape?pShape:1-pShape);
            ++feedbackSerial;expireSurprises();
            if(reward>0 && c>=surpriseThreshold)confirms++;
            if(reward<0 && c>=surpriseThreshold && pendingSupport>=0.60f && confirms>=minimumConfirms){
                if(markSurprise()){relearn();return 1;}
            }
            // Binary correctness likelihood of the *actually chosen* two-bit
            // action. Positive feedback confirms both postsynaptic winners.
            // Negative feedback does not identify the wrong bit: its scalar
            // likelihood gradient apportions blame by current uncertainty.
            const float signal=reward==1?1.f:-std::min(4.f,c/std::max(0.015f,1-c));
            const float ds=signal*(float(side)-pSide),dh=signal*(float(shape)-pShape);
            const float gateGradient=(ds*(aSide-bSide)+dh*(bShape-aShape))*gate*(1-gate);
            const float orientationMix=std::tanh(orientation);
            float ra=0,rb=0;
            if(mode!=3&&mode!=4&&mode!=5){
                ra=gateGradient*orientationMix;rb=-ra;
                if(mode!=6){
                    // The only prior is that an input pair contains opposite
                    // latent roles. Learn their compatibility without labels;
                    // orientation into side/shape remains reward dependent.
                    const float opposite=std::max(0.025f,qa*(1-qb)+(1-qa)*qb);
                    ra+=structure*qa*(1-qa)*(1-2*qb)/opposite;
                    rb+=structure*qb*(1-qb)*(1-2*qa)/opposite;
                }
                orientation=std::clamp(orientation+orientationEta*decayReward*gateGradient*dRole*(1-orientationMix*orientationMix),-3.f,3.f);
            }
            const std::array<float,3> updateA={gateEta*ra,eta*ds*gate,eta*dh*(1-gate)};
            const std::array<float,3> updateB={gateEta*rb,eta*ds*(1-gate),eta*dh*gate};
            // Merge identical cells before changing shared weights so each
            // actual synaptic projection is counted once per feedback.
            updates.clear();
            for(auto e:a)updates.push_back({e.cell,{e.value*updateA[0],e.value*updateA[1],e.value*updateA[2]}});
            for(auto e:b)updates.push_back({e.cell,{e.value*updateB[0],e.value*updateB[1],e.value*updateB[2]}});
            std::sort(updates.begin(),updates.end(),[](auto &x,auto &y){return x.first<y.first;});
            for(size_t i=0;i<updates.size();){
                const uint32_t id=updates[i].first;Row sum{};
                do{for(size_t j=0;j<3;j++)sum[j]+=updates[i].second[j];i++;}while(i<updates.size()&&updates[i].first==id);
                for(size_t j=0;j<3;j++){
                    auto &w=weights[id][j];const float next=std::clamp(w+decayReward*sum[j],-3.f,3.f);
                    if(next!=w){w=next;changed++;}
                }
            }
            for(auto e:a)support[e.cell]=std::min(1.f,support[e.cell]+1.2f*e.value);
            for(auto e:b)support[e.cell]=std::min(1.f,support[e.cell]+1.2f*e.value);
        }
        discard();return 1;
    }
};
}
extern "C" {
void *transfer_create(uint32_t n,uint32_t d,uint32_t seed){if(n<256||n>100000||d<8||d>256)return nullptr;try{return new Transfer(n,d,seed);}catch(...){return nullptr;}}
void transfer_close(void *h){delete static_cast<Transfer*>(h);}
int transfer_choose(void *h,uint64_t a,uint64_t b,double now,int explore,TransferChoice *out){if(!out)return 0;*out={};if(!h)return 0;try{return static_cast<Transfer*>(h)->choose(a,b,now,explore,*out);}catch(...){return 0;}}
int transfer_feedback(void *h,uint64_t trial,int32_t reward,double now){if(!h)return 0;try{return static_cast<Transfer*>(h)->feedback(trial,reward,now);}catch(...){return 0;}}
int transfer_discard(void *h,uint64_t token){if(!h||!token)return 0;auto &c=*static_cast<Transfer*>(h);if(c.pending!=token)return 0;c.discard();return 1;}
void transfer_clear(void *h){if(h)static_cast<Transfer*>(h)->initialise();}
uint32_t transfer_changes(void *h){return h?static_cast<Transfer*>(h)->changed:0;}
uint64_t transfer_bytes(void *h){return h?static_cast<Transfer*>(h)->bytes():0;}
#ifdef TRANSFER_QA
void transfer_ablation(void *h,int m){if(h)static_cast<Transfer*>(h)->mode=m;}
uint32_t transfer_qa_resets(void *h){return h?static_cast<Transfer*>(h)->resets:0;}
#endif
}
