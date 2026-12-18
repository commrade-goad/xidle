LOGIND          :: "org.freedesktop.login1";
MANAGER_PATH    :: "/org/freedesktop/login1";
MANAGER_IFACE   :: "org.freedesktop.login1.Manager";
SESSION_IFACE   :: "org.freedesktop.login1.Session";

logind_session: string;     // object path of our session, once known
sleep_lock_fd: s32 = -1;
sleep_lock_pending: bool;
hint_waiting: bool;         // a SetIdleHint is waiting for the session path
hint_wanted: bool;

logind_wanted :: () -> bool {
    return before_sleep_commands.count > 0 || after_resume_commands.count > 0 || lock_commands.count > 0
        || unlock_commands.count > 0 || idlehint_seconds > 0;
}

logind_release_sleep_lock :: () {
    if sleep_lock_fd < 0 return;
    close(sleep_lock_fd);
    sleep_lock_fd = -1;
    xlog("sleep lock released");
}

sleep_lock_reply :: (reply: *DBusMessage, user: *void) {
    sleep_lock_pending = false;
    if reply && dbus_message_get_type(reply) == DBUS_MESSAGE_TYPE_METHOD_RETURN {
        iter, ok := dbus_args_begin(reply);
        if ok && dbus_message_iter_get_arg_type(*iter) == DBUS_TYPE_UNIX_FD {
            fd: s32 = -1;
            dbus_message_iter_get_basic(*iter, *fd);
            sleep_lock_fd = fd;
            xlog("holding the sleep lock");
            return;
        }
    }
    xwarn("logind refused the sleep lock: before-sleep commands may not finish before sleeping");
}

logind_take_sleep_lock :: () {
    if before_sleep_commands.count == 0 || sleep_lock_fd >= 0 || sleep_lock_pending return;
    sleep_lock_pending = dbus_call_on(*system_bus, LOGIND, MANAGER_PATH, MANAGER_IFACE, "Inhibit",
        .[dbus_string_arg("sleep"), dbus_string_arg("xidle"), dbus_string_arg("Run the before-sleep commands"), dbus_string_arg("delay")],
        sleep_lock_reply);
}

logind_set_idle_hint :: (on: bool) {
    hint_wanted = on;
    if !logind_session.count { hint_waiting = true; return; }
    dbus_call_on(*system_bus, LOGIND, logind_session, SESSION_IFACE, "SetIdleHint", .[dbus_bool_arg(on)]);
}

session_reply :: (reply: *DBusMessage, user: *void) {
    if reply && dbus_message_get_type(reply) == DBUS_MESSAGE_TYPE_METHOD_RETURN {
        iter, ok := dbus_args_begin(reply);
        if ok && dbus_message_iter_get_arg_type(*iter) == DBUS_TYPE_OBJECT_PATH {
            logind_session = copy_string(dbus_iter_text(*iter));
            xlog("session %", logind_session);
            if lock_commands.count || unlock_commands.count {
                for member: string.["Lock", "Unlock"] {
                    dbus_add_rule_on(*system_bus, tprint("type='signal',sender='%',path='%',interface='%',member='%'", LOGIND, logind_session, SESSION_IFACE, member));
                }
            }
            if hint_waiting { hint_waiting = false; logind_set_idle_hint(hint_wanted); }
            return;
        }
    }
    xwarn("cannot find this session in logind: lock, unlock and idlehint will not work");
}

logind_find_session :: () {
    if !(lock_commands.count || unlock_commands.count || idlehint_seconds > 0) return;
    id := getenv("XDG_SESSION_ID");
    if id && id.* {
        dbus_call_on(*system_bus, LOGIND, MANAGER_PATH, MANAGER_IFACE, "GetSession", .[dbus_string_arg(to_string(id))], session_reply);
    } else {
        dbus_call_on(*system_bus, LOGIND, MANAGER_PATH, MANAGER_IFACE, "GetSessionByPID", .[dbus_uint_arg(cast(u32) getpid())], session_reply);
    }
}

logind_signal :: (bus: *Dbus_Bus, message: *DBusMessage) {
    if bus != *system_bus return;
    if dbus_message_is_signal(message, MANAGER_IFACE.data, "PrepareForSleep".data) != 0 {
        iter, ok := dbus_args_begin(message);
        if !ok return;
        going := dbus_iter_bool(*iter);
        if going {
            xlog("going to sleep");
            run_commands(before_sleep_commands, logind_release_sleep_lock, true);
            if !before_sleep_commands.count logind_release_sleep_lock();
        } else {
            xlog("woke up");
            logind_take_sleep_lock();
            idle_activity(seconds_since_init()); // the idle time of before the sleep means nothing now
            run_commands(after_resume_commands);
        }
    } else if dbus_message_is_signal(message, SESSION_IFACE.data, "Lock".data) != 0 || dbus_message_is_signal(message, SESSION_IFACE.data, "Unlock".data) != 0 {
        path := dbus_message_get_path(message);
        if !path || to_string(path) != logind_session return; // another session's
        lock := dbus_message_is_signal(message, SESSION_IFACE.data, "Lock".data) != 0;
        xlog("logind asks to %", ifx lock then "lock" else "unlock");
        run_commands(ifx lock then lock_commands else unlock_commands);
    }
}

logind_name_changed :: (name: string, present: bool) {
    if !present return;
    sleep_lock_fd = -1;
    logind_take_sleep_lock();
    logind_session = "";
    logind_find_session();
}

logind_init :: () {
    if !logind_wanted() return;
    if !bus_connect(*system_bus) {
        xwarn("no system bus: before-sleep, after-resume, lock, unlock and idlehint will not work");
        return;
    }
    array_add(*dbus_signal_handlers, logind_signal);
    dbus_watch_name_on(*system_bus, LOGIND, logind_name_changed);
    if before_sleep_commands.count || after_resume_commands.count {
        dbus_add_rule_on(*system_bus, tprint("type='signal',sender='%',interface='%',member='PrepareForSleep'", LOGIND, MANAGER_IFACE));
    }
    logind_find_session();
    logind_take_sleep_lock();
}
