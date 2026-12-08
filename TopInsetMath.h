#pragma once
#include <math.h>

static inline double WCDStatusFloor(double original, double safeTop, double statusTop) {
    if (!isfinite(original) || original < 0) return original;
    if (isfinite(safeTop) && safeTop > original) original = safeTop;
    if (isfinite(statusTop) && statusTop > original) original = statusTop;
    return original;
}

// A zero result can deliberately opt out of extended content layout.
static inline double WCDContentFloor(double original, double barMinY, double barMaxY,
                                     double viewMinY, double viewMaxY) {
    if (!isfinite(original) || original <= 0 || !isfinite(barMinY) ||
        !isfinite(barMaxY) || !isfinite(viewMinY) || !isfinite(viewMaxY) ||
        barMaxY <= barMinY || viewMaxY <= viewMinY ||
        barMaxY <= viewMinY || barMinY >= viewMaxY) return original;
    double overlapBottom = fmin(barMaxY, viewMaxY) - viewMinY;
    return fmax(original, overlapBottom);
}
