// Wayland idle backend using ext-idle-notify-v1 (generated via wayland-scanner + Bindings_Generator).
// Unlike XScreenSaverQueryInfo, ext-idle-notify-v1 only emits `idled` and `resumed` events per
// configured timeout and does not return an elapsed idle counter, so this backend tracks activity
// and idle timestamps locally.

#load "wayland_bindings.jai";

Idle_Timer :: struct {
    notif: *ext_idle_notification_v1;
    seconds: float64;
    timeout_ms: u32;
    wl_idled: bool;
    idled_at: float64;
    is_hint: bool;
    rule_index: int = -1;
    is_activity_watch: bool;
}

wl_display_handle: *wl_display;
wl_registry_handle: *wl_registry;
wl_seat_handle: *wl_seat;
wl_idle_notifier: *ext_idle_notifier_v1;
wl_seat_name: u32;
wl_notifier_name: u32;

wl_timers: [..] *Idle_Timer;
wl_hint_timer: *Idle_Timer;
wl_force_watch: *Idle_Timer;

last_activity_at: float64; // local estimate of last observed user activity
activity_at: float64;      // synthetic activity override (SimulateUserActivity, inhibit end, resume from sleep)
fired_order: [..] int;     // the timeouts that fired, in order
forced: bool;              // SIGUSR1: idle until the next input
hint_set: bool;

WL_REGISTRY_LISTENER := wl_registry_listener.{
    global = wl_registry_global,
    global_remove = wl_registry_global_remove,
};

WL_IDLE_LISTENER := ext_idle_notification_v1_listener.{
    idled = wl_on_idle_idled,
    resumed = wl_on_idle_resumed,
};

wl_seconds_to_ms :: (seconds: float64) -> u32 {
    ms := cast(u64) (seconds * 1000.0 + 0.5);
    if ms < 1 ms = 1;
    if ms > 0xFFFF_FFFF ms = 0xFFFF_FFFF;
    return cast(u32) ms;
}

wl_registry_global :: (data: *void, registry: *wl_registry, name: u32, iface: *u8, version: u32) #c_call {
    push_context host_context {
        iface_name := to_string(iface);
        if iface_name == "wl_seat" && !wl_seat_handle {
            bind_ver := ifx version < 1 then version else cast(u32) 1;
            wl_seat_handle = cast(*wl_seat) wl_registry_bind(registry, name, *wl_seat_interface, bind_ver);
            wl_seat_name = name;
            xlog("wl_seat bound (global %, version %)", name, bind_ver);
        } else if iface_name == "ext_idle_notifier_v1" && !wl_idle_notifier {
            bind_ver := ifx version < 1 then version else cast(u32) 1;
            wl_idle_notifier = cast(*ext_idle_notifier_v1) wl_registry_bind(registry, name, *ext_idle_notifier_v1_interface, bind_ver);
            wl_notifier_name = name;
            xlog("ext_idle_notifier_v1 bound (global %, version %)", name, bind_ver);
        }
    }
}

wl_registry_global_remove :: (data: *void, registry: *wl_registry, name: u32) #c_call {
    push_context host_context {
        if wl_seat_handle && name == wl_seat_name {
            xwarn("Wayland seat disappeared");
            wl_seat_destroy(wl_seat_handle);
            wl_seat_handle = null;
            wl_seat_name = 0;
        } else if wl_idle_notifier && name == wl_notifier_name {
            xwarn("ext_idle_notifier_v1 disappeared");
            ext_idle_notifier_v1_destroy(wl_idle_notifier);
            wl_idle_notifier = null;
            wl_notifier_name = 0;
        }
    }
}

wl_on_idle_idled :: (data: *void, notif: *ext_idle_notification_v1) #c_call {
    push_context host_context {
        timer := cast(*Idle_Timer) data;
        now := seconds_since_init();
        timer.wl_idled = true;
        timer.idled_at = now;
        if timer.is_activity_watch {
            xlog("wl forced-idle watcher armed");
        } else if timer.is_hint {
            xlog("wl idlehint % reached", timer.seconds);
        } else {
            xlog("wl timeout % reached", timer.seconds);
        }
    }
}

wl_on_idle_resumed :: (data: *void, notif: *ext_idle_notification_v1) #c_call {
    push_context host_context {
        timer := cast(*Idle_Timer) data;
        now := seconds_since_init();
        timer.wl_idled = false;
        timer.idled_at = 0;
        // Real user activity resets local tracking and cancels any synthetic cooldown or SIGUSR1 force.
        last_activity_at = now;
        activity_at = 0;
        if forced {
            xlog("input: leaving the forced idle state");
            forced = false;
        }
        if timer.is_activity_watch {
            xlog("wl forced-idle watcher resumed");
        } else if timer.is_hint {
            xlog("wl idlehint % resumed", timer.seconds);
        } else {
            xlog("wl timeout % resumed", timer.seconds);
        }
    }
}

