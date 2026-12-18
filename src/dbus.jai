// A small D-Bus layer on libdbus-1: private connections to the session and system buses,
// made on first use, with asynchronous method calls, name-owner watching, and (for xidle)
// answering method calls and sending signals. The sockets are polled by the main loop
// and served from `dbus_pump`; callbacks run from there.

libdbus :: #library,system "libdbus-1";

DBusConnection  :: struct {}
DBusMessage     :: struct {}
DBusPendingCall :: struct {}

DBusError :: struct {
    name, message: *u8;
    flags: u32;
    padding: *void;
}

DBusMessageIter :: struct { pad: [16] u64; } // opaque, and bigger than libdbus' own

DBUS_BUS_SESSION :: 0;

DBUS_MESSAGE_TYPE_METHOD_CALL   :: 1;
DBUS_MESSAGE_TYPE_METHOD_RETURN :: 2;
DBUS_MESSAGE_TYPE_ERROR         :: 3;
DBUS_MESSAGE_TYPE_SIGNAL        :: 4;

DBUS_TYPE_STRING      :: 115; // 's'
DBUS_TYPE_UINT32      :: 117; // 'u'
DBUS_TYPE_INT64       :: 120; // 'x'
DBUS_TYPE_OBJECT_PATH :: 111; // 'o'
DBUS_TYPE_ARRAY       :: 97;  // 'a'
DBUS_TYPE_VARIANT     :: 118; // 'v'
DBUS_TYPE_DICT_ENTRY  :: 101; // 'e'
DBUS_TYPE_BOOLEAN     :: 98;  // 'b'
DBUS_TYPE_INT32       :: 105; // 'i'
DBUS_TYPE_UINT64      :: 116; // 't'
DBUS_TYPE_DOUBLE      :: 100; // 'd'
DBUS_TYPE_UNIX_FD     :: 104; // 'h'

DBUS_DISPATCH_DATA_REMAINS            :: 0;
DBUS_HANDLER_HANDLED                  :: 0;
DBUS_HANDLER_NOT_YET_HANDLED          :: 1;
DBUS_NAME_FLAG_DO_NOT_QUEUE           :: 4;
DBUS_REQUEST_NAME_REPLY_PRIMARY_OWNER :: 1;

DBusHandler :: #type (connection: *DBusConnection, message: *DBusMessage, data: *void) -> s32 #c_call;
DBusNotify  :: #type (pending: *DBusPendingCall, data: *void) #c_call;

