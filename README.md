<img src="docs/assets/badgefold.svg" width="88" align="right" alt="">

# BadgeFold

Hide the blue **System & App Protection Override** badge in your Mac’s menu bar. BadgeFold saves your choice and quits when you close the window. Nothing runs in the background.

[Install](#install) · [Still seeing a white icon?](#still-seeing-a-white-icon) · [Update](#update) · [Uninstall](#uninstall)

![The same menu bar with the blue badge, with only the small white icon, and with both hidden.](docs/assets/menu-bar.svg)

**Your apps keep their permissions.** You lose the visual warning when an app controls your Mac.

## Install

On an **Apple silicon Mac** with **macOS 27.3 or later** and [Homebrew](https://brew.sh), paste this block into Terminal.

```sh
brew update && \
  brew tap jmtecera/tools https://github.com/jmtecera/badgefold.git && \
  brew trust --formula jmtecera/tools/badgefold && \
  brew install badgefold && \
  badgefold
```

Homebrew installs the prebuilt app and opens it. `brew trust` applies only to the BadgeFold formula. The app is ad hoc signed and hasn’t been notarized by Apple.

## Hide the badge

1. Turn on **Hide App Control Badge**.
2. Click **Allow** for the preselected menu bar settings folder. The menu bar briefly refreshes.
3. Once the switch is on, close the window.

To bring the badge back, run `badgefold` in Terminal and turn the switch off.

<details>
<summary>See the window before and after setup</summary>

<p align="center">
  <img src="docs/assets/setup.png" width="340" alt="Before setup, the switch is off and the preview shows a blue badge.">
  <img src="docs/assets/window.png" width="340" alt="After setup, the switch is on and the preview shows the menu bar without the badge.">
</p>

</details>

## Still seeing a white icon?

Keep **Hide App Control Badge** switched on. When an app’s Live Activity is off, macOS can replace the blue badge with a small white icon.

1. Click **Show Apps** in BadgeFold if available. Otherwise, click the white icon to see which apps to check.
2. Open **System Settings → Privacy & Security → System & App Protection Override**.
3. Click **ⓘ** beside each affected app and turn on **Live Activity**. Leave its permissions unchanged.
4. Return to BadgeFold. It checks again automatically. Press **⌘R** to refresh at any time.

[More troubleshooting](docs/guide.md#troubleshooting) · [What BadgeFold can access](docs/guide.md#permissions)

## Terminal

<details>
<summary>Commands and keyboard menu</summary>

| Command | What it does |
| --- | --- |
| `badgefold` | Open the window |
| `badgefold hide` | Hide the badge |
| `badgefold show` | Restore the badge |
| `badgefold status` | Read the saved setting without prompting |
| `badgefold apps` | List apps macOS reports |
| `badgefold --tui` | Open the keyboard menu |

Use `badgefold hide --dry-run` to preview a change. [Scripting and exit codes](docs/guide.md#terminal-controls)

</details>

## Update

**Coming from 0.6.x?** If you enabled **Reapply after unlock**, run `badgefold icon stop` before upgrading. [Check the one-time upgrade steps](docs/guide.md#upgrading).

```sh
brew update && brew upgrade badgefold && badgefold
```

## Uninstall

Restore the badge first. Removing the app alone leaves the setting in place.

```sh
badgefold show && brew uninstall badgefold
```

## How it works

BadgeFold 0.8.1 can identify affected apps when macOS already allows it to read the Live Activity list. It never asks for access to that file or changes Live Activity for you, even during upgrades.

[User guide](docs/guide.md) · [Build from source](CONTRIBUTING.md#development) · [Report an issue](https://github.com/jmtecera/badgefold/issues/new) · [MIT license](LICENSE)
