# BadgeFold on macOS

[Install](../README.md#install) | [Upgrading](#upgrading) | [Troubleshooting](#troubleshooting) | [Uninstall](#uninstall)

Open **BadgeFold.app** and turn on **Hide App Control Badge**. Click **Allow** for the selected folder. The switch turns on once macOS saves the change. You can close the window. BadgeFold quits and leaves no helper running.

To see the badge again, reopen BadgeFold and turn off the switch. If no app is using System & App Protection Override, there may be nothing to see yet.

**The badge warns you when an app controls your Mac.** Hiding it does not limit what apps can do. Review access under **System Settings → Privacy & Security → System & App Protection Override**.

## Upgrading

**From 0.8.0**, run `brew update && brew upgrade badgefold && badgefold`. Your switch keeps its setting. If a white icon remains, click **Show Apps** when available and [check Live Activity](#if-a-small-icon-remains).

**From earlier versions**, you may need to restore the small icon setting and turn Live Activity back on for apps that BadgeFold muted.

**Before upgrading from 0.6.x**, if you enabled **Reapply after unlock**, run `badgefold icon stop` while the old version is installed. It removes the old helper without changing your menu bar settings or undo history. If you already upgraded, use the Login Items instructions below.

For Homebrew, run `brew update && brew upgrade badgefold`. Type `badgefold` to open the new window.

1. Quit any earlier copy of BadgeFold. Open the new one.
2. Turn the switch on. If you only want to undo your old installation, choose **BadgeFold → Restore Badge** instead.
3. Approve the selected menu bar settings folder. macOS may also ask for the Control Center file to restore the old small icon setting.
4. [Turn Live Activity back on](#if-a-small-icon-remains) for apps the old version muted. This also applies if you chose **Restore Badge**.

BadgeFold collects the approvals before changing settings. Cancelling a prompt stops the operation. It uses the old undo record to restore the Control Center entry and keeps a backup of that record. It does not run the old helper or reuse the helper’s file approvals.

If an earlier login job is still active, switch off **BadgeFold Helper** in **System Settings → General → Login Items & Extensions** before continuing. Don’t open an older build afterward, as it may start the job again. If you previously gave the helper Full Disk Access, you can revoke it under **Privacy & Security → Full Disk Access**.

## What the switch does

The numbered badge is a Live Activity. Disabling Live Activity app by app can leave a small icon in its place. BadgeFold hides the badge in the menu bar and leaves each app’s Live Activity setting unchanged.

The app adds or removes the app control indicator’s identifier in the menu bar’s list of hidden activities. It preserves other entries. When hiding an existing badge or completing migration, it asks macOS to relaunch MenuBarAgent and Control Center for your account. The menu bar and volume or brightness controls may briefly disappear.

The window is a preview. It uses the system’s default wallpaper, local time and, on laptops, battery information. The badge number is illustrative. It doesn’t capture your screen or inspect your personal desktop wallpaper.

### Permissions

The normal prompt selects `~/Library/Group Containers/com.apple.MenuBar/Library/Preferences`. Access covers this folder. BadgeFold uses the menu bar preferences file inside it and saves a security-scoped bookmark for future changes.

BadgeFold 0.8.1 checks Live Activity choices only when `~/Library/Preferences/com.apple.universalaccess.plist` is already readable. It never asks you to select that file or writes to it, even during an upgrade.

During an upgrade only, restoring the small icon setting may require separate permission for `~/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist`.

No Full Disk Access, Screen Recording, or permission to control other apps is required. If a saved approval stops working, the next change can ask for that item again.

## Troubleshooting

### If a small icon remains

If you want to hide the badge, leave **Hide App Control Badge** on. When an app’s Live Activity is off, macOS can show a small white icon in place of the numbered badge. Repeatedly switching BadgeFold off and on won’t change the apps’ settings.

1. Click **Show Apps** if available. Otherwise, click the small white icon in the menu bar to see which apps to check.
2. Go to **System Settings → Privacy & Security → System & App Protection Override**.
3. Click **ⓘ** beside each listed app. Turn **Live Activity** on wherever it’s off. Leave the app’s permissions unchanged.
4. Return to BadgeFold to recheck the settings. You can also press **⌘R**. If macOS prevents BadgeFold from reading the list, **How to Fix** can still show the manual steps after an upgrade.

### If the numbered badge returns

Open BadgeFold and press **⌘R** to read the saved setting again. If the switch is off, turn it on. If it’s already on, try switching it off and back on. If BadgeFold reports that it couldn’t refresh the menu bar, log out and back in when convenient.

The switch reflects the saved preference. This is an undocumented macOS setting and there’s no background process to keep rewriting it. If it stops working after a macOS update, [report the issue](https://github.com/jmtecera/badgefold/issues/new) with your macOS build and BadgeFold version. Keep settings files and bookmarks private.

### If the wrong version opens

Run `type -a badgefold` and `badgefold --version`. An older Homebrew copy can coexist with a local build. Open the specific app you built or installed.

## Terminal controls

- `badgefold` opens the window from a local interactive prompt. `--gui` explicitly selects the window. A script or pipe with no arguments prints status.
- `badgefold hide` and `badgefold show` control the global switch. `badgefold status` reads the setting without prompting. Before access is granted it reports the setting as unknown.
- `badgefold apps` lists apps from macOS’s activity record when readable and marks entries with **Live Activity off**. The command doesn’t grant or revoke permissions.
- `badgefold --tui` opens the terminal menu. Press **H** to hide, **S** to show, **R** to refresh or **Q** to quit. Set `NO_COLOR=1` for plain text.
- Add `--dry-run` to preview a change. Locally typed changes can ask for permission. Use `--prompt` explicitly to permit a dialog from a local script. An SSH session cannot open the permission panel.

**Updating a script from 0.6.x?** Bare `hide` now controls the global menu bar setting for current and future apps. Earlier per-app, helper and partial commands now return an error to avoid turning narrow requests into global changes. Bare `keep` remains an alias for `hide`, and `check` for `status`.

| Exit code | Meaning |
| --- | --- |
| 64 | Unsupported command or display mode |
| 75 | Another operation is in progress or a setting changed concurrently |
| 77 | Local permission is needed |
| 130 | You cancelled the dialog |

## Uninstall

Turn the switch off first. If you lost access or want to restore an earlier installation, choose **BadgeFold → Restore Badge**. Deleting the app does not reverse a saved preference. Reinstall the current version to restore it if needed.

Remove a manually installed app in Finder, use `make uninstall` for a source installation, or `brew uninstall badgefold` for Homebrew. After restoring and disabling any old helper, you can remove the BadgeFold folder in `~/Library/Application Support` to discard its saved bookmark, prior helper and backups. Keep it until your settings are restored.
