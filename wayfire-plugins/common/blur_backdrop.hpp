#pragma once

// Shared by zoom-peek and fly-peek: a full-output node that cross-fades a frozen
// screenshot into a blurred, dimmed copy, and the once-per-open blur that feeds it.

#include <wayfire/scene.hpp>
#include <wayfire/scene-render.hpp>
#include <wayfire/render.hpp>
#include <wayfire/region.hpp>

#include <algorithm>
#include <memory>
#include <string>
#include <vector>

namespace lumen
{
inline double smoothstep(double a, double b, double x)
{
    const double t = std::clamp((x - a) / (b - a), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}

class blur_backdrop_node_t : public wf::scene::node_t
{
  public:
    wf::geometry_t geo;              // full output, output-relative {0,0,W,H}
    wlr_texture   *sharp   = nullptr;
    wlr_texture   *blurred = nullptr;
    float blur = 0.0f;               // 0 = sharp, 1 = fully blurred + dimmed
    float dim  = 0.0f;               // black overlay alpha at blur == 1

    blur_backdrop_node_t(wf::geometry_t g, wlr_texture *s, wlr_texture *b, float d) :
        wf::scene::node_t(false), geo(g), sharp(s), blurred(b), dim(d)
    {}

    std::string stringify() const override
    {
        return "lumen-blur-backdrop";
    }

    wf::geometry_t get_bounding_box() override
    {
        return geo;
    }

    void gen_render_instances(std::vector<wf::scene::render_instance_uptr>& instances,
        wf::scene::damage_callback push_damage, wf::output_t *shown_on) override;
};

class blur_backdrop_render_instance_t :
    public wf::scene::simple_render_instance_t<blur_backdrop_node_t>
{
  public:
    using simple_render_instance_t::simple_render_instance_t;

    void render(const wf::scene::render_instruction_t& data) override
    {
        const auto damage = data.damage & self->geo;
        const float b     = std::clamp(self->blur, 0.0f, 1.0f);

        if (self->sharp && (b < 1.0f))
        {
            wf::texture_t tex;
            tex.texture = self->sharp;
            data.pass->add_texture(tex, data.target, self->geo, damage);
        }

        if (self->blurred && (b > 0.0f))
        {
            wf::texture_t tex;
            tex.texture     = self->blurred;
            tex.filter_mode = WLR_SCALE_FILTER_BILINEAR;
            data.pass->add_texture(tex, data.target, self->geo, damage, b);
        }

        if (self->dim > 0.0f)
        {
            data.pass->add_rect({0.0, 0.0, 0.0, self->dim * b}, data.target,
                self->geo, damage);
        }
    }
};

inline void blur_backdrop_node_t::gen_render_instances(
    std::vector<wf::scene::render_instance_uptr>& instances,
    wf::scene::damage_callback push_damage, wf::output_t *shown_on)
{
    instances.push_back(std::make_unique<blur_backdrop_render_instance_t>(
        this, push_damage, shown_on));
}

// Blurred once per open, not per frame: bilinear blits halve `src` `n` times,
// then double it back up to half size. Each upsample smooths the previous one,
// giving a soft pyramid blur with no shaders. On success levels[0] is the blur.
// ponytail: pyramid blur, swap for a dual-Kawase GLES pass if it looks blocky.
inline bool build_blur(wf::auxilliary_buffer_t& src,
    std::vector<wf::auxilliary_buffer_t>& levels, int n)
{
    levels.clear();
    levels.resize(n);

    auto size = src.get_size();
    wf::auxilliary_buffer_t *prev = &src;
    for (int i = 0; i < n; i++)
    {
        const wf::dimensions_t ps = size;
        size = {std::max(1, size.width / 2), std::max(1, size.height / 2)};
        if (levels[i].allocate(size) == wf::buffer_reallocation_result_t::FAILED)
        {
            return false;
        }
        levels[i].get_renderbuffer().blit(*prev,
            {0, 0, (double) ps.width, (double) ps.height},
            {0, 0, size.width, size.height});
        prev = &levels[i];
    }

    for (int i = n - 1; i > 0; i--)
    {
        const auto s = levels[i].get_size();
        const auto d = levels[i - 1].get_size();
        levels[i - 1].get_renderbuffer().blit(levels[i],
            {0, 0, (double) s.width, (double) s.height},
            {0, 0, d.width, d.height});
    }

    levels.resize(1);
    return levels[0].get_texture() != nullptr;
}
}
