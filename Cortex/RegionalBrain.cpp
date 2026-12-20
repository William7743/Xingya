// Regional spiking surrogate, single-threaded and deterministic. Human MRI
// constrains the undirected, between-area sampling distribution only. Local
// cells, biophysics, directed contacts, delays and motor readout are synthetic.
#include "RegionalBrain.h"
#include "../HumanAtlas/Atlas.inc"
#include <cstdint>
#include <cstdlib>
#include <iterator>
#include <memory>
#include <cmath>
#include <algorithm>
#include <array>
#include <limits>
#include <vector>
#if defined(__x86_64__)
#include <immintrin.h>
#endif
namespace {
using namespace human_atlas;
constexpr uint32_t Areas=std::size(nodes);
constexpr uint32_t TargetMask=(1u<<24)-1, Long=1u<<28, Negative=1u<<29;
constexpr uint32_t Visual=1u<<0,Auditory=1u<<1,Somatic=1u<<2,Motor=1u<<3,
  Attention=1u<<4,Decision=1u<<5,Memory=1u<<6,Arousal=1u<<7,Affect=1u<<8,
  Vestibular=1u<<9,Language=1u<<10;
constexpr float dt=0.002f;
static inline float unit(float a){return std::isfinite(a)?std::clamp(a,0.f,1.f):0.f;}
static inline float one(float a){return std::clamp(a,0.f,1.f);}
struct RNG {
    uint32_t x;
    uint32_t next(){x^=x<<13;x^=x>>17;x^=x<<5;return x;}
    float f(){return (next()>>8)*(1.f/16777216.f);}
    uint32_t below(uint32_t n){return uint32_t(uint64_t(next())*n>>32);}
};
struct Target {float cdf;uint32_t region,lag;};
struct Pool {
    uint32_t side=0,roles=0,emitted=0;
    float hz=0,drive=0,mean=0,shunt=0;
};
// These are engineering time constants, not parameters fitted to tissue.
// Inputs are already normalized. A low-pass impulse is scaled to preserve
// its integrated drive relative to the instantaneous point model.
struct Compartments {
    static constexpr float b=0.67f,a=0.875f,h=0.5f,segment=0.2f;
    static constexpr float syn=0.904837418f/0.095162582f;
    std::vector<float> basal,apical,inhibitory,ais;
    std::vector<unsigned char> masks;
    std::array<float,Areas> context{},distal{};
    int watched=-1;
    uint32_t samples=0,near[16]{},far[16]{};
    CortexCellSample trace[50]{};
    explicit Compartments(uint32_t n):basal(n),apical(n),inhibitory(n),ais(n),masks(n/Areas/8){}
    uint64_t memory()const{
        return sizeof(*this)+masks.capacity()+4ull*(basal.capacity()+apical.capacity()+inhibitory.capacity()+ais.capacity());
    }
    void clearTrace(){
        samples=0;std::fill_n(near,16,0u);std::fill_n(far,16,0u);
    }
    void clear(const std::vector<float> &voltage){
        clearTrace();
        for(auto *v:{&basal,&apical,&inhibitory})std::fill(v->begin(),v->end(),0.f);
        context.fill(0);distal.fill(0);ais=voltage;
    }
    static inline float gain(float local,float top){
        return 0.25f*local*std::min(0.9f,2.5f*top);
    }
};
struct Network {
    uint32_t count,per,k,excit,seed,tick=0,windowCount=0,windowExcit=0,recentCount=0;
    uint64_t arrivals=0;
    RNG random;
    std::array<Pool,Areas> pools;
    // One code per directed synapse: 24 target bits, 4 delay bits and flags.
    std::vector<uint32_t> graph,latest;
    std::vector<float> v,drive;
    std::unique_ptr<Compartments> detailed;
    std::array<std::vector<uint32_t>,16> mailbox;
    std::array<std::vector<uint32_t>,50> history;
    uint32_t windowE[50]={};
    float goalL=0,goalR=0,readiness=0,fixation=0,suppress=0,affinity=0;
    float salience=0,alarm=0,stability=1;
    int lesion=0;
    Network(uint32_t n,uint32_t degree,uint32_t key):
        count(n),per(n/Areas),k(degree),excit(per*4/5),seed(key?key:912271),random{seed} {
        static_assert(Areas>=2,"Human atlas required");
        graph.resize(size_t(count)*k);
        latest.resize(count);v.resize(count);drive.resize(count);
        std::array<std::vector<Target>,Areas> lists;
        std::array<float,Areas> totals{};
        auto add=[&](uint32_t a,uint32_t b,float weight,float mm){
            if(a>=Areas || b>=Areas || a==b || weight<=0 || !std::isfinite(weight))return;
            // Dampen the long right tail of tract counts. Delay is estimated
            // from length at an assumed 5.5 m/s, not measured conduction.
            totals[a]+=std::sqrt(weight);
            auto lag=mm>0 ? std::lround(mm/11.f):4L;
            lists[a].push_back({totals[a],b,uint32_t(std::clamp(lag,2L,15L))});
        };
        for(auto &e:edges){add(e.a,e.b,e.weight,e.length_mm);add(e.b,e.a,e.weight,e.length_mm);}
        for(uint32_t r=0;r<Areas;r++) {
            auto &p=pools[r];p.roles=nodes[r].roles;
            p.side=nodes[r].hemisphere[0]=='L'?1:nodes[r].hemisphere[0]=='R'?2:0;
            auto &out=lists[r];
            const uint32_t base=r*per;
            for(uint32_t j=0;j<per;j++) {
                uint32_t i=base+j;
                bool exc=j<excit;
                uint32_t distant=exc && !out.empty()?k/5:0;
                // An odd stride coprime to per visits distinct local cells.
                uint32_t step=1+random.below(per-1);
                for(;;){uint32_t a=per,b=step;while(b){auto c=a%b;a=b;b=c;}if(a==1)break;if(++step>=per)step=1;}
                uint32_t offset=random.below(per);
                auto dst=graph.data()+size_t(i)*k;
                for(uint32_t z=0;z<k-distant;z++){
                    if(offset==j) {offset+=step;if(offset>=per)offset-=per;}
                    dst[z]=uint32_t(base+offset)|(1u<<24)|(exc?0u:Negative);
                    offset+=step;if(offset>=per)offset-=per;
                }
                for(uint32_t z=k-distant;z<k;z++){
                    auto it=std::lower_bound(out.begin(),out.end(),random.f()*totals[r],
                          [](const Target &t,float y){return t.cdf<y;});
                    if(it==out.end())it=out.end()-1;
                    dst[z]=uint32_t(it->region*per+random.below(per))|(it->lag<<24)|Long;
                }
            }
        }
        reset();
    }
    void reset(){
        tick=windowCount=windowExcit=recentCount=0;arrivals=0;
        random.x=seed^0xc531eb91u;if(!random.x)random.x=74513;
        for(auto &x:mailbox)x.clear();
        for(auto &x:history)x.clear();
        for(auto &x:windowE)x=0;
        for(auto &p:pools){p.drive=p.hz=p.mean=p.shunt=0;p.emitted=0;}
        std::fill(latest.begin(),latest.end(),0u);
        for(uint32_t i=0;i<count;i++){
            v[i]=random.f()*0.94f;
            drive[i]=0.589f+random.f()*0.395f+((i%per)>=excit ? 0.006f:0.f);
        }
        goalL=goalR=readiness=fixation=suppress=affinity=salience=alarm=0;
        stability=1;
        if(detailed)detailed->clear(v);
    }
    uint64_t memory()const{
        uint64_t bytes=sizeof(*this)+4ull*(graph.capacity()+latest.capacity()+v.capacity()+drive.capacity());
        for(auto &x:history)bytes+=x.capacity()*4ull;
        for(auto &x:mailbox)bytes+=x.capacity()*4ull;
        if(detailed)bytes+=detailed->memory();
        return bytes;
    }
    // Region assignments are coarse, documented engineering masks. Signals arrive
    // via the visual, acoustic event, contact/load and goal channels. No image,
    // file contents, recorded voice or desktop capture enters this simulation.
    void stimuli(CortexInput x){
        const float novel=unit(x.novel),loom=unit(x.loom),go=unit(x.flyGo);
        const float sound=unit(x.sound),speaking=unit(x.speaking);
        const float left=std::max(unit(x.visualL),0.81f*unit(x.flyL));
        const float right=std::max(unit(x.visualR),0.81f*unit(x.flyR));
        for(auto &p:pools){
            // Contralateral representation in this model; no fine retinotopy.
            const float visual=p.side==1?right:p.side==2?left:(left+right)*0.5f;
            const float load=p.side==1?unit(x.touchR):p.side==2?unit(x.touchL):
                               (unit(x.touchL)+unit(x.touchR))*0.5f;
            float s=0;
            if(p.roles&Visual)s+=0.31f*visual+0.18f*loom;
            if(p.roles&Auditory)s+=0.31f*sound+0.13f*speaking;
            if(p.roles&Somatic)s+=0.29f*load+0.053f*unit(x.posture);
            if(p.roles&Vestibular)s+=0.18f*unit(x.posture)+0.21f*unit(x.predictError);
            if(p.roles&Motor)s+=0.24f*unit(x.locomotion)+0.11f*unit(x.command)+0.17f*go;
            if(p.roles&Attention)s+=0.095f*novel+0.068f*unit(x.task)+0.095f*visual;
            if(p.roles&Decision)s+=0.14f*unit(x.command)+0.105f*unit(x.explore)+0.12f*go;
            if(p.roles&Arousal)s+=0.29f*loom+0.095f*novel+0.076f*unit(x.effort);
            if(p.roles&Affect)s+=0.20f*unit(x.social)+0.08f*unit(x.reward)+0.15f*loom;
            if(p.roles&Language)s+=0.146f*speaking+0.113f*sound+0.066f*unit(x.task);
            if(p.roles&Memory)s+=0.19f*unit(x.task)+0.071f*unit(x.social);
            p.drive=std::min(s,0.488f);
            if(detailed){
                // Partition the existing drive. No second copy of these inputs
                // enters the soma. This split is a routing hypothesis.
                float top=0;
                if(p.roles&Motor)top+=0.11f*unit(x.command);
                if(p.roles&Attention)top+=0.068f*unit(x.task);
                if(p.roles&Decision)top+=0.14f*unit(x.command)+0.105f*unit(x.explore);
                if(p.roles&Affect)top+=0.08f*unit(x.reward);
                if(p.roles&Language)top+=0.066f*unit(x.task);
                if(p.roles&Memory)top+=0.19f*unit(x.task);
                detailed->context[&p-pools.data()]=std::min(top,p.drive);
            }
        }
    }
    inline void emitSpike(uint32_t i,uint32_t lim,std::vector<uint32_t>&bin,uint32_t &nE){
        v[i]=-0.103f;
        bin.push_back(i);
        nE+=uint32_t(i<lim);
        if(latest[i]==0 || tick+1-latest[i]>=50)recentCount++;
        latest[i]=tick+1;
        if(lesion==1)return;
        auto *targets=graph.data()+size_t(i)*k;
        // The original mailbox append order is retained, including for equal delays.
        const auto local=i<lim ? k-k/5:k;
        auto &next=mailbox[(tick+1)%16];
        if(lesion!=3)next.insert(next.end(),targets,targets+local);
        if(lesion!=2)for(uint32_t j=local;j<k;j++){
            uint32_t e=targets[j],lag=(e>>24)&15;
            mailbox[(tick+lag)%16].push_back(e);
        }
    }
#if defined(__x86_64__)
    // The baseline x86 build targets Penryn (no FMA). Each lane uses the exact
    // original single-precision operations, in order. All potential changes to
    // shared state happen in ascending cell order, as in the scalar loop.
    void updateSSE(uint32_t base,uint32_t lim,float extra,std::vector<uint32_t>&bin,uint32_t &nE){
        const __m128 leak=_mm_set1_ps(0.904837418f),feed=_mm_set1_ps(0.095162582f);
        const __m128 lower=_mm_set1_ps(-0.28f),threshold=_mm_set1_ps(1.f),e=_mm_set1_ps(extra);
        for(uint32_t i=base;i<base+per;i+=4){
            const __m128 previous=_mm_loadu_ps(v.data()+i),input=_mm_loadu_ps(drive.data()+i);
            const __m128 u=_mm_max_ps(_mm_add_ps(_mm_mul_ps(leak,previous),_mm_mul_ps(feed,_mm_add_ps(input,e))),lower);
            _mm_storeu_ps(v.data()+i,u);
            unsigned mask=unsigned(_mm_movemask_ps(_mm_cmpge_ps(u,threshold)));
            while(mask){const uint32_t j=uint32_t(__builtin_ctz(mask));emitSpike(i+j,lim,bin,nE);mask&=mask-1;}
        }
    }
#if !defined(CORTEX_FAST_FORCE_SSE)
    __attribute__((target("avx,no-fma")))
    void updateAVX(uint32_t base,uint32_t lim,float extra,std::vector<uint32_t>&bin,uint32_t &nE){
        const __m256 leak=_mm256_set1_ps(0.904837418f),feed=_mm256_set1_ps(0.095162582f);
        const __m256 lower=_mm256_set1_ps(-0.28f),threshold=_mm256_set1_ps(1.f),e=_mm256_set1_ps(extra);
        for(uint32_t i=base;i<base+per;i+=8){
            const __m256 previous=_mm256_loadu_ps(v.data()+i),input=_mm256_loadu_ps(drive.data()+i);
            const __m256 u=_mm256_max_ps(_mm256_add_ps(_mm256_mul_ps(leak,previous),_mm256_mul_ps(feed,_mm256_add_ps(input,e))),lower);
            _mm256_storeu_ps(v.data()+i,u);
            unsigned mask=unsigned(_mm256_movemask_ps(_mm256_cmp_ps(u,threshold,_CMP_GE_OQ)));
            while(mask){const uint32_t j=uint32_t(__builtin_ctz(mask));emitSpike(i+j,lim,bin,nE);mask&=mask-1;}
        }
    }
#endif
#endif
    int watch(int r,int offset){
        if(!detailed || r < -1 || r>=int(Areas) || offset>=int(per) || offset < -1)return -1;
        int id=-1;
        if(r!=-1){
            id=r*int(per);
            if(offset>=0)id+=offset;
            else {
                float closest=1.f;
                for(uint32_t j=r*per;j<r*per+excit;++j){
                    const float d=std::abs(drive[j]-0.946f);
                    if(d<closest){closest=d;id=int(j);}
                }
            }
        }
        if(id!=detailed->watched){
            detailed->watched=id;
            detailed->clearTrace();
        }
        return id;
    }
    void recordCell(Compartments &c,uint32_t i,float basal,float top,float inhibition){
        const auto slot=tick%16;
        const bool fired=c.ais[i]>=1.f;
        if(c.samples<50)c.trace[c.samples++]={tick+1,i,uint32_t(fired),c.near[slot],c.far[slot],
            basal,top,inhibition,Compartments::gain(basal,top),v[i],c.ais[i]};
        c.near[slot]=c.far[slot]=0;
        // Count only packets emitted while this cell was being observed.
        // Mirror each target's actual encoded delay, including equal delays.
        if(fired && lesion!=1){
            const auto *targets=graph.data()+size_t(i)*k;
            const auto local=i%per<excit ? k-k/5:k;
            for(uint32_t j=0;j<k;j++){
                if((j<local && lesion==3)||(j>=local && lesion==2))continue;
                uint32_t e=targets[j],lag=(e>>24)&15;
                ((e&Long)?c.far:c.near)[(tick+lag)%16]++;
            }
        }
    }
    static inline void integrate(uint32_t n,float local,float mean,float bias,
                float *__restrict B,float *__restrict A,float *__restrict H,
                float *__restrict Z,float *__restrict U,const float *__restrict tonic){
        for(uint32_t i=0;i<n;++i){
            const float l=B[i]+local,t=A[i]+mean;
            float net=tonic[i]+bias+(l+t-H[i])+Compartments::gain(l,t);
            float u=std::max(-0.28f,0.904837418f*U[i]+0.095162582f*net);
            U[i]=u;
            Z[i]=Compartments::segment*Z[i]+(1.f-Compartments::segment)*u;
            B[i]*=Compartments::b;A[i]*=Compartments::a;H[i]*=Compartments::h;
        }
    }
#if defined(__x86_64__) && !defined(CORTEX_CELL_SCALAR)
    // Eight independent lanes. No FMA or reduction across cells. Delivery
    // and threshold resets are applied in exactly the original cell order.
    __attribute__((target("avx,no-fma")))
    static void integrateAVX(uint32_t n,float local,float mean,float bias,
                float *__restrict B,float *__restrict A,float *__restrict H,
                float *__restrict Z,float *__restrict U,const float *__restrict tonic,
                unsigned char *__restrict masks){
        const auto l0=_mm256_set1_ps(local),t0=_mm256_set1_ps(mean),b0=_mm256_set1_ps(bias);
        for(uint32_t i=0;i<n;i+=8){
            const auto b=_mm256_loadu_ps(B+i),a=_mm256_loadu_ps(A+i),h=_mm256_loadu_ps(H+i);
            const auto l=b+l0,t=a+t0;
            const auto gain=(_mm256_set1_ps(.25f)*l)*_mm256_min_ps(_mm256_set1_ps(.9f),_mm256_set1_ps(2.5f)*t);
            const auto net=_mm256_loadu_ps(tonic+i)+b0+(l+t-h)+gain;
            const auto u=_mm256_max_ps(_mm256_set1_ps(-.28f),
                 _mm256_set1_ps(.904837418f)*_mm256_loadu_ps(U+i)+_mm256_set1_ps(.095162582f)*net);
            const auto z=_mm256_set1_ps(Compartments::segment)*_mm256_loadu_ps(Z+i)
                         +_mm256_set1_ps(1.f-Compartments::segment)*u;
            _mm256_storeu_ps(U+i,u);_mm256_storeu_ps(Z+i,z);
            _mm256_storeu_ps(B+i,b*_mm256_set1_ps(Compartments::b));
            _mm256_storeu_ps(A+i,a*_mm256_set1_ps(Compartments::a));
            _mm256_storeu_ps(H+i,h*_mm256_set1_ps(Compartments::h));
            masks[i/8]=static_cast<unsigned char>(_mm256_movemask_ps(_mm256_cmp_ps(z,_mm256_set1_ps(1.f),_CMP_GE_OQ)));
        }
    }
#endif
    void updateDetailed(uint32_t area,uint32_t base,uint32_t lim,float extra,
                        std::vector<uint32_t>&bin,uint32_t &nE){
        auto &c=*detailed;
        c.distal[area]+=(c.context[area]-c.distal[area])*0.125f;
        const float mean=c.distal[area];
        const float local=std::max(0.f,pools[area].mean-mean);
        const float bias=extra-pools[area].mean;
        // Keep the filter and spike delivery passes separate. Scalar recording
        // reads just one lane, never feeding the simulation.
        auto *B=c.basal.data();
        auto *A=c.apical.data();
        auto *H=c.inhibitory.data();
        auto *Z=c.ais.data();
        auto *U=v.data();
        const auto *tonic=drive.data();
        const uint32_t watching=uint32_t(c.watched);
        const bool record=watching>=base && watching<base+per;
        float b=0,a=0,h=0;
        if(record){b=B[watching]+local;a=A[watching]+mean;h=H[watching];}
        auto fire=[&](uint32_t i){
            emitSpike(i,lim,bin,nE);
            Z[i]=v[i];
            // Small decaying feedback of the spike into the distal branch.
            A[i]+=0.015f;
        };
#if defined(__x86_64__) && !defined(CORTEX_CELL_SCALAR)
        static const bool avx=__builtin_cpu_supports("avx");
        if(avx){
            integrateAVX(per,local,mean,bias,B+base,A+base,H+base,Z+base,U+base,tonic+base,c.masks.data());
            if(record)recordCell(c,watching,b,a,h);
            for(uint32_t j=0;j<per/8;++j){
                unsigned mask=c.masks[j];
                while(mask){
                    const uint32_t lane=uint32_t(__builtin_ctz(mask));mask&=mask-1;
                    fire(base+j*8+lane);
                }
            }
            return;
        }
#endif
        integrate(per,local,mean,bias,B+base,A+base,H+base,Z+base,U+base,tonic+base);
        if(record)recordCell(c,watching,b,a,h);
        for(uint32_t i=base;i<base+per;++i)if(Z[i]>=1.f)fire(i);
    }
    void substep(){
        auto &bin=history[tick%50];
        windowCount-=uint32_t(bin.size());windowExcit-=windowE[tick%50];
        for(uint32_t fired:bin)if(latest[fired]==tick+1-50)recentCount--;
        bin.clear();
        const float weight=0.018f*96.f/float(k);
        const float values[]={weight,weight*0.84f,-weight*3.97f,-weight*3.97f};
        auto &in=mailbox[tick%16];
        arrivals+=in.size();
        if(detailed){
            auto &c=*detailed;
            const float local=(1.f-Compartments::b)*Compartments::syn*weight;
            const float distant=(1.f-Compartments::a)*Compartments::syn*weight*0.84f;
            const float inhibitory=(1.f-Compartments::h)*Compartments::syn*weight*3.97f;
            for(uint32_t payload:in){
                const auto i=payload&TargetMask;
                if(payload&Negative)c.inhibitory[i]+=inhibitory;
                else if(payload&Long)c.apical[i]+=distant;
                else c.basal[i]+=local;
            }
        }else for(uint32_t payload:in)v[payload&TargetMask]+=values[(payload>>28)&3];
        in.clear();
        uint32_t nE=0;
        for(uint32_t a=0;a<Areas;a++){
            auto &p=pools[a];
            p.mean+=(p.drive-p.mean)*0.125f;
            const float extra=p.mean-p.shunt+(random.f()-0.5f)*0.021f;
            const uint32_t base=a*per,lim=base+excit;
            // Sparse, uncorrelated background impulses keep quiet populations active.
            // Expected 0.4 impulses per cell per second at every network size.
            const float background=float(per)*0.0008f;
            const uint32_t impulses=uint32_t(background+random.f());
            for(uint32_t j=0;j<impulses;j++)
                v[base+random.below(per)]+=0.44f;
            const auto before=bin.size();
            if(detailed)updateDetailed(a,base,lim,extra,bin,nE);else {
#if defined(__x86_64__)
#if !defined(CORTEX_FAST_FORCE_SSE)
            static const bool avx=__builtin_cpu_supports("avx");
            if(avx)updateAVX(base,lim,extra,bin,nE);else
#endif
            updateSSE(base,lim,extra,bin,nE);
#else
            for(uint32_t i=base;i<base+per;i++) {
                float u=std::max(-0.28f,0.904837418f*v[i]+0.095162582f*(drive[i]+extra));
                if(u<1.f){v[i]=u;continue;}
                emitSpike(i,lim,bin,nE);
            }
#endif
            }
            const float hz=float(bin.size()-before)*500.f/per;
            p.hz+=0.03149f*(hz-p.hz);
            // Slow regional gain control; it does not force an output target.
            const float gain=std::min(0.24f,0.0085f*std::max(0.f,p.hz-4.2f));
            p.shunt+=(gain-p.shunt)*0.01242f;
        }
        windowCount+=uint32_t(bin.size());windowExcit+=nE;windowE[tick%50]=nE;
        tick++;
    }
    float signal(uint32_t mask,uint32_t side=0,uint32_t excluded=0)const {
        uint32_t n=0;float sum=0;
        for(const auto &p:pools)if((p.roles&mask) && !(p.roles&excluded) &&
                (!side||side==p.side)){sum+=p.hz;n++;}
        return n ? sum/float(n):0;
    }
    // A bounded, monotonic rate readout. The threshold rejects quiet spiking
    // and the half-response avoids hard saturation under combined stimuli.
    static float evidence(float hz,float threshold,float half){
        const float x=std::max(0.f,hz-threshold);
        return x/(x+half);
    }
    void readout(){
        auto track=[&](float &s,float target,float attack,float release){
            const float k=1.f-std::exp(-dt/(target>s?attack:release));
            s+=k*(target-s);
        };
        // Unmixed roles and regional contrasts reduce shared activity from
        // overlapping role masks. All evidence comes from filtered spike rates.
        const float l=signal(Visual,2,~Visual),r=signal(Visual,1,~Visual);
        const float memory=signal(Memory,0,~Memory);
        const float attention=signal(Attention,0,Visual);
        const float visual=evidence(std::max(l,r),1.8f,5.0f);
        const float intentional=evidence(memory,1.8f,4.6f);
        const float decay=0.30f+0.35f*intentional;
        const float aimL=evidence(l-r,1.6f,3.6f);
        const float aimR=evidence(r-l,1.6f,3.6f);
        track(goalL,aimL,0.065f,aimR>0.10f?0.085f:decay);
        track(goalR,aimR,0.065f,aimL>0.10f?0.085f:decay);

        const float arousal=signal(Arousal,0,Motor);
        const float threatHz=arousal-0.85f*attention;
        // A visual threat recruits bilateral early visual and arousal pools.
        // Novelty and effort can recruit arousal without driving this response.
        const float looming=evidence(std::min(l,r),1.8f,2.3f);
        const float threat=std::min(looming,std::max(evidence(threatHz,1.8f,2.7f),
                                                    evidence(arousal,9.0f,3.0f)));
        const float decision=signal(Decision,0,Affect|Language);
        const float motor=evidence(signal(Motor,0,~Motor),1.8f,4.0f);
        const float choice=evidence(decision-0.55f*memory,1.4f,4.0f);
        const float affect=signal(Affect)-0.30f*memory-0.30f*decision
                           -0.75f*std::min(1.f,2.f*looming)*std::max(0.f,threatHz-1.8f);
        const float speech=evidence(signal(Auditory,0,~Auditory),1.7f,3.5f);
        const float affiliation=evidence(affect,2.0f,3.3f);
        const float interpersonal=1.f-(1.f-speech)*(1.f-affiliation);

        salience=std::max(visual,evidence(attention,1.9f,5.0f));
        track(fixation,std::max(visual,intentional),0.105f,0.36f);
        track(affinity,interpersonal,0.10f,0.32f);
        track(alarm,threat,0.045f,0.14f);
        track(suppress,std::max(0.96f*threat,0.20f*interpersonal),0.044f,0.25f);
        track(readiness,std::max(motor,0.80f*choice)*(1.f-0.76f*suppress),0.092f,0.26f);
        stability=one(1.f-0.054f*std::max(0.f,signal(Vestibular)-1.8f));
    }
    void solve(CortexInput in,int n,CortexReport &out){
        n=std::clamp(n,0,50);
        if(detailed)detailed->samples=0;
        stimuli(in);
        for(int k=0;k<n;k++){substep();readout();}
        out={};out.active=recentCount;out.spikes=windowCount;out.cells=count;out.areas=Areas;
        out.synapses=uint64_t(graph.size());out.deliveries=arrivals;
        float seconds=std::max(dt,std::min(50u,tick)*dt);
        out.excitation=float(windowExcit)/(seconds*excit*Areas);
        out.inhibition=float(windowCount-windowExcit)/(seconds*(per-excit)*Areas);
        out.eyeL=goalL;out.eyeR=goalR;out.orient=salience;out.hold=fixation;
        out.movement=readiness;out.brake=suppress;out.social=affinity;out.alert=alarm;
        out.stability=stability;
    }
};
}
extern "C" {
void *cortex_create(uint32_t requested,uint32_t degree,uint32_t seed){
    if(!requested || degree<8 || degree>4096)return nullptr;
    uint64_t per=(uint64_t(requested)+Areas-1)/Areas;
    per=std::max(per,uint64_t(degree)+1);per=(per+15)&~15ull;
    if(per*Areas>TargetMask || per*Areas*degree*4>uint64_t(2048)*1024*1024)return nullptr;
    try{return new Network(uint32_t(per*Areas),degree,seed);}catch(...){return nullptr;}
}
void cortex_reset(void *h){if(h)static_cast<Network*>(h)->reset();}
void cortex_close(void *h){delete static_cast<Network*>(h);}
int cortex_set_compartments(void *h,int on){
    if(!h)return 0;
    auto &net=*static_cast<Network*>(h);
    if(bool(net.detailed)==bool(on))return 1;
    try{
        if(on)net.detailed=std::make_unique<Compartments>(net.count);
        else net.detailed.reset();
        net.reset();
        return 1;
    }catch(...){return 0;}
}
int cortex_watch_cell(void *h,int r,int offset){
    return h?static_cast<Network*>(h)->watch(r,offset):-1;
}
int cortex_cell_samples(void *h,CortexCellSample *dst,int capacity){
    if(!h || !dst || capacity<=0)return 0;
    auto &c=static_cast<Network*>(h)->detailed;
    if(!c)return 0;
    const int n=std::min(int(c->samples),capacity);
    std::copy_n(c->trace,n,dst);
    return n;
}
uint64_t cortex_bytes(void *h){return h?static_cast<Network*>(h)->memory():0;}
void cortex_step(void *h,CortexInput x,int n,CortexReport *y){
    if(!y)return;
    if(h)static_cast<Network*>(h)->solve(x,n,*y);else *y={};
}
int cortex_regions(void *h,CortexRegion *dst,int cap){
    if(!h||!dst||cap<=0)return 0;
    auto &p=*static_cast<Network*>(h);
    for(int i=0;i<std::min(cap,int(Areas));i++){
        auto &c=nodes[i];
        dst[i]={c.x,c.y,c.z,p.pools[i].hz,p.pools[i].roles,p.pools[i].side};
    }
    return std::min(cap,int(Areas));
}
const char* cortex_label(int i){return i>=0 && i<int(Areas)?nodes[i].label:"";}
int cortex_count(){return int(Areas);}
uint32_t cortex_trial_cells(void *h){return h?static_cast<Network*>(h)->count:0;}
int cortex_sparse_trial(void *h,uint64_t code,CortexSpikeSink sink,void *context){
    if(!h||!sink)return 0;
    try {
        auto &net=*static_cast<Network*>(h);
        net.reset();
        // The code is used only here, to select a distributed, sparse set of
        // real excitatory cortical cells. No output labels have access to it.
        auto next=[&](){
            uint64_t x=(code+=0x9e3779b97f4a7c15ULL);
            x=(x^(x>>30))*0xbf58476d1ce4e5b9ULL;
            x=(x^(x>>27))*0x94d049bb133111ebULL;
            return x^(x>>31);
        };
        std::array<uint32_t,64> sensory{};
        for(size_t j=0;j<sensory.size();j++){
            uint32_t i;
            do {const uint32_t region=uint32_t(next()%Areas);
                const uint32_t offset=uint32_t(next()%net.excit);
                i=region*net.per+offset;}
            while(std::find(sensory.begin(),sensory.begin()+j,i)!=sensory.begin()+j);
            sensory[j]=i;
        }
        for(uint32_t t=0;t<28;t++){
            // Three brief external membrane impulses, before the production
            // leak, threshold, reset and normal recurrent axonal queues.
            if(t==0||t==8||t==16)for(uint32_t i:sensory)net.v[i]+=0.72f;
            net.substep();
            const auto &raster=net.history[(net.tick-1)%50];
            sink(context,net.tick-1,raster.data(),uint32_t(raster.size()));
        }
        return 1;
    }catch(...){return 0;}
}
#ifdef CORTEX_QA
void cortex_cut(void *h,int m){if(h)static_cast<Network*>(h)->lesion=m;}
#endif
}
