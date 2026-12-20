#pragma once
#include "RegionalBrain.h"
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    AnticipationQuiet=0,AnticipationLeft=1,AnticipationRight=2,
    AnticipationSpeech=3,AnticipationUnknown=4
} AnticipationKind;
typedef struct {
    uint32_t kind,observed;  // predicted next window, observed last completed window
    float confidence,probability,support,distance;
    uint64_t windows;
} AnticipationReport;

void *anticipation_create(void);
void anticipation_close(void *);
void anticipation_reset(void *);      // clears associations and history
void anticipation_discontinuity(void *); // keeps associations, clears pending context
// Samples current 95-region activity only. Returns 1 when a prediction
// window has completed, including abstention; returns 0 otherwise.
int anticipation_observe(void *,const CortexRegion *,int,float seconds,AnticipationReport *);
uint64_t anticipation_bytes(void *);
#ifdef ANTICIPATION_QA
// Frozen ablation: omit explicit previous-window context.
void anticipation_ablate_history(void *,int);
#endif
#ifdef __cplusplus
}
#endif
