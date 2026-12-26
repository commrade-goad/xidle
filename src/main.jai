#import "Basic";
#import "String";
#import "File";
#import "File_Utilities";
#import "Math";
#import "POSIX";
#import "Process";

#if !USE_WAYLAND {
    #import "X11";
}

host_context: #Context;

#load "options.jai";
#load "dbus.jai";
#load "run.jai";
#load "inhibit.jai";
#load "logind.jai";
#if USE_WAYLAND {
    #load "idle_wayland.jai";
} else {
    #load "idle.jai";
}

wake_read, wake_write: s32 = -1;
got_usr1, got_usr2, got_quit: bool;

on_signal :: (sig: s32) #c_call {
    if sig == SIGUSR1 got_usr1 = true;
    else if sig == SIGUSR2 got_usr2 = true;
    else if sig == SIGTERM || sig == SIGINT || sig == SIGHUP got_quit = true;
    byte: u8 = 1;
    write(wake_write, *byte, 1);
}

signals_init :: () {
    fds: [2] s32;
    if pipe(*fds) != 0 { xwarn("cannot make a pipe"); exit(1); }
    wake_read, wake_write = fds[0], fds[1];
    for fd: fds {
        flags := fcntl(fd, F_GETFL, 0);
        fcntl(fd, F_SETFL, flags | O_NONBLOCK);
    }
    for sig: s32.[SIGUSR1, SIGUSR2, SIGTERM, SIGINT, SIGHUP, SIGCHLD] {
        sa: sigaction_t;
        sa.sa_handler = on_signal;
        sigemptyset(*sa.sa_mask);
        sa.sa_flags = ifx sig == SIGCHLD then cast(s32) SA_NOCLDSTOP else 0;
        sigaction(sig, *sa, null);
    }
}

main :: () {
    host_context = context;
    ok, quit_now := parse_command_line();
    if quit_now exit(0);
    if !ok exit(1);
    if !idle_open() exit(1);
    signals_init();
    if !opt_no_inhibitors inhibit_init();
    logind_init();

    xlog("% timeout(s), wait %, inhibitors %", timeouts.count, opt_wait, !opt_no_inhibitors);
    last_inhibited := inhibited_now();

    while !got_quit {
        now := seconds_since_init();
        dbus_pump();
        children_pump();

        if got_usr1 { got_usr1 = false; idle_force(now); }
        if got_usr2 {
            got_usr2 = false;
            manual_inhibit = !manual_inhibit;
            xlog("manual inhibit %", ifx manual_inhibit then "on" else "off");
        }

        // When the last inhibit ends the timers start from zero, as if there had been input.
        inhibited := inhibited_now();
        if last_inhibited && !inhibited idle_activity(now);
        last_inhibited = inhibited;

        wake := idle_tick(now);
        if children.count > 0 || queue.count > 0 || sleep_children.count > 0 || sleep_queue.count > 0 {
            wake = min(wake, now + 1.0); // a missed SIGCHLD
        }

        fds: [..] pollfd;
        fds.allocator = temporary_allocator;
        array_add(*fds, .{fd = wake_read, events = POLLIN});
        idle_fd_index, poll_now := idle_prepare_poll(*fds);
        dbus_collect_fds(*fds);
        timeout_ms: s32 = ifx poll_now then 0 else cast(s32) (fmax(wake - seconds_since_init(), 0.0) * 1000) + 1;
        poll(fds.data, cast(u64) fds.count, timeout_ms);

        if fds[0].revents & POLLIN {
            drain: [64] u8;
            while read(wake_read, drain.data, 64) > 0 {}
        }
        idle_finish_poll(fds, idle_fd_index);
        reset_temporary_storage();
    }

    xlog("exiting");
    idle_shutdown();
}
