# WorkAxis: full project handoff

Status as of 12 December 2026 (repo at `main` commit `9d47df6`, everything pushed, working tree clean). This document is meant to let a new chat pick up the whole project. It replaces the old root `HANDOFF.md`, which no longer exists. The Play-only details are in [play-store-handoff.md](play-store-handoff.md); CI details are in [ci-cd.md](ci-cd.md).

Sections: [Summary](#1-summary) · [Product and roles](#2-product-and-roles) · [Architecture](#3-architecture) · [Feature status](#4-feature-status) · [Completed](#5-completed) · [Pending](#6-pending) · [Known gaps](#7-known-gaps) · [Decisions](#8-decisions-log) · [Engineering rules](#9-engineering-rules) · [Environment](#10-environment-and-tooling) · [Deployment](#11-deployment-and-release) · [Secrets](#12-secrets-and-private-data) · [Resume checklist](#13-resume-checklist)

---

## 1. Summary

WorkAxis is one Flutter application for Android phones and tablets and for web browsers. It serves five roles from one codebase: platform owner, platform administrator, organization admin, branch manager, and employee. Each organization's staff use it for attendance (check-in and check-out, breaks, group attendance, night shifts, overtime, off-site work), branch and employee management, leave, assets, payroll and payslips, expense returns with bill photos and prices, and operational reports.

The app runs against a real Firebase backend (`BACKEND_MODE=firebase`), or against in-memory mock repositories (the default `BACKEND_MODE=mock`) for UI work and tests. Business dates and times are Asia/Kolkata.

**Where it stands:**
- Firebase backend is live in project `workaxis-app`. Cloud Functions run in `asia-south1`. PostgreSQL migrations `001` to `020` exist; the deploy workflow applies pending ones.
- Web app and privacy pages are deployed at https://workaxis-app.web.app.
- The Android app is signed and published to a Google Play closed-testing track by CI on every app change pushed to `main` (see section 11). The newest tag when this was written is `play-v1.0.37`.
- Quality on the last run: `flutter analyze` clean, `dart format` clean, **1,891 Flutter tests**, **451 Functions tests**, Firestore rules tests (101 according to the audit notes) all passing. CI ran every check green on `9d47df6`.
- Nothing is uncommitted. The last two pushes (`b558c02`, `9d47df6`) deployed successfully. The Play publish for `9d47df6` failed once on a corrupted Android NDK download on the runner and passed on "Re-run failed jobs".

---

## 2. Product and roles

| Role | Scope | Main capabilities |
|---|---|---|
| Platform Owner | Platform | Manage platform administrators, customer organizations, and license plans |
| Platform Administrator | Platform | Create, edit, suspend, and delete customer organizations; manage organization administrators |
| Organization Admin | One organization | Manage branches, branch managers, and employees; reports; organization profile and settings; leave policy; payroll |
| Branch Manager | One or more branches (active branch selected) | Add and manage employees in their branch; group attendance; review returns, corrections, location alerts, overtime and leave for the active branch; own self-attendance |
| Employee | Self | Check in and out, breaks, shift progress, own attendance history and monthly summary, submit returns with prices and bill photos, leave, assets, own payslips, own profile, change own password |

Rules that apply everywhere (see `AGENTS.md`):
- No public sign-up. Administrators create accounts.
- Sign-in is identifier plus password. The identifier can be a username, email, or phone number.
- Branch managers see only their assigned branches. Employees see only their own data.
- Authorization is enforced on the server (Cloud Functions and Firestore rules), not just hidden in the UI.

---

## 3. Architecture

Full detail is in `docs/architecture.md` and `docs/backend-api.md`. Summary:

**Flutter app**
- Feature-first layout under `lib/features/<feature>/` with `data`, `domain`, and `presentation` layers. Shared pieces are in `lib/core/` (including canonical widgets such as `AppKpiCard`, `AppButton`, `AppPageHeader`) and `lib/app/` (routing, theme, bootstrap).
- State management: Provider with `ChangeNotifier` controllers. Every feature controller implements `SessionScoped.reset()`, which sign-out calls.
- Routing: GoRouter, with role-based guards and an adaptive shell (bottom navigation on phones, navigation rail on tablets and web).
- Mock-first: every repository has a mock implementation and a Firebase implementation behind the same contract. `test/contracts/` runs the same contract tests against both.
- Entry point selects the backend with `--dart-define=BACKEND_MODE=firebase`. `lib/app/bootstrap/backend_factory.dart` builds the repositories.
- Location tracking runs in an Android background service while a shift is open (`features/location_tracking`).

**Backend (Firebase project `workaxis-app`)**
- Firebase Authentication: identity and password sign-in.
- Cloud Firestore: attendance entries and session state, punch receipts, scheduled reminders (a delivery outbox), location alerts, and read-only profile projections under `users/{authUid}`. `employee_private/{uid}` holds Aadhaar details, extra documents and family details; only the organization admin, an assigned branch manager and the employee can read it.
- Cloud Storage bucket `workaxis-app-attachments`: profile photos, Aadhaar and other document images, and return bill photos. Stored as paths, not long-lived links. Image only (JPEG or PNG, 5 MB).
- Cloud Functions (Node 22, 2nd gen, `asia-south1`, codebase `workaxis`): all sensitive writes, loaded lazily. Callables include `provisionUser`, `updateUserAccount`, `resetUserPassword`, `setUserStatus`, `deleteOrganizationMember`, `deleteOrganization`, `setOrganizationStatus`, `saveBranch`, `createKioskPairingToken`, `recordAttendancePunch`, `recordGroupAttendance` and `dataOp`. Scheduled jobs include the attendance session sweep, shift-start reminders, the notification outbox (`deliverNotifications`, every minute), identity reconcile and organization projection jobs.
- PostgreSQL: relational data (organizations, branches, memberships, returns, leave, assets, payroll inputs, overtime, off-site work). Reached only from Cloud Functions through `dataOp` and `SqlExecutor` (`functions/src/db`). The app never talks to SQL directly.
  - Instance: `omniretail-60c71:asia-south1:omniretail-sql` (database `workaxis`). This is a shared, small Cloud SQL instance in the separate OmniRetail project. Connection limits are tight: `DB_POOL_MAX` 3, `MAX_INSTANCES` 5.
  - Schema: `functions/db/migrations/001_init.sql` to `020_due_work_and_list_indexes.sql`. Runner: `functions/db/migrate.mjs`.
- Firebase Data Connect was removed on 2026-11-15. Do not reintroduce it.
- Hosting: site `workaxis-app` serves the Flutter web build and the two policy pages.

**Persistence rules**
- Each business entity has one authoritative home.
- Cross-store writes go through Cloud Functions with idempotent steps where needed. Punches carry a request ID and a receipt so a retry returns the committed result. A per-employee PostgreSQL advisory lock keeps check-in and off-site start mutually exclusive.
- Identity writes never go straight from the client to Firestore or SQL. Organization status and license changes enqueue projection jobs (`organization_projection_job`) in the same SQL transaction; a worker refreshes Auth and Firestore.

---

## 4. Feature status

Status is based on the code and the last test run. Areas marked "verify" should be checked in a running build before being promised to users.

| Area | Folder | Status |
|---|---|---|
| Sign-in and session | `features/authentication`, `features/access` | Implemented (Firebase mode). A failed session restore recovers from the next valid provider event. |
| Active branch context | `features/access`, `features/branches` | Implemented |
| Platform dashboard and organizations | `features/platform_dashboard`, `features/platform_organizations` | Implemented: create, edit, suspend, delete (soft delete), license tab |
| Platform users (administrators) | `features/platform_users` | Implemented: create, reset password, suspend, delete |
| License plans | `features/plans` | Implemented |
| Organization dashboard | `features/organization_dashboard` | Implemented |
| Branches | `features/branches`, `features/branch_dashboard` | Implemented: create, details, managers, location for geofence. Kiosk pairing exists on the backend; verify the UI. |
| Employees | `features/employees` | Implemented: directory, create, edit, reset password, suspend, delete, details. Aadhaar, up to 10 extra documents, up to 20 family members (all optional except Aadhaar), photo, designation, salary, weekly days off. Server-side staff pickers with paging. |
| Employee Home | `features/employee_home` | Implemented: punch controls, live timer, checkout corrections, geofence card, today's assignment. Reopening Home reuses the loaded summary for 30 seconds and then refreshes in the background. The monthly Attendance Summary and the My Returns card are **no longer on Home**. |
| Attendance | `features/attendance` | Implemented: day records, date picker (any day in the last 366 days), corrections, location alerts, group check-in (100-person pages, 200 per submit), night shifts, overdue and missing check-outs, overtime requests. The employee's page shows the monthly Attendance Summary card (performance index, Present, Late, Absent, Needs review). |
| Returns | `features/returns` | Implemented: multi-item returns, optional price per unit, bill photos, approval flow, price column in tables and on phone cards, cursor paging |
| Leaves | `features/leaves`, `features/leave_policy` | Employee and Branch Manager applications; policy per organization; approved requests cannot be edited |
| Assets | `features/assets` | Implemented: assignment, acknowledgement, audit details |
| Payroll and payslips | `features/payroll` | Implemented: monthly calculation from schedules, attendance, leave and approved overtime; manager and employee payslip views; export libraries load on demand |
| Off-site work | `features/off_site_work` | Implemented: assignments, milestones, finish on site |
| Reports | `features/reports` | Implemented, including a priced-value total for returns. No export yet: the Export button says "coming soon". |
| Push notifications | `features/push_notifications` | Implemented: overtime and checkout reminders, shift-start reminders |
| Profile | `features/profile` | Implemented: own profile, change password |
| Settings | `features/settings` | Partial. Some controls are saved preferences only and not enforced (see section 7). |

---

## 5. Completed

**Merged PRs (all into `main`)**

| PR | Date | Summary |
|---|---|---|
| #1 | 2026-11-07 | Code review remediation: server authorization, scoping, session safety, UI cleanup |
| #2 to #5 | 2026-11-16 | Branch and organization UI, plans and platform users, administrator actions |
| #6 to #9 | 2026-11-17 to 18 | Aadhaar validation, branch access panel, employee card actions, employee home timer |
| #10 | 2026-11-18 | Application ID changed to `com.sureshrapps.workaxis`; app icon set |
| #11 | 2026-11-18 | Privacy policy and account deletion request pages (deployed) |
| #15 | 2026-11-20 | Asset assignment audit details |

Work since the PRs went directly to `main` as commits. Main milestones, newest first:

| Date | Commit | Summary |
|---|---|---|
| 2026-12-11 | `9d47df6` | Attendance Summary moved from Home to My Attendance, with a Needs review tile; My Returns card removed from Home; attendance date picker; Home reuses loaded data |
| 2026-12-11 | `b558c02` | Audit fixes: payroll overtime, idempotent punch receipts, quiet-session sweep paging, reminder outbox, per-employee locks, durable organization projection jobs (migration 019), scoped pickers, attachment cache scoping, many performance changes (migration 020) |
| 2026-12-11 | `2c8827f` | New logo for app icons (white background) and the startup screen |
| 2026-12-11 | `c576ab0` | Performance and reliability batch (lazy function loading, timeouts, per-member profile reads, migration 018), priced value in the returns report |
| 2026-12-11 | `67ef7ea`, `c382f92`, `4c2337b` | Extra employee documents, family details, optional return unit price (migration 017), price column in tables and on phone cards |
| 2026-12-09 | `cb2489e` | Member list loads when a member has no `employee_private` document |
| 2026-12-08 | `4505a6a` | Check-out reminders held for overtime; shift and overtime notifications |
| 2026-12-06 | `4e01c4f` | Location tracking in an Android background service |
| 2026-12-04 to 05 | `43963f8`, `c34d3b3`, `5a009bd`, `0cc5a35` | Payslip split, location tracking, push notifications, pre-approved overtime, sessions open past the limit, off-site finish on site, Unix-time version code |
| 2026-11-20 to 24 | various | Off-site work, selfies, image compression, scheduling and payslips, assets, branding, leave filters, night shifts and overdue check-outs, multiple weekly days off |

**Earlier completed work**
- Data layer moved off Data Connect to plain PostgreSQL behind Cloud Functions (2026-11-15). Auth users migrated from `omniretail-60c71` with passwords and UIDs preserved.
- Firebase project `workaxis-app` set up as its own project. Hosting, Functions, Firestore, and the attachments bucket are in place.
- Google Play: app created with package `com.sureshrapps.workaxis`; upload keystore and `android/key.properties` exist (git-ignored); store text and icon drafted; CI now builds and publishes to the closed-testing track (section 11).
- Policy pages live: https://workaxis-app.web.app/privacy-policy.html and https://workaxis-app.web.app/account-deletion.html. Support email `sureshr.apps@gmail.com`.
- Developer decisions recorded: Firestore and Storage data in India, 90-day retention for attendance and return records, 30-day deletion response.

---

## 6. Pending

### 6.1 Verification after the latest pushes
1. **Check the new build on a device.** The Attendance Summary on My Attendance, the removed Home cards, the date picker, the faster Home return, the optional documents and family details, the return price field, and the new startup screen and icon have been checked only in tests and, for some, on the emulator. Not verified on a physical device.
2. **Watch Cloud Functions logs** after the `b558c02` deploy. Migration 019 queued one projection job per organization, so expect a burst of Auth and Firestore writes while members are re-projected. The lazily loaded functions also have cold starts on first call.
3. **On-device checks still open from earlier:** background location tracking and overtime reminders on a real phone.

### 6.2 Google Play
1. Confirm the closed-testing state in Play Console (**Testing, Closed testing**): tester count, the 14-day opt-in requirement, and production access. This session did not check Play Console.
2. Complete any listing items still missing: feature graphic, phone and tablet screenshots, data safety, content rating, target audience, ads declaration, app access test account.
3. Add SHA-1 fingerprints (upload key and Play app signing key) to the Android Firebase app if not done.
4. Check the Google Maps API key restrictions for the new package name and SHA-1. Confirm the map renders in the Play build.

### 6.3 Open performance and reliability work (from the December audit)
Not done yet, listed in the order the audit gave:
1. Server-side dashboard attendance rollups instead of reading entries.
2. Keyset (cursor) pagination for queues other than returns.
3. Payroll snapshots or checkpoints for large organizations.
4. A fully asynchronous organization deletion workflow.
5. Storage-generated thumbnails for avatars and previews.
6. Browser-worker encoding for large payroll exports.
7. Measurements nobody has taken: production query plans and database pool tuning, browser long tasks, Android startup, frame times and battery.
8. Employee Home still loads the pending and approved returns counts and the most recent return, although Home no longer shows them. Removing those reads is a separate change.

### 6.4 Backend and operations
1. **Decommission the old WorkAxis resources in `omniretail-60c71`** after the new project is verified: 12 `workaxis` functions, hosting site `workaxis-portal`, and bucket `workaxis-attachments`. Do not touch the OmniRetail data.
2. **Migrate photo paths.** Records saved before the photo-upload change still hold local device paths, not storage references.
3. **Plan for the shared database.** The `db-f1-micro` instance has tight connection limits. Raise them only together with the instance size, or move to a self-hosted PostgreSQL VM (`DB_MODE=tcp`, `docs/architecture.md`).
4. **Build the 90-day deletion job** (see section 7).

### 6.5 Platform targets
1. **iOS:** register a Firebase iOS app for `com.sureshrapps.workaxis` and update `lib/firebase_options.dart`.
2. **macOS:** `macos/Runner/Configs/AppInfo.xcconfig` still says `com.workaxis` in the copyright line.
3. **Windows:** not checked in this handoff. Verify before relying on it. The in-app Windows and Chrome builds can be used to preview the UI.

### 6.6 Legal and compliance
1. Legal review of the privacy policy and the deletion page.
2. Aadhaar handling: the app stores the full number and the card image. Decide whether to keep, mask, or drop it. Extra documents and family details now sit beside it in `employee_private`.
3. Confirm the 90 days of retention runs from when each record is created.
4. Deletion blocking: accounts with attendance, return, or leave records cannot be deleted, only suspended. Decide whether to keep that rule.

### 6.7 Product and code
1. **Settings enforcement:** session timeout, lockout and complexity, maintenance broadcast, attendance policy defaults, and notification automation are saved but not enforced.
2. **Reports export:** the Export button is "coming soon".
3. **Kiosk terminals:** confirm the flow end to end before promising it.
4. **Stale local branches:** many local branches are merged into `main` and can be deleted. Check `fix/code-review-remediation`, which was not merged.
5. **Docs:** `docs/WORKAXIS_IMPLEMENTATION_SUMMARY.md` is an old mock-only report, now marked superseded at its top. Remove it if it is no longer wanted.

---

## 7. Known gaps

- **90-day retention is not enforced for attendance and returns.** Firestore TTL now covers rate-limit records, punch receipts and the reminder outbox only. No code deletes attendance or return records, yet the privacy policy and the deletion page say records are deleted after 90 days. Do not let this ship unfixed without a decision. (As recorded in the docs; not re-checked in code on 12 December.)
- **Accounts with attendance, return, or leave records cannot be deleted.** `functions/src/employees/memberDeletion.ts` refuses deletion and the account is suspended.
- **Aadhaar number and image are stored** in Firestore and Storage. Legal review pending.
- **Settings controls** listed in 6.7 are not enforced.
- **Test credentials were shared in chat** during development (including for two employee test accounts). They are not in the repo. Rotate them before reviewers or testers use them.
- **Firestore rules tests cannot run on the development machine** (the emulator needs Java 21 and fails to bind loopback here). They run in CI only. `fake_cloud_firestore` unit tests do not enforce rules, so green unit tests say nothing about rule behaviour.
- **Reminder delivery is at least once and expires after 24 hours.** A reminder that keeps failing for a day is dropped with only a log line.
- **Emulator network:** on the development machine a Cloudflare gateway re-signs HTTPS traffic, so the Android emulator does not trust Google and Firebase and shows "Network problem". See section 10 for the fix.

---

## 8. Decisions log

| Date | Decision | Notes |
|---|---|---|
| 2026-11-07 | Code review remediation merged | PR #1 |
| 2026-11-15 | Data Connect removed; SQL only via Cloud Functions `dataOp` | Shared Cloud SQL instance in OmniRetail project, for cost |
| 2026-11-15 | WorkAxis moved to its own Firebase project `workaxis-app` | Auth users migrated from `omniretail-60c71` |
| 2026-11-18 | Application ID `com.sureshrapps.workaxis` | Permanent once uploaded to Play |
| 2026-11-18 | Developer account is personal | Closed test (12 testers, 14 days) required before production |
| 2026-11-18 | Data hosted in India | Functions and SQL in asia-south1 |
| 2026-11-18 | 90-day retention for attendance and return records | Not yet enforced in code |
| 2026-11-18 | 30-day response time for deletion requests | Stated on the deletion page |
| 2026-11-18 | Deployed privacy pages without a deletion job | Developer's choice; gap recorded in section 7 |
| 2026-12-04 | Android `versionCode` is Unix time in seconds | Shared by every workflow; only rises |
| 2026-12-11 | Return price is optional, per unit; the line total is derived | Legacy `amount` mirrors quantity and `customer_name` mirrors the product title |
| 2026-12-11 | Extra employee documents and family details are optional, stored in `employee_private` | Whole-list values: omitted means unchanged, explicit `null` clears |
| 2026-12-11 | Returns report shows a priced-value total only; no export | The Reports Export button is "coming soon" |
| 2026-12-11 | Logo: the user's Figma SVG mark on a white background; the startup screen shows the mark plus a live-text wordmark | Mark only in the icon, no "workaxis" text |
| 2026-12-11 | Monthly Attendance Summary lives on My Attendance, not Home; My Returns removed from Home; the day KPI cards removed from the employee attendance view | Needs review is a monthly count of days with sessions awaiting review |
| 2026-12-11 | Employee Home reuses its loaded summary for 30 seconds on reopen | Older data refreshes in the background without a spinner; sign-out clears it |
| 2026-12-11 | Commits are pushed straight to `main` on request | A push to `main` auto-deploys and auto-publishes to the Play closed track |

---

## 9. Engineering rules

Full rules are in `AGENTS.md` and `STITCH_FIDELITY_RULES.md`. The ones that matter most day to day:

- Read `AGENTS.md` and `STITCH_FIDELITY_RULES.md` before any UI change.
- No monolithic files. Split by responsibility. Feature code stays in its feature until real reuse appears.
- Use canonical widgets from `lib/core/widgets/`: `AppKpiCard`, `ResponsiveKpiSection`, `AppButton`, `AppTextField`/`AppPasswordField`, `AppPageHeader`.
- Presentation code never talks to Firebase, SQL, or Firestore directly. Mutations go through repositories and Cloud Functions.
- Every repository has mock and Firebase implementations that pass the same contract tests in `test/contracts/`.
- Before reporting work done: `dart format .`, `flutter analyze`, `flutter test`. Run `npm test` in `functions/` for backend changes. Report failures; don't claim success without running them. CI's format check fails on any unformatted file, including tests.
- **Commit and push only when asked.** A push to `main` deploys changed parts, applies any new migration files, and publishes the Android build to the Play closed-testing track. Never add `Co-Authored-By` trailers or any AI attribution to commits or pull request text.
- Tests that pump an employee-role attendance page need an `EmployeeHomeController` provider, because My Attendance reads the monthly summary from it.
- Keep commit messages and PR descriptions focused on the change.

---

## 10. Environment and tooling

- **OS:** Windows 11. Use PowerShell for `flutter`, `firebase`, and Gradle builds. The bash sandbox failed Gradle with "Unable to establish loopback connection"; the same build worked from PowerShell. There is no `python` on the PATH.
- **Git:** use the Bash tool for git commands. `gh` is signed in to `sureshr-apps/WorkAxis`.
- **Flutter:** 3.47.0 (stable). **Firebase CLI:** 15.22.3.
- **Test devices and emulators:**
  - Emulators: `OnePlus_Pad_3` (tablet) and `Pixel_10_API_34` (phone). Start one with `flutter emulators --launch Pixel_10_API_34`.
  - Physical device used earlier: Moto G86 Power 5G (`ZA2238FNGG`).
  - The Pixel AVD has a different signing key from the Play build, so uninstall before installing a Play build.
- **Run the app on an emulator:**
  ```powershell
  flutter run -d emulator-5554                                # mock data, nothing real is touched
  flutter run -d emulator-5554 --dart-define=BACKEND_MODE=firebase   # the real production project
  ```
  Firebase mode uses real production data. Sign in yourself. Do not put passwords into automated tools.
- **Emulator cannot reach Google or Firebase (`CERTIFICATE_VERIFY_FAILED: self signed certificate in certificate chain`, "Network problem. Check your connection and try again.")**
  - Cause: the Cloudflare gateway (WARP, Zero Trust) re-signs HTTPS traffic. Windows trusts its root certificate, `Gateway CA - Cloudflare Managed G4` (thumbprint `A056AFF98DE3E45A008F396977F076641FE7A289` at the time of writing). The emulator does not, so the failure appears in the app as `network-request-failed`. The request never leaves the emulator, so nothing shows in backend logs.
  - Fix (emulator only, lasts until the emulator reboots, needs a root-capable image such as the Pixel one):
    1. Export that certificate from `Cert:\LocalMachine\Root` as PEM and name it `<hash>.0`, where `<hash>` is the output of `openssl x509 -in cert.pem -subject_hash_old -noout` (Git for Windows ships `openssl.exe`).
    2. `adb root`, then push the certificate and the script below to `/data/local/tmp`.
    3. Run `adb shell sh /data/local/tmp/install_ca.sh /data/local/tmp/<hash>.0`.
    4. Restart `flutter run`. Running `adb root` restarts the debug bridge and ends any running `flutter run` session.
  - Script (`install_ca.sh`). The `awk` error that prints near the end only affects already-running apps and is harmless:
    ```sh
    #!/system/bin/sh
    # Make the emulator trust one extra CA (system store, until reboot).
    # Android 14 reads trust anchors from the conscrypt APEX, so a writable copy is
    # bind-mounted over both the classic path and the APEX path.
    set -e
    CERT="$1"
    TMP=/data/local/tmp/tmp-ca-copy
    rm -rf "$TMP"; mkdir -p -m 700 "$TMP"
    cp /apex/com.android.conscrypt/cacerts/* "$TMP"/
    cp "$CERT" "$TMP"/
    mount -t tmpfs tmpfs /system/etc/security/cacerts
    cp "$TMP"/* /system/etc/security/cacerts/
    chown root:root /system/etc/security/cacerts/*
    chmod 644 /system/etc/security/cacerts/*
    chcon u:object_r:system_file:s0 /system/etc/security/cacerts/*
    for Z in $(pidof zygote) $(pidof zygote64); do
      nsenter --mount=/proc/$Z/ns/mnt -- /bin/mount --bind /system/etc/security/cacerts /apex/com.android.conscrypt/cacerts
    done
    nsenter --mount=/proc/1/ns/mnt -- /bin/mount --bind /system/etc/security/cacerts /apex/com.android.conscrypt/cacerts
    echo "installed: $(ls /system/etc/security/cacerts | wc -l) certs in system store"
    ```
  - Chrome on the emulator still rejects the gateway certificate's validity period (`ERR_CERT_VALIDITY_TOO_LONG`); the app's own network stack does not apply that rule.
  - Real phones off the gateway are not affected. Alternative: pause WARP with `warp-cli disconnect` while testing, then `warp-cli connect`. Private DNS can help with DNS-only failures: `adb shell settings put global private_dns_mode hostname` and `adb shell settings put global private_dns_specifier dns.google`.
- Pointing a run at the Windows or Chrome device (`flutter run -d chrome`) avoids the emulator certificate problem, because those use the Windows trust store.

---

## 11. Deployment and release

**CI (GitHub Actions, `.github/workflows/`)**. Full detail is in `docs/ci-cd.md`.
- `ci.yml`: runs on pull requests and on pushes to branches other than `main`. Runs `verify.yml` only. Nothing is deployed.
- `deploy.yml`: runs on push to `main` or manually. Runs `verify` (format, analyze, two Flutter test shards, Functions build and tests, Firestore rules tests), then deploys only what changed: database migrations, functions, rules and indexes, and the web build to Hosting. A manual run deploys everything. The signed Android APK is built by `android.yml` from the same push.
- `play-store.yml` (the run is named "Publish Android closed test"): triggered by Android app changes pushed to `main`. Verifies, picks the next patch version (tags `play-v1.0.N`), builds a signed App Bundle, and uploads it to the configured closed-testing track. It cannot publish to `production`.
- Deploys are serialized (`concurrency: deploy-main`).
- The Android `versionCode` is the build's Unix time in seconds.
- A push that changes migration files applies them before the functions deploy. An app-only push skips migrations and the functions deploy.
- **Flaky step:** the App Bundle build can fail while Gradle prepares the Android SDK ("Error reading Zip content", NDK download). It is not a code problem; use "Re-run failed jobs" once.

**Manual deploys (if CI is unavailable)**
```powershell
firebase use workaxis-app
flutter build web --release --dart-define=BACKEND_MODE=firebase
firebase deploy --only firestore,storage,functions,hosting --project workaxis-app
```
Full checklist: `docs/backend-api.md`.

**Play release by hand**
- `flutter build appbundle --release --dart-define=BACKEND_MODE=firebase --build-number=<next-higher-code>` in PowerShell. Never omit the Firebase define: release startup otherwise aborts before Flutter renders the UI.
- Output: `build/app/outputs/bundle/release/app-release.aab`.
- Signing: the upload key from `android/key.properties`, with Play App Signing managing the app signing key.

---

## 12. Secrets and private data

Never commit these. All are git-ignored or stored outside the repo:
- `android/upload-keystore.jks` and `android/key.properties`: the upload key and its passwords.
- `functions/.env.workaxis-app`: database and runtime settings.
- Service account credentials, if any.

Things to remember:
- The upload keystore and both passwords must be backed up somewhere safe. Losing them requires a Play upload-key reset.
- `android/google-services.json` and `lib/firebase_options.dart` contain public client config, not secrets. They are committed.
- Test account credentials were shared in chat during development. Rotate them.
- Do not put the developer's personal data, passwords, or the keystore passphrase into commits, PRs, or external services.
- Do not probe database credentials or `.env` files to work around a blocked step.

---

## 13. Resume checklist

For a new chat, start here:

1. Read this file, then `AGENTS.md`, then `docs/architecture.md` (and `docs/ci-cd.md` or `docs/play-store-handoff.md` if the work involves releases).
2. Check state:
   ```powershell
   git status
   git log --oneline -5
   gh run list --limit 5
   ```
3. If you need to see the app, run it on an emulator (section 10). Use mock mode unless real data is needed. If the emulator shows "Network problem", apply the certificate fix in section 10.
4. Check Cloud Functions logs for errors after the latest deploy (section 6.1).
5. Decide the open items that need the developer's input:
   - The 90-day deletion job: build it, or change the policy wording.
   - Aadhaar and other personal documents: keep, mask, or drop.
   - Legal review of the privacy policy and deletion page.
   - Whether to decommission the old `omniretail-60c71` WorkAxis resources.
   - Which of the open performance items in 6.3 to take next.
   - iOS Firebase app registration.
6. Before any new deploy, run `dart format .`, `flutter analyze`, `flutter test`, and `npm test` in `functions/`. Remember that a push to `main` deploys and publishes.
