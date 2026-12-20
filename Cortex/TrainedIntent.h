#pragma once
#include "RegionalBrain.h"

#ifdef __cplusplus
extern "C" {
#endif

// Independent, normalized intent evidence. The caller owns timing, manual
// override, safety arbitration and speech generation.
typedef struct {
    float attentionL,attentionR;
    float retreat,social,speech;
    float movement,hold;
} TrainedIntent;

// Consume the original atlas order of exactly 95 CortexRegion entries.
// Returns 1 on a valid array. Invalid/nonfinite data returns zero evidence.
// Detailed mode. The caller passes a 95-float zero-initialized trace,
// resetting it at every network reset. A batch spans 1 to 50 x 2 ms.
int cortex_cell_intent(const CortexRegion *,int size,int steps,
                       float *trace,int capacity,TrainedIntent *out);

int cortex_trained_intent(const CortexRegion *regions,int size,TrainedIntent *out);

#ifdef __cplusplus
}
#endif
