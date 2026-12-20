// fly-peek: the desktop blurs while the drawer's icons fly in from the nearest
// screen edge, inner rings first. Closing runs the same animation backwards.
//
// The compositor only sees the drawer as one surface, so during the animation the
// real drawer's node stays disabled and the tiles node draws the drawer's current
// buffer cut into grid cells via texture source boxes (zero-copy; a render into
// `drawer_buf` only when the surface has subsurfaces or a crop/transform). Frame
// callbacks are sent by hand so the drawer keeps drawing. Where the grid is comes
// from lumen-drawer itself: `lumen-peek/grid {x,y,w,h,cols,rows,output}`, surface-local,
// sent whenever its grid is allocated; one drawer per output, so keyed by output name.
//
// Coordinates are output-local logical px everywhere except texture source boxes,
// which are buffer px (logical x scale).

#include <wayfire/render-manager.hpp>
#include <wayfire/option-wrapper.hpp>
#include <wayfire/config/types.hpp>
#include <wayfire/util/duration.hpp>
#include <wayfire/signal-definitions.hpp>
#include <wayfire/scene-operations.hpp>
#include <wayfire/unstable/wlr-surface-node.hpp>
#include "ipc_wrapper.hpp"
#include "log.hpp"
#include "peek_helpers.hpp"
#include "blur_backdrop.hpp"
#include "fly_paths.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <map>
#include <memory>
#include <string>
#include <vector>

#define fly_log(...) lumen::file_log("/tmp/wayfire-fly-peek.log", __VA_ARGS__)

namespace
{
// Last grid the drawer reported, surface-local; empty until it reports.
// Plugin-wide, keyed by output name ("" = sender named none).
struct grid_report_t
{
    wf::geometry_t rect{};
    int cols = 1, rows = 1;
};
std::map<std::string, grid_report_t> g_grids;

grid_report_t grid_for(wf::output_t *o)
{
    auto it = g_grids.find(o->handle->name);
    if (it == g_grids.end())
    {
        it = g_grids.find("");
    }

    return it == g_grids.end() ? grid_report_t{} : it->second;
}
}

// Front of BOTTOM, where the (disabled) drawer would be: the drawer's frame, sliced.
class fly_tiles_node_t : public wf::scene::node_t
{
  public:
    wf::geometry_t geo;               // full output
    wf::texture_t tex;                // drawer frame; null texture = draw nothing
    wf::geometry_t tex_rect{};        // where `tex` sits
    float scale  = 1.0f;              // tex buffer px per logical px
    wf::geometry_t grid{};            // empty = no grid known
    int cols = 1, rows = 1;
    double p = 0.0;                   // 0 = all off-screen, 1 = all home
    double stagger = 0.25;            // per-ring start delay, fraction of the run
    double scatter = 0.7;             // 0 = straight out from the grid centre, 1 = max wobble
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
        if (!self->tex.texture)
        {
            return;
        }

        const auto damage = data.damage & self->geo;
        wf::texture_t tex = self->tex;

        // Search bar, page dots: everything outside the grid fades in late.
        const float chrome = (float) lumen::smoothstep(0.5, 1.0, self->p);
        if (chrome > 0.0f)
        {
            data.pass->add_texture(tex, data.target, self->tex_rect, damage ^ self->grid, chrome); // ^ = subtract
        }

        // A grid outside the texture would sample past its edge (wlroots asserts).
        if ((self->grid.width <= 0) || (self->grid.height <= 0) ||
            (wf::geometry_intersection(self->grid, self->tex_rect) != self->grid))
        {
            return;
        }

        const double W  = self->geo.width, H = self->geo.height;
        const double cw = (double) self->grid.width / self->cols;
        const double ch = (double) self->grid.height / self->rows;
        const int kmax  = (std::min(self->cols, self->rows) - 1) / 2;
        // ponytail: recomputed per frame (O(cells^2) angle scan, ~600 ops for 6x4); cache per open if grids get big.
        const auto paths = fly::paths(self->grid.x, self->grid.y, self->grid.width, self->grid.height,
            self->cols, self->rows, W, H, self->scatter, self->seed);

