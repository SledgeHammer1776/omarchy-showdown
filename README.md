# Showdown

A rotating card deck for your Omarchy bar. Showdown changes your theme on a timer and rotates through the current theme's backgrounds, all from one bar panel. The bar icon is a small deck of cards that shuffles whenever the theme or background changes.

![Showdown panel](preview.png)

## Features

- **Theme rotation** on a timer: Off, 30m, 1h, 2h, 3h, 6h or Daily.
- **Background rotation** from the current theme only: Off, 1, 3, 5, 10 or 15 min.
- **Sequential or random order**, with a stable "next theme" preview that matches what actually comes next.
- **Pause**, plus **Next theme now** and **Next background now** buttons.
- **Playlist**: choose which themes take part in rotation. With none picked, every theme rotates. Newly installed themes are switched on automatically; themes you switch off stay off.
- **History & pin**: keeps your last 20 looks, with Previous theme and Previous background buttons, and a pin that freezes the current look.
- **Game mode**: pauses rotation while apps you choose are running (Dolphin emulator by default; add others such as Steam).
- **Thumbnails / previews**: see the current look, the next background and the next theme, plus the current theme's backgrounds.
- **Daily Deal** (optional): the first time you're at your PC each day, or when you switch Daily Deal on, 5 themes are dealt as cards. Discard 2 and the 3 you keep become your Morning, Afternoon and Night themes, each with an adjustable start time. Re-deal as many times as you like. While Daily Deal is on, it takes over the timed theme rotation; backgrounds keep rotating.
- **Animated card-deck icon** in the bar that shuffles on every change.
- **Follows your theme colors**, and works on vertical and multi-monitor bars. Timers use wall-clock time, so a missed interval after sleep is caught up once.
- Settings are stored in the plugin's entry in `~/.config/omarchy/shell.json`.

### Bar icon clicks

| Click | Action |
| --- | --- |
| Left | Open or close the panel |
| Right | Next background |
| Middle | Next theme |

## Screenshots

The card-deck icon in the bar:

![Showdown bar icon](screenshots/bar-icon.png)

The shuffle animation on the bar icon:

![Shuffle animation](screenshots/shuffle-animation.gif)

| Panel: rotation and previews | Features |
| --- | --- |
| ![Panel with theme and background rotation and previews](screenshots/panel.png) | ![Features toggles](screenshots/features.png) |

| Daily Deal: 5 cards dealt | Daily Deal: 3 kept |
| --- | --- |
| ![Daily Deal with 5 dealt cards](screenshots/daily-deal-5-cards.png) | ![Daily Deal with the 3 kept cards](screenshots/daily-deal-3-kept.png) |

## Install

```sh
omarchy plugin add https://github.com/SledgeHammer1776/omarchy-showdown.git --enable
```

Plugin ID: `io.github.sledgehammer1776.showdown`

## Usage

- Left-click the card icon in the bar to open the panel, then pick your theme and background intervals and switch features on or off.
- Open the panel from a terminal: `omarchy-shell shell summon io.github.sledgehammer1776.showdown '{}'`
- Change a setting from a terminal: `omarchy bar set io.github.sledgehammer1776.showdown <key> <value>`

## Configure

All settings live in the `io.github.sledgehammer1776.showdown` entry of `~/.config/omarchy/shell.json`. The panel writes them for you.

| Key | Values | Default |
| --- | --- | --- |
| `themeInterval` | `off`, `30m`, `1h`, `2h`, `3h`, `6h`, `daily` | `1h` |
| `backgroundInterval` | `off`, `1m`, `3m`, `5m`, `10m`, `15m` | `5m` |
| `themeOrder` | `sequential`, `random` | `sequential` |
| `paused` | `true`, `false` | `false` |
| `featurePlaylist` | `true`, `false` | `true` |
| `playlist` | list of theme names; `[]` = all themes; newly installed themes are added automatically | `[]` |
| `featureGameMode` | `true`, `false` | `true` |
| `gameApps` | list of window classes, e.g. `["dolphin-emu", "steam"]` | `["dolphin-emu"]` |
| `featureHistory` | `true`, `false` | `true` |
| `pinned` | `true`, `false` | `false` |
| `featureThumbnails` | `true`, `false` | `true` |
| `featureDailyDeal` | `true`, `false` | `false` |
| `dealMorning` | `HH:MM` | `06:00` |
| `dealAfternoon` | `HH:MM` | `17:00` |
| `dealNight` | `HH:MM` | `21:00` |

Example:

```sh
omarchy bar set io.github.sledgehammer1776.showdown themeInterval 1h
omarchy bar set io.github.sledgehammer1776.showdown backgroundInterval 5m
```

Runtime state (history, Daily Deal, logs) is kept in `~/.local/state/io.github.sledgehammer1776.showdown/`.

## Dependencies

None beyond Omarchy itself (Omarchy 4.5 or newer). The helper script `cycle.sh` uses `bash`, `jq`, `hyprctl` and `notify-send`, which ship with Omarchy. No network access, no background services and no elevated privileges.

## Remove

```sh
omarchy plugin remove io.github.sledgehammer1776.showdown
```

## Credits

Built by Sledge Hammer (SledgeHammer1776) with help from Grok Bot.

## License

[MIT](LICENSE)
