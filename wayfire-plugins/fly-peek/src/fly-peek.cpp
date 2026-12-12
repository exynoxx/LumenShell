// fly-peek: the desktop blurs while the drawer's icons fly in from the nearest
// screen edge, inner rings first. Closing runs the same animation backwards.
//
// The compositor only sees the drawer as one surface, so during the animation the
// real drawer is kept live but invisible (alpha-0 transformer, so it still gets
// frame callbacks) and is re-rendered every frame into `drawer_buf`. The fly node
// then draws that buffer cut into grid cells via texture source boxes. Where the
// grid is comes from lumen-drawer itself: `lumen-peek/grid {x,y,w,h,cols,rows}`,
// surface-local, sent whenever its grid is allocated.

#include <wayfire/view-transform.hpp>
#include <wayfire/render-manager.hpp>
#include <wayfire/option-wrapper.hpp>
#include <wayfire/config/types.hpp>
#include <wayfire/util/duration.hpp>
#include <wayfire/signal-definitions.hpp>
#include <wayfire/scene-operations.hpp>
#include "ipc_wrapper.hpp"
#include "log.hpp"
#include "peek_helpers.hpp"
#include "blur_backdrop.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <memory>
#include <vector>

#define fly_log(...) lumen::file_log("/tmp/wayfire-fly-peek.log", __VA_ARGS__)

namespace
{
constexpr const char *DRAWER_TRANSFORMER_NAME = "wayfire-fly-peek-hide";

// Last grid the drawer reported, surface-local. Plugin-wide: there is one drawer.
struct grid_report_t
{
    bool valid = false;
    wf::geometry_t rect{};
    int cols = 1, rows = 1;
} g_grid;
}

// Front of BOTTOM, above the (invisible) drawer: the drawer's last frame, sliced.
// Stable [0,1) per (seed, cell): a cheap integer hash, no RNG state to carry.
inline double hash01(uint32_t seed, uint32_t i)
{
    uint32_t x = seed ^ (i * 0x9E3779B9u);
    x ^= x >> 16; x *= 0x7FEB352Du; x ^= x >> 15; x *= 0x846CA68Bu; x ^= x >> 16;
    return (x >> 8) / 16777216.0;
}

class fly_tiles_node_t : public wf::scene::node_t
{
  public:
    wf::geometry_t geo;               // full output, output-relative
    wlr_texture *tex = nullptr;       // drawer render, output-sized
    float scale  = 1.0f;              // buffer px per logical px
    wf::geometry_t grid{};            // output-local; empty = no grid known
    int cols = 1, rows = 1;
    double p = 0.0;                   // 0 = all off-screen, 1 = all home
    double stagger = 0.25;            // per-ring start delay, fraction of the run
    double scatter = 0.7;             // 0 = start level with the cell, 1 = anywhere on the edge
    uint32_t seed  = 0;               // per open, so close retraces the same paths

    explicit fly_tiles_node_t(wf::geometry_t g) : wf::scene::node_t(false), geo(g)
    {}

    std::string stringify() const override
    {
        return "fly-peek-tiles";
    }

    wf::geometry_t get_bounding_box() override
    {
        return geo;
    }

    void gen_render_instances(std::vector<wf::scene::render_instance_uptr>& instances,
        wf::scene::damage_callback push_damage, wf::output_t *shown_on) override;
};

