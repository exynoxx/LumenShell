#pragma once

// Where each drawer icon flies from. Pure std, so the no-crossing rule is testable
// without Wayfire (tests/fly_paths.cpp).

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <limits>
#include <random>
#include <vector>

namespace fly
{
struct vec
{
    double x, y;
};

// Eased-in fraction [0,1] of ring k's flight at overall progress p (0..1).
// Ring 0 is the grid border, kmax the innermost ring. Inner rings start first:
// ring k waits (kmax - k) * stagger, then flies for `span`, sized so the border
// ring lands exactly at p = 1. The 0.05 floor keeps span > 0, but past
// kmax * stagger > 0.95 the outer rings no longer finish by p = 1.
inline double ring_progress(double p, int k, int kmax, double stagger)
{
    const double span = std::max(0.05, 1.0 - stagger * kmax);
    return std::clamp((p - (kmax - k) * stagger) / span, 0.0, 1.0);
}

// Full-travel offset for each cell (row-major): moving the cell by it puts the
// whole cell just off a W x H screen. Each path is the ray from the grid centre
// through the cell, wobbled by a random angle of at most 0.45 x the angle to the
// cell's nearest neighbour. Every point on a ray's path stays within that wobble
// wedge, and neighbouring wedges are disjoint, so no two paths ever cross. Cells
// exactly on one ray (inner/outer ring) share it, but their rings never fly at
// the same time.
inline std::vector<vec> paths(double gx, double gy, double gw, double gh, int cols, int rows,
    double W, double H, double scatter, uint32_t seed)
{
    const double cw = gw / cols, ch = gh / rows;
    const double ox = gx + gw / 2, oy = gy + gh / 2;
    const int n = cols * rows;

    std::vector<double> ang(n);
    for (int i = 0; i < n; i++)
    {
        const double cx = gx + (i % cols + 0.5) * cw, cy = gy + (i / cols + 0.5) * ch;
        // The dead-centre cell of an odd grid has no ray: send it up.
        ang[i] = (std::hypot(cx - ox, cy - oy) < 1e-6) ? -M_PI / 2 : std::atan2(cy - oy, cx - ox);
    }

    std::vector<vec> out(n);
    for (int i = 0; i < n; i++)
    {
        double gap = M_PI;
        for (int j = 0; j < n; j++)
        {
            const double d = std::fabs(std::remainder(ang[i] - ang[j], 2 * M_PI));
            if (d > 1e-9)
            {
                gap = std::min(gap, d);
            }
        }

        // Keyed by the ray, not the cell: cells on one ray must wobble together or
        // their paths fan out across each other.
        std::minstd_rand rng(seed ^ (uint32_t) std::llround((ang[i] + M_PI) * 1e5));
        const double h  = (rng() - 1) / (double) rng.max(); // [0,1)
        const double a  = ang[i] + std::clamp(scatter, 0.0, 1.0) * 0.9 * (h - 0.5) * gap;
        const double dx = std::cos(a), dy = std::sin(a);
        const double x0 = gx + (i % cols) * cw, y0 = gy + (i / cols) * ch;

        // Leaving through either axis is enough; take whichever comes first.
        double t = std::numeric_limits<double>::infinity();
        if (dx < -1e-9) t = std::min(t, -(x0 + cw) / dx);
        if (dx > 1e-9)  t = std::min(t, (W - x0) / dx);
        if (dy < -1e-9) t = std::min(t, -(y0 + ch) / dy);
        if (dy > 1e-9)  t = std::min(t, (H - y0) / dy);
        out[i] = {dx * t, dy * t};
    }

    return out;
}
}
