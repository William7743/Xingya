#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// An isolated cortical cue probe and four learned population projections.
typedef struct {
    uint64_t trial;
    uint32_t action,corticalCells,corticalSpikes,preCells,actionSpikes;
    float margin;
    float evidence[4];
    uint32_t actionGroupSpikes[4];
} RewardChoice;
void *reward_circuit_create(uint32_t requestedCells,uint32_t degree,uint32_t seed);
void reward_circuit_close(void *);
int reward_circuit_choose(void *,uint64_t saltedCode,double nowSeconds,RewardChoice *);
int reward_circuit_feedback(void *,uint64_t trial,int32_t reward,double nowSeconds);
int reward_circuit_discard(void *,uint64_t trial);
void reward_circuit_clear(void *);
uint64_t reward_circuit_bytes(void *);
uint32_t reward_circuit_changes(void *);
#ifdef REWARD_QA
// Isolated experimental interventions only: 1=no plasticity; 2=no events to
// the action circuit; 3=no delay decay; 4=no exploration noise; 5=no background attenuation.
void reward_circuit_ablation(void *,int mode);
double reward_circuit_weight_l1(void *);
#endif
#ifdef __cplusplus
}
#endif
