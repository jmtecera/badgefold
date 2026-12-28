<p align="center">
  <img src="docs/assets/badgefold.svg" width="96" height="96" alt="">
</p>

<h1 align="center">BadgeFold</h1>

<p align="center">
  Hide the app control badge in your Mac’s menu bar with one switch.
</p>

<p align="center">
  <a href="#install">Install</a> &nbsp;|&nbsp;
  <a href="#update">Update</a> &nbsp;|&nbsp;
  <a href="docs/guide.md#troubleshooting">Troubleshooting</a>
</p>

<p align="center">
  <img src="docs/assets/setup.png" width="340" alt="BadgeFold in light mode with the blue numbered badge visible in the menu bar preview.">
  &nbsp;
  <img src="docs/assets/window.png" width="340" alt="BadgeFold in dark mode with Hide App Control Badge on and the badge out of the preview.">
</p>

BadgeFold changes one menu bar preference. The setting stays in place when you close the window, and the app quits.

**Your apps keep their permissions.** Hiding the badge removes the visual warning when an app controls your Mac.

## Install

You need an Apple silicon Mac, macOS 27.3 or later, and [Homebrew](https://brew.sh). Paste this line into Terminal to install BadgeFold and open its window.

```sh
brew update && brew tap jmtecera/tools https://github.com/jmtecera/badgefold.git && brew trust --formula jmtecera/tools/badgefold && brew install badgefold && badgefold
```

Homebrew installs a prebuilt package. The trust command applies only to the BadgeFold formula. The app is ad hoc signed and hasn’t been notarized by Apple.

## Hide or show the badge

1. Turn on **Hide App Control Badge**.
2. Click **Allow** for the preselected menu bar settings folder. The menu bar briefly refreshes.
3. Once the setting is saved, close the window.

To bring the badge back, type `badgefold` in Terminal and turn off the switch.

## Update

If you’re upgrading to 0.8.0 from an earlier version, [check the one-time upgrade steps](docs/guide.md#upgrading) before running these commands. macOS may ask for additional approvals to restore your earlier settings.

```sh
brew update && brew upgrade badgefold && badgefold
```

## How it works

- **Access.** A fresh installation needs permission for one settings folder. [What BadgeFold reads and changes](docs/guide.md#permissions)
- **Small icon still visible?** If you turned off Live Activity manually, [turn it back on for those apps](docs/guide.md#if-a-small-icon-remains).
- **After a macOS update.** Apple may change this undocumented preference. BadgeFold verifies the saved setting. The preview illustrates the result without capturing your screen.

## Terminal

| Command | Result |
| --- | --- |
| `badgefold` | Open the Mac window |
| `badgefold hide` | Turn the switch on |
| `badgefold show` | Turn the switch off |
| `badgefold status` | Read the saved setting |
| `badgefold apps` | List apps macOS reports |
| `badgefold --tui` | Open the keyboard menu |

[Keyboard shortcuts and scripting](docs/guide.md#terminal-controls)

## Uninstall

**Turn the switch off first.** The preference can outlive the app. To restore the badge and remove the Homebrew package, run

```sh
badgefold show && brew uninstall badgefold
```

[User guide](docs/guide.md) | [Build from source](CONTRIBUTING.md#development) | [Report an issue](https://github.com/jmtecera/badgefold/issues/new) | [License](LICENSE)
