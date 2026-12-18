VERSION :: "xidle 0.1.0";

USAGE :: #string END
Usage: xidle [OPTIONS] [EVENTS...]

X11 idle manager: runs commands when the session has been idle, and around sleep and lock.

Options:
  -h, --help            Show this help and exit
  -v, --version         Show the version and exit
  -C, --config <path>   Read events from a file: the same words as on the command line,
                        quoted like in a shell, '#' starts a comment. Without any events
                        at all, ~/.config/xidle/config is read if it exists.
  -d, --debug           Log what happens, on stderr
  -w, --wait            Wait for each command to finish before running the next one;
                        before-sleep commands use a separate queue and can run
                        while a timeout command is still running
  -I, --no-inhibitors   Do not offer org.freedesktop.ScreenSaver and PowerManagement:
                        programs asking to keep the screen on are not noticed

Events:
  timeout <seconds> <command> [resume <command>]
        Run <command> after <seconds> without keyboard or pointer input, and <resume>
        at the first input after that. May be given several times.
  before-sleep <command>     Run before the system sleeps (logind), holding the sleep back
  after-resume <command>     Run after the system woke up again
  lock <command>             Run when logind asks for a lock (loginctl lock-session)
  unlock <command>           Run when logind asks for an unlock
  idlehint <seconds>         Tell logind the session is idle after <seconds> of no input

Signals:
  SIGUSR1   behave as if the idle time had passed now, until the next input
  SIGUSR2   hold or release a manual inhibit (no timeouts run while it is held)

Programs that ask to keep the screen on (browsers and video players, luawall's "awake"
button) do it over D-Bus; xidle waits for them. It cannot see XScreenSaverSuspend.
END

Timeout_Rule :: struct {
    seconds: float64;
    command, resume: string;
    fired: bool;
}

timeouts: [..] Timeout_Rule;
before_sleep_commands: [..] string;
after_resume_commands: [..] string;
lock_commands: [..] string;
unlock_commands: [..] string;
idlehint_seconds: float64 = -1;

opt_wait, opt_debug, opt_no_inhibitors: bool;

xlog :: (format: string, args: .. Any) {
    if !opt_debug return;
    log_error("[%] %", formatFloat(seconds_since_init(), trailing_width = 3), tprint(format, ..args));
}

xwarn :: (format: string, args: .. Any) {
    log_error("xidle: %", tprint(format, ..args));
}

parse_seconds :: (text: string) -> float64, bool {
    value, ok, rest := string_to_float64(text);
    return value, ok && rest.count == 0 && value > 0;
}

// Splits like a shell would: spaces separate, '...' and "..." group, \ escapes, # starts a comment.
tokenize :: (text: string) -> [..] string {
    words: [..] string;
    word: String_Builder;
    in_word := false;
    quote: u8 = 0;
    i := 0;
    while i < text.count {
        c := text[i];
        i += 1;
        if quote == #char "'" {
            if c == #char "'" quote = 0; else append(*word, c);
        } else if quote == #char "\"" {
            if c == #char "\"" quote = 0;
            else if c == #char "\\" && i < text.count && (text[i] == #char "\"" || text[i] == #char "\\") { append(*word, text[i]); i += 1; }
            else append(*word, c);
        } else if c == #char "'" || c == #char "\"" {
            quote = c;
            in_word = true;
        } else if c == #char "\\" && i < text.count {
            append(*word, text[i]);
            i += 1;
            in_word = true;
        } else if c == #char "#" && !in_word {
            while i < text.count && text[i] != #char "\n" i += 1;
        } else if c == #char " " || c == #char "\t" || c == #char "\n" || c == #char "\r" {
            if in_word array_add(*words, builder_to_string(*word));
            in_word = false;
        } else {
            append(*word, c);
            in_word = true;
        }
    }
    if quote {
        xwarn("unterminated quote in the config");
        return words;
    }
    if in_word array_add(*words, builder_to_string(*word));
    return words;
}

