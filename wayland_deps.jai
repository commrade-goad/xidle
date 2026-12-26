#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Process";
#import "String";
B :: #import "Bindings_Generator";

PROTOCOL_URL    :: "https://gitlab.freedesktop.org/wayland/wayland-protocols/-/raw/main/staging/ext-idle-notify/ext-idle-notify-v1.xml";
PROTOCOL_XML    :: "protocols/ext-idle-notify-v1.xml";
PROTOCOL_HEADER :: "protocols/ext-idle-notify-v1-client-protocol.h";
PROTOCOL_CODE_C :: "protocols/ext-idle-notify-v1-protocol.c";
BINDINGS_OUT    :: "src/wayland_bindings.jai";

// Downloads protocols/ext-idle-notify-v1.xml when it is not present yet.
ensure_protocol_xml :: () -> bool {
    if !make_directory_if_it_does_not_exist("protocols") {
        log_error("failed to create protocols directory\n");
        return false;
    }
    if file_exists(PROTOCOL_XML) return true;
    print("Downloading % -> %\n", PROTOCOL_URL, PROTOCOL_XML);
    res := run_command("curl", "-fsSL", PROTOCOL_URL, "-o", PROTOCOL_XML);
    if res.exit_code != 0 {
        log_error("failed to download % (curl exit %)\n", PROTOCOL_URL, res.exit_code);
        file_delete(PROTOCOL_XML);
        return false;
    }
    return true;
}

// Runs wayland-scanner to produce the protocol client header and interface table source.
run_wayland_scanner :: () -> bool {
    res1 := run_command("wayland-scanner", "client-header", PROTOCOL_XML, PROTOCOL_HEADER);
    if res1.exit_code != 0 {
        log_error("wayland-scanner client-header failed (exit %)\n", res1.exit_code);
        return false;
    }
    res2 := run_command("wayland-scanner", "private-code", PROTOCOL_XML, PROTOCOL_CODE_C);
    if res2.exit_code != 0 {
        log_error("wayland-scanner private-code failed (exit %)\n", res2.exit_code);
        return false;
    }
    return true;
}

trim_ws :: (s: string) -> string {
    return trim(s);
}

