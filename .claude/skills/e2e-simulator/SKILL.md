---
name: e2e-simulator
description: Run end-to-end checks of Shared-Schedule features on an iOS simulator with Maestro against local Supabase, then report results as a pass/fail table by check ID. Use whenever the user asks for E2E, 端對端測試, 模擬器測試, 手動 e2e, or to actually operate the app to verify a feature or flow (e.g. "幫我 e2e 測 RUI1", "測學生預約全流程", "跑 e2e backlog 的註冊＋驗證"). Not for unit or integration tests, and not for a quick look at one screen with nothing to check.
---

# E2E on the Simulator

Drive the real app with Maestro against local Supabase, check it against the
feature docs in `docs/features/<feature>/`, and report per check. The output is
a report the reader can trust, so never claim more than was actually observed.

## Hard rules

- **Local Supabase only.** Flows may log in with the local test accounts in
  `references/fixtures.md` (their password is public in `supabase/seed.sql`).
  Never put any other credential in a flow, and never point a run at staging
  or production. If a check needs a real email inbox or a real account, the
  user does that step themselves.
- **Flows and fixtures stay out of the repo:** write YAML, supplementary SQL,
  helper scripts, screenshots, and logs to the session scratchpad. Never add
  e2e data to `supabase/seed.sql`; that file is the integration-test fixture.
- **Don't switch branches.** If the checkout is wrong for the request, say so
  and let the user switch.
- **Don't change `xcode-select`.** Pass `DEVELOPER_DIR` instead; `scripts/e2e.sh`
  does this for you.
- **Installing Maestro or Java needs approval first**, because it writes to
  `~/.maestro` and the shell profile.
- **`supabase db reset` wipes local data**, including anything the user set up
  by hand. Name it in the plan and wait for confirmation before running it.
- **Don't edit `spec.md` or `scenarios.md`.** If behavior doesn't match the
  docs, raise it and let the user decide (CLAUDE.md Golden Rule 11).
- **No commit or push** unless the user explicitly asks.

## Step 1: Check the environment

```bash
.claude/skills/e2e-simulator/scripts/e2e.sh doctor
```

Fix or report every `MISSING` and `WARN` line. In particular:

- Docker Desktop must be running before `supabase start`. Only the user can
  open it; ask.
- A script can't tell whether the branch contains the feature. Check that
  `git log` reaches it; if you can't tell, name the branch in the plan and ask.
- If more than one simulator is booted, use the one `doctor` shows with the app
  installed. If that's still ambiguous, ask.

Run `xcrun simctl` through `e2e.sh sim`. When `xcode-select` points to Command
Line Tools, a direct call fails with `unable to find utility "simctl"`.

## Step 2: Plan the run and wait for confirmation

1. **Work out what to check.** In this repo `scenarios.md` mostly lists
   unit-level scenarios (Domain / Usecase / Infrastructure / ViewModel), so the
   user-visible behavior to check comes from three places:
   - `spec.md` → "使用者可以做的事" and "User Flow" sections: the steps and
     what the user should see.
   - `spec.md` → the scenario summary table: rows whose 層 is `手動 e2e` or
     `View` (e.g. `RUI1`, `LUI1–LUI4`) exist only to be checked here.
   - ViewModel scenarios (e.g. `BCV12`) can also be checked through the UI
     when the user asks; read one with
     `awk '/^### BCV12([^0-9A-Za-z-]|$)/{p=1;print;next} /^##/{p=0} p' docs/features/<feature>/scenarios.md`.
     The `([^0-9A-Za-z-]|$)` keeps `BCV1` from also matching `BCV12`.

   Use the doc's ID as the check ID when there is one. When there isn't, use
   `<feature>/<User Flow heading>`, e.g. `student-booking/Student 取消預約`.
   "全流程" means every User Flow and every `手動 e2e` row of that feature.
   If the docs don't settle the expected behavior, ask rather than inventing it.
2. **Check the e2e backlog** in memory if there is one. It lists what has and
   hasn't passed, and a suggested order that lets one run's state feed the
   next (sign up → verify → rename → invite → join → book → …).
3. **Work out the data each check needs** from `references/fixtures.md`:
   which account, whether `seed.sql` is enough or supplementary SQL is needed,
   and whether another student's action has to be simulated from a script.
4. **Find out the app's current state:** run `e2e.sh snap` to see the screen,
   and note which account is logged in, the theme, and the language
   (`e2e.sh pref-get <udid> app.theme.selected` / `app.language.selected`).
   Don't assume it's on the first screen or using the settings you need.
5. Check `git status`, so you can show later that you left the repo as you
   found it.
6. Show the user a plan and **stop until they confirm**:

   | Check | How it will be tested | Account / data needed |
   |---|---|---|

   Below the table, list what you need from them (open Docker, approve a
   `db reset`), anything you'll change temporarily, and what this run can't
   cover. Always name the limits: simulator only, one device and OS version,
   local Supabase rather than production.

## Step 3: Build and install

```bash
.claude/skills/e2e-simulator/scripts/e2e.sh build <udid>
```

