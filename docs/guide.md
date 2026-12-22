# BadgeFold guide

[Back to the README](../README.md)

## Installation

Use the [install instructions](../README.md#install) with Homebrew 7 or later. Homebrew checks the download against the SHA-256 value in the formula. A bottle is a prebuilt Homebrew package and carries no Apple notarization guarantee.

Look for `Pouring badgefold-…bottle.tar.gz` during installation. If Homebrew proposes a source build and you want to avoid installing developer tools, cancel and check for a matching release. Building from source requires Apple's Command Line Tools.

### Upgrading

Run `brew update` and `brew upgrade badgefold`. If **Reapply after unlock** was off, no further setup is needed.

- **From 0.6.0 or later:** Homebrew leaves the installed helper in place, so yours can still be an older one. Open the window with `badgefold --gui`. If **Update…** appears next to **Reapply after unlock**, click it, or [update the helper from Terminal](#updating-the-helper). If it doesn’t appear, there’s nothing else to do. Helper 1.0.1 fixes the small icon flashing during normal use.
- **From 0.5.3 or earlier:** Run `badgefold icon keep` once to migrate the old login item.

Run `badgefold status` and look for `Keep icon hidden: active`. If the status says `starting`, check again in a few seconds. If it says `needs access`, run `badgefold icon keep --prompt` to [renew access to the Control Center file](#permissions).

### Switching from an earlier preview

Run `type -a badgefold` and `brew list --versions badgefold` to identify older copies. If you installed the earlier local formula, uninstall it with `brew uninstall local/badgefold/badgefold` before installing the new formula. If you installed the old cask, use `brew uninstall --cask badgefold`. Remove a previous per-user copy from `~/.local/bin` only after confirming which version you want to keep. Upgrades use the same undo record.

## Terminal menu (TUI)

Run `badgefold` in an interactive terminal. The explicit `badgefold --tui` option requires a terminal and returns exit code **64** if the input or output is piped.

Use **↑ ↓** or **J** and **K** to move, **Return** to select, **Esc** to go back, **R** to reload and **Q** to quit. Set `NO_COLOR=1` for plain text.

- **Choose apps** lets you mark apps with **Space** and review them with **Return**. When all are muted, **View apps** shows the list.
- **Hide both** reviews the count and the small icon separately. If an approval is needed, the review screen says so. Press **Return** (or **P**) to continue, then click **Allow** in the macOS dialog. **Esc** cancels the remaining steps. **Undo** can restore completed changes.
- **Keep icon hidden** controls the [login helper](#keep-the-small-icon-hidden). When active, choose **Stop only** to keep the last setting or **Stop & restore icon** to restore the original setting.

## Mac window (GUI)

Run `badgefold --gui` to open the window. Until something is hidden, it offers **Hide Badge**, which hides the count and turns on the login helper for the small icon. Click **Options** for the three switches. If you used `make install`, you can also open `~/Applications/BadgeFold.app` in Finder. The **BadgeFold** menu includes **Refresh** (⌘R), **Restore Count Settings…** and **About BadgeFold**.

- **Hide blue count** mutes the System & App Protection Override Live Activity for the apps currently listed by macOS. A new app can bring the count back. Use the [shell commands](#shell-commands) to select individual apps.
- **Hide small icon** changes the fallback icon setting once for all apps. The switch represents the saved request. macOS may recreate the icon after unlock. Turning it off also stops the helper.
- **Reapply after unlock** enables the optional [login helper](#keep-the-small-icon-hidden) for the small icon only. Turning it off stops the helper and forgets its saved access. The last icon setting stays in place. If **Update…** appears next to the switch, [the installed helper is out of date](#updating-the-helper).

The window, terminal menu and shell commands share settings and undo history. Closing either interface leaves an enabled helper running. Press **⌘R** in the window or **R** in the terminal menu to see changes made elsewhere.

## Shell commands

| Command | Result |
| --- | --- |
| `badgefold status` | List apps, their IDs, saved preferences and the helper's status. |
| `badgefold hide` | Mute the count for current apps, or refresh an already muted count. |
| `badgefold show APP_ID` | Re-enable the count for the named app, even when it was already muted before BadgeFold. |
| `badgefold hide APP_ID` | Mute one app. Separate multiple IDs with spaces. |
| `badgefold icon hide` | Hide the small icon once for all apps. This does not enable the helper. |
| `badgefold icon keep --dry-run` | Check existing access without opening a dialog, starting the helper or changing settings. |
| `badgefold icon keep` | Start the login helper with existing access. The helper confirms access independently. |
| `badgefold icon keep --prompt` | Let macOS ask you to approve the Control Center file for the helper. The helper needs its own approval, even if Terminal already has access. |
| `badgefold icon stop` | Stop the helper and forget saved access without opening a dialog. Leave the last icon setting in place. |
| `badgefold restore` | Undo recorded changes to the blue count. |
| `badgefold icon restore` | Disable the helper, forget saved access and restore the original icon setting. |

Add `--dry-run` to preview a change without writing preferences, refreshing the menu bar or opening a dialog. When piped, `badgefold` alone prints read-only status. The commands in the table run without opening either interface.

## Keep the small icon hidden

The optional helper starts at login and reapplies the small icon setting when your Mac wakes or unlocks. This affects the small icon for **all apps**. Your blue count choices stay separate.

**Hiding the icon makes app control less visible.** Apps keep their permissions. Choose **Keep icon hidden** in the terminal menu, turn on **Reapply after unlock** in the window or run `badgefold icon keep` to use existing access. If you previously used `badgefold icon hide`, BadgeFold keeps the original undo record.

BadgeFold.app includes a separately signed copy of **BadgeFold Helper**. When you enable **Reapply after unlock**, BadgeFold copies it to `~/Library/Application Support/BadgeFold/BadgeFold Helper.app`. Look for **BadgeFold Helper** under **System Settings → General → Login Items → Background App Activity**. macOS may show a notification when you enable it.

The helper has its own version. Upgrading or reinstalling BadgeFold leaves the installed helper in place. Homebrew can remove old versions of the main app without breaking the helper’s login path.

### Updating the helper

When the installed helper is out of date, **Update…** appears next to **Reapply after unlock** in the window. Click it, confirm, then click **Allow** in the macOS dialog. Your icon setting and undo history stay the same. The update forgets the saved file approval, so macOS asks for the file again. If you cancel that dialog, the helper stays off until you turn on **Reapply after unlock**.

`badgefold status` also recommends the update. To do it from Terminal, run:

```sh
badgefold icon stop
badgefold icon keep --prompt
badgefold status
```

Run `badgefold status` to check the saved request and helper state. BadgeFold cannot see whether the icon is on screen.

| Status | What it means |
| --- | --- |
| Requested | BadgeFold recorded a request to hide the icon. This alone does not confirm that the helper is running. |
| Starting | Waiting for the helper to check its access and apply the setting. |
| Failed | The helper could not verify the setting. It can retry transient errors. |
| Active | The helper is running. The icon can still appear briefly while macOS rebuilds the menu bar. |
| Needs access | The helper paused. Choose **Renew access** or run `badgefold icon keep --prompt` to approve the Control Center file again. |
| Paused | The helper is not enforcing the setting. Check the status message and your Mac's Login Items settings before enabling it again. |

To turn it off and undo the icon change, run `badgefold icon restore`. If access has expired, retry with `badgefold icon restore --prompt`. To stop without changing the last saved setting, run `badgefold icon stop`. This needs no approval and keeps the undo record for later.

## Permissions

Opening BadgeFold does not request special access. For a change that needs permission, press **Return** on the terminal review screen, or click **Hide Badge**, **Review File…** or **Update** in the window. Check the preselected file in the macOS dialog and click **Allow** or **Cancel**. BadgeFold never asks for a folder, Full Disk Access, Accessibility control or Screen Recording.

In scripts, protected changes without access return exit code **77**. To allow a dialog for one command, run, for example, `badgefold hide --prompt`. Cancelling the dialog returns **130**. Only use `--prompt` with a local desktop session.

| Setting | Item requested if necessary |
| --- | --- |
| Hide blue count | `~/Library/Preferences/com.apple.universalaccess.plist` |
| Hide small icon and Reapply after unlock | `~/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist` |

BadgeFold doesn’t save access for one-time changes, but macOS may remember it for the app you started BadgeFold from, such as Terminal. **Reapply after unlock** can save a security-scoped bookmark for the Control Center file so the helper can use it again. Both `icon stop` and `icon restore` forget the bookmark.

If you approved a folder in an earlier version, BadgeFold tries to narrow that approval to the file. It also tries to refresh the bookmark if macOS replaces the file. If either step fails, the helper pauses without opening a dialog. Choose **Renew access** to approve the file. BadgeFold never falls back to asking for the folder.

## If the badge stays visible

- **Nothing changed after setup.** Open the window with `badgefold --gui` and click **Hide Badge** again. Click **Allow** in both macOS dialogs without choosing another file. Cancelling either one stops the setup.
- **Homebrew or BadgeFold asks for macOS 27.3.** Update in System Settings → General → Software Update, then install again.
- **macOS says it can’t verify BadgeFold.** This happens with a copy of the app that was sent to you or downloaded in a browser. Delete it and use the [install instructions](../README.md#install).
- **The count came back.** An app marked Enabled can trigger the count for all active apps, including ones marked Muted. Review new apps or refresh if all are muted.
- **The small icon flashes during normal use.** Helper 1.0.0 could briefly enable the icon when a menu bar process restarted. [Update the helper](#updating-the-helper) to 1.0.1 or later. Routine checks now leave a hidden icon alone and repair a missing entry directly. The icon can still appear briefly at login, wake or unlock.
- **The icon came back.** The one-time setting can reset after login. For ongoing use, [enable the helper](#keep-the-small-icon-hidden). If it is already enabled, check `badgefold status`. The setting is experimental. The icon can appear while macOS saves the preference, which may take several seconds.
- **The helper is paused after a reinstall.** Check that BadgeFold Helper is allowed under General → Login Items. If it is already allowed, wait for macOS to finish updating the registration and retry `badgefold icon keep`. You don't need to reset other login items.
- **macOS declined the change.** Go to System Settings → Privacy & Security → System & App Protection Override. Click ⓘ beside the app and change **Live Activity**. Apple's menu bar preferences are undocumented and may change across updates.
- **The terminal shows a different version.** Run `type -a badgefold` and `badgefold --version`. An older Homebrew install and a per-user install can coexist. The first one on PATH wins.

## Uninstall

**Stop the helper before uninstalling BadgeFold.** Run `badgefold icon stop` to leave the current icon setting in place, or `badgefold icon restore` to restore the previous setting. To undo changes to the blue count, run `badgefold restore` separately.

Keep `~/Library/Application Support/BadgeFold/restore.json` until you've restored your settings. It records the app IDs BadgeFold added to the opt-out list and the original icon setting. If you change the same setting separately, BadgeFold can't distinguish that edit from its own.

For Homebrew, run `brew uninstall badgefold`. To remove the tap as well, run `brew untap jmtecera/tools` if you have no other packages from it. For a source install, run `make uninstall` in the source folder.

**Already removed the main app?** Homebrew leaves the per-user helper in place. If you enabled it in 0.6.0 or later, you can still stop and remove it directly.

```sh
"$HOME/Library/Application Support/BadgeFold/BadgeFold Helper.app/Contents/MacOS/BadgeFoldHelper" icon stop
```

This removes the helper and its saved access, leaving your menu bar settings and undo record intact.
