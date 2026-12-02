# Device flows

Scripted runs of the real app on a real device, with [Maestro](https://maestro.dev): start the
app, move around with the remote or by touch, play something, come back. They catch what the
widget tests can't: the installed build, the real Plex server, the real player.

| Flow | What it does |
| --- | --- |
| `tv/01-home.yaml` | Starts the app and waits for Home |
| `tv/02-dpad.yaml` | Rows, a title page and back, the sidebar, Settings |
| `tv/03-play.yaml` | Plays the spotlight title, pauses, leaves the player |
| `tv/04-nav-sidebar.yaml` | Every sidebar item opens its page; Back returns to Home on Play |
| `tv/05-nav-libraries.yaml` | Every library, its first title, and back twice |
| `tv/06-nav-settings.yaml` | Every Settings section; Back from inside a section |
| `tv/07-nav-title.yaml` | Cast, a person page, episodes, and focus coming back to where it was |
| `tv/08-title-banner.yaml` | A title page's banner with the remote: down to the cast and back up |
| `phone/01-home.yaml` | Home, the bottom bar, scrolling to the rows |
| `phone/02-library-search.yaml` | The library sheet, a library, search |
| `phone/03-play.yaml` | Plays the spotlight title and leaves the player |
| `phone/04-nav-tabs.yaml` | Every bottom tab |
| `phone/05-nav-more.yaml` | Every entry in the More menu |
| `phone/06-nav-libraries.yaml` | Every library, its first title, and back |
| `phone/07-nav-settings.yaml` | Every Settings section |
| `phone/08-nav-title.yaml` | Search to a title, a cast member, a season, and back each time |
| `phone/09-nav-back.yaml` | Android Back from every top-level page |

The navigation flows open things and come back; they don't change settings, switch profile,
mark anything watched or start playback. Flows whose name the server decides (libraries) take
the names from `env` at the top of the flow, and the TV sidebar flows count rows the same way:
adjust those for a server with other libraries.

The flows don't sign in (a plex.tv/link code can't be typed by a script): the app on the device
must already be signed in. They find things by the words on screen, so a renamed button needs
its flow updated. Maestro doesn't judge layout: look through the screenshots for cramped or
cut-off text.

## Running

With Maestro installed and the device reachable through adb:

```
tools\device-flows.ps1 -Device <ip:port or serial> -Suite tv
tools\device-flows.ps1 -Device <serial> -Suite phone
```

The script connects adb, runs the suite, and writes a report and the screenshots to
`dist\device-flows\<time>\`. `-Lock <file>` makes it wait for and hold a lock file, for a
device that several people (or sessions) share. The phone suite runs in portrait and in
landscape (`-Orientation portrait|landscape|both`, both by default) and puts the phone's rotation
setting back afterwards. `-Maestro <path>` (or the `MAESTRO_BIN` environment variable) says where
Maestro is when it isn't on PATH.

One flow by hand: `maestro --device <serial> test .maestro/tv/02-dpad.yaml`.