dbus_error_init                        :: (error: *DBusError) #foreign libdbus;
dbus_error_free                        :: (error: *DBusError) #foreign libdbus;
dbus_bus_get_private                   :: (kind: s32, error: *DBusError) -> *DBusConnection #foreign libdbus;
dbus_bus_add_match                     :: (connection: *DBusConnection, rule: *u8, error: *DBusError) #foreign libdbus;
dbus_connection_set_exit_on_disconnect :: (connection: *DBusConnection, exit: u32) #foreign libdbus;
dbus_connection_get_unix_fd            :: (connection: *DBusConnection, fd: *s32) -> u32 #foreign libdbus;
dbus_connection_read_write             :: (connection: *DBusConnection, timeout_ms: s32) -> u32 #foreign libdbus;
dbus_connection_get_dispatch_status    :: (connection: *DBusConnection) -> s32 #foreign libdbus;
dbus_connection_dispatch               :: (connection: *DBusConnection) -> s32 #foreign libdbus;
dbus_connection_get_is_connected       :: (connection: *DBusConnection) -> u32 #foreign libdbus;
dbus_connection_close                  :: (connection: *DBusConnection) #foreign libdbus;
dbus_connection_unref                  :: (connection: *DBusConnection) #foreign libdbus;
dbus_connection_flush                  :: (connection: *DBusConnection) #foreign libdbus;
dbus_connection_send                   :: (connection: *DBusConnection, message: *DBusMessage, serial: *u32) -> u32 #foreign libdbus;
dbus_connection_send_with_reply        :: (connection: *DBusConnection, message: *DBusMessage, pending: **DBusPendingCall, timeout_ms: s32) -> u32 #foreign libdbus;
dbus_connection_add_filter             :: (connection: *DBusConnection, handler: DBusHandler, data: *void, free: *void) -> u32 #foreign libdbus;
dbus_message_new_method_return         :: (message: *DBusMessage) -> *DBusMessage #foreign libdbus;
dbus_message_new_error                 :: (reply_to: *DBusMessage, name: *u8, text: *u8) -> *DBusMessage #foreign libdbus;
dbus_message_new_signal                :: (path: *u8, iface: *u8, name: *u8) -> *DBusMessage #foreign libdbus;
dbus_message_is_method_call            :: (message: *DBusMessage, iface: *u8, method: *u8) -> u32 #foreign libdbus;
dbus_bus_request_name                  :: (connection: *DBusConnection, name: *u8, flags: u32, error: *DBusError) -> s32 #foreign libdbus;
dbus_bus_name_has_owner                :: (connection: *DBusConnection, name: *u8, error: *DBusError) -> u32 #foreign libdbus;
dbus_message_new_method_call           :: (destination: *u8, path: *u8, iface: *u8, method: *u8) -> *DBusMessage #foreign libdbus;
dbus_message_set_auto_start            :: (message: *DBusMessage, auto_start: u32) #foreign libdbus;
dbus_message_unref                     :: (message: *DBusMessage) #foreign libdbus;
dbus_message_get_type                  :: (message: *DBusMessage) -> s32 #foreign libdbus;
dbus_message_is_signal                 :: (message: *DBusMessage, iface: *u8, name: *u8) -> u32 #foreign libdbus;
dbus_message_iter_init_append          :: (message: *DBusMessage, iter: *DBusMessageIter) #foreign libdbus;
dbus_message_iter_append_basic         :: (iter: *DBusMessageIter, kind: s32, value: *void) -> u32 #foreign libdbus;
dbus_message_iter_init                 :: (message: *DBusMessage, iter: *DBusMessageIter) -> u32 #foreign libdbus;
dbus_message_iter_get_arg_type         :: (iter: *DBusMessageIter) -> s32 #foreign libdbus;
dbus_message_iter_get_basic            :: (iter: *DBusMessageIter, value: *void) #foreign libdbus;
dbus_message_iter_recurse              :: (iter: *DBusMessageIter, sub: *DBusMessageIter) #foreign libdbus;
dbus_message_get_sender                :: (message: *DBusMessage) -> *u8 #foreign libdbus;
dbus_message_get_member                :: (message: *DBusMessage) -> *u8 #foreign libdbus;
dbus_message_get_interface             :: (message: *DBusMessage) -> *u8 #foreign libdbus;
dbus_message_get_path                  :: (message: *DBusMessage) -> *u8 #foreign libdbus;
dbus_message_iter_next                 :: (iter: *DBusMessageIter) -> u32 #foreign libdbus;
dbus_pending_call_set_notify           :: (pending: *DBusPendingCall, notify: DBusNotify, data: *void, free: *void) -> u32 #foreign libdbus;
dbus_pending_call_steal_reply          :: (pending: *DBusPendingCall) -> *DBusMessage #foreign libdbus;
dbus_pending_call_unref                :: (pending: *DBusPendingCall) #foreign libdbus;

DBUS_BUS_SYSTEM :: 1;

// One connection, made on first use. The session bus carries the desktop's services (idle
// inhibit, later media players and the tray); the system bus carries logind (brightness).
Dbus_Bus :: struct {
    kind: s32;
    name: string;
    conn: *DBusConnection;
    fd: s32 = -1;
    retry_at: float64;   // a failed connect is not retried before this
    rules: [..] string;  // match rules, sent again when the connection is remade
}
session_bus := Dbus_Bus.{kind = DBUS_BUS_SESSION, name = "session"};
system_bus  := Dbus_Bus.{kind = DBUS_BUS_SYSTEM, name = "system"};
DBUS_RETRY :: 30.0;

