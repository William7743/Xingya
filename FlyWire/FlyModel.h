#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// Input pairs are synthetic spike rates (Hz), never motor commands.
typedef struct {
    float targetL, targetR;    // LC10a
    float travelL, travelR;    // LC9
    float loomingL, loomingR;  // LC4 and LPLC2
    float goalL, goalR;        // PFL3, grouped by actual downstream target
    float footL, footR;       // mechanical events entering the opposite AN_multi_10
    float touchL, touchR;     // AN_multi_63, ipsilateral obstacle injection
    float flowL,flowR;        // LPT42_Nod4 visual-motion surrogate (Hz), one source per side
} FlyDrive;
typedef struct {
    uint32_t active, spikes, steps;
    uint32_t dLeft,dRight,walkLeft,walkRight,giantLeft,giantRight;
    uint32_t a19Left,a19Right,a25Left,a25Right;
    uint64_t propagated;
    float vLeft,vRight;
    uint32_t ankleL,ankleR,obstacleL,obstacleR,backward;
    float returnL,returnR;    // normalized depolarization of AN_multi_10 targets
    uint32_t wingL,wingR;    // left/right DNg02 spikes in trailing 100 ms (brain sides)
    float wingVoltageL,wingVoltageR; // max positive DNg02 membrane v / threshold per side
} FlyActivity;
void *fly_open(const char *filename);
void fly_close(void *);
void fly_reset(void *);
void fly_advance(void *, FlyDrive, int steps, FlyActivity *);
int fly_firing(void *,uint32_t *ids,int capacity);
int fly_position(void *,int index,float *xyz);
#ifdef FLY_QA
// 0 intact, 1 all edges, 2 AOTU, 3 visual, 4 flow sources, 5 DNg02 incoming.
void fly_ablate(void *,int method);
#endif
#ifdef __cplusplus
}
#endif
