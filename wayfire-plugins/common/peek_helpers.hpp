#pragma once

// Helpers shared by the drawer-reveal plugins (curtain/slide/zoom-peek): find a
// BOTTOM-layer surface by app-id, hide/show it, focus it, and snapshot the output.

#include <wayfire/core.hpp>
#include <wayfire/output.hpp>
#include <wayfire/seat.hpp>
#include <wayfire/view.hpp>
#include <wayfire/view-helpers.hpp>
#include <wayfire/render.hpp>
#include <wayfire/scene.hpp>
#include <wayfire/scene-render.hpp>
#include <wayfire/region.hpp>

#include <initializer_list>
#include <string>
#include <vector>

namespace lumen
{
inline wayfire_view find_bottom_view(wf::output_t *output, const std::string& app_id)
{
    for (auto& view : wf::collect_views_from_output(output, {wf::scene::layer::BOTTOM}))
    {
        if (view && view->is_mapped() && (view->get_app_id() == app_id))
        {
            return view;
        }
    }

    return nullptr;
}

// Looks the view up into `cache` when it isn't known yet. Toggles the scene node
// only; the view stays mapped. set_node_enabled is a COUNTER, not a flag: every
// hide must be paired with exactly one show.
inline void set_view_visible(wayfire_view& cache, wf::output_t *output,
    const std::string& app_id, bool visible)
{
    if (!cache)
    {
        cache = find_bottom_view(output, app_id);
    }

    if (cache)
    {
        wf::scene::set_node_enabled(cache->get_root_node(), visible);
    }
}

// A BOTTOM-layer surface can't take focus client-side, so the compositor focuses
// it to make the drawer's search field typeable at once.
inline void focus_view(wayfire_view view)
{
    if (view)
    {
        wf::get_core().seat->set_active_node(view->get_surface_root_node(),
            wf::keyboard_focus_reason::REFOCUS);
    }
}

// Renders `node` into `buf`, sized to `geo` (in the node's parent coordinates)
// at the output scale, NORMAL transform. On failure `buf` is freed and false returned.
inline bool capture_node(wf::output_t *output, wf::scene::node_ptr node, wf::geometry_t geo,
    wf::auxilliary_buffer_t& buf, float clear_alpha)
{
    const float scale = output->handle->scale;
    if ((geo.width <= 0) || (geo.height <= 0) ||
        (buf.allocate({geo.width, geo.height}, scale) == wf::buffer_reallocation_result_t::FAILED))
    {
        buf.free();
        return false;
    }

    std::vector<wf::scene::render_instance_uptr> instances;
    node->gen_render_instances(instances, [] (const wf::region_t&) {}, output);

    wf::render_target_t target{buf};
    target.geometry     = geo;
    target.scale        = scale;
    target.wl_transform = WL_OUTPUT_TRANSFORM_NORMAL;

    wf::render_pass_params_t params;
    params.instances        = &instances;
    params.target           = target;
    params.damage           = wf::region_t{geo};
    params.background_color = {0.0, 0.0, 0.0, clear_alpha};
    params.reference_output = output;
    params.flags            = wf::RPASS_CLEAR_BACKGROUND;
    wf::render_pass_t::run(params);

    if (!buf.get_texture())
    {
        buf.free();
        return false;
    }

    return true;
}

// The global scene as seen on `output` (layout geometry). Disable layers around
// the call to leave them out.
inline bool capture_output(wf::output_t *output, wf::auxilliary_buffer_t& buf, float clear_alpha)
{
    return capture_node(output, wf::get_core().scene(), output->get_layout_geometry(), buf, clear_alpha);
}

// capture_output() with `layers` disabled around the call (one hide, one show each).
inline bool capture_output_without(wf::output_t *output, wf::auxilliary_buffer_t& buf,
    std::initializer_list<wf::scene::layer> layers, float clear_alpha)
{
    for (auto l : layers)
    {
        wf::scene::set_node_enabled(output->node_for_layer(l), false);
    }

    const bool ok = capture_output(output, buf, clear_alpha);
    for (auto l : layers)
    {
        wf::scene::set_node_enabled(output->node_for_layer(l), true);
    }

    return ok;
}

// Wallpaper + windows only, opaque: BOTTOM/TOP/OVERLAY (drawer, panel, OSD) are
// left out so the live panel isn't doubled by a frozen, blurred copy.
inline bool capture_below_bottom(wf::output_t *output, wf::auxilliary_buffer_t& buf)
{
    return capture_output_without(output, buf,
        {wf::scene::layer::BOTTOM, wf::scene::layer::TOP, wf::scene::layer::OVERLAY}, 1.0f);
}
}