// A method argument; only what the callers need so far.
Dbus_Arg :: struct {
    kind: s32;       // DBUS_TYPE_STRING, _OBJECT_PATH, _UINT32 or _INT64
    text: string;
    number: u32;
    big: s64;
}

DBUS_ARG_BOOL :: -1; // `kind` of a boolean argument (its value is in `number`)

dbus_string_arg :: (text: string) -> Dbus_Arg { return .{kind = DBUS_TYPE_STRING, text = text}; }
dbus_uint_arg   :: (number: u32) -> Dbus_Arg { return .{kind = DBUS_TYPE_UINT32, number = number}; }
dbus_int64_arg  :: (big: s64) -> Dbus_Arg { return .{kind = DBUS_TYPE_INT64, big = big}; }
dbus_bool_arg   :: (value: bool) -> Dbus_Arg { return .{kind = DBUS_ARG_BOOL, number = cast(u32) value}; }
dbus_path_arg   :: (text: string) -> Dbus_Arg { return .{kind = DBUS_TYPE_OBJECT_PATH, text = text}; }

// Called with the reply, or null when the call failed to go out or the connection dropped.
Dbus_Reply :: #type (reply: *DBusMessage, user: *void);

Dbus_Call :: struct {
    handler: Dbus_Reply;
    user: *void;
}

// Tells when a well-known name gains or loses its owner (a daemon starting or exiting).
Dbus_Watch :: struct {
    name: string;
    changed: (name: string, present: bool);
    bus: *Dbus_Bus;      // null: the session bus
}
dbus_watchers: [..] Dbus_Watch;

Dbus_Lost_Hook :: #type (bus: *Dbus_Bus);
dbus_lost_hooks: [..] Dbus_Lost_Hook; // the connection went away

dbus_error_text :: (error: *DBusError) -> string {
    return ifx error.message then to_string(error.message) else "";
}

dbus_add_rule_on :: (bus: *Dbus_Bus, rule: string) {
    for bus.rules if it == rule return;
    array_add(*bus.rules, copy_string(rule));
    if bus.conn dbus_bus_add_match(bus.conn, temp_c_string(rule), null); // no error pointer: does not wait for the bus
}

dbus_add_rule :: (rule: string) { dbus_add_rule_on(*session_bus, rule); }

dbus_name_rule :: (name_or_namespace: string, namespace: bool) -> string {
    return tprint("type='signal',sender='org.freedesktop.DBus',interface='org.freedesktop.DBus',member='NameOwnerChanged',arg0%='%'",
                  ifx namespace then "namespace" else "", name_or_namespace);
}

dbus_watch_name :: (name: string, changed: (name: string, present: bool)) {
    array_add(*dbus_watchers, .{copy_string(name), changed, null});
    dbus_add_rule_on(*session_bus, dbus_name_rule(name, false));
}

// The same on any bus.
dbus_watch_name_on :: (bus: *Dbus_Bus, name: string, changed: (name: string, present: bool)) {
    array_add(*dbus_watchers, .{copy_string(name), changed, bus});
    dbus_add_rule_on(bus, dbus_name_rule(name, false));
}

// Every name under `prefix` (e.g. "org.mpris.MediaPlayer2"): `owner` is the unique name of its
// new owner, empty when the name was released.
Dbus_Namespace_Watch :: struct {
    prefix: string;
    changed: (name: string, owner: string);
}
dbus_namespace_watchers: [..] Dbus_Namespace_Watch;

dbus_watch_namespace :: (prefix: string, changed: (name: string, owner: string)) {
    array_add(*dbus_namespace_watchers, .{copy_string(prefix), changed});
    dbus_add_rule(dbus_name_rule(prefix, true));
}

// Sees every signal message that a rule let through (the handler checks what it is).
Dbus_Signal_Handler :: #type (bus: *Dbus_Bus, message: *DBusMessage);
dbus_signal_handlers: [..] Dbus_Signal_Handler;

