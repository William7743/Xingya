// Independent local LIF engine for a single immutable FlyWire public snapshot.
// Sparse event delivery. All nodes and contacts exist even when there is no drive.
// Delays and refractory intervals are rounded to one 2 ms integration step.
#include "FlyModel.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <vector>
#include <sys/stat.h>
#include <sys/mman.h>
#include <fcntl.h>
#include <unistd.h>
#include <CommonCrypto/CommonDigest.h>
namespace {
constexpr uint32_t N=139255,M=22285323;
constexpr uint64_t total=76944499,pairs=19773733;
struct Header { char tag[8]; uint32_t neurons,edges; uint64_t synapses,pairCount; };
struct Node { uint64_t root; float x,y,z; uint8_t group,hemi,kind,nt; };
static_assert(sizeof(Header)==32 && sizeof(Node)==24,"layout");
enum Type:uint8_t { Other,LC10a,AOTU019,AOTU025,DNa02,LC9,DNp09,PFL3,DNa01,LPLC2,LC4,DNp01,LC16,MDN,EPG,LPLC1,DNp03,DNp06,LC11,DNp02,DNa03,DNp04,LC6,LC12,DNp11,PFL2 };
#include "WingFlow.inc"
struct State {float v=0, g=0; uint32_t when=0; bool awake=false;};
struct Source {uint32_t id,channel; float phase;};
constexpr int Window=50;
struct Brain {
    static constexpr size_t bytes=sizeof(Header)+2048*4+N*sizeof(Node)+(N+1+M)*4;
    const void *data=MAP_FAILED;
    const Node *neuron=nullptr;
    const uint32_t *row=nullptr,*edge=nullptr;
    std::array<float,16384> weight{};
    std::vector<State> state;
    std::vector<uint32_t> awake, spikes, recent;
    std::vector<Source> drive;
    std::array<std::vector<uint32_t>,Window> bins;

