# xdr-boost

Free and open-source XDR brightness booster for MacBook Pro. Like [Vivid](https://www.getvivid.app/), but free.

Unlocks the full brightness of your Liquid Retina XDR display beyond the standard SDR limit. Your MacBook Pro can go up to 1600 nits — this tool lets you use it.

## Features

- Boosts screen brightness beyond the standard 500 nit SDR limit using XDR hardware
- Colors keep their balance: the whole display is scaled evenly
- Not affected by switching Spaces, and screenshots look normal
- One menu bar slider: the first half is regular brightness, the second half goes beyond it up to 4x (XDR)
- Brightness keys continue past 100% into XDR
- Global keyboard shortcut (**Ctrl+Option+Cmd+V**) to toggle from anywhere
- Survives sleep/wake, lid close/open, and lock/unlock — brightness auto-restores
- Starts with XDR off — rebooting always gives you a normal screen
- Emergency kill switch (`xdr-boost --kill`) if anything goes wrong
- Single binary, no dependencies, a few hundred lines of Swift
- Launch agent for auto-start on login

## How it works

MacBook Pro displays can output up to 1600 nits, but macOS caps regular desktop content at ~500 nits. The extra brightness is reserved for HDR content.

xdr-boost scales the display's transfer table past 1.0 and keeps a 1×1 EDR (Extended Dynamic Range) window open so that macOS raises the backlight. The table applies after windows are composited. macOS restores it when the app exits, even after a crash.

## Requirements

- MacBook Pro with Liquid Retina XDR display (M1 Pro/Max or later)
- macOS 12.0+

## Install

```bash
git clone https://github.com/levelsio/xdr-boost.git
cd xdr-boost
make build
```

The binary will be at `.build/xdr-boost`.

### Install as an app

```bash
make install-app
```

This builds once and puts **XDR Boost** in `/Applications`; open it like any other app. To start it on login, add it in System Settings → General → Login Items.

### Install to PATH

```bash
sudo make install
```

### Start on login

```bash
sudo make install
make launch-agent
```

### Uninstall

```bash
make remove-agent
sudo make uninstall
```

## Usage

```bash
# Run with menu bar icon (the toggle turns on 2x boost)
xdr-boost

# Run with a custom boost level for the toggle
xdr-boost 3.0
```

Click the **☀** icon in your menu bar to:
- Set brightness with the slider: up to the middle tick is 0–100%, past it is XDR
- Toggle XDR brightness on/off
- Quit

### Brightness keys

The keys move the same scale as the slider. Holding brightness up stops at 100%; press it again to continue into XDR. Hold **Option+Shift** for finer steps.

While the app runs it remaps the brightness keys to F18/F19, so its own slider appears in place of the macOS brightness indicator. No permission is needed for this. The keys go back to macOS when the app quits. If the app crashes or is force-quit, open it again or restart the Mac to get them back.

If remapping fails, the app falls back to listening for the keys, which needs Input Monitoring (System Settings → Privacy & Security). The app is ad-hoc signed, so macOS may ask for the permission again after a rebuild.

Lowering brightness in Control Center turns XDR off. Auto-brightness can do the same if it dims the display noticeably.

Regular brightness uses the private DisplayServices framework, which a future macOS update could break.

### Keyboard shortcut

**Ctrl+Option+Cmd+V** — toggle XDR brightness on/off from anywhere, no need to find the menu bar icon.

### Emergency kill

If something goes wrong and you can't see your screen:

```bash
# From terminal (even blind-type it)
xdr-boost --kill

# Or just
pkill xdr-boost
```

The app always starts with XDR **off** — you have to manually turn it on. So rebooting will always give you a normal screen.

### Sleep, lid close, and lock screen

A common problem with XDR brightness apps is that closing your laptop or locking the screen kills the brightness boost, and it doesn't come back when you return. xdr-boost fixes this with a watchdog that automatically restores your brightness within a few seconds after:

- Closing and reopening the laptop lid
- Locking and unlocking the screen
- Sleep and wake
- Plugging/unplugging external displays

XDR stays on until you turn it off or lower the brightness.

## License

MIT
