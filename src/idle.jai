libxss :: #library,system "libXss";

XScreenSaverInfo :: struct {
    window: Window;
    state: s32;
    kind: s32;
    til_or_since: u64;
    idle: u64;           // milliseconds
    event_mask: u64;
}

XScreenSaverQueryExtension :: (display: *Display, event_base: *s32, error_base: *s32) -> s32 #foreign libxss;
XScreenSaverQueryInfo      :: (display: *Display, drawable: Drawable, info: *XScreenSaverInfo) -> s32 #foreign libxss;

POLL :: 0.1;

display: *Display;
root: Window;

activity_at: float64;    // the last input that did not come through the X server (see idle_activity)
fired_order: [..] int;   // the timeouts that fired, in order
forced: bool;            // SIGUSR1: idle until the next input
last_raw: float64;
hint_set: bool;

io_error :: (d: *Display) -> s32 #c_call {
    push_context host_context { xwarn("lost the connection to the X server"); exit(1); }
    return 0;
}

idle_open :: () -> bool {
    display = XOpenDisplay(null);
    if !display { xwarn("cannot open the display (is DISPLAY set?)"); return false; }
    XSetIOErrorHandler(io_error);
    root = XDefaultRootWindow(display);
    a, b: s32;
    if XScreenSaverQueryExtension(display, *a, *b) == 0 {
        xwarn("the X server has no MIT-SCREEN-SAVER extension, so the idle time cannot be read");
        return false;
    }
    return true;
}

// Seconds since the last input.
idle_raw :: (now: float64) -> float64 {
    info: XScreenSaverInfo;
    seconds := last_raw;
    if XScreenSaverQueryInfo(display, root, *info) != 0 seconds = cast(float64) info.idle / 1000.0;
    if activity_at > 0 seconds = fmin(seconds, now - activity_at);
    return seconds;
}

// Counts as input: SimulateUserActivity, an inhibit ending, the machine waking up. Whatever is
// idle starts over, and what had fired is resumed.
idle_activity :: (now: float64) {
    activity_at = now;
    forced = false;
}

idle_force :: (now: float64) {
    xlog("SIGUSR1: idle now");
    forced = true;
    last_raw = idle_raw(now);
}

idle_fired :: () -> bool { return fired_order.count > 0; }

// Looks at the idle time and fires or resumes what is due. Returns when to look again.
idle_tick :: (now: float64) -> float64 {
    raw := idle_raw(now);
    inhibited := inhibited_now();

    if forced && raw + 0.05 < last_raw {
        xlog("input: leaving the forced idle state");
        forced = false;
    }
    last_raw = raw;

    idle: float64 = ifx inhibited then 0 else raw;
    if forced {
        longest: float64 = 0;
        for timeouts longest = fmax(longest, it.seconds);
        longest = fmax(longest, idlehint_seconds);
        idle = fmax(idle, longest);
    }

    for *rule, index: timeouts {
        if rule.fired || idle < rule.seconds continue;
        rule.fired = true;
        array_add(*fired_order, index);
        xlog("timeout % reached: %", rule.seconds, rule.command);
        run_commands(.[rule.command]);
    }

    // Back from idle: the most recently fired resumes first.
    for < position: 0..fired_order.count - 1 {
        rule := *timeouts[fired_order[position]];
        if idle >= rule.seconds continue;
        rule.fired = false;
        xlog("resume after %: %", rule.seconds, rule.resume);
        if rule.resume.count run_commands(.[rule.resume]);
        array_ordered_remove_by_index(*fired_order, position);
    }

    if idlehint_seconds > 0 {
        if !hint_set && idle >= idlehint_seconds {
            hint_set = true;
            xlog("idle hint on");
            logind_set_idle_hint(true);
        } else if hint_set && idle < idlehint_seconds {
            hint_set = false;
            xlog("idle hint off");
            logind_set_idle_hint(false);
        }
    }

    // Watching for the first input, or sleeping until the next timeout would be reached.
    if fired_order.count > 0 || hint_set || forced return now + POLL;
    wake: float64 = now + 3600.0;
    if inhibited return wake; // woken by the D-Bus socket when that ends
    for timeouts if !it.fired wake = fmin(wake, now + fmax(it.seconds - idle, 0.0) + 0.002);
    if idlehint_seconds > 0 wake = fmin(wake, now + fmax(idlehint_seconds - idle, 0.0) + 0.002);
    return wake;
}

idle_prepare_poll :: (fds: *[..] pollfd) -> int, bool {
    index := fds.count;
    array_add(fds, .{fd = XConnectionNumber(display), events = POLLIN});
    return index, false;
}

idle_finish_poll :: (fds: [] pollfd, fd_index: int) {
    while XPending(display) { // nothing is selected; this is how a lost connection shows up
        event: XEvent;
        XNextEvent(display, *event);
    }
}

idle_shutdown :: () {
    if hint_set logind_set_idle_hint(false);
    logind_release_sleep_lock();
}
