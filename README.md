# xidle

swayidle for X11 (and Wayland via `ext-idle-notify-v1`), in Jai.

__NOTE:__

__Currently its depend's on systemd message, feel free to change that to more universal way without systemd.__


    xidle -w \
        timeout 300 'xdg-screensaver lock' \
        timeout 600 'xset dpms force off' resume 'xset dpms force on' \
        before-sleep 'i3lock -n' \
        idlehint 300

Build (X11, default): `jaic first.jai - opt` (needs `libdbus-1-dev`, `libxss-dev`, `libx11-dev`).

Build (Wayland): `jaic first.jai - opt wayland` (needs `libdbus-1-dev`, `libwayland-dev`).
The Wayland bindings in `src/wayland_deps.jai` are generated from `protocols/ext-idle-notify-v1.xml` using `wayland-scanner` and `Bindings_Generator`; to regenerate them (needs `wayland-scanner`, and `curl` if the XML is missing), run `jaic wayland_deps.jai`.

## Options
`-h` `-v` `-C <file>` `-d` (debug log) `-w` (wait for commands; before-sleep commands use a separate queue) `-I` (no D-Bus inhibitor service)

## Events
- `timeout <s> <cmd> [resume <cmd>]`
  - X11: idle time comes from `XScreenSaverQueryInfo`; nothing is polled while waiting
  - Wayland: uses `ext-idle-notify-v1` notifications per timeout and tracks local elapsed/activity timestamps (since Wayland does not expose an idle counter)
- `before-sleep <cmd>` holds a logind "delay" inhibitor; released after the commands finish with `-w`, right after starting them without
- `after-resume <cmd>`, `lock <cmd>`, `unlock <cmd>` (logind PrepareForSleep, session Lock/Unlock signals)
- `idlehint <s>` Session.SetIdleHint after that much idle time

Config file (`-C`, or `~/.config/xidle/config` when nothing else is given): same words, shell-style quotes, `#` comments.

## Inhibit
xidle owns `org.freedesktop.ScreenSaver` and `org.freedesktop.PowerManagement` on the session bus. Browsers, players
and luawall's awake button call Inhibit/UnInhibit; timeouts do not run while any inhibit is held, and an inhibit is
dropped when its program leaves the bus. When the last one ends the timers start over.
If another program already owns those names (a screensaver daemon), xidle warns and cannot see those inhibits.

On X11, XScreenSaverSuspend by other clients is NOT visible to xidle (the X server does not report it), only D-Bus is.
On Wayland, `ext-idle-notify-v1` (`get_idle_notification`) respects compositor idle inhibitors in addition to D-Bus inhibitors.

## Signals
`SIGUSR1` act idle right now until the next input; `SIGUSR2` toggle a manual inhibit.
