<p align="center">
  <img src="docs/notchmac/logo.gif" width="128" alt="notchmac logo: the Claude critter under a notch" />
</p>

<h1 align="center">notchmac</h1>

<p align="center">
  Your MacBook's notch as a dashboard: system stats, Claude Code activity, a Pomodoro timer, a mini game,
  clipboard history, and a pixel critter that reacts to all of it.<br />
  <a href="README.id.md">Bahasa Indonesia</a>
</p>

<p align="center">
  <img src="docs/notchmac/tab-stats.png" width="700" alt="notchmac open on the Stats tab" />
</p>

notchmac is built on [Boring Notch](https://github.com/TheBoredTeam/boring.notch), which already turns
the notch into a music player, calendar and file shelf. notchmac keeps all of that and adds five
tabs, a mascot, meeting and weather extras. The original README is in
[docs/BORING_NOTCH_README.md](docs/BORING_NOTCH_README.md).

## The closed notch

The critter lives in the notch's right ear; the Pomodoro ring takes the left ear when a timer runs.
Neither makes the notch wider than Boring Notch's own face, so menu bar icons stay visible.

| | |
| --- | --- |
| <img src="docs/notchmac/pill-idle.png" width="300" /> | **Idle.** Blinks and follows your cursor with its eyes. |
| <img src="docs/notchmac/pill-working.png" width="300" /> | **Claude Code is working.** Types away with "thinking" dots. |
| <img src="docs/notchmac/pill-needs-you.png" width="300" /> | **Claude needs you.** Raises its hand and the notch edge pulses orange while a session waits for your permission or answer. |
| <img src="docs/notchmac/pill-focus.png" width="300" /> | **Pomodoro running.** Minutes left on the left, the critter reads a book. |
| <img src="docs/notchmac/pill-lyrics.png" width="300" /> | **Music playing.** The current lyric line sits under the notch, in time with the song. |

The menu bar icon is the same critter, animated with its live mood (it types while Claude works,
naps when things are quiet). It also animates in the Dock while Settings is open.

<img src="docs/notchmac/menubar.gif" width="320" alt="Animated menu bar icon" />

## Tabs

The header also shows the **weather** (Open-Meteo, from your approximate location) next to settings
and battery.

### Home (from Boring Notch, extended)

Music player and calendar. Events with a Zoom, Google Meet, Teams, Webex, Slack huddle, Whereby or
Jitsi link get a **Join** button (blue before it starts, green while it's on), and the critter rings
a bell one minute before a meeting.

<img src="docs/notchmac/tab-music.png" width="700" alt="Music player with synced lyrics" />

- **Lyrics**: the current line, synced to the song (from [LRCLIB](https://lrclib.net)). The 💬 button,
  a right-click on the notch, or Settings → Media shows and hides them.
- **Album details**: hover the cover and it lifts, catches the light, then flips to show the album,
  year, genre, track number and label (from the iTunes Search API).

<img src="docs/notchmac/album-details.png" width="700" alt="Hovering the cover flips it to the album details" />

### Stats

<img src="docs/notchmac/tab-stats.png" width="700" alt="Stats tab" />

- **Battery**: percent, charging power, charger wattage, max capacity, cycle count, and how warm
  the Mac is (chip and battery temperature, see below)
- **CPU / GPU**: load with a 60-second graph, chip name, GPU core count
- **RAM / Disk**: memory in use and free disk space
- **Net**: live download / upload and a **speed test** using Apple's built-in `networkQuality`
  (Apple's servers, about 20 s, only when you click it)

#### Temperature

The Battery card says whether your Mac is running cool or hot: the chip's temperature and a label
in the corner, and on battery the chip and battery-pack temperatures in the rows below.

<img src="docs/notchmac/temp-states.png" width="700" alt="Battery card when cool, warm, hot and critical" />

| State | When | What it does |
|---|---|---|
| **Cool** | chip under 60 °C | Blue snowflake thermometer, calm card. |
| **Warm** | 60 to 79 °C (battery pack 40 °C+) | Amber. Heat drifts up slowly from the bottom and the temperatures breathe. |
| **Hot** | 80 to 94 °C (battery pack 45 °C+) | Orange. The thermometer shakes, the card edge glows and heat rises faster. |
| **Critical** | 95 °C+ | Red. Glows like a heartbeat and the heat rushes up. |

<img src="docs/notchmac/temp-hot.gif" width="260" alt="The Battery card while hot: heat rising and the edge glowing" />

The label also goes up when macOS itself reports thermal pressure (it is throttling), whatever the
numbers say. Temperatures are read from the Mac's own sensors with no admin rights; if a Mac
doesn't expose them, the card falls back to macOS's thermal state alone.

### Claude

<img src="docs/notchmac/tab-claude.png" width="700" alt="Claude tab" />

- Claude Code sessions (CLI and the Claude app's Code tab): **running**, **needs you** (with
  Claude Code's own reason) or **idle**, the model, and how much of the context window is left.
  The 200K / 1M limit follows your Claude Code settings.
- **Click a card** to open the session: Claude app sessions open in the app's Code tab; CLI
  sessions bring their Terminal / VS Code window to the front.
- A **Claude app** card shows whether the app is open or in use (chat tokens are stored on
  Anthropic's servers, not on your Mac, so they can't be shown).

### Focus

<img src="docs/notchmac/tab-focus.png" width="700" alt="Focus tab" />

Pomodoro: 25 minutes of focus, 5-minute breaks, a 15-minute break every fourth round (lengths in
Settings). A finished focus round starts its break by itself; the timer keeps counting while the
app is closed.

### Play

<img src="docs/notchmac/tab-game.png" width="700" alt="Claude Run" />

**Claude Run**: jump over the bugs with a click, <kbd>Space</kbd> or <kbd>↑</kbd>. It speeds up the
longer you last; stacked and flying bugs come later. Your best score is kept.

### Clip

<img src="docs/notchmac/tab-clip.png" width="700" alt="Clipboard history and to-do" />

The last 10 texts you copied (click to copy again) and a quick to-do list. Everything stays on
your Mac; copies that password managers mark as secret are never recorded.

## The critter

<img src="docs/notchmac/mascot-moods.png" width="700" alt="Mascot moods" />

| When | It… |
| --- | --- |
| Claude Code is working / finishes | types / jumps with sparkles |
| Claude waits for your permission or answer | raises its hand with a "?" |
| A running session's context is almost full | looks stuffed, with a full red gauge |
| A Pomodoro focus round runs | reads a book |
| A meeting starts in a minute | rings a bell |
| CPU busy / battery low | sweats / looks tired |
| Charger plugged in / battery full | hops with hearts / shows a full battery |
| Headphones connected | grooves with headphones on |
| Mac wakes up | waves |
| Volume at max / muted | covers its ears / shushes |
| You wiggle the cursor next to it | giggles |
| Nothing happens for 90 seconds | falls asleep (and wakes when your cursor comes close) |

<img src="docs/notchmac/mascot-extras.png" width="700" alt="Seasonal hats, time of day and level accessories" />

It wears a Santa hat in December and a party hat at New Year, drinks coffee in the morning, yawns
late at night and holds an umbrella when it rains. It earns XP (+2 per finished Claude task, +5 per
Pomodoro round, +3 per Claude Run record) and unlocks a bow tie (Lv 3), sunglasses (Lv 5) and a crown
(Lv 10).

## Settings

Settings → General has a switch for every tab and for the critter, critter sounds, weather and the
Pomodoro lengths, and shows the critter's level.

## Build

Requires Xcode. From the repository root:

```bash
xcodebuild -project boringNotch.xcodeproj -scheme boringNotch -configuration Release build
```

Or open `boringNotch.xcodeproj` and run the `boringNotch` scheme. The app is called **notchmac**.

## Data and privacy

- Claude activity is read from Claude Code's own files in `~/.claude` (transcripts and live session
  status) and `~/Library/Application Support/Claude/claude-code-sessions`. Nothing is sent anywhere.
- Clipboard history and to-dos are stored locally (UserDefaults).
- Weather sends coordinates rounded to about 1 km to Open-Meteo; the speed test talks to Apple's
  servers only when you click it.
- Lyrics and album details send the playing song's title, artist and album to LRCLIB and Apple's
  iTunes Search API. Turn lyrics off to stop the LRCLIB lookups.

## Credits

Built on [Boring Notch](https://github.com/TheBoredTeam/boring.notch) by TheBoredTeam, licensed
under the [GNU GPL v3](LICENSE); notchmac is under the same license. Not affiliated with or endorsed by
Anthropic; "Claude" and "Claude Code" are Anthropic trademarks, and the critter is fan art of the
Claude Code mascot. Screenshots use sample data for the Stats, Claude and Clip tabs.

There's also a Windows version: [notchwin](https://github.com/denisans/notchwin).