class fly_tiles_render_instance_t :
    public wf::scene::simple_render_instance_t<fly_tiles_node_t>
{
  public:
    using simple_render_instance_t::simple_render_instance_t;

    void render(const wf::scene::render_instruction_t& data) override
    {
        if (!self->tex)
        {
            return;
        }

        const auto damage = data.damage & self->geo;
        wf::texture_t tex;
        tex.texture = self->tex;

        // Search bar, page dots: everything outside the grid fades in late.
        const float chrome = (float) lumen::smoothstep(0.5, 1.0, self->p);
        if (chrome > 0.0f)
        {
            data.pass->add_texture(tex, data.target, self->geo, damage ^ self->grid, chrome);
        }

        if ((self->grid.width <= 0) || (self->grid.height <= 0))
        {
            return;
        }

        const double W  = self->geo.width, H = self->geo.height;
        const double cw = (double) self->grid.width / self->cols;
        const double ch = (double) self->grid.height / self->rows;
        const int kmax  = (std::min(self->cols, self->rows) - 1) / 2;
        const double span = std::max(0.05, 1.0 - self->stagger * kmax);

        for (int r = 0; r < self->rows; r++)
        {
            for (int c = 0; c < self->cols; c++)
            {
                const wlr_fbox cell{self->grid.x + c * cw, self->grid.y + r * ch, cw, ch};
                // Ring 0 is the border; inner rings start first.
                const int k = std::min({c, self->cols - 1 - c, r, self->rows - 1 - r});
                const double t = std::clamp((self->p - (kmax - k) * self->stagger) / span, 0.0, 1.0);
                const double rest = std::pow(1.0 - t, 3.0); // easeOutCubic, mirrored on close

                // Nearest screen edge to the cell centre; ties go to left/right.
                const double cx = cell.x + cw / 2, cy = cell.y + ch / 2;
                const double m  = std::min({cx, W - cx, cy, H - cy});
                double dx = 0, dy = 0;
                if (m == cx)
                {
                    dx = -(cell.x + cw);
                } else if (m == W - cx)
                {
                    dx = W - cell.x;
                } else if (m == cy)
                {
                    dy = -(cell.y + ch);
                } else
                {
                    dy = H - cell.y;
                }

                // Start somewhere random along that edge, so icons converge on
                // their cells at angles instead of marching in rows/columns.
                const double u = hash01(self->seed, r * self->cols + c);
                if (dx != 0)
                {
                    dy = (u * (H - ch) - cell.y) * self->scatter;
                } else
                {
                    dx = (u * (W - cw) - cell.x) * self->scatter;
                }

                const float s = self->scale;
                tex.source_box = wlr_fbox{cell.x * s, cell.y * s, cw * s, ch * s};
                const wlr_fbox dst{cell.x + dx * rest, cell.y + dy * rest, cw, ch};
                data.pass->add_texture(tex, data.target, dst, damage);
            }
        }
    }
};

inline void fly_tiles_node_t::gen_render_instances(
    std::vector<wf::scene::render_instance_uptr>& instances,
    wf::scene::damage_callback push_damage, wf::output_t *shown_on)
{
    instances.push_back(std::make_unique<fly_tiles_render_instance_t>(
        this, push_damage, shown_on));
}

class wayfire_fly_peek_t : public wf::per_output_plugin_instance_t
{
    wf::option_wrapper_t<wf::activatorbinding_t> toggle_opt{"wayfire-fly-peek/toggle"};
    wf::option_wrapper_t<std::string> drawer_app_id_opt{"wayfire-fly-peek/drawer_app_id"};
    wf::option_wrapper_t<double> stagger_opt{"wayfire-fly-peek/stagger"};
    wf::option_wrapper_t<double> scatter_opt{"wayfire-fly-peek/scatter"};
    wf::option_wrapper_t<int> blur_levels_opt{"wayfire-fly-peek/blur_levels"};
    wf::option_wrapper_t<double> dim_opt{"wayfire-fly-peek/dim"};
    wf::option_wrapper_t<wf::animation_description_t> duration_opt{"wayfire-fly-peek/duration"};

    wf::animation::simple_animation_t anim{duration_opt};

    enum class state_t { IDLE, OPENING, OPEN, CLOSING };
    state_t state = state_t::IDLE;

    wf::auxilliary_buffer_t screenshot_buf;
    std::vector<wf::auxilliary_buffer_t> levels;
    wf::auxilliary_buffer_t drawer_buf;
    std::shared_ptr<lumen::blur_backdrop_node_t> backdrop_node;
    std::shared_ptr<fly_tiles_node_t> tiles_node;

    wayfire_view drawer_view;
    std::shared_ptr<wf::scene::view_2d_transformer_t> drawer_tr;

    // No grab: the revealed grid must stay clickable.
    wf::plugin_activation_data_t activation = {
        .name = "wayfire-fly-peek",
        .capabilities = 0,
        .cancel = [this] { hard_reset(); },
    };

    wf::activator_callback on_toggle = [this] (const wf::activator_data_t&)
    {
        return ipc_toggle();
    };

    wf::signal::connection_t<wf::view_mapped_signal> on_view_mapped =
        [this] (wf::view_mapped_signal *ev)
    {
        if (ev->view->get_app_id() != (std::string) drawer_app_id_opt)
        {
            return;
        }

        drawer_view = ev->view;
        if (state == state_t::IDLE)
        {
            set_drawer_visible(false);
        }
    };

    wf::signal::connection_t<wf::view_unmapped_signal> on_view_unmapped =
        [this] (wf::view_unmapped_signal *ev)
    {
        if (ev->view == drawer_view)
        {
            drawer_tr.reset();
            drawer_view = nullptr;
        }
    };

    wf::effect_hook_t on_frame = [this] ()
    {
        apply_progress((double) anim);

        if (!anim.running())
        {
            if (state == state_t::OPENING)
            {
                apply_progress(1.0);
                // Hand over to the real, interactive drawer.
                show_real_drawer(true);
                state = state_t::OPEN;
                output->render->rem_effect(&on_frame);
            } else if (state == state_t::CLOSING)
            {
                hard_reset();
            }
        }
    };

