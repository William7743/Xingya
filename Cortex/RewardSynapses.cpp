#include "RewardSynapses.h"
#include "RegionalBrain.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <limits>
#include <memory>
#include <vector>

namespace {
constexpr uint32_t actions=4,units=3;
constexpr uint32_t raceStart=20,trialSteps=28;
constexpr float preDecay=0.920044415f; // 24 ms spike trace at 2 ms/step
constexpr double traceSeconds=12.0,expirySeconds=30.0;
struct CoreDeleter {void operator()(void *p)const {cortex_close(p);}};
using Synapses=std::array<float,actions>;
struct Crossing {float phase;uint32_t group;};

struct Circuit {
    std::unique_ptr<void,CoreDeleter> cortex;
    uint32_t cells,seed;
    uint64_t serial=0,pending=0,random;
    double began=0,lastTime=-1;
    uint32_t changed=0;
    int ablation=0;
    // Learned population projections. Each indexed value is one adjustable
    // efficacy from a real cortical cell to one three-neuron action group.
    std::vector<Synapses> weights;
    std::vector<float> pre;
    std::vector<uint32_t> last,active,commonBackground;
    std::array<std::vector<float>,actions> eligibility;
    std::vector<std::pair<uint32_t,float>> pendingTrace;
    std::array<std::array<float,units>,actions> voltage{};
    std::array<std::array<bool,units>,actions> fired{};
    std::array<float,actions> exploration{};
    std::array<float,trialSteps> decay{};
    RewardChoice result{};
    float pendingEvidence=0;
    uint32_t winner=actions;