// Converts wayland-scanner's generated C interface tables (ext-idle-notify-v1-protocol.c)
// into pure Jai wl_interface/wl_message initializers so building needs no C compiler, ar, or llvm-nm.
emit_protocol_interfaces_from_c :: (c_path: string, out: *String_Builder) -> bool {
    text, ok := read_entire_file(c_path);
    if !ok {
        log_error("failed to read %\n", c_path);
        return false;
    }
    defer free(text);

    lines := split(text, "\n");
    types_name: string;
    types_entries: [..] string;

    Message_Def :: struct { name, sig, types_expr: string; }
    Msg_Array :: struct { name: string; items: [..] Message_Def; }
    msg_arrays: [..] Msg_Array;

    Iface_Def :: struct { name, wl_name, version, req_count, req_ptr, ev_count, ev_ptr: string; }
    ifaces: [..] Iface_Def;

    i := 0;
    while i < lines.count {
        line := trim_ws(lines[i]);
        i += 1;

        if contains(line, "*ext_idle_notify_v1_types[] = {") || (begins_with(line, "static const struct wl_interface *") && contains(line, "[] = {")) {
            star := find_index_from_left(line, #char "*");
            br := find_index_from_left(line, "[");
            types_name = copy_string(slice(line, star + 1, br - star - 1));
            while i < lines.count {
                l := trim_ws(lines[i]);
                i += 1;
                if begins_with(l, "};") break;
                if l.count == 0 continue;
                entry := trim_right(l, ",");
                if entry == "NULL" array_add(*types_entries, "null");
                else if begins_with(entry, "&") array_add(*types_entries, tprint("*%", slice(entry, 1, entry.count - 1)));
                else array_add(*types_entries, copy_string(entry));
            }
            continue;
        }

        if begins_with(line, "static const struct wl_message ") && contains(line, "[] = {") {
            prefix_len :: "static const struct wl_message ".count;
            br := find_index_from_left(line, "[");
            arr: Msg_Array;
            arr.name = copy_string(slice(line, prefix_len, br - prefix_len));
            while i < lines.count {
                l := trim_ws(lines[i]);
                i += 1;
                if begins_with(l, "};") break;
                if !begins_with(l, "{") continue;
                inner := trim_ws(trim_right(trim_left(l, "{"), ",}"));
                parts := split(inner, ",");
                if parts.count < 3 continue;
                m: Message_Def;
                m.name = copy_string(trim_ws(parts[0]));
                m.sig = copy_string(trim_ws(parts[1]));
                texpr := trim_ws(parts[2]);
                texpr = replace(texpr, tprint("% + ", types_name), tprint("%.data + ", types_name));
                m.types_expr = texpr;
                array_add(*arr.items, m);
            }
            array_add(*msg_arrays, arr);
            continue;
        }

        if contains(line, "const struct wl_interface ") && contains(line, " = {") {
            marker :: "const struct wl_interface ";
            pos := find_index_from_left(line, marker);
            eq := find_index_from_left(line, " = {");
            iface: Iface_Def;
            iface.name = copy_string(slice(line, pos + marker.count, eq - (pos + marker.count)));
            if i + 2 >= lines.count { log_error("unexpected EOF parsing %\n", iface.name); return false; }
            l1 := split(trim_ws(lines[i]), ",");
            l2 := split(trim_ws(lines[i + 1]), ",");
            l3 := split(trim_ws(lines[i + 2]), ",");
            i += 3;
            iface.wl_name = copy_string(trim_ws(l1[0]));
            iface.version = copy_string(trim_ws(l1[1]));
            iface.req_count = copy_string(trim_ws(l2[0]));
            req_p := trim_ws(l2[1]);
            iface.req_ptr = ifx req_p == "NULL" then "null" else tprint("%.data", req_p);
            iface.ev_count = copy_string(trim_ws(l3[0]));
            ev_p := trim_ws(l3[1]);
            iface.ev_ptr = ifx ev_p == "NULL" then "null" else tprint("%.data", ev_p);
            array_add(*ifaces, iface);
            continue;
        }
    }

    if !types_name.count || ifaces.count == 0 {
        log_error("failed to parse Wayland interface definitions from %\n", c_path);
        return false;
    }

    append(out, "\n// Protocol interface tables (translated from wayland-scanner private-code output).\n");
    print_to_builder(out, "%: [%] *wl_interface;\n", types_name, types_entries.count);
    for msg_arrays {
        print_to_builder(out, "%: [%] wl_message;\n", it.name, it.items.count);
    }
    for ifaces {
        print_to_builder(out, "%: wl_interface;\n", it.name);
    }
    append(out, "wayland_interfaces_initialized: bool;\n\n");
    append(out, "wayland_interfaces_init :: () {\n");
    append(out, "    if wayland_interfaces_initialized return;\n");
    append(out, "    wayland_interfaces_initialized = true;\n");
    print_to_builder(out, "    % = .[\n", types_name);
    for types_entries print_to_builder(out, "        %,\n", it);
    append(out, "    ];\n");
    for msg_arrays {
        print_to_builder(out, "    % = .[\n", it.name);
        for m: it.items {
            // In Jai, "".data is null; libwayland-client dereferences signature without a null check.
            sig_expr := ifx m.sig == "\"\"" then "\"\\0\".data" else tprint("%.data", m.sig);
            print_to_builder(out, "        .{ %.data, %, % },\n", m.name, sig_expr, m.types_expr);
        }
        append(out, "    ];\n");
    }
    for ifaces {
        print_to_builder(out, "    % = .{\n", it.name);
        print_to_builder(out, "        %.data, %,\n", it.wl_name, it.version);
        print_to_builder(out, "        %, %,\n", it.req_count, it.req_ptr);
        print_to_builder(out, "        %, %,\n", it.ev_count, it.ev_ptr);
        append(out, "    };\n");
    }
    append(out, "}\n");
    return true;
}

generate_wayland_bindings :: () -> bool {
    options: B.Generate_Bindings_Options;
    array_add(*options.source_files, PROTOCOL_HEADER);
    array_add(*options.include_paths, "protocols");
    array_add(*options.include_paths, "/usr/include");
    array_add(*options.system_include_paths, B.GENERATOR_DEFAULT_SYSTEM_INCLUDE_PATH);

    array_add(*options.path_fragments_to_treat_as_non_system_paths, "wayland-client-core.h");
    array_add(*options.path_fragments_to_treat_as_non_system_paths, "wayland-client-protocol.h");
    array_add(*options.path_fragments_to_treat_as_non_system_paths, "wayland-util.h");
    array_add(*options.path_fragments_to_treat_as_non_system_paths, "ext-idle-notify-v1-client-protocol.h");

    // Only link against system libwayland-client.so (dlopen; no static .a, no llvm-nm, no C wrappers).
    array_add(*options.system_libraries, .{filename = "libwayland-client", identifier = "libwayland_client"});
    options.generate_library_declarations = true;
    options.add_generator_command = false;
    options.log_stripped_declarations = false;
    options.strip_flags = B.Strip_Flags.FUNCTIONS_WITH_VALIST | .INLINED_FUNCTIONS | .SYMBOLS_WITH_UNKNOWN_FOREIGN_LIBS;
    options.header = #string END
// Auto-generated by generate_wayland.jai using wayland-scanner + Bindings_Generator.
// Do not edit by hand; re-run: jaic generate_wayland.jai
END;

    footer_builder: String_Builder;
    append(*footer_builder, #string END
#scope_export
wl_display_interface  : wl_interface #elsewhere libwayland_client;
wl_registry_interface : wl_interface #elsewhere libwayland_client;
wl_seat_interface     : wl_interface #elsewhere libwayland_client;
END);
    if !emit_protocol_interfaces_from_c(PROTOCOL_CODE_C, *footer_builder) return false;
    append(*footer_builder, #string END

// Pure Jai inline wrappers for the Wayland static inline helpers (no C wrapper library needed).
wl_display_get_registry :: (display: *wl_display) -> *wl_registry {
    args: [1] wl_argument;
    args[0].n = 0;
    return cast(*wl_registry) wl_proxy_marshal_array_flags(
        cast(*wl_proxy) display, WL_DISPLAY_GET_REGISTRY, *wl_registry_interface,
        wl_proxy_get_version(cast(*wl_proxy) display), 0, args.data);
}

wl_registry_add_listener :: (registry: *wl_registry, listener: *wl_registry_listener, data: *void) -> s32 {
    return wl_proxy_add_listener(cast(*wl_proxy) registry, cast(*() -> void #c_call) listener, data);
}

wl_registry_bind :: (registry: *wl_registry, name: u32, iface: *wl_interface, version: u32) -> *void {
    args: [4] wl_argument;
    args[0].u = name;
    args[1].s = iface.name;
    args[2].u = version;
    args[3].n = 0;
    return cast(*void) wl_proxy_marshal_array_flags(
        cast(*wl_proxy) registry, WL_REGISTRY_BIND, iface,
        version, 0, args.data);
}

wl_registry_destroy :: (registry: *wl_registry) {
    wl_proxy_destroy(cast(*wl_proxy) registry);
}

wl_seat_destroy :: (seat: *wl_seat) {
    wl_proxy_destroy(cast(*wl_proxy) seat);
}

ext_idle_notifier_v1_destroy :: (notifier: *ext_idle_notifier_v1) {
    wl_proxy_marshal_array_flags(
        cast(*wl_proxy) notifier, EXT_IDLE_NOTIFIER_V1_DESTROY, null,
        wl_proxy_get_version(cast(*wl_proxy) notifier), WL_MARSHAL_FLAG_DESTROY, null);
}

ext_idle_notifier_v1_get_idle_notification :: (notifier: *ext_idle_notifier_v1, timeout: u32, seat: *wl_seat) -> *ext_idle_notification_v1 {
    args: [3] wl_argument;
    args[0].n = 0;
    args[1].u = timeout;
    args[2].o = cast(*wl_object) seat;
    return cast(*ext_idle_notification_v1) wl_proxy_marshal_array_flags(
        cast(*wl_proxy) notifier, EXT_IDLE_NOTIFIER_V1_GET_IDLE_NOTIFICATION, *ext_idle_notification_v1_interface,
        wl_proxy_get_version(cast(*wl_proxy) notifier), 0, args.data);
}

ext_idle_notifier_v1_get_input_idle_notification :: (notifier: *ext_idle_notifier_v1, timeout: u32, seat: *wl_seat) -> *ext_idle_notification_v1 {
    args: [3] wl_argument;
    args[0].n = 0;
    args[1].u = timeout;
    args[2].o = cast(*wl_object) seat;
    return cast(*ext_idle_notification_v1) wl_proxy_marshal_array_flags(
        cast(*wl_proxy) notifier, EXT_IDLE_NOTIFIER_V1_GET_INPUT_IDLE_NOTIFICATION, *ext_idle_notification_v1_interface,
        wl_proxy_get_version(cast(*wl_proxy) notifier), 0, args.data);
}

ext_idle_notification_v1_add_listener :: (notif: *ext_idle_notification_v1, listener: *ext_idle_notification_v1_listener, data: *void) -> s32 {
    return wl_proxy_add_listener(cast(*wl_proxy) notif, cast(*() -> void #c_call) listener, data);
}

ext_idle_notification_v1_destroy :: (notif: *ext_idle_notification_v1) {
    wl_proxy_marshal_array_flags(
        cast(*wl_proxy) notif, EXT_IDLE_NOTIFICATION_V1_DESTROY, null,
        wl_proxy_get_version(cast(*wl_proxy) notif), WL_MARSHAL_FLAG_DESTROY, null);
}
END);
    options.footer = builder_to_string(*footer_builder);
    options.visitor = wayland_visitor;

    if !B.generate_bindings(options, BINDINGS_OUT) {
        log_error("generate_bindings failed\n");
        return false;
    }
    return true;
}

wayland_visitor :: (decl: *B.Declaration, parent_decl: *B.Declaration) -> B.Declaration_Visit_Result {
    if !parent_decl {
        name := decl.name;
        if decl.kind == .DECLARATION && ends_with(name, "_interface") {
            // Core *_interface globals are emitted with #elsewhere; protocol ones are translated from wayland-scanner output.
            decl.decl_flags |= .OMIT_FROM_OUTPUT;
            return .STOP;
        }
        if decl.kind == .STRUCT && (name == "wl_event_queue" || name == "wl_callback" || name == "wl_pointer" || name == "wl_keyboard" || name == "wl_touch") {
            return .RECURSE;
        }
        if decl.kind == .FUNCTION || decl.kind == .STRUCT || decl.kind == .TYPEDEF || decl.kind == .ENUM || decl.kind == .MACRO_DEFINITION || decl.kind == .DECLARATION {
            if begins_with(name, "wl_seat_get_pointer") ||
               begins_with(name, "wl_seat_get_keyboard") ||
               begins_with(name, "wl_seat_get_touch") {
                decl.decl_flags |= .OMIT_FROM_OUTPUT;
                return .STOP;
            }
            if begins_with(name, "wl_display") ||
               begins_with(name, "wl_registry") ||
               begins_with(name, "wl_seat") ||
               begins_with(name, "wl_proxy") ||
               begins_with(name, "wl_interface") ||
               begins_with(name, "wl_message") ||
               begins_with(name, "wl_argument") ||
               begins_with(name, "wl_array") ||
               begins_with(name, "wl_object") ||
               begins_with(name, "wl_fixed") ||
               begins_with(name, "wl_list") ||
               begins_with(name, "wl_dispatcher_func") ||
               begins_with(name, "WL_MARSHAL") ||
               begins_with(name, "WL_DISPLAY") ||
               begins_with(name, "WL_REGISTRY") ||
               begins_with(name, "WL_SEAT") ||
               begins_with(name, "ext_idle") ||
               begins_with(name, "EXT_IDLE") {
                return .RECURSE;
            }
            decl.decl_flags |= .OMIT_FROM_OUTPUT;
            return .STOP;
        }
    }
    return .RECURSE;
}

#run {
    set_working_directory(#filepath);
    if !ensure_protocol_xml() exit(1);
    if !run_wayland_scanner() exit(1);
    defer {
        file_delete(PROTOCOL_HEADER);
        file_delete(PROTOCOL_CODE_C);
    }
    if !generate_wayland_bindings() exit(1);
    print("Generated %\n", BINDINGS_OUT);
    set_build_options_dc(.{ do_output = false });
}
