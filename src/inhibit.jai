Inhibitor :: struct {
    cookie: u32;
    sender, app, reason: string;
}

Mpris_Player :: struct {
    name, owner: string;
    playing: bool;
}

Mpris_Status_Update :: struct {
    found: bool;
    playing: bool;
}

inhibitors: [..] Inhibitor;
mpris_players: [..] Mpris_Player;
inhibit_cookies: u32 = 1000;
manual_inhibit: bool;    // SIGUSR2

SCREENSAVER_IFACE :: "org.freedesktop.ScreenSaver";
POWER_IFACE       :: "org.freedesktop.PowerManagement.Inhibit";

DBUS_SERVICE       :: "org.freedesktop.DBus";
DBUS_PATH          :: "/org/freedesktop/DBus";
PROPS_IFACE        :: "org.freedesktop.DBus.Properties";
MPRIS_NAMESPACE    :: "org.mpris.MediaPlayer2";
MPRIS_PREFIX       :: "org.mpris.MediaPlayer2.";
MPRIS_PATH         :: "/org/mpris/MediaPlayer2";
MPRIS_PLAYER_IFACE :: "org.mpris.MediaPlayer2.Player";

inhibited_now :: () -> bool {
    if manual_inhibit || inhibitors.count > 0 return true;
    for mpris_players if it.playing return true;
    return false;
}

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

mpris_find_by_name :: (name: string) -> int {
    for mpris_players if it.name == name return it_index;
    return -1;
}

mpris_free_player :: (player: *Mpris_Player) {
    free(player.name);
    free(player.owner);
}

mpris_copy_arg :: (name: string) -> *string {
    p := New(string);
    p.* = copy_string(name);
    return p;
}

mpris_free_arg :: (user: *void) {
    if !user return;
    p := cast(*string) user;
    free(p.*);
    free(p);
}

mpris_set_playing :: (player: *Mpris_Player, playing: bool) {
    if player.playing == playing return;
    player.playing = playing;
    xlog("mpris: % %", player.name, ifx playing then "playing" else "not playing");
}

mpris_status_reply :: (reply: *DBusMessage, user: *void) {
    defer mpris_free_arg(user);
    if !reply || dbus_message_get_type(reply) != DBUS_MESSAGE_TYPE_METHOD_RETURN return;
    name := (cast(*string) user).*;
    idx := mpris_find_by_name(name);
    if idx < 0 return;
    player := *mpris_players[idx];
    sender_c := dbus_message_get_sender(reply);
    if player.owner.count && sender_c && to_string(sender_c) != player.owner return;

    iter, ok := dbus_args_begin(reply);
    if !ok || dbus_message_iter_get_arg_type(*iter) != DBUS_TYPE_VARIANT return;
    value := dbus_iter_recurse(*iter);
    if dbus_message_iter_get_arg_type(*value) != DBUS_TYPE_STRING return;
    mpris_set_playing(player, dbus_iter_text(*value) == "Playing");
}

mpris_query_status :: (name: string, owner: string) {
    target := ifx owner.count then owner else name;
    tag := mpris_copy_arg(name);
    if !dbus_call_on(*session_bus, target, MPRIS_PATH, PROPS_IFACE, "Get",
                     .[dbus_string_arg(MPRIS_PLAYER_IFACE), dbus_string_arg("PlaybackStatus")],
                     mpris_status_reply, tag) {
        mpris_free_arg(tag);
    }
}

mpris_owner_reply :: (reply: *DBusMessage, user: *void) {
    defer mpris_free_arg(user);
    if !reply || dbus_message_get_type(reply) != DBUS_MESSAGE_TYPE_METHOD_RETURN return;
    name := (cast(*string) user).*;
    iter, ok := dbus_args_begin(reply);
    if !ok || dbus_message_iter_get_arg_type(*iter) != DBUS_TYPE_STRING return;
    owner := dbus_iter_text(*iter);
    if !owner.count return;

    idx := mpris_find_by_name(name);
    if idx < 0 return;
    player := *mpris_players[idx];
    if player.owner.count return; // NameOwnerChanged already updated it while in flight
    player.owner = copy_string(owner);
    mpris_query_status(name, owner);
}

mpris_query_owner :: (name: string) {
    tag := mpris_copy_arg(name);
    if !dbus_call_on(*session_bus, DBUS_SERVICE, DBUS_PATH, DBUS_SERVICE, "GetNameOwner",
                     .[dbus_string_arg(name)], mpris_owner_reply, tag) {
        mpris_free_arg(tag);
    }
}

