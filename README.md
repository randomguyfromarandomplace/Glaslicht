# Glaslicht

Tilt your MacBook lid and watch a reflection of the keyboard shift across the bottom of the display. Tap a key and its reflection lights up, even while you type in another app.

Created by **Benjamin Laaber** · [@randomguyfromarandomplace](https://github.com/randomguyfromarandomplace)

![Glaslicht rendering a reflected keyboard at different lid angles with individual keys highlighted](docs/preview.gif)

*Rendered with Glaslicht’s drawing code using simulated lid angles and key presses.*

## Try it on your MacBook

You need a built-in display and the Xcode Command Line Tools (install with `xcode-select --install`). The build targets macOS 13 or later and uses Apple frameworks with no package dependencies.

```sh
git clone https://github.com/randomguyfromarandomplace/Glaslicht.git
cd Glaslicht
sh build.sh
open build/Glaslicht.app
```

Open the **keyboard icon** in the menu bar. Click through the reflection to use your apps normally. The menus are in German.

| Menu control | What it does |
| --- | --- |
| Winkel manuell wählen | Set the angle yourself. Glaslicht also uses the slider angle if your Mac does not expose a hinge reading. |
| Reflexionsstärke | Adjust how strongly the keyboard appears over the current window. |
| Augenhöhe über Scharnier | Change the simulated eye height to match your viewing position. |
| Gedrückte Tasten anzeigen | Toggle the brief highlight on each pressed key. |
| Reflexion aktiv | Pause or resume the overlay. |

## Permissions and appearance

**Input Monitoring** lets Glaslicht highlight physical key codes across apps. Highlight state lives in memory. Glaslicht does not save typed text or send key events over the network. The reflection works without this permission. A viewer can see highlighted keys during a screen share, so switch highlights off before typing anything private.

**Automation** is used to ask System Events to switch macOS to Dark Mode when Glaslicht starts in light appearance. You can decline the prompt. If allowed, Dark Mode stays on after quitting. Restore your preferred appearance in System Settings → Appearance.

## How it works

The Swift renderer builds a texture from the active keyboard layout, accounting for ANSI and ISO geometry. It projects horizontal strips of that texture onto a transparent, click-through AppKit panel. Lid angle and eye height determine the perspective. A softened copy adds the faint spread of light around the legends. On Macs with an accessible hinge sensor, IOKit supplies live angles.

## Credit and contributions

If you feature Glaslicht in a video, article, or project, a credit such as **“Glaslicht by Benjamin Laaber”** with a link to this repository helps people find the original. To report a layout or hinge issue, include your MacBook model, macOS version, keyboard layout, and whether manual angle mode works.

Released under the [MIT License](LICENSE).