Installing over the existing app keeps the login (the session is in the
Keychain). Skip the build only if `doctor` says `build matches checkout`, which
also means the installed app is still the one `e2e.sh` installed, so a Run from
Xcode counts as a different build. Timestamps and strings in the binary can't
prove what a build contains. If the user wants to keep an unmatched build
anyway, the report must say the result doesn't apply to the current commit.

## Step 4: Run

Read `references/maestro.md` before writing flows. It lists the failure modes
that have already cost time.

- Run `e2e.sh snap` before writing a flow for a screen you haven't seen. Base
  selectors on what's actually there.
- Keep flows short and separate navigation from the check, so a failure points
  at the right step.
- **Keep going after a failure.** Run the whole set and report together. Only
  when a failure blocks later steps, mark those checks ⏭️ 未測.
- A check with more than one condition needs each one exercised. Keep a note
  of what was observed per Then line as you go; you need it for the report.
- One clean run per condition is enough for a pass. Repeat it when the behavior
  depends on timing.
- For a "the other side sees it" check (teacher sees a new booking, student
  sees a slot taken), do the other side's action from a script against local
  Supabase (see `references/fixtures.md`), then check the simulator.
- For a database effect the UI can't show (display name saved, account rows
  cascaded), query it with `docker exec … psql` and quote the result as
  evidence.

**Before calling something failed,** rule out the test itself:

1. Rerun it 3 times and record the count.
2. Look at the screenshot. A hierarchy match doesn't prove an element is usable:
   a disabled button is still in the hierarchy, and toasts aren't in it at all.
3. Check timing. Compare the step log in `commands.json` with the app log.

**Temporary code changes** (for example a longer delay to catch a loading
state) are allowed if the plan named them. Revert them, rebuild, reinstall, and
confirm with `git status` before reporting.

## Step 5: Report

Use exactly this structure, in the user's language (zh-Hant by default).

**Open with the conclusion and the environment:**

> 測了 N 項，**A 項通過、B 項失敗、C 項部分通過、D 項未測。** 環境：iPhone 17（iOS 26）模擬器、本機 Supabase、`<branch>` @ `<sha of the installed build>`。

If the installed build isn't known to match that commit, say so right here.

**Then one table listing every requested check:**

| Check | 內容 | 結果 | 實測情況 | 失敗或沒測到的原因 | 類型 |
|---|---|---|---|---|---|
| RUI1 | 回前景自動刷新 | ✅ 通過 | 腳本以 D 預約 10:00，App 回前景後該格變「已被預約」 | — | — |
| LUI2 | 切日文即時生效 | 🟡 部分通過 | 設定、課表頁切換正確 | 預約確認 alert 沒觸發到 | 測不到 |
| student-booking/Student 取消預約 | 取消後時段恢復 | ❌ 失敗 | 取消後仍顯示「已預約」，3/3 重現 | 列表未重新載入 | App bug |

Never drop a check from the table, including ones you couldn't run; the reader
needs to see coverage. On a full-flow run, checks with the same outcome and
evidence may share a row, as long as every ID is listed.

**結果:**

| 結果 | Meaning |
|---|---|
| ✅ 通過 | Every condition was exercised and observed |
| 🟡 部分通過 | Only part was verified; state which part wasn't |
| ❌ 失敗 | Confirmed mismatch with the docs; state the reproduction count |
| ⏭️ 未測 | Not run at all; state why |

**類型 (required on anything other than ✅):**

| 類型 | Meaning |
|---|---|
| App bug | The app behaves wrongly |
| 規格不清 | The docs don't settle it. Ask the user; don't judge it yourself |
| 測不到 | The simulator or local data can't produce this state |
| 偶發 | Seen once and not reproduced. State the counts. Neither a pass nor a bug; keep tracking it |

Judge the result against the docs, not every input you can imagine. An extra
path the docs don't state doesn't lower a ✅. If you couldn't try it, mention it
under things worth discussing. A unit or integration test passing doesn't make
a check ✅ here. If only automated tests cover part of it, the result is 🟡 and
the report says so.

**After the table, add:**

1. Full absolute paths to the evidence for failures and any visual check.
2. Things worth discussing that aren't failures, such as spec gaps.
3. Whether the environment was restored (theme, language, temporary edits,
   supplementary data). Remind the user that integration tests need a
   `supabase db reset` first if supplementary data is still loaded.
4. A recommended next step, then ask. Don't start fixing on your own.

Update the e2e backlog memory with what passed or failed, if there is one.
Keep the report in the conversation. Publish it as a page only if the user
wants to share it with others.

## Step 6: Fix bugs if asked

Propose the fix as a plan and wait for approval before touching code
(CLAUDE.md Golden Rule 0). If the fix changes expected behavior, update the
docs first (`docs/workflow.md` "Requirement changes during implementation").
Write a failing Swift Testing test first, then fix. Some bugs can't be reached by a unit test; say so and
rely on the E2E rerun. Afterward rerun the failed checks and the related unit
tests, then update the table.
