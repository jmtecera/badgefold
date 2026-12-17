<p align="center">
  <img src="docs/assets/badgefold.svg" width="128" height="128" alt="BadgeFold Eclipse icon">
</p>

<h1 align="center">BadgeFold</h1>

<p align="center">
  <strong>Keep your favorite Mac utilities. Lose the blue badge.</strong><br>
  Hide the blue count and the small menu bar icon from Terminal or a compact Mac window.
</p>

<p align="center">
  <a href="#homebrew"><strong>Install with Homebrew</strong></a> &nbsp;·&nbsp;
  <a href="#permissions">Permissions</a> &nbsp;·&nbsp;
  <a href="https://github.com/jmtecera/badgefold/archive/refs/heads/main.zip">Download source</a> &nbsp;·&nbsp;
  <a href="docs/guide.md">Guide</a>
</p>

<p align="center">
  <img src="docs/assets/menu-bar.svg" width="792" alt="Illustration of three Mac menu bar states. The blue count is visible by default, a small white icon remains when the count is hidden, and both can be hidden.">
</p>

When a Mac utility controls another app, macOS can show a blue count in the menu bar. BadgeFold lets you hide the count for selected apps, keep the small icon as a reminder, or hide both. Nothing runs in the background by default.

## Homebrew

**Apple silicon · macOS 27.3 or later**

Homebrew installs a prebuilt package called a [bottle](https://docs.brew.sh/Bottles) on compatible Macs. No local Swift build or Xcode installation is needed when the bottle is available.

Add the tap once and trust only the BadgeFold formula.

```sh
brew tap jmtecera/tools https://github.com/jmtecera/badgefold.git
brew trust --formula jmtecera/tools/badgefold
brew install badgefold
```

Run **`badgefold`** for the terminal menu or **`badgefold --gui`** for the Mac window. To update later, run `brew upgrade badgefold`.

**Upgrading to 0.6.1?** If you used **Reapply after unlock** in 0.6.0, turn it off and back on once in the updated app to install the fix for the small icon flashing during normal use. You may need to approve the Control Center file again. If the helper was off, there’s nothing else to do. [Terminal steps and upgrades from earlier versions](docs/guide.md#upgrading-to-061)

Starting with 0.6.0, the [optional helper](docs/guide.md#keep-the-small-icon-hidden) runs from a fixed location in your Library so Homebrew can clean up older versions without removing it. **Run `badgefold icon stop` before `brew uninstall badgefold`.** [Already uninstalled?](docs/guide.md#uninstall)

## Terminal menu (TUI)

```sh
badgefold
```

<p align="center">
  <img src="docs/assets/terminal.png" width="420" alt="BadgeFold in Terminal with all five apps muted and Keep icon hidden active.">
</p>

Use **↑ ↓** to move, **Return** to select, **Esc** to go back and **Q** to quit. In **Choose apps**, press **Space** to mark individual apps. Press **R** to reload settings or choose **Undo** to restore saved changes.

Choose **Keep icon hidden** to reapply the setting after unlock. If macOS needs file access, press **P** on the review screen to open the permission dialog or **Esc** to cancel.

The menu is the default in an interactive terminal. You can also request it explicitly with `badgefold --tui`.

## Optional Mac window (GUI)

```sh
badgefold --gui
```

<p align="center">
  <img src="docs/assets/window.png" width="320" alt="BadgeFold window with switches for Hide blue count, Hide small icon and Reapply after unlock.">
</p>

The window shares settings and undo history with the terminal menu. If you used `make install`, you can also open `~/Applications/BadgeFold.app` in Finder.

- **Hide blue count** mutes the count for the apps macOS currently lists.
- **Hide small icon** applies the setting once. The icon may return after unlock.
- **Reapply after unlock** starts a login helper for the small icon. Turning it off stops the helper and leaves the last setting in place.

Press **⌘R** to refresh. Closing the window leaves an enabled helper running.

## Permissions

**BadgeFold never asks for Full Disk Access, folder access, Accessibility control or Screen Recording.** Opening the menu or window requires no approval. If macOS protects a setting, press **P** on the terminal review screen or choose **Review File…** in the window. BadgeFold preselects the file in the macOS dialog.

| Setting | File macOS may ask you to approve | Saved file access |
| --- | --- | --- |
| Blue count | `com.apple.universalaccess.plist` | None |
| Small icon, one change | `group.com.apple.controlcenter.plist` | None |
| Reapply after unlock | The same Control Center file | Until you stop the helper |

The optional helper can reuse your approval across logins with an [Apple security-scoped bookmark](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox). If macOS replaces the file, BadgeFold tries to refresh the bookmark. **You may need to approve the file again.** If the helper loses access, it pauses without opening a dialog.

To resume, choose **Renew Access** in the window, select **Keep icon hidden → Renew access** in Terminal, or run `badgefold icon keep --prompt`. Turn off **Reapply after unlock** or run `badgefold icon stop` to forget the approval. [See the file paths and undo options](docs/guide.md#permissions).

**Hiding an indicator makes app control less visible.** Apps keep their [existing permissions](https://support.apple.com/en-us/149699).

## Shell commands

```sh
badgefold status
badgefold hide --dry-run
badgefold hide
```

Use `badgefold hide APP_ID` to mute individual apps. Change commands open a permission dialog only if you pass `--prompt`. When piped, `badgefold` alone prints status without making changes.

[User guide](docs/guide.md) · [Build and test](CONTRIBUTING.md) · [Report an issue](https://github.com/jmtecera/badgefold/issues/new) · [MIT license](LICENSE)