    Circuit(uint32_t requested,uint32_t degree,uint32_t key):
        cortex(cortex_create(requested,degree,key)),cells(cortex_trial_cells(cortex.get())),seed(key?key:912271),
        random(uint64_t(seed)^0x7b58d1f41a92bc9eULL),weights(cells),pre(cells),last(cells),commonBackground(cells,(1u<<trialSteps)-1) {
        if(!cortex||!cells)throw std::bad_alloc();
        for(auto &e:eligibility)e.resize(cells);
        active.reserve(cells);pendingTrace.reserve(cells);
        decay[0]=1;
        for(uint32_t i=1;i<trialSteps;i++)decay[i]=decay[i-1]*preDecay;
        // Unlabeled calibration of repeatable spontaneous/tonic activity.
        // The cortex resets deterministically for each isolated probe. Only
        // events recurring at the very same cell and 2ms bin in all four
        // unrelated random stimulus probes are attenuated in the readout.
        std::vector<uint32_t> observed(cells);
        for(uint64_t j=0;j<4;j++){
            std::fill(observed.begin(),observed.end(),0u);
            const uint64_t calibrationCode=(0xdaba0ae8e54f2133ULL+0x9e3779b97f4a7c15ULL*j)^uint64_t(seed);
            if(!cortex_sparse_trial(cortex.get(),calibrationCode,&Circuit::calibrationSink,&observed))throw std::bad_alloc();
            for(uint32_t i=0;i<cells;i++)commonBackground[i]&=observed[i];
        }
    }
    static void calibrationSink(void *context,uint32_t tick,const uint32_t *ids,uint32_t n){
        auto &probe=*static_cast<std::vector<uint32_t>*>(context);
        for(uint32_t j=0;j<n;j++)if(ids[j]<probe.size())probe[ids[j]]|=1u<<tick;
    }
    uint64_t rng(){
        uint64_t x=(random+=0x9e3779b97f4a7c15ULL);
        x=(x^(x>>30))*0xbf58476d1ce4e5b9ULL;
        x=(x^(x>>27))*0x94d049bb133111ebULL;
        return x^(x>>31);
    }
    float noise(){
        const double u=(double(rng()>>11)+0.5)/9007199254740992.0;
        return 0.14f*float(std::clamp(-std::log(-std::log(u))-0.57721566,-1.8,1.8));
    }
    void discard(){pending=0;pendingTrace.clear();}
    void clear(){
        discard();changed=0;
        std::fill(weights.begin(),weights.end(),Synapses{});
        random=uint64_t(seed)^0x7b58d1f41a92bc9eULL;
    }
    uint64_t memory()const{
        uint64_t n=sizeof(*this)+cortex_bytes(cortex.get())+weights.capacity()*sizeof(Synapses)
            +pre.capacity()*sizeof(float)+(last.capacity()+active.capacity()+commonBackground.capacity())*sizeof(uint32_t)
            +pendingTrace.capacity()*sizeof(std::pair<uint32_t,float>);
        for(const auto &e:eligibility)n+=e.capacity()*sizeof(float);
        return n;
    }
    float trace(uint32_t i,uint32_t t)const {return std::min(1.f,pre[i]*decay[t-last[i]]);}
    void onSpikes(uint32_t t,const uint32_t *indices,uint32_t n){
        result.corticalSpikes+=n;
        if(winner<actions)return;
        if(ablation!=2)for(uint32_t j=0;j<n;j++){
            const uint32_t i=indices[j];
            if(i>=cells)continue;
            const float impulse=(ablation!=5 && (commonBackground[i]&(1u<<t)))?0.08f:1.f;
            if(pre[i]==0){active.push_back(i);pre[i]=impulse;}
            else pre[i]=pre[i]*decay[t-last[i]]+impulse;
            last[i]=t;
        }
        if(t<raceStart)return;
        std::array<float,actions> score{};
        float energy=0;
        for(uint32_t i:active){
            const float x=trace(i,t);
            energy+=x*x;
            for(uint32_t a=0;a<actions;a++)score[a]+=weights[i][a]*x;
        }
        const float norm=std::max(1.f,std::sqrt(energy));
        for(auto &s:score)s/=norm;
        // Three leaky action cells per group receive the same population
        // synaptic input but have staggered firing thresholds. Intrinsic
        // exploration is independent of the code. Two spikes establish a
        // winning group; lateral inhibition stops the rest of the race.
        std::array<Crossing,actions*units> crossings{};
        uint32_t count=0;
        for(uint32_t a=0;a<actions;a++){
            const float current=1.40f+0.11f*float(t-raceStart)+0.56f*std::tanh(score[a])+exploration[a];
            for(uint32_t j=0;j<units;j++){
                if(fired[a][j])continue;
                const float threshold=0.92f+0.07f*float(j);
                const float old=voltage[a][j];
                const float u=0.74f*old+0.26f*current;
                voltage[a][j]=u;
                if(u>=threshold){
                    fired[a][j]=true;
                    voltage[a][j]=-0.10f;
                    crossings[count++]={std::clamp((threshold-old)/std::max(1e-7f,u-old),0.f,1.f),a};
                }
            }
        }
        std::sort(crossings.begin(),crossings.begin()+count,[](auto x,auto y){return x.phase<y.phase;});
        for(uint32_t j=0;j<count;j++){
            const uint32_t a=crossings[j].group;
            result.actionGroupSpikes[a]++;result.actionSpikes++;
            // Causal pre/post tag: only cortical spikes preceding each actual
            // action threshold crossing establish eligibility. This is the
            // causal (potentiating) side of reward-modulated STDP; negative
            // feedback later depresses the eligible projection.
            for(uint32_t i:active)eligibility[a][i]+=trace(i,t);
            if(result.actionGroupSpikes[a]<2)continue;
            winner=a;
            result.action=a;
            for(uint32_t k=0;k<actions;k++)result.evidence[k]=score[k];
            float rival=-std::numeric_limits<float>::infinity();
            for(uint32_t k=0;k<actions;k++)if(k!=a)rival=std::max(rival,score[k]);
            result.margin=score[a]-rival;
            float norm2=0;
            for(uint32_t i:active)norm2+=eligibility[a][i]*eligibility[a][i];
            const float scale=1/std::max(1.f,std::sqrt(norm2));
            pendingEvidence=0;
            for(uint32_t i:active){
                const float e=eligibility[a][i]*scale;
                if(e<=0.00001f)continue;
                pendingTrace.emplace_back(i,e);
                pendingEvidence+=weights[i][a]*e;
            }
            result.preCells=uint32_t(pendingTrace.size());
            return;
        }
    }
    static void sink(void *context,uint32_t t,const uint32_t *indices,uint32_t n){
        static_cast<Circuit*>(context)->onSpikes(t,indices,n);
    }
    int choose(uint64_t code,double now,RewardChoice &out){
        out={};
        if(!std::isfinite(now)||now<0||now<lastTime||serial==std::numeric_limits<uint64_t>::max())return 0;
        if(pending){if(now-began<=expirySeconds)return 0;discard();}
        changed=0;winner=actions;result={};result.corticalCells=cells;
        active.clear();pendingTrace.clear();std::fill(pre.begin(),pre.end(),0.f);
        for(auto &e:eligibility)std::fill(e.begin(),e.end(),0.f);
        for(uint32_t a=0;a<actions;a++){
            voltage[a].fill(0.28f);fired[a].fill(false);
            exploration[a]=ablation==4?0.f:noise();
        }
        if(!cortex_sparse_trial(cortex.get(),code,&Circuit::sink,this)||winner>=actions||
           (result.preCells==0 && ablation!=2)){discard();return 0;}
        pending=++serial;began=lastTime=now;
        result.trial=pending;out=result;
        return 1;
    }
    int feedback(uint64_t token,int32_t reward,double now){
        if(!token||token!=pending||(reward!=1&&reward!=-1)||!std::isfinite(now)||now<lastTime||now<began)return 0;
        const double age=now-began;
        if(age>expirySeconds){discard();return 0;}
        changed=0;lastTime=now;
        if(ablation!=1){
            const float decay=ablation==3?1.f:float(std::exp(-age/traceSeconds));
            // Bounded, score-dependent gain prevents repeated rewards from
            // making a practiced association impossible to reverse. Only the
            // single scalar correct/incorrect signal enters plasticity.
            const float gain=std::clamp(1.45f-float(reward)*pendingEvidence,0.f,3.f);
            const float amount=0.85f*decay*float(reward)*gain;
            for(auto [i,e]:pendingTrace){
                auto &w=weights[i][winner];
                const float update=std::clamp(w+amount*e,-2.f,2.f);
                if(update!=w){w=update;changed++;}
            }
        }
        discard();
        return 1;
    }
};
}
extern "C" {
void *reward_circuit_create(uint32_t n,uint32_t degree,uint32_t seed){
    if(n<256||n>100000||degree<8||degree>256)return nullptr;
    try{return new Circuit(n,degree,seed);}catch(...){return nullptr;}
}
void reward_circuit_close(void *h){delete static_cast<Circuit*>(h);}
int reward_circuit_choose(void *h,uint64_t code,double now,RewardChoice *out){
    if(!out)return 0;*out={};
    if(!h)return 0;
    try{return static_cast<Circuit*>(h)->choose(code,now,*out);}catch(...){return 0;}
}
int reward_circuit_feedback(void *h,uint64_t token,int32_t reward,double now){
    return h?static_cast<Circuit*>(h)->feedback(token,reward,now):0;
}
int reward_circuit_discard(void *h,uint64_t token){
    if(!h||!token)return 0;
    auto &c=*static_cast<Circuit*>(h);if(token!=c.pending)return 0;
    c.discard();return 1;
}
void reward_circuit_clear(void *h){if(h)static_cast<Circuit*>(h)->clear();}
uint64_t reward_circuit_bytes(void *h){return h?static_cast<Circuit*>(h)->memory():0;}
uint32_t reward_circuit_changes(void *h){return h?static_cast<Circuit*>(h)->changed:0;}
#ifdef REWARD_QA
void reward_circuit_ablation(void *h,int mode){if(h)static_cast<Circuit*>(h)->ablation=mode;}
double reward_circuit_weight_l1(void *h){
    double total=0;if(h)for(const auto &row:static_cast<Circuit*>(h)->weights)for(float w:row)total+=std::abs(w);
    return total;
}
#endif
}