  public:
    void init() override
    {
        output->add_activator(toggle_opt, &on_toggle);
        output->connect(&on_view_mapped);
        output->connect(&on_view_unmapped);

        drawer_view = lumen::find_bottom_view(output, drawer_app_id_opt);
        if (drawer_view)
        {
            set_drawer_visible(false);
        }
    }

    void fini() override
    {
        output->rem_binding(&on_toggle);
        on_view_mapped.disconnect();
        on_view_unmapped.disconnect();
        if (state != state_t::IDLE)
        {
            hard_reset();
        }
        // Don't leave the drawer stuck hidden on unload.
        set_drawer_visible(true);
        drawer_view = nullptr;
    }

    bool ipc_toggle()
    {
        if (state == state_t::IDLE)
        {
            return start_open();
        }
        return ipc_stop();
    }

    bool ipc_start()
    {
        return (state == state_t::IDLE) && start_open();
    }

    bool ipc_stop()
    {
        if ((state != state_t::OPEN) && (state != state_t::OPENING))
        {
            return false;
        }

        if (state == state_t::OPEN)
        {
            show_real_drawer(false);
            output->render->add_effect(&on_frame, wf::OUTPUT_EFFECT_PRE);
        }

        state = state_t::CLOSING;
        anim.animate((double) anim, 0.0);
        return true;
    }

  private:
    bool start_open()
    {
        if (!output->activate_plugin(&activation))
        {
            return false;
        }

        if (!g_grid.valid)
        {
            fly_log("start_open: no grid reported by the drawer yet; icons will only fade");
        }

        const auto rel = output->get_relative_geometry();
        if (!capture_output() || !lumen::build_blur(screenshot_buf, levels, blur_levels_opt))
        {
            fly_log("start_open: capture/blur failed");
            screenshot_buf.free();
            levels.clear();
            output->deactivate_plugin(&activation);
            return false;
        }

        backdrop_node = std::make_shared<lumen::blur_backdrop_node_t>(rel,
            screenshot_buf.get_texture(), levels[0].get_texture(), (float) (double) dim_opt);
        wf::scene::add_front(output->node_for_layer(wf::scene::layer::BACKGROUND), backdrop_node);

        // The snapshot stands in for the windows; the panel (TOP) stays live.
        wf::scene::set_node_enabled(output->node_for_layer(wf::scene::layer::WORKSPACE), false);

        tiles_node = std::make_shared<fly_tiles_node_t>(rel);
        tiles_node->stagger = stagger_opt;
        tiles_node->scatter = scatter_opt;
        tiles_node->seed    = (uint32_t) std::rand();
        wf::scene::add_front(output->node_for_layer(wf::scene::layer::BOTTOM), tiles_node);

        set_drawer_visible(true);
        lumen::focus_view(drawer_view);
        show_real_drawer(false);

        apply_progress(0.0);
        output->render->add_effect(&on_frame, wf::OUTPUT_EFFECT_PRE);
        state = state_t::OPENING;
        anim.animate(0.0, 1.0);
        return true;
    }

    void apply_progress(double p)
    {
        backdrop_node->blur = (float) lumen::smoothstep(0.0, 0.7, p);
        tiles_node->p = p;
        capture_drawer();
        output->render->damage_whole();
    }

    // The real drawer is visible only when settled open; while animating it is
    // drawn at alpha 0 and the tiles node shows its sliced copy instead.
    void show_real_drawer(bool show)
    {
        if (!drawer_view)
        {
            return;
        }

        auto tnode = drawer_view->get_transformed_node();
        if (!show && !drawer_tr)
        {
            drawer_tr = std::make_shared<wf::scene::view_2d_transformer_t>(drawer_view);
            drawer_tr->alpha = 0.0f;
            tnode->add_transformer(drawer_tr, wf::TRANSFORMER_2D, DRAWER_TRANSFORMER_NAME);
        } else if (show && drawer_tr)
        {
            tnode->rem_transformer(drawer_tr);
            drawer_tr.reset();
        }

        if (tiles_node)
        {
            tiles_node->tex = nullptr;
        }
    }

