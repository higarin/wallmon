# wallmon

**Dynamic wallpaper system monitor for macOS.**
macOS 向けの動的壁紙モニター。リモートデスクトップで「いまどのマシンに繋いでいるか」と、その状態を一目で確認するために作りました。

wallmon renders your machine's status into a PNG and sets it as the desktop
wallpaper. A LaunchAgent re-runs it periodically, so when you connect via
Screen Sharing / remote desktop you immediately see which machine you are on
and how it is doing:

- Hostname as a big title (give each machine its own background color and
  machines become unmistakable)
- Tailscale and LAN IP addresses
- CPU and MEMORY history charts (last 60 samples on a fixed 0-100% scale)
- Disk usage bar with free space
- Load average and the last update time (HH:MM:SS) marked with a clock-and-refresh-arrow icon

## Config

Ghostty-style plain-text config at `~/.config/wallmon/config`
(`key = value` lines, `#` comments, unknown keys ignored, all keys optional):

| Key | Meaning | Default |
| --- | --- | --- |
| `background` | Background color (`#RRGGBB`) — vary per machine | `#1F3A5F` |
| `foreground` | Text color | `#FFFFFF` |
| `accent` | Chart / bar color | `#4CC2FF` |
| `label` | Title text (default: the computer's name) | — |
| `show-tailscale-ip` | Show Tailscale IP (`true`/`false`) | `true` |
| `show-lan-ip` | Show LAN IP of en0 (`true`/`false`) | `true` |
| `position` | Screen corner of the dashboard panel (`top-left`/`top-right`/`bottom-left`/`bottom-right`) | `bottom-left` |

See `config.example` for a commented template.

## Build & install

Requires a Swift toolchain (the Xcode Command Line Tools are enough).

```sh
swiftc -O -o wallmon main.swift

mkdir -p ~/Library/Application\ Support/wallmon
cp wallmon ~/Library/Application\ Support/wallmon/
mkdir -p ~/.config/wallmon
cp config.example ~/.config/wallmon/config   # then edit to taste
```

Install the LaunchAgent: in `com.higarin.wallmon.plist`, replace every
`__HOME__` with your home directory (for example `/Users/yourname`), then:

```sh
cp com.higarin.wallmon.plist ~/Library/LaunchAgents/
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.higarin.wallmon.plist
```

The template's `StartInterval` is 10 seconds; raise it (for example to 60)
if you do not need updates that often.

To stop: `launchctl bootout gui/$(id -u) com.higarin.wallmon`
