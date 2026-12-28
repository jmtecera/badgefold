<p align="center">
  <img src="docs/assets/badgefold.svg" width="96" height="96" alt="">
</p>
<h1 align="center">BadgeFold</h1>
<p align="center">One switch for the app control badge in your Mac’s menu bar.</p>
<p align="center">
  <img src="docs/assets/setup.png" width="340" alt="The preview shows a numbered blue badge beside Wi-Fi. Hide App Control Badge is off.">
  &nbsp;
  <img src="docs/assets/window.png" width="340" alt="The same menu bar without the badge. The switch is on and the setting is saved.">
</p>

**BadgeFold 0.8.0** changes one menu bar preference. Close the window and the app quits. There’s no login item, helper, or background monitor.

## Use it

1. Open **BadgeFold.app** and turn on **Hide App Control Badge**.
2. Click **Allow** for the preselected menu bar settings folder. The menu bar briefly refreshes.

That’s it. Turn the switch off to bring the badge back. **Apps keep their permissions. Hiding the badge removes the visual warning when an app controls your Mac.**

**Upgrading from an earlier BadgeFold?** The first change also undoes the old method. macOS may ask for up to two additional settings files. Leave each selection as it is and click **Allow**. Cancelling any prompt leaves the settings unchanged. [About the one-time upgrade](docs/guide.md#upgrading)

## Install

Requires an Apple silicon Mac with macOS 27.3 or later. With [Homebrew](https://brew.sh) installed, paste this into Terminal to install BadgeFold and open its window.

```sh
brew update && brew tap jmtecera/tools https://github.com/jmtecera/badgefold.git && brew trust --formula jmtecera/tools/badgefold && brew install badgefold && badgefold
```

To reopen the window, type `badgefold`. The trust command applies only to the BadgeFold formula. The prebuilt package is ad hoc signed and hasn’t been notarized by Apple.

### Update

**Using Reapply after unlock in 0.6.x?** Run `badgefold icon stop` with the old version first. This removes its login helper and keeps your undo history. [Already upgraded?](docs/guide.md#upgrading)

```sh
brew update && brew upgrade badgefold && badgefold
```

### Build from source

With Apple’s Command Line Tools installed, run these commands in the project directory.

```sh
make
open .build/BadgeFold.app
```

For a per-user installation in `~/Applications` and a command in `~/.local/bin`, use `make install`. Check `badgefold --version` if a different copy opens.

## How it works

If you previously disabled Live Activity yourself, a small icon can still appear. [How to fix it](docs/guide.md#if-a-small-icon-remains)

The setting is undocumented. BadgeFold verifies what macOS saved, but it cannot confirm what is on screen. A future macOS update could change the behavior.

## Terminal

| Command | Result |
| --- | --- |
| `badgefold` | Open the window |
| `badgefold hide` | Turn the switch on |
| `badgefold show` | Turn the switch off |
| `badgefold status` | Check the saved setting |
| `badgefold apps` | List apps macOS reports |
| `badgefold --tui` | Open the keyboard menu |

## Uninstall

**Turn the switch off first** or run `badgefold show`. Then run `brew uninstall badgefold` or `make uninstall` for a source install. The preference can outlive the app if you delete it first.

[Guide and troubleshooting](docs/guide.md) | [Build and test](CONTRIBUTING.md) | [Report an issue](https://github.com/jmtecera/badgefold/issues/new) | [License](LICENSE)
