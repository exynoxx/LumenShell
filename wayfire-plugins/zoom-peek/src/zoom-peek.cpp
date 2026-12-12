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

#include <memory>
#include <vector>
#include <algorithm>
#include <cmath>

#define zoom_log(...) lumen::file_log("/tmp/wayfire-zoom-peek.log", __VA_ARGS__)

namespace
{
constexpr const char *DRAWER_TRANSFORMER_NAME = "wayfire-zoom-peek-zoom";
}

class wayfire_zoom_peek_t : public wf::per_output_plugin_instance_t
{
    wf::option_wrapper_t<wf::activatorbinding_t> toggle_opt{"wayfire-zoom-peek/toggle"};
    wf::option_wrapper_t<std::string> drawer_app_id_opt{"wayfire-zoom-peek/drawer_app_id"};
    wf::option_wrapper_t<double> initial_scale_opt{"wayfire-zoom-peek/initial_scale"};
    wf::option_wrapper_t<int> blur_levels_opt{"wayfire-zoom-peek/blur_levels"};
    wf::option_wrapper_t<double> dim_opt{"wayfire-zoom-peek/dim"};
    wf::option_wrapper_t<wf::animation_description_t> duration_opt{"wayfire-zoom-peek/duration"};

    wf::option_wrapper_t<wf::animation_description_t> close_duration_opt{"wayfire-zoom-peek/close_duration"};

    wf::animation::simple_animation_t open_anim{duration_opt};
    wf::animation::simple_animation_t close_anim{close_duration_opt};
    // Whichever of the two is driving; closing has its own easing.
    wf::animation::simple_animation_t *anim = &open_anim;

    enum class state_t { IDLE, OPENING, OPEN, CLOSING };
    state_t state = state_t::IDLE;

    wf::auxilliary_buffer_t screenshot_buf;
    // Halving pyramid; after the up-pass, levels[0] (half size) is the blur.
    std::vector<wf::auxilliary_buffer_t> levels;
    std::shared_ptr<lumen::blur_backdrop_node_t> backdrop_node;

    int H = 0;

    // Cached so we can re-enable it after disabling its node.
    wayfire_view drawer_view;
    std::shared_ptr<wf::scene::view_2d_transformer_t> drawer_tr;

    // No grab: the revealed grid must stay clickable.
    wf::plugin_activation_data_t activation = {
        .name = "wayfire-zoom-peek",
        .capabilities = 0,
        .cancel = [this] { hard_reset(); },
    };

    wf::activator_callback on_toggle = [this] (const wf::activator_data_t&)
    {
        return ipc_toggle();
    };

    // Hide the grid as soon as it maps unless a reveal is open.
    wf::signal::connection_t<wf::view_mapped_signal> on_view_mapped =
        [this] (wf::view_mapped_signal *ev)
    {
        if ((ev->view->get_app_id() != (std::string) drawer_app_id_opt))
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
        apply_progress((double) *anim);

        if (!anim->running())
        {
            if (state == state_t::OPENING)
            {
                apply_progress(1.0);
                state = state_t::OPEN;
                // Static once settled: stop the per-frame damage.
                output->render->rem_effect(&on_frame);
            } else if (state == state_t::CLOSING)
            {
                apply_progress(0.0);
                hard_reset();
            }
        }
    };

  public:
    void init() override
    {
        zoom_log("per-output init on output=%p drawer_app_id='%s'", (void *) output,
            ((std::string) drawer_app_id_opt).c_str());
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
        if ((state == state_t::OPEN) || (state == state_t::OPENING))
        {
            start_close();
            return true;
        }
        return false;
    }

    bool ipc_start()
    {
        return (state == state_t::IDLE) && start_open();
    }

    bool ipc_stop()
    {
        if ((state == state_t::OPEN) || (state == state_t::OPENING))
        {
            start_close();
            return true;
        }
        return false;
    }