    uint32_t time=0,windowSpikes=0;
    uint64_t propagated=0;
    bool disconnected=false,skipAOTU=false,skipVisual=false,skipFlow=false,skipWingInput=false;
    std::array<uint8_t,N> wingSide{};
    bool flowSource(uint32_t i)const {return i==flowSources[0].index || i==flowSources[1].index;}
    uint32_t dL=0,dR=0;
    // Electrophysiological interpretation is synthetic. These are v783 root IDs,
    // associated with ascending cells using the consolidated cell-type table.
    // The walking pair crosses the VNC before it enters the brain.
    static constexpr uint64_t feedbackRoot[4]={720575940609713710ULL,720575940616414859ULL,
                                              720575940616343441ULL,720575940613981330ULL};
    uint32_t feedback[4]={};
    float depolarization(int side)const {
        const auto source=feedback[side];
        float sum=0,count=0;
        for(auto j=row[source];j<row[source+1];j++){
            const auto i=edge[j]>>14;
            const float w=std::abs(weight[edge[j]&16383]);
            sum+=w*std::clamp(state[i].v/7.f,0.f,1.f);
            count+=w;
        }
        return count>0?sum/count:0.f;
    }
    ~Brain(){if(data!=MAP_FAILED)munmap(const_cast<void*>(data),bytes);}
    bool load(const char *file){
        if(!file)return false;
        int fd=open(file,O_RDONLY);if(fd<0)return false;
        struct stat st{};
        if(fstat(fd,&st)==0 && st.st_size==bytes)data=mmap(nullptr,bytes,PROT_READ,MAP_PRIVATE,fd,0);
        close(fd);if(data==MAP_FAILED)return false;
        auto header=static_cast<const Header*>(data);
        if(memcmp(header->tag,"FW783A01",8)||header->neurons!=N||header->edges!=M||header->synapses!=total||header->pairCount!=pairs)return false;
        unsigned char digest[CC_SHA256_DIGEST_LENGTH]; CC_SHA256(data,static_cast<CC_LONG>(bytes),digest);
        char hex[65]={};
        for(size_t k=0;k<32;k++)snprintf(hex+2*k,3,"%02x",digest[k]);
        if(strcmp(hex,"a57c91dacfc632631d4ad07ec5c52fc8ea71ba9172e63f265665ae06e5dd3992"))return false;
        auto strength=reinterpret_cast<const uint32_t*>(header+1);
        neuron=reinterpret_cast<const Node*>(strength+2048);
        row=reinterpret_cast<const uint32_t*>(neuron+N);
        edge=row+N+1;
        // This is a sign approximation to transmitter predictions, not receptor data.
        for(uint32_t i=0;i<weight.size();i++){
            const auto nt=i>>11;
            weight[i]=(nt==2||nt==3 ? -0.240f:0.240f)*strength[i&2047];
        }
        for(uint32_t i=0;i<N;i++){
            int hemi=neuron[i].hemi-1, k=-1;
            if(hemi!=0 && hemi!=1)continue;
            for(int j=0;j<4;++j)if(neuron[i].root==feedbackRoot[j]){
                if(neuron[i].kind!=5 || neuron[i].nt!=1)return false;
                feedback[j]=i;k=8+j;hemi=0;
            }
            switch(neuron[i].group){
                case LC10a:k=0;break;
                case LC9:k=2;break;
                case LC4:case LPLC2:k=4;break;
                case DNa02:(hemi?dR:dL)=i;break;
                case PFL3:{
                    int w[2]={};
                    for(auto j=row[i];j<row[i+1];j++){
                        const auto &dst=neuron[edge[j]>>14];
                        if(dst.group==DNa02 && (dst.hemi==1||dst.hemi==2))w[dst.hemi-1]+=strength[edge[j]&2047];
                    }
                    if(w[0]!=w[1]){k=6;hemi=w[0]>w[1];}
                    break;
                }
                default:break;
            }
            if(k!=-1)drive.push_back({i,uint32_t(k+hemi),0});
        }
        // New labels address existing nodes; no change to the immutable graph.
        auto matches=[this](const WingCell &c){
            if(c.index>=N)return false;
            const auto &q=neuron[c.index];
            return q.root==c.root && q.hemi==c.hemi && q.kind==c.kind && q.nt==c.nt;
        };
        for(const auto &c:wingTargets){
            if(!matches(c) || c.kind!=6 || (c.hemi!=1 && c.hemi!=2))return false;
            wingSide[c.index]=c.hemi;
        }
        for(const auto &c:flowSources){
            if(!matches(c) || c.kind!=4 || c.nt!=1 || (c.hemi!=1 && c.hemi!=2))return false;
            drive.push_back({c.index,uint32_t(11+c.hemi),0});
        }
        state.resize(N);awake.reserve(N);spikes.reserve(N);recent.reserve(N);reset();
        return dL && dR && row[N]==M && feedback[0] && feedback[1] && feedback[2] && feedback[3];
    }
    void reset(){
        std::fill(state.begin(),state.end(),State{});
        for(auto &s:drive){
            // Fixed but decorrelated phases allow a reproducible paired lesion test.
            uint32_t z=s.id*2654435761u+817u; z=(z^(z>>16))*2246822519u;
            s.phase=(z>>8)*(1.f/16777216.f);
        }
        time=windowSpikes=0;propagated=0;
        for(auto &b:bins)b.clear();
        awake.clear();spikes.clear();recent.clear();
    }
    void step(const float *rates){
        auto &recycled=bins[time%Window];
        windowSpikes-=uint32_t(recycled.size());recycled.clear();
        ++time;
        // A fired cell delivers its full outgoing row once on the next tick.
        if(!disconnected)for(uint32_t i:spikes){
            auto g=neuron[i].group;
            if((skipAOTU && (g==AOTU019||g==AOTU025))|| (skipVisual && (g==LC10a||g==LC9||g==LC4||g==LPLC2)))continue;
            if((skipFlow||skipVisual) && flowSource(i))continue;
            uint32_t end=row[i+1];if(!skipWingInput)propagated+=end-row[i];
            for(auto j=row[i];j<end;++j){
                uint32_t packed=edge[j],target=packed>>14;
                if(skipWingInput && wingSide[target])continue;
                if(skipWingInput)++propagated;
                State &q=state[target];
                if(!q.awake){q.awake=true;awake.push_back(target);}
                q.g+=weight[packed&16383];
            }
        }
        spikes.clear();
        auto fire=[this](uint32_t i){
            State &q=state[i];q.when=time;q.g=q.v=0;spikes.push_back(i);
        };
        // A forced spike is a virtual sensory/heading stimulus at named cells only.
        for(auto &s:drive){
            s.phase+=rates[s.channel];
            if(s.phase>=1){s.phase-=1;if(state[s.id].when+1<time)fire(s.id);}
        }
        // Exact exponential solution within the 2-ms step; v is relative to -52mV.
        // tau_m=20ms, tau_s=5ms. A contact adds 0.240mV to synaptic drive.
        constexpr float membrane=0.904837418f,syn=0.670320046f,integral=(membrane-syn)/3.f;
        size_t keep=0;
        for(uint32_t i:awake){
            State &q=state[i];
            if(q.when+1<time){
                q.v=membrane*q.v+integral*q.g;
                if(q.v>=7.f)fire(i);
            }
            q.g*=syn;
            // Below this tolerance residual voltages cannot meaningfully affect a spike.
            if(std::abs(q.g)+std::abs(q.v)<0.0005f){q.g=q.v=0;q.awake=false;}
            else awake[keep++]=i;
        }
        awake.resize(keep);
        recycled.assign(spikes.begin(),spikes.end());windowSpikes+=uint32_t(spikes.size());
    }
    void advance(FlyDrive stim,int nSteps,FlyActivity &o){
        float hz[14]={stim.targetL,stim.targetR,stim.travelL,stim.travelR,stim.loomingL,stim.loomingR,stim.goalL,stim.goalR,stim.footL,stim.footR,stim.touchL,stim.touchR,stim.flowL,stim.flowR};
        for(float &v:hz)v=std::isfinite(v)?std::min(200.f,std::max(0.f,v))*.002f:0;
        for(int i=0;i<std::min(50,std::max(0,nSteps));i++)step(hz);
        o={};o.steps=time;o.propagated=propagated;o.spikes=windowSpikes;recent.clear();
        for(auto &bin:bins)for(auto id:bin){
            // Last occurrence is recorded only once in the 100 ms set.
            const Node &q=neuron[id];bool l=q.hemi==1;
            if(wingSide[id]==1)++o.wingL;
            if(wingSide[id]==2)++o.wingR;
            if(id==feedback[0])++o.ankleL;
            if(id==feedback[1])++o.ankleR;
            if(id==feedback[2])++o.obstacleL;
            if(id==feedback[3])++o.obstacleR;
            switch(q.group){
                case MDN:++o.backward;break;
                case DNa02:++(l?o.dLeft:o.dRight);break;
                case DNp09:++(l?o.walkLeft:o.walkRight);break;
                case DNp01:++(l?o.giantLeft:o.giantRight);break;
                case AOTU019:++(l?o.a19Left:o.a19Right);break;
                case AOTU025:++(l?o.a25Left:o.a25Right);break;
                default:break;
            }
            recent.push_back(id);
        }
        std::sort(recent.begin(),recent.end());
        recent.erase(std::unique(recent.begin(),recent.end()),recent.end());
        o.active=uint32_t(recent.size());o.vLeft=state[dL].v;o.vRight=state[dR].v;
        // Read existing target membrane state only. This is a display normalization,
        // not measured calcium, a motor command, or a second signal pathway.
        for(const auto &c:wingTargets){
            float &v=c.hemi==1?o.wingVoltageL:o.wingVoltageR;
            v=std::max(v,std::clamp(state[c.index].v/7.f,0.f,1.f));
        }
        if(o.ankleL)o.returnL=depolarization(0);
        if(o.ankleR)o.returnR=depolarization(1);
    }
};
}
extern "C" {
void *fly_open(const char *p){auto obj=new Brain;if(!obj->load(p)){delete obj;return nullptr;}return obj;}
void fly_close(void *b){delete static_cast<Brain*>(b);}
void fly_reset(void *b){if(b)static_cast<Brain*>(b)->reset();}
void fly_advance(void *b,FlyDrive in,int steps,FlyActivity *out){if(b&&out)static_cast<Brain*>(b)->advance(in,steps,*out);}
int fly_position(void *b,int index,float *out){
    if(!b||!out||index<0||index>=int(N))return 0;
    auto &n=static_cast<Brain*>(b)->neuron[index];out[0]=n.x;out[1]=n.y;out[2]=n.z;return 1;
}
int fly_firing(void *b,uint32_t *out,int cap){
    if(!b||!out||cap<=0)return 0;
    auto &r=static_cast<Brain*>(b)->recent;
    int n=std::min(int(r.size()),cap);std::copy_n(r.begin(),n,out);return n;
}
#ifdef FLY_QA
void fly_ablate(void *b,int method){
    auto &q=*static_cast<Brain*>(b);
    q.disconnected=method==1;q.skipAOTU=method==2;q.skipVisual=method==3;q.skipFlow=method==4;q.skipWingInput=method==5;
}
#endif
}