// Sees every method call made to us; returns true if it answered. A call nobody answers gets
// libdbus' own "unknown method" error.
Dbus_Method_Handler :: #type (bus: *Dbus_Bus, message: *DBusMessage) -> bool;
dbus_method_handlers: [..] Dbus_Method_Handler;

// Any name changing owner, on the bus where it happened (watchers above are for one name).
Dbus_Owner_Hook :: #type (bus: *Dbus_Bus, name: string, owner: string);
dbus_owner_hooks: [..] Dbus_Owner_Hook;

// Strings point into the message: copy what must outlive the handler.
dbus_iter_recurse :: (iter: *DBusMessageIter) -> DBusMessageIter {
    sub: DBusMessageIter;
    dbus_message_iter_recurse(iter, *sub);
    return sub;
}

dbus_iter_text :: (iter: *DBusMessageIter) -> string {  // 's' or 'o', not copied
    p: *u8;
    dbus_message_iter_get_basic(iter, *p);
    return ifx p then to_string(p) else "";
}

dbus_iter_bool :: (iter: *DBusMessageIter) -> bool {
    v: u32;
    dbus_message_iter_get_basic(iter, *v);
    return v != 0;
}

dbus_iter_number :: (iter: *DBusMessageIter) -> float64, bool {
    t := dbus_message_iter_get_arg_type(iter);
    if t == {
        case DBUS_TYPE_INT64;  v: s64;  dbus_message_iter_get_basic(iter, *v); return cast(float64) v, true;
        case DBUS_TYPE_UINT64; v: u64;  dbus_message_iter_get_basic(iter, *v); return cast(float64) v, true;
        case DBUS_TYPE_INT32;  v: s32;  dbus_message_iter_get_basic(iter, *v); return cast(float64) v, true;
        case DBUS_TYPE_UINT32; v: u32;  dbus_message_iter_get_basic(iter, *v); return cast(float64) v, true;
        case DBUS_TYPE_DOUBLE; v: float64; dbus_message_iter_get_basic(iter, *v); return v, true;
    }
    return 0, false;
}

// Walks an a{sv}: `proc` gets each key and an iterator on the value inside its variant.
Dbus_Entry_Proc :: #type (key: string, value: *DBusMessageIter, user: *void);

dbus_each_entry :: (array: *DBusMessageIter, user: *void, proc: Dbus_Entry_Proc) {
    if dbus_message_iter_get_arg_type(array) != DBUS_TYPE_ARRAY return;
    entries := dbus_iter_recurse(array);
    while dbus_message_iter_get_arg_type(*entries) == DBUS_TYPE_DICT_ENTRY {
        entry := dbus_iter_recurse(*entries);
        if dbus_message_iter_get_arg_type(*entry) == DBUS_TYPE_STRING {
            key := dbus_iter_text(*entry);
            dbus_message_iter_next(*entry);
            if dbus_message_iter_get_arg_type(*entry) == DBUS_TYPE_VARIANT {
                value := dbus_iter_recurse(*entry);
                proc(key, *value, user);
            }
        }
        dbus_message_iter_next(*entries);
    }
}

// Connects if not connected. False (and quiet for a while) when there is no such bus.
bus_connect :: (bus: *Dbus_Bus) -> bool {
    if bus.conn return true;
    now := seconds_since_init();
    if now < bus.retry_at return false;

    error: DBusError;
    dbus_error_init(*error);
    connection := dbus_bus_get_private(bus.kind, *error);
    if !connection {
        log_error("xidle: no D-Bus % bus: %", bus.name, dbus_error_text(*error));
        dbus_error_free(*error);
        bus.retry_at = now + DBUS_RETRY;
        return false;
    }
    dbus_connection_set_exit_on_disconnect(connection, 0); // the default is to exit()

    fd: s32 = -1;
    if dbus_connection_get_unix_fd(connection, *fd) == 0 || fd < 0 {
        dbus_connection_close(connection);
        dbus_connection_unref(connection);
        bus.retry_at = now + DBUS_RETRY;
        return false;
    }
    bus.conn = connection;
    bus.fd = fd;
    dbus_connection_add_filter(connection, dbus_filter, bus, null);
    for bus.rules dbus_bus_add_match(connection, temp_c_string(it), null);
    return true;
}

