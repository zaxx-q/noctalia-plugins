# Breathing

A guided breathing timer for Noctalia v5. Add the bar widget or open the panel directly.

```sh
noctalia msg plugins enable zaxx-q/breathing
noctalia msg panel-toggle zaxx-q/breathing:panel
```

Choose a rhythm and duration, then press **Start**. Selecting the same rhythm twice starts it immediately. The default is five minutes of Deep breathing. The panel shows how many complete cycles fit and the actual time before you start. For example, one minute of Box breathing gives you three cycles in 48 seconds.

| Rhythm | IPC name | Inhale | Hold | Exhale | Rest |
| --- | --- | ---: | ---: | ---: | ---: |
| Deep breathing | `deep` | 4 | 4 | 4 | 0 |
| 4-7-8 breathing | `478` | 4 | 7 | 8 | 0 |
| Box breathing | `box` | 4 | 4 | 4 | 4 |
| Equal breathing | `equal` | 4 | 0 | 4 | 0 |
| Resonance | `resonance` | 5.5 | 0 | 5.5 | 0 |
| Alternate nostril | `alternate` | 4 | 0 | 4 | 2 |

Times are in seconds. The circle grows on inhale and shrinks on exhale. For Alternate nostril, follow the side shown inside the circle. A higher chime marks the inhale and a lower one marks the exhale. Change the default duration or disable sounds in plugin settings.

**Space** starts, pauses or resumes. **R** stops. Closing the panel keeps the session running. Right-click the bar icon to pause or resume. The session ends with a notification. Disabling or reloading the plugin resets the timer.

## Commands

```sh
noctalia msg plugin zaxx-q/breathing:service all start box 5
noctalia msg plugin zaxx-q/breathing:service all toggle
noctalia msg plugin zaxx-q/breathing:service all stop
```

`start [rhythm] [minutes]` accepts 1–30 whole minutes. Omit minutes to use the configured duration. Omit both arguments for Deep breathing. A second start leaves the current session intact. Use `pause` or `resume` for an explicit state change.

Inspired by [Loc Huynh’s Breathing Exercise](https://github.com/hthienloc/dms-plugins/tree/main/breathing). The Luau implementation and synthesized chimes are original. The service and UI follow Noctalia’s official Timer example.
