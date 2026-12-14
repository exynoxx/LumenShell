#include <wayfire/plugin.hpp>
#include <wayfire/core.hpp>
#include <wayfire/nonstd/wlroots-full.hpp>

extern "C" {
#include <wlr/types/wlr_cursor_shape_v1.h>
}

// Without wp-cursor-shape-v1, GTK >= 4.20 draws its own cursor and scales it
// inversely (32px image shown at ~42px for size 24). Answering shape requests
// makes Wayfire draw the cursor from its own theme at [input] cursor_size.
class cursor_shape_plugin : public wf::plugin_interface_t
{
    // Static: wlroots asserts these are detached when the display is destroyed,
    // which happens after Wayfire has already freed its plugins.
    static inline wl_listener on_set_shape;
    static inline wl_listener on_destroy;

    static void handle_set_shape(wl_listener*, void *data)
    {
        auto ev = (wlr_cursor_shape_manager_v1_request_set_shape_event*)data;
        auto seat = wf::get_core().get_current_seat();
        if ((ev->device_type != WLR_CURSOR_SHAPE_MANAGER_V1_DEVICE_TYPE_POINTER) ||
            (ev->seat_client != seat->pointer_state.focused_client))
        {
            return;
        }

        wf::get_core().set_cursor(wlr_cursor_shape_v1_name(ev->shape));
    }

    static void handle_destroy(wl_listener*, void*)
    {
        wl_list_remove(&on_set_shape.link);
        wl_list_remove(&on_destroy.link);
    }

  public:
    void init() override
    {
        auto manager = wlr_cursor_shape_manager_v1_create(wf::get_core().display, 1);
        on_set_shape.notify = handle_set_shape;
        wl_signal_add(&manager->events.request_set_shape, &on_set_shape);
        on_destroy.notify = handle_destroy;
        wl_signal_add(&manager->events.destroy, &on_destroy);
    }

    // The wl_global can't be destroyed, so the listener must outlive any reload.
    bool is_unloadable() override
    {
        return false;
    }
};

DECLARE_WAYFIRE_PLUGIN(cursor_shape_plugin);