    // Re-rendered each frame (below the alpha transformer) so a commit landing
    // mid-animation, e.g. the page reset on ESC, shows up instead of popping in.
    void capture_drawer()
    {
        if (!drawer_view || !drawer_tr)
        {
            return;
        }

        const auto rel    = output->get_relative_geometry();
        const float scale = output->handle ? output->handle->scale : 1.0f;
        if (drawer_buf.allocate({rel.width, rel.height}, scale) ==
            wf::buffer_reallocation_result_t::FAILED)
        {
            return;
        }

        auto surface = drawer_view->get_surface_root_node();
        std::vector<wf::scene::render_instance_uptr> instances;
        surface->gen_render_instances(instances, [] (const wf::region_t&) {}, output);

        wf::render_target_t target{drawer_buf};
        target.geometry     = rel;
        target.scale        = scale;
        target.wl_transform = WL_OUTPUT_TRANSFORM_NORMAL;

        wf::render_pass_params_t params;
        params.instances        = &instances;
        params.target           = target;
        params.damage           = wf::region_t{rel};
        params.background_color = {0.0, 0.0, 0.0, 0.0};
        params.reference_output = output;
        params.flags            = wf::RPASS_CLEAR_BACKGROUND;
        wf::render_pass_t::run(params);

        tiles_node->tex   = drawer_buf.get_texture();
        tiles_node->scale = scale;
        tiles_node->grid  = {};
        if (g_grid.valid)
        {
            // The drawer avoids the panel's exclusive zone: shift by its origin.
            const auto o = surface->get_bounding_box();
            tiles_node->grid = g_grid.rect;
            tiles_node->grid.x += o.x;
            tiles_node->grid.y += o.y;
            tiles_node->cols = g_grid.cols;
            tiles_node->rows = g_grid.rows;
        }
    }

    void set_drawer_visible(bool visible)
    {
        lumen::set_view_visible(drawer_view, output, drawer_app_id_opt, visible);
    }

    // Wallpaper + windows only; the live panel isn't doubled by a frozen copy.
    bool capture_output()
    {
        const wf::scene::layer skipped[] = {wf::scene::layer::BOTTOM,
            wf::scene::layer::TOP, wf::scene::layer::OVERLAY};
        for (auto l : skipped)
        {
            wf::scene::set_node_enabled(output->node_for_layer(l), false);
        }

        const bool ok = lumen::capture_output(output, screenshot_buf, 1.0f);
        for (auto l : skipped)
        {
            wf::scene::set_node_enabled(output->node_for_layer(l), true);
        }

        return ok;
    }

    void hard_reset()
    {
        if (backdrop_node)
        {
            wf::scene::remove_child(backdrop_node);
            backdrop_node.reset();
        }
        if (tiles_node)
        {
            wf::scene::remove_child(tiles_node);
            tiles_node.reset();
        }
        screenshot_buf.free();
        drawer_buf.free();
        levels.clear();

        show_real_drawer(true);

        if (state != state_t::IDLE)
        {
            wf::scene::set_node_enabled(output->node_for_layer(wf::scene::layer::WORKSPACE), true);
            set_drawer_visible(false);
            output->render->rem_effect(&on_frame);
            output->deactivate_plugin(&activation);
        }

        if (auto seat = wf::get_core().seat.get())
        {
            seat->refocus();
        }
        state = state_t::IDLE;
    }
};

struct wayfire_fly_peek_plugin_t : lumen::ipc_plugin_t<wayfire_fly_peek_t>
{
    wf::shared_data::ref_ptr_t<wf::ipc::method_repository_t> repo;

    wf::ipc::method_callback on_grid = [] (const wf::json_t& data) -> wf::json_t
    {
        wf::json_t res;
        res["result"] = "noop";
        for (auto key : {"x", "y", "w", "h", "cols", "rows"})
        {
            if (!data.has_member(key) || !data[key].is_int())
            {
                return res;
            }
        }

        g_grid.rect  = {data["x"].as_int(), data["y"].as_int(), data["w"].as_int(), data["h"].as_int()};
        g_grid.cols  = std::max(1, data["cols"].as_int());
        g_grid.rows  = std::max(1, data["rows"].as_int());
        g_grid.valid = (g_grid.rect.width > 0) && (g_grid.rect.height > 0);
        fly_log("grid %d,%d %dx%d cols=%d rows=%d", g_grid.rect.x, g_grid.rect.y,
            g_grid.rect.width, g_grid.rect.height, g_grid.cols, g_grid.rows);
        res["result"] = "ok";
        return res;
    };

    wayfire_fly_peek_plugin_t() : ipc_plugin_t("lumen-peek")
    {}

    void init() override
    {
        ipc_plugin_t::init();
        repo->register_method("lumen-peek/grid", on_grid);
    }

    void fini() override
    {
        repo->unregister_method("lumen-peek/grid");
        ipc_plugin_t::fini();
    }
};

DECLARE_WAYFIRE_PLUGIN(wayfire_fly_peek_plugin_t)