        for (int r = 0; r < self->rows; r++)
        {
            for (int c = 0; c < self->cols; c++)
            {
                const wlr_fbox cell{self->grid.x + c * cw, self->grid.y + r * ch, cw, ch};
                // Ring 0 is the border.
                const int k = std::min({c, self->cols - 1 - c, r, self->rows - 1 - r});
                const double t = fly::ring_progress(self->p, k, kmax, self->stagger);
                const double rest = std::pow(1.0 - t, 3.0); // easeOutCubic, mirrored on close
                const auto [dx, dy] = paths[r * self->cols + c];

                const float s = self->scale; // logical -> buffer px
                tex.source_box = wlr_fbox{(cell.x - self->tex_rect.x) * s, (cell.y - self->tex_rect.y) * s, cw * s, ch * s};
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

    // IDLE     drawer node disabled; no backdrop or tiles; no frame hook.
    // OPENING  backdrop + tiles in the scene, drawer node still disabled (the tiles
    //          draw its frame), frame hook on, progress 0 -> 1.
    // OPEN     drawer node enabled (focused since OPENING): the real, interactive drawer. Tiles
    //          draw nothing, frame hook off, so an idle open drawer costs nothing.
    // CLOSING  as OPENING with progress -> 0; ends in hard_reset() -> IDLE.
    // Toggle: IDLE -> OPENING, OPENING/OPEN -> CLOSING, CLOSING -> OPENING.
    enum class state_t { IDLE, OPENING, OPEN, CLOSING };
    state_t state = state_t::IDLE;

    wf::auxilliary_buffer_t screenshot_buf;
    std::vector<wf::auxilliary_buffer_t> levels;
    wf::auxilliary_buffer_t drawer_buf; // fallback copy of the drawer, see capture_drawer()
    std::shared_ptr<lumen::blur_backdrop_node_t> backdrop_node;
    std::shared_ptr<fly_tiles_node_t> tiles_node;

    wayfire_view drawer_view;
    bool drawer_shown = true; // a freshly mapped view's node is enabled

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

        drawer_view  = ev->view;
        drawer_shown = true;
        show_drawer(state == state_t::OPEN);
    };

    wf::signal::connection_t<wf::view_unmapped_signal> on_view_unmapped =
        [this] (wf::view_unmapped_signal *ev)
    {
        if (ev->view == drawer_view)
        {
            drawer_view  = nullptr;
            drawer_shown = true;
            if (tiles_node)
            {
                tiles_node->tex = {};
            }
        }
    };

    wf::effect_hook_t on_frame = [this] ()
    {
        apply_progress((double) anim);
        if (anim.running())
        {
            return;
        }

        if (state == state_t::OPENING)
        {
            // Hand over to the real, interactive drawer.
            tiles_node->tex = {};
            drawer_buf.free();
            show_drawer(true);
            state = state_t::OPEN;
            output->render->rem_effect(&on_frame);
        } else if (state == state_t::CLOSING)
        {
            hard_reset();
        }
    };

  public:
    void init() override
    {
        output->add_activator(toggle_opt, &on_toggle);
        output->connect(&on_view_mapped);
        output->connect(&on_view_unmapped);
        show_drawer(false);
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
        show_drawer(true);
        drawer_view = nullptr;
    }

    bool ipc_toggle()
    {
        if (state == state_t::IDLE)
        {
            return start_open();
        }

        if (state == state_t::CLOSING)
        {
            // Reverse mid-close, as OPENING reverses to CLOSING: a launcher click
            // during the close isn't lost. The drawer still holds focus.
            state = state_t::OPENING;
            anim.animate((double) anim, 1.0);
            return true;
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
            // Hook was removed once settled; nothing else drives frames.
            show_drawer(false);
            output->render->add_effect(&on_frame, wf::OUTPUT_EFFECT_PRE);
            output->render->schedule_redraw();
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

        if (grid_for(output).rect.width <= 0)
        {
            fly_log("start_open: no grid reported by the drawer yet; icons will only fade");
        }

        const auto rel = output->get_relative_geometry();
        if (!lumen::capture_below_bottom(output, screenshot_buf) ||
            !lumen::build_blur(screenshot_buf, levels, blur_levels_opt, (float) (double) dim_opt))
        {
            fly_log("start_open: capture/blur failed");
            screenshot_buf.free();
            levels.clear();
            output->deactivate_plugin(&activation);
            return false;
        }

        backdrop_node = std::make_shared<lumen::blur_backdrop_node_t>(rel,
            screenshot_buf.get_texture(), levels[0].get_texture());
        wf::scene::add_front(output->node_for_layer(wf::scene::layer::BACKGROUND), backdrop_node);

        // The snapshot stands in for the windows; the panel (TOP) stays live.
        wf::scene::set_node_enabled(output->node_for_layer(wf::scene::layer::WORKSPACE), false);

        tiles_node = std::make_shared<fly_tiles_node_t>(rel);
        tiles_node->stagger = stagger_opt;
        tiles_node->scatter = scatter_opt;
        tiles_node->seed    = (uint32_t) std::rand();
        wf::scene::add_front(output->node_for_layer(wf::scene::layer::BOTTOM), tiles_node);

        apply_progress(0.0);
        output->render->add_effect(&on_frame, wf::OUTPUT_EFFECT_PRE);
        state = state_t::OPENING;
        anim.animate(0.0, 1.0);
        // Focus now, not on landing, so typing can start mid-flight. set_active_node
        // only re-runs keyboard_refocus(), which skips disabled nodes: enable for the
        // pick, then disable again. Keys still route to a disabled focused node, and
        // capture_drawer() shows the typed text in the flying frame.
        show_drawer(true);
        lumen::focus_view(drawer_view);
        show_drawer(false);
        return true;
    }

    void apply_progress(double p)
    {
        backdrop_node->blur = (float) lumen::smoothstep(0.0, 0.7, p);
        tiles_node->p = p;
        capture_drawer();
        output->render->damage_whole();
    }

    // Each animated frame: hand the tiles the drawer's current frame. Its node is
    // disabled, so Wayfire sends it no frame callbacks; sending them here keeps a
    // commit landing mid-animation (e.g. the page reset on ESC) from popping in.
    void capture_drawer()
    {
        if (!drawer_view)
        {
            return;
        }

        auto root = drawer_view->get_surface_root_node();
        const auto o = root->get_bounding_box();
        wf::scene::wlr_surface_node_t *main = nullptr;
        for (auto& ch : root->get_children())
        {
            if ((main = dynamic_cast<wf::scene::wlr_surface_node_t*>(ch.get())))
            {
                break;
            }
        }

        const auto zc = main ? main->to_texture() : std::nullopt;
        const auto mb = main ? main->get_bounding_box() : wf::geometry_t{};
        if (zc && zc->texture && !zc->source_box && (zc->transform == WL_OUTPUT_TRANSFORM_NORMAL) &&
            (root->get_children().size() == 1) && (mb.width > 0))
        {
            tiles_node->tex      = *zc;
            tiles_node->tex_rect = {o.x, o.y, mb.width, mb.height};
            tiles_node->scale    = (float) zc->texture->width / mb.width;
        } else if (lumen::capture_node(output, root, output->get_relative_geometry(), drawer_buf, 0.0f))
        {
            // Subsurfaces, a crop or a rotated buffer: draw the whole surface tree instead.
            tiles_node->tex          = {};
            tiles_node->tex.texture  = drawer_buf.get_texture();
            tiles_node->tex_rect     = output->get_relative_geometry();
            tiles_node->scale        = output->handle->scale;
        } else
        {
            tiles_node->tex = {};
        }

        if (main)
        {
            main->send_frame_done(false);
        }

        // The drawer avoids the panel's exclusive zone: shift by its origin.
        const auto g = grid_for(output);
        tiles_node->grid  = g.rect;
        tiles_node->grid.x += o.x;
        tiles_node->grid.y += o.y;
        tiles_node->cols  = g.cols;
        tiles_node->rows  = g.rows;
    }

    // The one switch for the real drawer. set_node_enabled is a counter, so this
    // only toggles on a change; drawer_shown tracks which way it is.
    void show_drawer(bool show)
    {
        if (!drawer_view)
        {
            drawer_view = lumen::find_bottom_view(output, drawer_app_id_opt);
        }

        if (!drawer_view || (show == drawer_shown))
        {
            return;
        }

        drawer_shown = show;
        wf::scene::set_node_enabled(drawer_view->get_root_node(), show);
    }

    // Only ever runs while active (cancel, the closing frame, or a guarded fini).
    void hard_reset()
    {
        wf::scene::remove_child(backdrop_node);
        backdrop_node.reset();
        wf::scene::remove_child(tiles_node);
        tiles_node.reset();
        screenshot_buf.free();
        drawer_buf.free();
        levels.clear();

        wf::scene::set_node_enabled(output->node_for_layer(wf::scene::layer::WORKSPACE), true);
        show_drawer(false);
        output->render->rem_effect(&on_frame);
        output->deactivate_plugin(&activation);

        wf::get_core().seat->refocus();
        state = state_t::IDLE;
    }
};

struct wayfire_fly_peek_plugin_t : lumen::ipc_plugin_t<wayfire_fly_peek_t>
{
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

        const std::string out = (data.has_member("output") && data["output"].is_string()) ?
            data["output"].as_string() : "";
        auto& g = g_grids[out];
        g.rect  = {data["x"].as_int(), data["y"].as_int(), data["w"].as_int(), data["h"].as_int()};
        g.cols  = std::max(1, data["cols"].as_int());
        g.rows  = std::max(1, data["rows"].as_int());
        fly_log("grid [%s] %d,%d %dx%d cols=%d rows=%d", out.c_str(), g.rect.x, g.rect.y,
            g.rect.width, g.rect.height, g.cols, g.rows);
        res["result"] = "ok";
        return res;
    };

    wayfire_fly_peek_plugin_t() : ipc_plugin_t("lumen-peek")
    {}

    void init() override
    {
        ipc_plugin_t::init();
        ipc_repo->register_method("lumen-peek/grid", on_grid);
    }

    void fini() override
    {
        ipc_repo->unregister_method("lumen-peek/grid");
        ipc_plugin_t::fini();
    }
};

DECLARE_WAYFIRE_PLUGIN(wayfire_fly_peek_plugin_t)