wl_destroy_timer :: (timer: *Idle_Timer) {
    if !timer return;
    if timer.notif {
        ext_idle_notification_v1_destroy(timer.notif);
        timer.notif = null;
    }
    free(timer);
}

wl_create_timer :: (seconds: float64, timeout_ms: u32, rule_index: int, is_hint: bool, is_activity_watch: bool) -> *Idle_Timer {
    if !wl_idle_notifier || !wl_seat_handle return null;
    timer := New(Idle_Timer);
    timer.seconds = seconds;
    timer.timeout_ms = timeout_ms;
    timer.rule_index = rule_index;
    timer.is_hint = is_hint;
    timer.is_activity_watch = is_activity_watch;
    timer.notif = ext_idle_notifier_v1_get_idle_notification(wl_idle_notifier, timeout_ms, wl_seat_handle);
    if !timer.notif {
        free(timer);
        return null;
    }
    ext_idle_notification_v1_add_listener(timer.notif, *WL_IDLE_LISTENER, timer);
    return timer;
}

wl_ensure_force_watch :: () {
    if wl_force_watch || !wl_idle_notifier || !wl_seat_handle return;
    // A 0ms notification detects the next input even when no configured timeout has idled yet.
    wl_force_watch = wl_create_timer(0.0, 0, -1, false, true);
    if wl_force_watch && wl_display_handle wl_display_flush(wl_display_handle);
}

wl_clear_force_watch :: () {
    if !wl_force_watch return;
    wl_destroy_timer(wl_force_watch);
    wl_force_watch = null;
    if wl_display_handle wl_display_flush(wl_display_handle);
}

wl_timer_due :: (timer: *Idle_Timer, now: float64) -> bool {
    if !timer || !timer.wl_idled return false;
    if activity_at > 0 return (now - activity_at) >= timer.seconds;
    return true;
}

wl_timer_remaining :: (timer: *Idle_Timer, now: float64) -> float64, bool {
    if !timer || !timer.wl_idled || activity_at <= 0 return 0.0, false;
    rem := timer.seconds - (now - activity_at);
    if rem <= 0.0 return 0.0, false;
    return rem, true;
}

idle_open :: () -> bool {
    wayland_interfaces_init();
    wl_display_handle = wl_display_connect(null);
    if !wl_display_handle {
        xwarn("cannot open the Wayland display (is WAYLAND_DISPLAY set?)");
        return false;
    }
    wl_registry_handle = wl_display_get_registry(wl_display_handle);
    if !wl_registry_handle {
        xwarn("cannot get the Wayland registry");
        wl_display_disconnect(wl_display_handle);
        wl_display_handle = null;
        return false;
    }
    wl_registry_add_listener(wl_registry_handle, *WL_REGISTRY_LISTENER, null);
    if wl_display_roundtrip(wl_display_handle) < 0 {
        xwarn("failed initial Wayland roundtrip");
        idle_shutdown();
        return false;
    }
    if !wl_seat_handle {
        xwarn("the Wayland compositor advertised no wl_seat");
        idle_shutdown();
        return false;
    }
    if !wl_idle_notifier {
        xwarn("the Wayland compositor has no ext_idle_notifier_v1 global, so idle notifications are unavailable");
        idle_shutdown();
        return false;
    }

    last_activity_at = seconds_since_init();

    for rule, index: timeouts {
        timer := wl_create_timer(rule.seconds, wl_seconds_to_ms(rule.seconds), index, false, false);
        if !timer {
            xwarn("failed to register Wayland idle notification for timeout %", rule.seconds);
            idle_shutdown();
            return false;
        }
        array_add(*wl_timers, timer);
    }

    if idlehint_seconds > 0 {
        wl_hint_timer = wl_create_timer(idlehint_seconds, wl_seconds_to_ms(idlehint_seconds), -1, true, false);
        if !wl_hint_timer {
            xwarn("failed to register Wayland idle notification for idlehint %", idlehint_seconds);
            idle_shutdown();
            return false;
        }
    }

    wl_display_flush(wl_display_handle);
    return true;
}

// Best-effort seconds since the last input: ext-idle-notify-v1 does not expose an idle clock,
// so we track elapsed time locally from startup / last resumed / synthetic activity, and raise
// it to at least the highest currently-idled notification timeout plus elapsed time since idled.
idle_raw :: (now: float64) -> float64 {
    seconds := fmax(0.0, now - last_activity_at);
    for wl_timers {
        if !it.wl_idled continue;
        seconds = fmax(seconds, it.seconds + fmax(0.0, now - it.idled_at));
    }
    if wl_hint_timer && wl_hint_timer.wl_idled {
        seconds = fmax(seconds, wl_hint_timer.seconds + fmax(0.0, now - wl_hint_timer.idled_at));
    }
    if activity_at > 0 seconds = fmin(seconds, fmax(0.0, now - activity_at));
    return seconds;
}

