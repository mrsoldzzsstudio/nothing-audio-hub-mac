NOTHING AUDIO HUB for macOS — v1.0.0
by MRSOLDZ.STUDIO

========================================================================
REQUIREMENTS
========================================================================
- Apple Silicon Mac (arm64)
- macOS 14.4 or later (required for Core Audio Process Taps; no virtual
  audio driver is installed or required)

========================================================================
INSTALL
========================================================================
1. Unzip NOTHING-AUDIO-HUB-macOS-v1.0.0.zip.
2. Drag "Nothing Audio Hub.app" into your /Applications folder.
   (Moving the app to /Applications is recommended and is required by
   macOS if you plan to enable "Launch at Login".)

========================================================================
FIRST LAUNCH ("OPEN ANYWAY")
========================================================================
This community release is ad-hoc signed and is not notarized with an
Apple Developer ID. On first launch, macOS Gatekeeper may block the app:

1. Double-click "Nothing Audio Hub.app" in /Applications.
2. When macOS warns that the app cannot be verified, click "Done" (or
   "Cancel").
3. Open System Settings -> Privacy & Security.
4. Scroll to the Security section and click "Open Anyway" next to
   Nothing Audio Hub.
5. Click "Open" and authenticate when prompted.

Nothing Audio Hub runs strictly in the menu bar (no Dock icon). Look for
the headphone icon in the top-right macOS menu bar and click it to open
the control popover. Right-click the icon for quick actions.

========================================================================
PERMISSIONS (BLUETOOTH & SYSTEM AUDIO RECORDING)
========================================================================
Nothing Audio Hub requests two macOS permissions:

1. Bluetooth
   - Prompted on first launch so the app can read battery level and
     firmware, and control ANC, Transparency, Wear Detect, and Low
     Latency over Bluetooth RFCOMM.
   - If you previously denied access, re-enable Nothing Audio Hub under:
     System Settings -> Privacy & Security -> Bluetooth

2. System Audio Recording Only
   - Prompted the first time you turn "System EQ" on.
   - Required by macOS to attach an Apple Core Audio Process Tap to your
     audio output for real-time 8-band parametric EQ.
   - If denied, enable Nothing Audio Hub under:
     System Settings -> Privacy & Security ->
     Screen & System Audio Recording -> System Audio Recording Only
     (Quit and reopen the app if macOS asks.)

========================================================================
WHY THE PURPLE RECORDING INDICATOR APPEARS
========================================================================
Whenever System EQ is enabled and actively processing audio through your
Nothing headphones, macOS automatically displays a purple audio-capture
indicator in the menu bar / Control Center.

This indicator is enforced by macOS for every app using Apple's official
Core Audio Process Tap API. Nothing Audio Hub processes system audio
strictly locally in memory on your Mac to apply the 8-band parametric
EQ; it does not record, save, transmit, or access your microphone. The
purple indicator disappears as soon as System EQ is turned off or audio
output switches away from your Nothing device.

========================================================================
DEVICE SUPPORT & HARDWARE TESTING STATUS
========================================================================
- Nothing Headphone (1) — TESTED ON MACOS
  Includes 6 built-in presets (including 06 GAME, MRSOLDZ.STUDIO's own
  tuning based on the HARMAN (1) preset).

  Verified by hand on real hardware (Apple Silicon Mac running macOS):
  * Bluetooth RFCOMM controls: battery, firmware, ANC / Transparency /
    Off, ANC levels (High / Mid / Low / Adaptive), Wear Detect, and
    Low Latency.
  * Core Audio Process Tap 8-band system EQ.
  * YouTube lip sync.
  * Headphone power off/on.
  * Mac sleep/wake.
  * Voice call handling.

  Included, not formally tested:
  * Equalizer APO .txt export.
  * Custom user presets (save, load, delete).
  * Launch at Login.
  * Continuous 30+ minute listening sessions (while EQ is active,
    30-second DSP stability counters — underruns, overruns, trims, and
    ring fill — are logged to ~/Library/Logs/NothingAudioHub/log.txt).

  Note: In USB-C audio mode on Headphone (1), Bluetooth hardware
  controls are inactive on the headphone while macOS system EQ can
  still run.

- Nothing Headphone (1) Pro — BETA (NOT TESTED ON REAL HARDWARE)
  Stock response baseline, 5 built-in presets, and RFCOMM/BLE/
  Flat-EQ-switch protocol handling are implemented and unit-tested,
  but have not yet been tested on physical Headphone (1) Pro hardware
  on macOS.

- Nothing Ear (3) — UNTESTED (NOT TESTED ON REAL HARDWARE)
  Stock response baseline, 5 built-in presets, and RFCOMM protocol
  handling are implemented and unit-tested, but have not yet been
  tested on physical Ear (3) hardware on macOS.

========================================================================
UNINSTALL
========================================================================
1. If "Launch at Login" is checked, uncheck it in the popover footer
   (or remove Nothing Audio Hub in System Settings -> General ->
   Login Items & Extensions).
2. Click "Quit" in the popover (or right-click the menu bar icon ->
   Quit Nothing Audio Hub).
3. Move "Nothing Audio Hub.app" from /Applications to the Trash.
4. Optionally delete local preferences, custom presets, and logs:
   - ~/Library/Application Support/MRSOLDZ.STUDIO/NothingAudioHub/
   - ~/Library/Logs/NothingAudioHub/
   - ~/Library/Preferences/studio.mrsoldz.nothing-audio-hub.plist

========================================================================
UNOFFICIAL APP DISCLAIMER
========================================================================
NOTHING AUDIO HUB is a free, unofficial independent community project by
MRSOLDZ.STUDIO. It is not affiliated with, endorsed by, or sponsored by
Nothing Technology Limited. "Nothing", "Headphone (1)", "Headphone (1)
Pro", and "Ear (3)" are trademarks of their respective owners.

Stock response baselines and built-in presets come from the project's
acoustic profiles (with stock response baselines derived from SoundGuys
B&K 5128 measurements). 06 GAME is MRSOLDZ.STUDIO's own tuning based on
the HARMAN (1) preset. Diagnostic logs intentionally exclude Bluetooth
MAC addresses and local user paths.

========================================================================
SUPPORT
========================================================================
If you find Nothing Audio Hub useful, you can support MRSOLDZ.STUDIO at:
https://buymeacoffee.com/mrsoldzstudio
