#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// Normalized observations, with explicit track ownership in the Swift caller.
// Left/right visual fields use screen space. Touch and limb inputs are anatomical.
typedef struct {
    float visualL,visualR,novel,loom;
    float sound,speaking,task,command;
    float touchL,touchR,posture,locomotion;
    float explore,flyL,flyR,flyGo;
    float social,effort,predictError,reward;
} CortexInput;
typedef struct {
    uint32_t active,spikes,cells,areas;
    uint64_t synapses,deliveries;
    float eyeL,eyeR,hold,orient,movement,brake,social,alert;
    float excitation,inhibition,stability;
} CortexReport;
typedef struct {float x,y,z,activity;uint32_t roles,side;} CortexRegion;
void *cortex_create(uint32_t requestedCells,uint32_t degree,uint32_t seed);
void cortex_close(void *);
void cortex_reset(void *);
void cortex_step(void *,CortexInput,int steps,CortexReport *);
// Optional reduced compartments. Only change mode on the network's owning
// thread. A change of mode resets activity but preserves the graph and seed.
int cortex_set_compartments(void *,int on);
// Sample one fixed cell at the native 2 ms timestep. The voltages are
// dimensionless values just before spike reset. Axonal arrivals count
// deliveries from this cell since observation started. Negative offset
// selects a reliably excitable cell. Region -1 stops observing.
typedef struct {
    uint32_t tick,cell,fired,nearArrivals,farArrivals;
    float basal,apical,inhibition,coincidence,soma,initialSegment;
} CortexCellSample;
int cortex_watch_cell(void *,int region,int offset);
int cortex_cell_samples(void *,CortexCellSample *,int capacity);
uint64_t cortex_bytes(void *);
int cortex_regions(void *,CortexRegion *,int size);
const char *cortex_label(int index);
int cortex_count(void);
// Isolated, on-demand probe; no changes to the ordinary cortex_step path.
typedef void (*CortexSpikeSink)(void *context,uint32_t tick,const uint32_t *cells,uint32_t count);
uint32_t cortex_trial_cells(void *);
int cortex_sparse_trial(void *,uint64_t saltedCode,CortexSpikeSink,void *context);
#ifdef CORTEX_QA
void cortex_cut(void *,int mode);
#endif
#ifdef __cplusplus
}
#endif
