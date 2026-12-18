# AGENTS.md

- **Wallpaper browser.** Start in [panel.luau](drift/panel.luau) for rendering and Noctalia hooks, and [browser_navigation.luau](drift/lib/browser_navigation.luau) for selection, paging, and delete confirmation. See [GLOSSARY.md](GLOSSARY.md) for Drift terminology.
- **Commands and rotation.** Start in [service.luau](drift/service.luau) for IPC, wallpaper changes, and the rotation timer. When changing a command, check the [command reference](drift/README.md#commands) and [niri bindings](contrib/niri-drift-binds.kdl).
- **Host behavior.** For callback, timer, or `capture_keys` changes, consult the [fake-host assumptions and real-host chord check](tests/README.md#keep-the-fake-host-honest).
- **Verification.** Run [tests/run_all.sh](tests/run_all.sh) for Luau analysis and the test suites. See [test setup](tests/README.md#setup) for dependencies and the [CI workflow](.github/workflows/test.yml) for pinned versions and mutation checks.
- **Releases.** Follow the [release steps](README.md#releasing-a-change) for manifest versioning and catalog generation.
