# System wallpaper: how it works

```
WallpaperAgent (macOS) -> LoopscapeWallpaper.appex -> Loopscape.app
                          a context per surface:       a context per surface:
                          still + hosted layer        AVPlayerLayer + curtain
```

macOS asks a wallpaper extension for a layer tree (a remote `CAContext`) per *surface*: a space
on a display, the lock screen, the System Settings preview. The extension owns that context and
keeps the current still in it; the live picture is a second context, owned by the app and hosted
on top. So the app can quit or crash and the still remains, and the agent never notices.

A context can be hosted in one place only, hence one per surface. The players are the ones the
window mode uses: one per pack file, whatever number of displays show it, and one for a clip.

| File | Role |
|---|---|
| `App/SystemMode.swift` | The state machine: windows or surfaces, when to repair, when to give up; no I/O |
| `App/SystemWallpaper.swift` | The app's end: surfaces, the message port, the extension's exit |
| `App/WallpaperStore.swift` | Selects the extension in the system's wallpaper record, and restores it |
| `App/AppDelegate+System.swift` | Wires them together |
| `Extension/Surfaces.swift` | The extension's end: contexts, the still, reattaching to the app |
| `Extension/Handler.swift`, `Main.swift` | The private XPC protocol macOS speaks |

## Talking to the app

The app has no Apple team id, so there is no App Group. The app serves a
`CFMessagePort`; the sandboxed extension reaches it through a `mach-lookup` exception. Darwin
notifications tell the extension that the app is back or the still has changed, and tell the app,
when it runs with the mode off, that macOS has just put the extension on screen. If the wallpaper
record agrees, the user has chosen the tile in System Settings and the mode is switched on.

## Constraints

- `setDesktopImageURL` must not be called in this mode: it replaces the extension.
- Re-registering the app bundle (a build, an update) makes macOS kill the extension, and the
  agent does not start it again. `SystemMode` notices the missing surfaces and restarts the agent.
- Surfaces released while the extension lives mean another wallpaper was chosen; surfaces lost
  with the extension's process mean a fault. Only the second is repaired.
- macOS may load the extension from any registered copy of the app, not the one in `/Applications`.
  When a change to the extension seems to do nothing, check with
  `pluginkit -mAvvD | grep -A3 com.aklimoff.loopscape.wallpaper` and unregister the others with
  `pluginkit -r <path>`.
- The wallpaper record's format is undocumented. Only its `Content` dictionaries are replaced.
