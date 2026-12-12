#include <wayfire/per-output-plugin.hpp>
#include <wayfire/plugin.hpp>
#include <wayfire/output.hpp>
#include <wayfire/core.hpp>
#include <wayfire/view.hpp>
#include <wayfire/view-helpers.hpp>
#include <wayfire/view-transform.hpp>
#include <wayfire/render-manager.hpp>
#include <wayfire/render.hpp>
#include <wayfire/option-wrapper.hpp>
#include <wayfire/config/types.hpp>
#include <wayfire/util/duration.hpp>
#include <wayfire/signal-definitions.hpp>
#include <wayfire/scene.hpp>
#include <wayfire/scene-render.hpp>
#include <wayfire/scene-operations.hpp>
#include "ipc_wrapper.hpp"
#include "log.hpp"
#include "transformed_views.hpp"

#include <memory>

#define depth_log(...) lumen::file_log("/tmp/wayfire-depth-push.log", __VA_ARGS__)

// Black veil at the front of the WORKSPACE layer: dims wallpaper, desktop layer
// and windows, but not the TOP layer the panel lives in.
class depth_dim_node_t : public wf::scene::node_t
{
  public:
    wf::output_t *output;
    float alpha = 0.0f;

    explicit depth_dim_node_t(wf::output_t *o) : wf::scene::node_t(false), output(o)
    {}

    std::string stringify() const override
    {
        return "depth-push-dim";
    }

    // Children of an output layer node are in output-local coordinates.
    wf::geometry_t get_bounding_box() override
    {
        return output->get_relative_geometry();
    }

    void gen_render_instances(std::vector<wf::scene::render_instance_uptr>& instances,
        wf::scene::damage_callback push_damage, wf::output_t *shown_on) override;
};

class depth_dim_render_instance_t : public wf::scene::simple_render_instance_t<depth_dim_node_t>
{
  public:
    using simple_render_instance_t::simple_render_instance_t;

    void render(const wf::scene::render_instruction_t& data) override
    {
        data.pass->add_rect({0.0, 0.0, 0.0, self->alpha}, data.target, self->get_bounding_box(), data.damage);
    }
};

inline void depth_dim_node_t::gen_render_instances(std::vector<wf::scene::render_instance_uptr>& instances,
    wf::scene::damage_callback push_damage, wf::output_t *shown_on)
{
    if (shown_on == output)
    {
        instances.push_back(std::make_unique<depth_dim_render_instance_t>(this, push_damage, shown_on));
    }
}

// Sinks the desktop back while lumen-panel's Control Center is open: every view
// below the TOP layer scales toward the output centre and a veil dims it. The 2D
// transformer remaps input, so the sunk desktop stays clickable.
class wayfire_depth_push_t : public wf::per_output_plugin_instance_t
{
    wf::option_wrapper_t<double> scale_opt{"wayfire-depth-push/scale"};
    wf::option_wrapper_t<double> dim_opt{"wayfire-depth-push/dim"};
    wf::option_wrapper_t<wf::animation_description_t> duration_opt{"wayfire-depth-push/duration"};

    wf::animation::simple_animation_t anim{duration_opt};

    enum class state_t { IDLE, OUT, PUSHED, IN };
    state_t state = state_t::IDLE;

    lumen::transformed_views_t tracked_views{"wayfire-depth-push"};
    std::shared_ptr<depth_dim_node_t> dim;

    wf::plugin_activation_data_t activation = {
        .name = "wayfire-depth-push",
        .capabilities = 0,
        .cancel = [this] { hard_reset(); },
    };

    wf::signal::connection_t<wf::view_mapped_signal> on_view_mapped = [this] (wf::view_mapped_signal *ev)
    {
        if ((state != state_t::OUT) && (state != state_t::PUSHED))
        {
            return;
        }
        auto vo = ev->view->get_output();
        auto layer = wf::get_view_layer(ev->view);
        if ((vo && (vo != output)) || !layer || (*layer > wf::scene::layer::WORKSPACE))
        {
            return;
        }
        if (tracked_views.add(ev->view))
        {
            apply_progress((double) anim);
        }
    };

