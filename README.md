<p align="center">
  <img src="docs/assets/badgefold.svg" width="128" height="128" alt="BadgeFold Eclipse icon">
</p>

<h1 align="center">BadgeFold</h1>

<p align="center">
  <strong>Keep your favorite Mac utilities. Lose the blue badge.</strong><br>
  Choose which apps trigger the menu bar count, right from Terminal.
</p>

<p align="center">
  <a href="#homebrew"><strong>Install with Homebrew</strong></a> &nbsp;·&nbsp;
  <a href="https://github.com/jmtecera/badgefold/archive/refs/heads/main.zip">Download source</a> &nbsp;·&nbsp;
  <a href="docs/guide.md">Guide</a>
</p>

<p align="center">
  <img src="docs/assets/menu-bar.svg" width="792" alt="Illustration of the macOS menu bar with the blue count, the small icon alone, and both indicators hidden.">
</p>

BadgeFold gives you a quieter menu bar without Full Disk Access. Mute the count for a window manager or launcher, keep alerts for other apps, and undo your changes whenever you like. Nothing runs in the background.

## Homebrew

**Apple silicon · macOS 27.3 or later**

Homebrew installs a prebuilt package called a [bottle](https://docs.brew.sh/Bottles) on compatible Macs. No local Swift build or Xcode installation is needed when the bottle is available.

Add the tap once and trust only the BadgeFold formula.

```sh
brew tap jmtecera/tools https://github.com/jmtecera/badgefold.git
brew trust --formula jmtecera/tools/badgefold
brew install badgefold
```

Launch it with **`badgefold`**. To update later, run `brew upgrade badgefold`.

Prefer to build it yourself? [Download the source ZIP](https://github.com/jmtecera/badgefold/archive/refs/heads/main.zip) and follow the [build instructions](CONTRIBUTING.md#development). Source builds need Apple's Command Line Tools.

## In the terminal

Use **↑ ↓** to move, **Return** to select, **Esc** to go back and **Q** to quit. In **Choose apps**, mark apps with **Space**. Use **Undo** to restore recorded changes.

The menu stays in Terminal. When macOS needs access, press **P** to open the permission dialog or **Esc** to cancel. BadgeFold preselects the item. The small icon has a separate setting and may reappear after login.

**Hiding an indicator makes app control less visible.** Apps keep their [existing permissions](https://support.apple.com/en-us/149699).

### Prefer commands?

```sh
badgefold status
badgefold hide --dry-run
badgefold hide
```

Commands never open a file dialog by default. Add `--prompt` to a change command if you want to approve access.

[Permissions and undo](docs/guide.md) · [Build and test](CONTRIBUTING.md) · [Report an issue](https://github.com/jmtecera/badgefold/issues/new) · [MIT license](LICENSE)
