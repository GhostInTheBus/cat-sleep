https://github.com/user-attachments/assets/f7cbbfda-8757-44b3-baf7-e44b009b6a11

# Cat Sleep

**Auto volume for your Mac.**

A macOS status bar app that raises the system volume when steady room noise rises (the A/C kicks on) and lowers it again when the noise drops. Built-in speakers and built-in mic only. macOS 14+, Apple Silicon.

## Why I made it

I built Cat Sleep when my son was born. We had an air conditioner that kept turning on and off. When it was on I couldn't hear, so I turned the volume up. When it shut off, everything was suddenly too loud, and I didn't want to disturb him. Now the Mac turns itself up and down.

If Cat Sleep is useful to you, you can [buy me a coffee](https://buymeacoffee.com/ghostinthebus).

## Download

Get `CatSleep-0.1.0.zip` from [Releases](https://github.com/GhostInTheBus/cat-sleep/releases), unzip it and move Cat Sleep to Applications. The app is not notarized by Apple, so macOS blocks the first launch: open System Settings, Privacy & Security, and click Open Anyway. Then allow the microphone.

## Build

```
./build.sh test      # logic checks, no audio needed
./build.sh           # build/Cat Sleep.app, ad hoc signed
./build.sh install   # also copy to /Applications (quits a running copy)
```

Needs only the Command Line Tools. Ad hoc signing means macOS may ask for microphone access again after a rebuild.

## Use

- Left click the ear: on/off. Filled = on, outline = off, dimmed = on but paused.
- Right click: Quit.
- Starts at login once it has been launched from /Applications.

## How it decides

1. Mic level (RMS, dBFS) five times a second. Audio is reduced to one number inside the tap and never stored.
2. Noise floor = 10th percentile of the last 10 seconds, so pauses in speech show the room underneath.
3. Home = the volume you set by hand. The floor heard at home is the reference.
4. Every 4 dB the floor moves from the reference earns one volume key step (1/16), up to 3 either way. A step boundary must be passed by 1 dB and hold for 3 seconds.
5. Moves are made in 1/64 increments over about 6 seconds. Then Cat Sleep waits 10 seconds and treats any floor change in that time as its own sound reaching the mic. A move never crosses home in one go: it stops there and listens again first.
6. Change the volume yourself and that becomes the new home.
7. Paused (mic released, volume back at home) when the output is not the built-in speakers, or the input is not the built-in mic. If Cat Sleep crashes or is force quit, the next launch puts the volume back at home unless you have changed it since.

## Tuning

```
open "/Applications/Cat Sleep.app" --args --debug
tail -f ~/Library/Logs/CatSleep.log
```

One line a second: mic dB, noise floor, delta from reference, steps, target, volume, phase.

```
defaults write com.ghostinthebus.catsleep dBPerStep -float 5     # default 4
defaults write com.ghostinthebus.catsleep hysteresis -float 1.5  # default 1
defaults write com.ghostinthebus.catsleep holdSeconds -float 4   # default 3
```

Relaunch to apply.

## Known limits

- The mic hears the speakers. Dense music with no gaps looks like room noise. The settle step stops a runaway, but accuracy with music is poor until phase 2.
- A quiet gap longer than about a second in whatever is playing can pull the floor down and lower the volume.
- The orange microphone indicator stays on while Cat Sleep is on.

## Phase 2 (planned)

- Core Audio process tap (macOS 14.2+) to measure what the Mac itself is playing.
- One-time 10 second calibration: noise at several volume levels, mic level against tap level, giving speaker-to-mic coupling per volume.
- Subtract the estimated own sound from the mic reading (power domain); hold when the two are within about 3 dB.
- `MicMonitor` hands levels to the controller through one callback, which is where the correction goes.

## Using it

Cat Sleep is free to use. The code is here so you can see what it does, and it stays mine: all rights reserved. Please don't copy it into other projects, resell it or publish your own version of it.
