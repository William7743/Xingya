#include "TrainedIntent.h"
#include "NeuralIntentWeights.h"
#include <algorithm>
#include <cmath>

extern "C" int cortex_trained_intent(const CortexRegion *regions,int size,TrainedIntent *out){
    if(!out)return 0;
    *out={};
    using namespace star_intent_weights;
    if(!regions || size!=Areas)return 0;

    float input[Areas];
    float sum=0,peak=0;
    for(int i=0;i<Areas;++i){
        const float rate=regions[i].activity;
        if(!std::isfinite(rate)||rate<0)return 0;
        sum+=rate;
        peak=std::max(peak,rate);
        input[i]=std::log1p(rate)/3.f;
    }
    // A resting network can emit spontaneous spikes. Keep the complete
    // behavioral output silent when both pooled rate and peak are quiet.
    if(sum/Areas<=QuietMean && peak<=QuietPeak)return 1;

    float hidden[Hidden];
    for(int j=0;j<Hidden;++j)hidden[j]=HiddenBias[j];
    for(int i=0;i<Areas;++i)
        for(int j=0;j<Hidden;++j)
            hidden[j]+=input[i]*InputWeight[i][j];
    float result[Outputs];
    for(int j=0;j<Outputs;++j)result[j]=OutputBias[j];
    for(int i=0;i<Hidden;++i){
        const float activity=std::max(0.f,hidden[i]);
        for(int j=0;j<Outputs;++j)
            result[j]+=activity*OutputWeight[i][j];
    }
    for(int j=0;j<Outputs;++j)
        result[j]=std::clamp((result[j]-Deadzone[j])/(1.f-Deadzone[j]),0.f,1.f);
    const float direction=result[0]-result[1];
    *out={std::max(0.f,direction),std::max(0.f,-direction),
          result[2],result[3],result[4],result[5],result[6]};
    return 1;
}

#include "CellIntentWeights.h"

// Same seven output meanings as the point model. A caller-owned, 80 ms
// exponential trace is advanced once per completed batch. Its age is measured
// in simulation time, not display frames or wall time. No future observation.
extern "C" int cortex_cell_intent(const CortexRegion *regions,int size,int steps,
                                    float *trace,int capacity,TrainedIntent *out){
    using namespace cell_intent_weights;
    constexpr int N=95;
    static_assert(Inputs==N*2 && Outputs==7,"readout shape");
    if(!out)return 0;
    *out={};
    if(!regions || !trace || capacity<N || size!=N || steps<1 || steps>50)return 0;
    float sum=0,peak=0,x[Inputs];
    for(int i=0;i<N;++i){
        const float r=regions[i].activity;
        if(!std::isfinite(r) || r<0 || !std::isfinite(trace[i]) || trace[i]<0)return 0;
        sum+=r;peak=std::max(peak,r);x[i]=std::log1p(r)/3.f;
    }
    const float alpha=1.f-std::exp(-steps*.025f);
    for(int i=0;i<N;++i){
        trace[i]+=alpha*(x[i]-trace[i]);x[i+N]=trace[i];
    }
    if(sum/N<=QuietMean && peak<=QuietPeak)return 1;
    float hidden[Hidden],result[Outputs];
    std::copy_n(HiddenBias,Hidden,hidden);
    for(int i=0;i<Inputs;++i)
        for(int j=0;j<Hidden;++j)
            hidden[j]+=x[i]*InputWeight[i][j];
    std::copy_n(OutputBias,Outputs,result);
    for(int i=0;i<Hidden;++i){
        const float v=std::max(0.f,hidden[i]);
        for(int j=0;j<Outputs;++j)result[j]+=v*OutputWeight[i][j];
    }
    for(int j=0;j<Outputs;++j)
        result[j]=std::clamp((result[j]-Deadzone[j])/(1.f-Deadzone[j]),0.f,1.f);
    const float d=result[0]-result[1];
    *out={std::max(0.f,d),std::max(0.f,-d),result[2],result[3],result[4],result[5],result[6]};
    return 1;
}
