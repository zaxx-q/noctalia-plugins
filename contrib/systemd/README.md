# Scheduling Drift with systemd

Drift has its own timer, which sleeps between changes and costs one wake-up per rotation. If you
would rather have the plugin do nothing at all between changes and let systemd schedule it, use
these two units instead. They are the same timing as the plugin's defaults: 2 minutes after boot,
then hourly, with up to 2 minutes of random delay.

    mkdir -p ~/.config/systemd/user
    cp drift-rotate.service drift-rotate.timer ~/.config/systemd/user/
    systemctl --user daemon-reload
    systemctl --user enable --now drift-rotate.timer

Then switch **Auto rotate** off in the plugin settings so the two schedulers do not both run.

`rotate silent` changes the wallpaper without notifications, like the `--silent` flag it replaces.
`noctalia` must be on the `PATH` the unit sets. Adjust it if your binary lives elsewhere.