mpris_list_reply :: (reply: *DBusMessage, user: *void) {
    if !reply || dbus_message_get_type(reply) != DBUS_MESSAGE_TYPE_METHOD_RETURN return;
    iter, ok := dbus_args_begin(reply);
    if !ok || dbus_message_iter_get_arg_type(*iter) != DBUS_TYPE_ARRAY return;
    names := dbus_iter_recurse(*iter);
    while dbus_message_iter_get_arg_type(*names) == DBUS_TYPE_STRING {
        name := dbus_iter_text(*names);
        if begins_with(name, MPRIS_PREFIX) && mpris_find_by_name(name) < 0 {
            array_add(*mpris_players, .{name = copy_string(name)});
            mpris_query_owner(name);
        }
        dbus_message_iter_next(*names);
    }
}

mpris_owner_changed :: (name: string, owner: string) {
    if !begins_with(name, MPRIS_PREFIX) return;
    if !owner.count {
        for < *mpris_players {
            if it.name != name continue;
            xlog("mpris: % left", it.name);
            mpris_free_player(it);
            remove it;
            break;
        }
        return;
    }

    idx := mpris_find_by_name(name);
    if idx < 0 {
        array_add(*mpris_players, .{name = copy_string(name), owner = copy_string(owner)});
    } else {
        player := *mpris_players[idx];
        if player.owner != owner {
            free(player.owner);
            player.owner = copy_string(owner);
            player.playing = false;
        }
    }
    mpris_query_status(name, owner);
}

mpris_status_entry :: (key: string, value: *DBusMessageIter, user: *void) {
    if key != "PlaybackStatus" return;
    if dbus_message_iter_get_arg_type(value) != DBUS_TYPE_STRING return;
    update := cast(*Mpris_Status_Update) user;
    update.found = true;
    update.playing = dbus_iter_text(value) == "Playing";
}

mpris_signal :: (bus: *Dbus_Bus, message: *DBusMessage) {
    if bus != *session_bus return;
    if dbus_message_is_signal(message, PROPS_IFACE.data, "PropertiesChanged".data) == 0 return;
    path_c := dbus_message_get_path(message);
    if !path_c || to_string(path_c) != MPRIS_PATH return;
    sender_c := dbus_message_get_sender(message);
    if !sender_c return;
    sender := to_string(sender_c);

    has_match := false;
    for mpris_players if it.owner == sender { has_match = true; break; }
    if !has_match return;

    iter, ok := dbus_args_begin(message);
    if !ok || dbus_message_iter_get_arg_type(*iter) != DBUS_TYPE_STRING return;
    if dbus_iter_text(*iter) != MPRIS_PLAYER_IFACE return;

    if dbus_message_iter_next(*iter) == 0 return;
    update: Mpris_Status_Update;
    dbus_each_entry(*iter, *update, mpris_status_entry);

    invalidated := false;
    if dbus_message_iter_next(*iter) != 0 && dbus_message_iter_get_arg_type(*iter) == DBUS_TYPE_ARRAY {
        inv := dbus_iter_recurse(*iter);
        while dbus_message_iter_get_arg_type(*inv) == DBUS_TYPE_STRING {
            if dbus_iter_text(*inv) == "PlaybackStatus" { invalidated = true; break; }
            dbus_message_iter_next(*inv);
        }
    }

    if update.found {
        for *mpris_players if it.owner == sender mpris_set_playing(it, update.playing);
    } else if invalidated {
        for *mpris_players if it.owner == sender mpris_query_status(it.name, it.owner);
    }
}

mpris_bus_lost :: (bus: *Dbus_Bus) {
    if bus != *session_bus return;
    for *mpris_players mpris_free_player(it);
    array_reset(*mpris_players);
}

mpris_init :: () {
    dbus_watch_namespace(MPRIS_NAMESPACE, mpris_owner_changed);
    array_add(*dbus_signal_handlers, mpris_signal);
    array_add(*dbus_lost_hooks, mpris_bus_lost);
    dbus_add_rule_on(*session_bus, tprint("type='signal',path='%',interface='%',member='PropertiesChanged'", MPRIS_PATH, PROPS_IFACE));
    dbus_call_on(*session_bus, DBUS_SERVICE, DBUS_PATH, DBUS_SERVICE, "ListNames", .[], mpris_list_reply);
    xlog("mpris: watching %*", MPRIS_PREFIX);
}

inhibit_init :: () {
    if !bus_connect(*session_bus) {
        xwarn("no session bus: programs cannot ask to keep the screen on");
        return;
    }
    mpris_init();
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