bus_drop :: (bus: *Dbus_Bus) {
    if !bus.conn return;
    dbus_connection_close(bus.conn);
    dbus_connection_unref(bus.conn);
    bus.conn = null;
    bus.fd = -1;
    bus.retry_at = seconds_since_init() + DBUS_RETRY;
    for dbus_lost_hooks it(bus);
}

dbus_connect :: () -> bool { return bus_connect(*session_bus); }

// Starts a method call and returns at once. `handler` (if any) runs later with the reply. The
// bus is asked not to start a service that is not running. False if the call did not go out.
dbus_call_on :: (bus: *Dbus_Bus, destination: string, path: string, iface: string, method: string,
                 args: [] Dbus_Arg = .[], handler: Dbus_Reply = null, user: *void = null, timeout_ms: s32 = 5000) -> bool {
    if !bus_connect(bus) return false;

    message := dbus_message_new_method_call(temp_c_string(destination), temp_c_string(path),
                                            temp_c_string(iface), temp_c_string(method));
    if !message return false;
    defer dbus_message_unref(message);
    dbus_message_set_auto_start(message, 0);

    iter: DBusMessageIter;
    dbus_message_iter_init_append(message, *iter);
    for args {
        if it.kind == DBUS_TYPE_STRING || it.kind == DBUS_TYPE_OBJECT_PATH {
            text := temp_c_string(it.text);
            if dbus_message_iter_append_basic(*iter, it.kind, *text) == 0 return false;
        } else if it.kind == DBUS_ARG_BOOL {
            number := it.number;
            if dbus_message_iter_append_basic(*iter, DBUS_TYPE_BOOLEAN, *number) == 0 return false;
        } else if it.kind == DBUS_TYPE_INT64 {
            big := it.big;
            if dbus_message_iter_append_basic(*iter, DBUS_TYPE_INT64, *big) == 0 return false;
        } else {
            number := it.number;
            if dbus_message_iter_append_basic(*iter, DBUS_TYPE_UINT32, *number) == 0 return false;
        }
    }

    if !handler {
        ok := dbus_connection_send(bus.conn, message, null) != 0;
        dbus_connection_flush(bus.conn);
        return ok;
    }

    pending: *DBusPendingCall;
    if dbus_connection_send_with_reply(bus.conn, message, *pending, timeout_ms) == 0 || !pending return false;
    call := New(Dbus_Call);
    call.handler = handler;
    call.user = user;
    dbus_pending_call_set_notify(pending, dbus_notify, call, null);
    dbus_connection_flush(bus.conn);
    return true;
}

dbus_call :: (destination: string, path: string, iface: string, method: string,
              args: [] Dbus_Arg = .[], handler: Dbus_Reply = null, user: *void = null, timeout_ms: s32 = 5000) -> bool {
    return dbus_call_on(*session_bus, destination, path, iface, method, args, handler, user, timeout_ms);
}

dbus_notify :: (pending: *DBusPendingCall, data: *void) #c_call {
    push_context host_context {
        call := cast(*Dbus_Call) data;
        reply := dbus_pending_call_steal_reply(pending);
        call.handler(reply, call.user);
        if reply dbus_message_unref(reply);
        dbus_pending_call_unref(pending);
        free(call);
    }
}