  private:
    bool start_open()
    {
        if (!output->activate_plugin(&activation))
        {
            zoom_log("start_open: activate_plugin returned false");
            return false;
        }

        // Output-relative: output_node_t children are output-local.
        const auto rel = output->get_relative_geometry();
        H = rel.height;

        if (!capture_output() || !build_blur())
        {
            zoom_log("start_open: capture/blur failed");
            screenshot_buf.free();
            levels.clear();
            output->deactivate_plugin(&activation);
            return false;
        }

        backdrop_node = std::make_shared<lumen::blur_backdrop_node_t>(rel,
            screenshot_buf.get_texture(), levels[0].get_texture(),
            (float) (double) dim_opt);
        wf::scene::add_front(output->node_for_layer(wf::scene::layer::BACKGROUND),
            backdrop_node);

        // The snapshot stands in for the windows; the panel (TOP) stays live.
        wf::scene::set_node_enabled(
            output->node_for_layer(wf::scene::layer::WORKSPACE), false);

        set_drawer_visible(true);
        if (!drawer_view)
        {
            drawer_view = lumen::find_bottom_view(output, drawer_app_id_opt);
        }
        lumen::focus_view(drawer_view);

        if (drawer_view)
        {
            drawer_tr = std::make_shared<wf::scene::view_2d_transformer_t>(drawer_view);
            drawer_view->get_transformed_node()->add_transformer(
                drawer_tr, wf::TRANSFORMER_2D, DRAWER_TRANSFORMER_NAME);
        }

        apply_progress(0.0);
        output->render->add_effect(&on_frame, wf::OUTPUT_EFFECT_PRE);
        state = state_t::OPENING;
        anim = &open_anim;
        anim->animate(0.0, 1.0);
        return true;
    }

    void start_close()
    {
        if ((state != state_t::OPEN) && (state != state_t::OPENING))
        {
            return;
        }

        if (state == state_t::OPEN)
        {
            // Hook was removed once settled; nothing else drives frames.
            output->render->add_effect(&on_frame, wf::OUTPUT_EFFECT_PRE);
            output->render->schedule_redraw();
        }

        state = state_t::CLOSING;
        const double from = (double) *anim;
        anim = &close_anim;
        anim->animate(from, 0.0);
    }

    // p: 0 = grid zoomed in above the screen, invisible; 1 = grid in place.
    void apply_progress(double p)
    {
        const double rest = 1.0 - p;

        if (drawer_tr && drawer_view)
        {
            const float s = (float) (1.0 + ((double) initial_scale_opt - 1.0) * rest);
            auto n = drawer_view->get_transformed_node();
            n->begin_transform_update();
            drawer_tr->scale_x = s;
            drawer_tr->scale_y = s;
            drawer_tr->translation_y = (float) (-0.5 * H * rest);
            n->end_transform_update();
        }

        // Blur arrives only as the grid is nearly in place.
        backdrop_node->blur = (float) lumen::smoothstep(0.55, 0.95, p);

        output->render->damage_whole();
    }

    void set_drawer_visible(bool visible)
    {
        lumen::set_view_visible(drawer_view, output, drawer_app_id_opt, visible);
    }

    // Wallpaper + windows only: BOTTOM/TOP/OVERLAY (drawer, panel, OSD) are
    // left out so the live panel isn't doubled by a frozen, blurred copy.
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

    bool build_blur()
    {
        return lumen::build_blur(screenshot_buf, levels, blur_levels_opt);
    }

    void hard_reset()
    {
        if (backdrop_node)
        {
            wf::scene::remove_child(backdrop_node);
            backdrop_node.reset();
        }
        screenshot_buf.free();
        levels.clear();

        if (drawer_tr && drawer_view)
        {
            drawer_view->get_transformed_node()->rem_transformer(drawer_tr);
        }
        drawer_tr.reset();

        if (state != state_t::IDLE)
        {
            wf::scene::set_node_enabled(
                output->node_for_layer(wf::scene::layer::WORKSPACE), true);
            set_drawer_visible(false);
        }

        if (auto seat = wf::get_core().seat.get())
        {
            seat->refocus();
        }

        if (state != state_t::IDLE)
        {
            output->render->rem_effect(&on_frame);
            output->deactivate_plugin(&activation);
        }
        state = state_t::IDLE;
    }
};

struct wayfire_zoom_peek_plugin_t : lumen::ipc_plugin_t<wayfire_zoom_peek_t>
{
    wayfire_zoom_peek_plugin_t() : ipc_plugin_t("lumen-peek")
    {}
};

DECLARE_WAYFIRE_PLUGIN(wayfire_zoom_peek_plugin_t)