// Counts as input: SimulateUserActivity, an inhibit ending, the machine waking up. Whatever is
// idle starts over, and what had fired is resumed.
idle_activity :: (now: float64) {
    activity_at = now;
    last_activity_at = now;
    forced = false;
    wl_clear_force_watch();
}

idle_force :: (now: float64) {
    xlog("SIGUSR1: idle now");
    forced = true;
    wl_ensure_force_watch();
}

idle_fired :: () -> bool { return fired_order.count > 0; }

// Applies current Wayland idle notification state and returns when to wake next.
idle_tick :: (now: float64) -> float64 {
    if !forced && wl_force_watch wl_clear_force_watch();

    inhibited := inhibited_now();

    for *rule, index: timeouts {
        if rule.fired continue;
        should_fire := false;
        if !inhibited {
            if forced should_fire = true;
            else should_fire = wl_timer_due(wl_timers[index], now);
        }
        if !should_fire continue;
        rule.fired = true;
        array_add(*fired_order, index);
        xlog("timeout % reached: %", rule.seconds, rule.command);
        run_commands(.[rule.command]);
    }

    // Back from idle: the most recently fired resumes first.
    for < position: 0..fired_order.count - 1 {
        index := fired_order[position];
        rule := *timeouts[index];
        still_idle := false;
        if !inhibited {
            if forced still_idle = true;
            else still_idle = wl_timer_due(wl_timers[index], now);
        }
        if still_idle continue;
        rule.fired = false;
        xlog("resume after %: %", rule.seconds, rule.resume);
        if rule.resume.count run_commands(.[rule.resume]);
        array_ordered_remove_by_index(*fired_order, position);
    }

    if idlehint_seconds > 0 && wl_hint_timer {
        hint_due := false;
        if !inhibited {
            if forced hint_due = true;
            else hint_due = wl_timer_due(wl_hint_timer, now);
        }
        if !hint_set && hint_due {
            hint_set = true;
            xlog("idle hint on");
            logind_set_idle_hint(true);
        } else if hint_set && !hint_due {
            hint_set = false;
            xlog("idle hint off");
            logind_set_idle_hint(false);
        }
    }

    // No polling needed on Wayland: sleep until a compositor event, D-Bus message, signal,
    // or the remaining local cooldown after `idle_activity` expires.
    wake: float64 = now + 3600.0;
    if inhibited || forced return wake;

    for wl_timers {
        if timeouts[it.rule_index].fired continue;
        rem, waiting := wl_timer_remaining(it, now);
        if waiting wake = fmin(wake, now + rem + 0.002);
    }
    if wl_hint_timer && !hint_set {
        rem, waiting := wl_timer_remaining(wl_hint_timer, now);
        if waiting wake = fmin(wake, now + rem + 0.002);
    }
    return wake;
}

idle_prepare_poll :: (fds: *[..] pollfd) -> int, bool {
    need_immediate_tick := false;
    while wl_display_prepare_read(wl_display_handle) != 0 {
        wl_display_dispatch_pending(wl_display_handle);
        need_immediate_tick = true;
    }
    events: s16 = POLLIN;
    if wl_display_flush(wl_display_handle) < 0 {
        if errno() == EAGAIN {
            events |= POLLOUT;
        } else {
            xwarn("lost the connection to the Wayland compositor");
            exit(1);
        }
    }
    index := fds.count;
    array_add(fds, .{fd = wl_display_get_fd(wl_display_handle), events = events});
    return index, need_immediate_tick;
}

idle_finish_poll :: (fds: [] pollfd, fd_index: int) {
    revents := fds[fd_index].revents;
    if revents & (POLLIN | POLLERR | POLLHUP) {
        if wl_display_read_events(wl_display_handle) < 0 {
            xwarn("lost the connection to the Wayland compositor");
            exit(1);
        }
    } else {
        wl_display_cancel_read(wl_display_handle);
    }
    wl_display_dispatch_pending(wl_display_handle);
    if wl_display_get_error(wl_display_handle) != 0 {
        xwarn("lost the connection to the Wayland compositor");
        exit(1);
    }
}

idle_shutdown :: () {
    if hint_set {
        hint_set = false;
        logind_set_idle_hint(false);
    }
    logind_release_sleep_lock();
    wl_clear_force_watch();
    for wl_timers wl_destroy_timer(it);
    array_reset(*wl_timers);
    if wl_hint_timer {
        wl_destroy_timer(wl_hint_timer);
        wl_hint_timer = null;
    }
    if wl_idle_notifier {
        ext_idle_notifier_v1_destroy(wl_idle_notifier);
        wl_idle_notifier = null;
    }
    if wl_seat_handle {
        wl_seat_destroy(wl_seat_handle);
        wl_seat_handle = null;
    }
    if wl_registry_handle {
        wl_registry_destroy(wl_registry_handle);
        wl_registry_handle = null;
    }
    if wl_display_handle {
        wl_display_disconnect(wl_display_handle);
        wl_display_handle = null;
    }
}