// NameOwnerChanged(name, old_owner, new_owner), method calls to us, and any other signal a rule
// asked for.
dbus_filter :: (connection: *DBusConnection, message: *DBusMessage, data: *void) -> s32 #c_call {
    push_context host_context {
        bus := cast(*Dbus_Bus) data;
        kind := dbus_message_get_type(message);
        if dbus_message_is_signal(message, "org.freedesktop.DBus".data, "NameOwnerChanged".data) != 0 {
            iter: DBusMessageIter;
            strings: [3] *u8;
            count := 0;
            if dbus_message_iter_init(message, *iter) != 0 {
                while count < 3 && dbus_message_iter_get_arg_type(*iter) == DBUS_TYPE_STRING {
                    dbus_message_iter_get_basic(*iter, *strings[count]);
                    count += 1;
                    dbus_message_iter_next(*iter);
                }
            }
            if count == 3 {
                name := to_string(strings[0]);
                owner := ifx strings[2] then to_string(strings[2]) else "";
                for dbus_watchers if it.name == name && (it.bus == bus || (!it.bus && bus == *session_bus)) it.changed(name, owner.count > 0);
                for dbus_namespace_watchers if bus == *session_bus && begins_with(name, it.prefix) it.changed(name, owner);
                for dbus_owner_hooks it(bus, name, owner);
            }
        } else if kind == DBUS_MESSAGE_TYPE_SIGNAL {
            for dbus_signal_handlers it(bus, message);
        } else if kind == DBUS_MESSAGE_TYPE_METHOD_CALL {
            for dbus_method_handlers if it(bus, message) return DBUS_HANDLER_HANDLED;
        }
    }
    return DBUS_HANDLER_NOT_YET_HANDLED;
}

dbus_collect_fds :: (fds: *[..] pollfd) {
    if session_bus.conn array_add(fds, .{fd = session_bus.fd, events = POLLIN});
    if system_bus.conn array_add(fds, .{fd = system_bus.fd, events = POLLIN});
}

bus_pump :: (bus: *Dbus_Bus) {
    if !bus.conn return;
    connected := dbus_connection_read_write(bus.conn, 0) != 0;
    while dbus_connection_get_dispatch_status(bus.conn) == DBUS_DISPATCH_DATA_REMAINS {
        dbus_connection_dispatch(bus.conn);
    }
    if !connected || dbus_connection_get_is_connected(bus.conn) == 0 bus_drop(bus);
}

dbus_pump :: () {
    bus_pump(*session_bus);
    bus_pump(*system_bus);
}

dbus_send :: (bus: *Dbus_Bus, message: *DBusMessage) {
    if !message return;
    dbus_connection_send(bus.conn, message, null);
    dbus_connection_flush(bus.conn);
    dbus_message_unref(message);
}

dbus_reply_empty :: (bus: *Dbus_Bus, call: *DBusMessage) {
    dbus_send(bus, dbus_message_new_method_return(call));
}

dbus_reply_uint :: (bus: *Dbus_Bus, call: *DBusMessage, value: u32) {
    reply := dbus_message_new_method_return(call);
    if !reply return;
    iter: DBusMessageIter;
    dbus_message_iter_init_append(reply, *iter);
    dbus_message_iter_append_basic(*iter, DBUS_TYPE_UINT32, *value);
    dbus_send(bus, reply);
}

dbus_reply_bool :: (bus: *Dbus_Bus, call: *DBusMessage, value: bool) {
    reply := dbus_message_new_method_return(call);
    if !reply return;
    iter: DBusMessageIter;
    dbus_message_iter_init_append(reply, *iter);
    flag := cast(u32) value;
    dbus_message_iter_append_basic(*iter, DBUS_TYPE_BOOLEAN, *flag);
    dbus_send(bus, reply);
}

dbus_reply_error :: (bus: *Dbus_Bus, call: *DBusMessage, name: string, text: string) {
    dbus_send(bus, dbus_message_new_error(call, temp_c_string(name), temp_c_string(text)));
}

dbus_own_name :: (bus: *Dbus_Bus, name: string) -> bool {
    if !bus_connect(bus) return false;
    error: DBusError;
    dbus_error_init(*error);
    result := dbus_bus_request_name(bus.conn, temp_c_string(name), DBUS_NAME_FLAG_DO_NOT_QUEUE, *error);
    dbus_error_free(*error);
    return result == DBUS_REQUEST_NAME_REPLY_PRIMARY_OWNER;
}

dbus_args_begin :: (message: *DBusMessage) -> DBusMessageIter, bool {
    iter: DBusMessageIter;
    return iter, dbus_message_iter_init(message, *iter) != 0;
}