    wf::effect_hook_t on_frame = [this] ()
    {
        apply_progress((double) anim);
        if (anim.running())
        {
            return;
        }

        if (state == state_t::OUT)
        {
            state = state_t::PUSHED;
            output->render->rem_effect(&on_frame);
        } else if (state == state_t::IN)
        {
            hard_reset();
        }
    };

  public:
    void init() override
    {
        output->connect(&on_view_mapped);
    }

    void fini() override
    {
        on_view_mapped.disconnect();
        hard_reset();
    }

    bool ipc_toggle()
    {
        return (state == state_t::IDLE || state == state_t::IN) ? ipc_start() : ipc_stop();
    }

    bool ipc_start()
    {
        depth_log("start on output=%p state=%d", (void*)output, (int)state);
        if (state == state_t::IDLE)
        {
            if (!output->activate_plugin(&activation))
            {
                return false;
            }

            for (auto& view : wf::collect_views_from_output(output,
                {wf::scene::layer::BACKGROUND, wf::scene::layer::BOTTOM, wf::scene::layer::WORKSPACE}))
            {
                if (view->is_mapped())
                {
                    tracked_views.add(view);
                }
            }

            dim = std::make_shared<depth_dim_node_t>(output);
            wf::scene::add_front(output->node_for_layer(wf::scene::layer::WORKSPACE), dim);
            output->render->add_effect(&on_frame, wf::OUTPUT_EFFECT_PRE);
        } else if (state != state_t::IN)
        {
            return false;
        }

        // From IN this reverses mid-flight; the hook is still installed.
        state = state_t::OUT;
        anim.animate((double) anim, 1.0);
        return true;
    }

    bool ipc_stop()
    {
        depth_log("stop on output=%p state=%d", (void*)output, (int)state);
        if ((state != state_t::PUSHED) && (state != state_t::OUT))
        {
            return false;
        }

        if (state == state_t::PUSHED)
        {
            output->render->add_effect(&on_frame, wf::OUTPUT_EFFECT_PRE);
            output->render->schedule_redraw();
        }

        state = state_t::IN;
        anim.animate((double) anim, 0.0);
        return true;
    }

  private:
    void apply_progress(double p)
    {
        const double s = 1.0 - (1.0 - (double) scale_opt) * p;
        const auto og  = output->get_relative_geometry();
        const double ocx = og.x + og.width / 2.0, ocy = og.y + og.height / 2.0;

        tracked_views.update_all([&] (auto& t)
        {
            // Same output-centred zoom as startup-zoom: the transformer scales about
            // the view centre, so translate toward the output centre by (1 - s).
            auto root = t.view->get_surface_root_node();
            auto b    = root ? root->get_bounding_box() : wf::geometry_t{};
            t.tr->scale_x = t.tr->scale_y = (float) s;
            t.tr->translation_x = (float) ((1.0 - s) * (ocx - (b.x + b.width / 2.0)));
            t.tr->translation_y = (float) ((1.0 - s) * (ocy - (b.y + b.height / 2.0)));
        });

        if (dim)
        {
            dim->alpha = (float) ((double) dim_opt * p);
            output->render->damage_whole();
        }
    }

    void hard_reset()
    {
        tracked_views.clear();
        if (dim)
        {
            wf::scene::remove_child(dim);
            dim.reset();
        }

        if (state != state_t::IDLE)
        {
            output->render->rem_effect(&on_frame);
            output->deactivate_plugin(&activation);
            output->render->damage_whole();
        }

        state = state_t::IDLE;
    }
};

struct wayfire_depth_push_plugin_t : lumen::ipc_plugin_t<wayfire_depth_push_t>
{
    wayfire_depth_push_plugin_t() : ipc_plugin_t("wayfire-depth-push")
    {}
};

DECLARE_WAYFIRE_PLUGIN(wayfire_depth_push_plugin_t)
