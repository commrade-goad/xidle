Inhibitor :: struct {
    cookie: u32;
    sender, app, reason: string;
}

inhibitors: [..] Inhibitor;
inhibit_cookies: u32 = 1000;
manual_inhibit: bool;    // SIGUSR2

SCREENSAVER_IFACE :: "org.freedesktop.ScreenSaver";
POWER_IFACE       :: "org.freedesktop.PowerManagement.Inhibit";

inhibited_now :: () -> bool { return manual_inhibit || inhibitors.count > 0; }

inhibit_add :: (sender: string, app: string, reason: string) -> u32 {
    inhibit_cookies += 1;
    array_add(*inhibitors, .{inhibit_cookies, copy_string(sender), copy_string(app), copy_string(reason)});
    xlog("inhibit % by % (%): %", inhibit_cookies, app, sender, reason);
    return inhibit_cookies;
}

inhibit_remove :: (cookie: u32, sender: string) -> bool {
    for inhibitors {
        if it.cookie != cookie continue;
        if sender.count && it.sender != sender continue; // only the one that took it may drop it
        xlog("uninhibit % (%)", cookie, it.app);
        remove it;
        return true;
    }
    return false;
}

inhibit_owner_changed :: (bus: *Dbus_Bus, name: string, owner: string) {
    if bus != *session_bus || owner.count return;
    for < inhibitors if it.sender == name {
        xlog("% left the bus: dropping its inhibit '%'", name, it.app);
        remove it;
    }
}

// Reads up to two strings (application, reason) from a call.
inhibit_strings :: (message: *DBusMessage) -> string, string {
    iter, ok := dbus_args_begin(message);
    first, second: string;
    if ok && dbus_message_iter_get_arg_type(*iter) == DBUS_TYPE_STRING {
        first = dbus_iter_text(*iter);
        dbus_message_iter_next(*iter);
        if dbus_message_iter_get_arg_type(*iter) == DBUS_TYPE_STRING second = dbus_iter_text(*iter);
    }
    return first, second;
}

inhibit_method :: (bus: *Dbus_Bus, message: *DBusMessage) -> bool {
    if bus != *session_bus return false;
    iface_c := dbus_message_get_interface(message);
    member_c := dbus_message_get_member(message);
    if !iface_c || !member_c return false;
    iface := to_string(iface_c);
    member := to_string(member_c);
    if iface != SCREENSAVER_IFACE && iface != POWER_IFACE return false;
    sender_c := dbus_message_get_sender(message);
    sender := ifx sender_c then to_string(sender_c) else "";

    if member == "Inhibit" {
        app, reason := inhibit_strings(message);
        dbus_reply_uint(bus, message, inhibit_add(sender, app, reason));
    } else if member == "UnInhibit" {
        iter, ok := dbus_args_begin(message);
        cookie: u32;
        if ok && dbus_message_iter_get_arg_type(*iter) == DBUS_TYPE_UINT32 dbus_message_iter_get_basic(*iter, *cookie);
        inhibit_remove(cookie, sender);
        dbus_reply_empty(bus, message);
    } else if member == "HasInhibit" || member == "GetActive" {
        dbus_reply_bool(bus, message, ifx member == "HasInhibit" then inhibited_now() else idle_fired());
    } else if member == "GetSessionIdleTime" || member == "GetActiveTime" {
        dbus_reply_uint(bus, message, ifx member == "GetSessionIdleTime" then cast(u32) idle_raw(seconds_since_init()) else 0);
    } else if member == "SimulateUserActivity" {
        idle_activity(seconds_since_init());
        dbus_reply_empty(bus, message);
    } else if member == "Lock" {
        run_commands(lock_commands);
        dbus_reply_empty(bus, message);
    } else if member == "SetActive" {
        dbus_reply_bool(bus, message, false);
    } else {
        return false;
    }
    return true;
}

inhibit_init :: () {
    if !bus_connect(*session_bus) {
        xwarn("no session bus: programs cannot ask to keep the screen on");
        return;
    }
    own_screensaver := dbus_own_name(*session_bus, "org.freedesktop.ScreenSaver");
    own_power := dbus_own_name(*session_bus, "org.freedesktop.PowerManagement");
    if !own_screensaver xwarn("org.freedesktop.ScreenSaver belongs to another program (a screen saver daemon?): what asks it to inhibit is not seen");
    if !own_power xwarn("org.freedesktop.PowerManagement belongs to another program: its inhibitors are not seen");
    if !own_screensaver && !own_power return;
    array_add(*dbus_method_handlers, inhibit_method);
    array_add(*dbus_owner_hooks, inhibit_owner_changed);
    dbus_add_rule_on(*session_bus, "type='signal',sender='org.freedesktop.DBus',interface='org.freedesktop.DBus',member='NameOwnerChanged'");
    xlog("offering % and %", SCREENSAVER_IFACE, POWER_IFACE);
}
