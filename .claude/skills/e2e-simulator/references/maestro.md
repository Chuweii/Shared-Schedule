# Maestro Notes

Verified with Maestro 2.12.1 on iOS 26 simulators (in PenpeerKit, where this
skill came from). Items marked "not yet verified here" were added for this
repo and haven't been run yet; once one is confirmed or corrected, update it.
Check `maestro --version` if something here stops matching.

## Commands

Use `scripts/e2e.sh`, which sets `DEVELOPER_DIR` and turns off Maestro analytics:

| Command | Purpose |
|---|---|
| `e2e.sh doctor` | Check tools, local Supabase, repo state, simulators, and whether the installed build matches |
| `e2e.sh build <udid>` | Build and install the app, and record what it was built from |
| `e2e.sh flow <udid> <out_dir> <flow.yaml>` | Run a flow, then print its exit code and output folder |
| `e2e.sh snap <udid> <out_dir> <name>` | Save a screenshot and hierarchy, print visible text with bounds |
| `e2e.sh pref-get <udid> <key>` | Read a string setting. Terminates the app |
| `e2e.sh pref-set <udid> <key> <string>` | Write one (or `--delete`), then relaunch |
| `e2e.sh sim <args>` | Run `xcrun simctl` with the right Xcode |

`takeScreenshot` images land in
`<out_dir>/.maestro/tests/<time>/<flow>/takeScreenshot/`. `commands.json` beside
them is the step log, with timestamps. Use the exit code from `e2e.sh flow`, and
don't pipe it through `tail`, which hides the result.

## Flow syntax

```yaml
appId: com.Kyoi.Shared-Schedule
---
- extendedWaitUntil:
    visible: "我的課表"
    timeout: 20000
- tapOn: "邀請學生"
- tapOn: "產生新邀請碼"
- tapOn:
    text: "取消"
    optional: true
- assertVisible: "邀請碼"
- swipe:
    start: 1%, 50%
    end: 85%, 50%
    duration: 400
- takeScreenshot: invite_sheet
```

A flow continues from the current screen unless it has `launchApp`. Run `snap`
first so you know where it starts.

The visible text depends on the app language. Selectors above are zh-Hant; if
`app.language.selected` is `en` or `ja`, snap first and use what's shown.

## Known pitfalls

**Percent coordinates must be whole numbers.** `50.5%` doesn't work.

**Text selectors are regular expressions.** Times like `09:00` and anything
with `(`, `+`, `?`, or `$` can match something unintended. Confirm important
values on a screenshot.

**`inputText` isn't typing.** On a number pad, `inputText: "abc12d"` still sends
the letters, which a person can't do. Use it to test how a field filters text,
and also tap the real keys to test normal input. Keys can be selected by their
text: `"1"`, `"2"`, and `"刪除"` for delete. This matters for the 6-digit OTP
field.

**Clearing a filled field: put the cursor at the end first.** `tapOn` a
field's text lands the cursor where you tap, often mid-text, and
`eraseText` only deletes before the cursor; the rest stays and the new text
is inserted in front of it ("Legacy E" + "example.com"). Tap near the field's
right edge (e.g. `point: 71%, 27%` for the Settings name field on iPhone 17),
then `eraseText`, and `snap` to confirm it's empty before typing. Right after
opening a screen, the first tap can also miss focus, so the erase does
nothing.

**AutoFill hijacks sign-up password fields.** A new-password field gets
"Automatic Strong Password" and `inputText` only lands one character. Turn
off Settings › General › AutoFill & Passwords on the simulator.

**`docker logs --since` reads a time without a zone as local time.** Pass
`--since 2m` or a UTC time ending in `Z`, or older requests get counted.

**Capture before clearing.** Take a screenshot before `eraseText`, or the value
you wanted to check is gone.

**Toasts aren't in the hierarchy.** `assertVisible` fails on them even when they
appear (invite-code copied, welcome toast after login). Use `takeScreenshot`
right after the action and look at the image.

**Being in the hierarchy doesn't mean usable.** Disabled buttons are still listed
and have no visible difference in the text output. Check the screenshot, and tap
to confirm nothing happens.

**System prompts after install or relaunch (not yet seen here).** iOS may show a password-save or
notification prompt over the app. Dismiss one prompt at a time and run `snap`
until the expected screen shows, then start navigating. Never tap a destructive
button you didn't plan for (`登出`, `刪除帳號`); that changes the test account.

**Tapping too soon after launch is flaky.** The app restores the session from
the Keychain and loads schedules first. Wait for a known element, or about 7
seconds, before navigating.

**Coordinates depend on the layout.** Prefer text selectors. Before using a point,
run `snap` to confirm what's there; a slightly wrong point can hit a neighboring
control, especially on the calendar grid. Points only hold for the device they
were measured on.

**Short-lived states are hard to catch.** A loading state may be gone before a
screenshot lands, since local Supabase answers fast. Either record video
(`e2e.sh sim io <udid> recordVideo <file>`, then extract frames), or add a
temporary delay. Revert afterward.

**Swipe back has two gestures on iOS 26.** Back can start from the left edge or
anywhere in the content. Test both: start at `1%, 50%` and at `50%, 50%`.

**Pull to refresh (not yet verified here):** `swipe` from `50%, 30%` to `50%, 80%` with `duration: 600`.
Start below the navigation bar, or it may not trigger.

**Back to foreground (not yet verified here):** `pressKey: home`, then `launchApp` with
`stopApp: false` (or `e2e.sh sim launch <udid> com.Kyoi.Shared-Schedule`).
Relaunching with `stopApp: true` is a cold start, which doesn't test
scenePhase refreshes.

**The clipboard only works one way.** After the app copies something (invite
code), read it with `e2e.sh sim pbpaste <udid>`. Writing with `simctl pbcopy`
exits 0 but left the simulator's pasteboard empty (Xcode 27, iOS 26), so
pasting can't be set up this way. Type the code with `inputText` instead.

**Testing another time zone:** terminate the app, then launch it with
`SIMCTL_CHILD_TZ=<zone> e2e.sh sim launch <udid> com.Kyoi.Shared-Schedule`.
Confirm it took effect by checking something that should change with the zone.
Fixture bookings are written in `+08`.

**UserDefaults:** `simctl spawn <udid> defaults write` doesn't reach the app's
container. Use `e2e.sh pref-get` and `pref-set`. Known keys:

| Key | Values |
|---|---|
| `app.theme.selected` | `classic`, `midnight`, `ocean`, `forest` |
| `app.language.selected` | `system`, `zh-Hant`, `en`, `ja`; unset also follows the system |

Read and restore any setting you change.

## What this can't cover

Simulators have no camera, and swiping with a real finger can behave differently
from a scripted swipe. MetricKit payloads only arrive on a real device. Report
these as 測不到 and suggest a real-device check.

## Shell

Scripts may run under zsh, where a few things differ from bash:

- `echo ===` fails and aborts the line. Use `print --`.
- Unquoted globs with no match are errors, so quote them: `--include='*.swift'`.
- The working directory can reset between commands, so use absolute paths.
- Run Python with `-I` when it reads generated files.
