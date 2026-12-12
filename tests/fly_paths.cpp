// No two icons may cross paths, and every path must end with the cell fully off-screen.
#include "../wayfire-plugins/fly-peek/src/fly_paths.hpp"
#include <cassert>
#include <cstdio>

static double cross(fly::vec o, fly::vec a, fly::vec b) { return (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x); }
static bool hits(fly::vec p1, fly::vec p2, fly::vec q1, fly::vec q2)
{
    return cross(p1, p2, q1) * cross(p1, p2, q2) < 0 && cross(q1, q2, p1) * cross(q1, q2, p2) < 0;
}

int main()
{
    const double W = 1920, H = 1080;
    const int grids[][2] = {{6, 4}, {4, 4}, {5, 5}, {8, 3}};
    for (auto& g : grids)
    {
        const int cols = g[0], rows = g[1];
        const double gx = 200, gy = 244, gw = 1520, gh = 586, cw = gw / cols, ch = gh / rows;
        for (uint32_t seed = 0; seed < 200; seed++)
        {
            auto p = fly::paths(gx, gy, gw, gh, cols, rows, W, H, 1.0, seed * 2654435761u);
            for (int i = 0; i < cols * rows; i++)
            {
                const double x = gx + (i % cols) * cw + p[i].x, y = gy + (i / cols) * ch + p[i].y;
                assert(x + cw <= 0.5 || x >= W - 0.5 || y + ch <= 0.5 || y >= H - 0.5);
                for (int j = 0; j < i; j++)
                {
                    fly::vec a{gx + (i % cols + .5) * cw, gy + (i / cols + .5) * ch}, b{gx + (j % cols + .5) * cw, gy + (j / cols + .5) * ch};
                    assert(!hits(a, {a.x + p[i].x, a.y + p[i].y}, b, {b.x + p[j].x, b.y + p[j].y}));
                }
            }
        }
    }
    std::puts("fly_paths: ok");
}