parse_events :: (words: [] string) -> bool {
    i := 0;
    while i < words.count {
        event := words[i];
        i += 1;
        if event == "timeout" {
            if i + 1 >= words.count { xwarn("timeout needs a number of seconds and a command"); return false; }
            seconds, ok := parse_seconds(words[i]);
            if !ok { xwarn("timeout: '%' is not a positive number of seconds", words[i]); return false; }
            rule: Timeout_Rule;
            rule.seconds = seconds;
            rule.command = words[i + 1];
            i += 2;
            if i < words.count && words[i] == "resume" {
                if i + 1 >= words.count { xwarn("resume needs a command"); return false; }
                rule.resume = words[i + 1];
                i += 2;
            }
            array_add(*timeouts, rule);
        } else if event == "before-sleep" || event == "after-resume" || event == "lock" || event == "unlock" {
            if i >= words.count { xwarn("% needs a command", event); return false; }
            command := words[i];
            i += 1;
            if event == "before-sleep" array_add(*before_sleep_commands, command);
            else if event == "after-resume" array_add(*after_resume_commands, command);
            else if event == "lock" array_add(*lock_commands, command);
            else array_add(*unlock_commands, command);
        } else if event == "idlehint" {
            if i >= words.count { xwarn("idlehint needs a number of seconds"); return false; }
            seconds, ok := parse_seconds(words[i]);
            if !ok { xwarn("idlehint: '%' is not a positive number of seconds", words[i]); return false; }
            idlehint_seconds = seconds;
            i += 1;
        } else {
            xwarn("unknown event '%' (see --help)", event);
            return false;
        }
    }
    return true;
}

parse_config_file :: (path: string) -> bool {
    text, ok := read_entire_file(path);
    if !ok { xwarn("cannot read %", path); return false; }
    return parse_events(tokenize(text));
}

parse_command_line :: () -> bool, quit_now: bool {
    args := get_command_line_arguments();
    config_path: string;
    i := 1;
    while i < args.count {
        arg := args[i];
        if arg == "--" { i += 1; break; }
        if !begins_with(arg, "-") || arg == "-" break;
        i += 1;

        if begins_with(arg, "--") {
            if arg == "--help"            { write_string(USAGE); return true, true; }
            else if arg == "--version"    { print("%\n", VERSION); return true, true; }
            else if arg == "--debug"      opt_debug = true;
            else if arg == "--wait"       opt_wait = true;
            else if arg == "--no-inhibitors" opt_no_inhibitors = true;
            else if arg == "--config" {
                if i >= args.count { xwarn("% needs an argument", arg); return false, false; }
                if arg == "--config" config_path = args[i];
                i += 1;
            } else { xwarn("unknown option %", arg); return false, false; }
            continue;
        }

        // Short options, possibly joined (-dw) and with the value attached (-Cpath).
        k := 1;
        while k < arg.count {
            c := arg[k];
            k += 1;
            if c == #char "h" { write_string(USAGE); return true, true; }
            else if c == #char "v" { print("%\n", VERSION); return true, true; }
            else if c == #char "d" opt_debug = true;
            else if c == #char "w" opt_wait = true;
            else if c == #char "I" opt_no_inhibitors = true;
            else if c == #char "C" {
                value: string;
                if k < arg.count { value = slice(arg, k, arg.count - k); }
                else if i < args.count { value = args[i]; i += 1; }
                else { xwarn("-% needs an argument", slice(arg, k - 1, 1)); return false, false; }
                if c == #char "C" config_path = value;
                k = arg.count;
            } else { xwarn("unknown option -%", slice(arg, k - 1, 1)); return false, false; }
        }
    }

    words: [] string = .{args.count - i, args.data + i};
    if config_path.count {
        if !parse_config_file(config_path) return false, false;
    } else if words.count == 0 {
        home := getenv("HOME");
        xdg := getenv("XDG_CONFIG_HOME");
        base := ifx xdg && xdg.* then to_string(xdg) else ifx home then tprint("%/.config", to_string(home)) else "";
        default := tprint("%/xidle/config", base);
        if base.count && file_exists(default) { if !parse_config_file(default) return false, false; }
    }
    if !parse_events(words) return false, false;

    if !timeouts.count && !before_sleep_commands.count && !after_resume_commands.count
       && !lock_commands.count && !unlock_commands.count && idlehint_seconds < 0 {
        write_string(USAGE, to_standard_error = true);
        return false, false;
    }
    return true, false;
}
