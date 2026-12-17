# BadgeFold guide

[Back to the README](../README.md)

## Installation

Use the [Homebrew instructions](../README.md#homebrew) with Homebrew 7 or later. The tap hosts an Apple silicon bottle for macOS 27. Homebrew checks the download against the SHA-256 value in the formula. A bottle is a Homebrew package and carries no Apple notarization guarantee.

Look for `Pouring badgefold-…bottle.tar.gz` during installation. If Homebrew proposes a source build and you want to avoid installing developer tools, cancel and check for a matching release. Building from source requires Apple's Command Line Tools.

### Switching from an earlier preview

Run `type -a badgefold` and `brew list --versions badgefold` to identify older copies. If you installed the earlier local formula, uninstall it with `brew uninstall local/badgefold/badgefold` before installing the new formula. If you installed the old cask, use `brew uninstall --cask badgefold`. Remove a previous per-user copy from `~/.local/bin` only after confirming which version you want to keep. Upgrades use the same undo record.

## Terminal controls

Type `badgefold` in an interactive terminal. Use **↑ ↓** or **K J** to move, **Return** to open a choice and **Esc** to go back. **R** reloads the current preferences. **Q** quits.

- **Hide count** mutes the System & App Protection Override Live Activity for the apps listed by macOS. If they're already muted, **Refresh count** asks macOS to reread that setting.
- **Hide both** handles the count first, then the small icon. Review each change separately. If you stop after the first step, that change remains in place. When the count is already muted, the menu offers the small icon separately.
- **Choose apps** lets you mark individual apps with **Space**. Press **Return** to review. Already muted apps are read-only in this list.
- **Undo** appears when BadgeFold has a restore record. Choose the count, the icon or both. If changes predate the record, use the macOS settings below.

## Shell commands

| Command | Result |
| --- | --- |
| `badgefold status` | List apps, their IDs and the saved preferences. |
| `badgefold hide` | Mute the count for current apps, or refresh an already muted count. |
| `badgefold hide APP_ID` | Mute one app. Separate multiple IDs with spaces. |
| `badgefold icon hide` | Ask Control Center to hide the small icon for all apps. |
| `badgefold restore` | Undo recorded changes to the blue count. |
| `badgefold icon restore` | Restore the previous small icon preference. |

Add `--dry-run` to preview a change without writing preferences, refreshing the menu bar or opening a dialog. With pipes or a basic terminal, `badgefold` alone prints status. Set `NO_COLOR=1` to use the menu without color.

## Permissions

If an operation needs access, **P** opens the native file dialog for that step. Check the selected item and click **Allow** to apply the change, or cancel. **Return** never opens a file dialog. With existing access, **Return** applies the reviewed change directly.

In scripts, protected changes without access return exit code **77**. To allow a dialog for one command, run, for example, `badgefold hide --prompt`. Cancelling the dialog returns **130**. Only use `--prompt` with a local desktop session.

| Setting | Item requested if necessary |
| --- | --- |
| Blue count | `~/Library/Preferences/com.apple.universalaccess.plist` |
| Small icon | `~/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences` |

BadgeFold does not save access bookmarks. It only changes the per-app Live Activity opt-outs or the icon's entry in Control Center. It needs no administrator password, Full Disk Access, screen capture or Accessibility control.

## If the badge stays visible

- **The count came back.** An app marked Enabled can trigger the count for all active apps, including ones marked Muted. Review new apps or refresh if all are muted.
- **The icon came back.** Try `badgefold icon hide` again. This setting is experimental. BadgeFold verifies the saved preference, not the icon's visibility.
- **macOS declined the change.** Go to System Settings → Privacy & Security → System & App Protection Override. Click ⓘ beside the app and change **Live Activity**. Apple's menu bar preferences are undocumented and may change across updates.
- **The terminal shows a different version.** Run `type -a badgefold` and `badgefold --version`. An older Homebrew install and a per-user install can coexist. The first one on PATH wins.

## Uninstall

**Restore first.** Use **Undo** or the two restore commands. Keep `~/Library/Application Support/BadgeFold/restore.json` until then. It records only the app IDs BadgeFold added to the opt-out list and the original icon setting. If you change the same setting separately, BadgeFold can't distinguish that edit from its own.

For Homebrew, run `brew uninstall badgefold`. To remove the tap as well, run `brew untap jmtecera/tools` if you have no other packages from it. If you used `make install` from source, run `make uninstall` in the source folder instead.
