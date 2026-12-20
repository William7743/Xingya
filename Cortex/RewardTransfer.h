#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// Two unordered token codes → four actions via two factor populations.
// Action bit0 is hand side; bit1 is movement family.
typedef struct {
    uint64_t trial;
    uint32_t action,accepted,corticalCells,corticalSpikes,preCells,actionSpikes,route;
    float confidence,roleConfidence,roleCompatibility;
    float actionProbability[4];
    float tokenSupport[2];
} TransferChoice;
void *transfer_create(uint32_t requestedCells,uint32_t degree,uint32_t seed);
void transfer_close(void *);
int transfer_choose(void *,uint64_t first,uint64_t second,double nowSeconds,int explore,TransferChoice *);
int transfer_feedback(void *,uint64_t trial,int32_t reward,double nowSeconds);
int transfer_discard(void *,uint64_t trial);
void transfer_clear(void *);
uint32_t transfer_changes(void *);
uint64_t transfer_bytes(void *);
#ifdef TRANSFER_QA
// 1: no reward; 2: no pulses; 3: fixed word position; 4: random routing;
// 5: equal additive routing; 6: no structural compatibility update.
void transfer_ablation(void *,int mode);
uint32_t transfer_qa_resets(void *);
#endif
#ifdef __cplusplus
}
#endif
