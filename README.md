# ORCUS · ARMOURY

Armoury is Team Orcus’s shared Android inventory for workshop equipment, tools, and supplies. Browse, search, and count stock on the device. Approved editors can keep working offline, and their queued changes sync when the device reconnects. Supabase provides sign-in, shared inventory, private photos, and activity history.

**Current source version** `1.1.0+2012` · [GitHub checks](https://github.com/aritraghosh2005/armoury_app/actions/workflows/build_release.yml) · [Production runbook](deploy/ARMOURY_PRODUCTION.md)

- [Install or upgrade](#install-or-upgrade)
- [Sign in and get approved](#sign-in-and-get-approved)
- [Use the inventory](#use-the-inventory)
- [Offline work and sync](#offline-work-and-sync)
- [Export, import, and backups](#export-import-and-backups)
- [Architecture](#architecture)
- [Develop and test locally](#develop-and-test-locally)
- [Release and deployment](#release-and-deployment)
- [Troubleshooting](#troubleshooting)

## Install or upgrade

Armoury requires Android 7.0 (API 24) or later. Ask the team operator for the approved APK and SHA-256 checksum for your environment.

| Build | Android package | Use |
| --- | --- | --- |
| Armoury | `com.armoury` | Team distribution after production acceptance |
| Armoury Staging | `com.armoury.staging` | Testing with a separate Supabase project and app installation |
| Public v1.0.0 | `com.orcus.armoury_flutter` | Historical GitHub release with its own package and signing certificate |

For an in-place update, Android requires the same package ID, a compatible signing certificate, and a suitable version code. Before changing phones or replacing an installation, sync and confirm the latest items and photos on another approved device. Export the inventory and preserve any unsynced edits or photos separately. Keep the old installation available until you have verified the replacement. The runbook lists the checks for each upgrade path. [Android upgrade and legacy data rehearsal](deploy/ARMOURY_PRODUCTION.md#android-upgrade-and-legacy-data-rehearsal)

## Sign in and get approved

1. Give the team operator the email address you want to use. For a new invitation, choose **Accept an invitation** and enter that address. If your invitation is already confirmed, choose **Send sign-in email**.
2. Press and hold the action button in the email, choose **Copy link**, and paste the unopened link into Armoury. Enter the email code instead when your message supplies one. Keep links and codes private. A browser click can use up a link. If that happens, return to the app and request a fresh sign-in email.
3. Wait for an administrator to approve access. Email verification confirms your address. The team separately approves your inventory permissions.
4. Admins and the super admin use **Admin password sign-in**, followed by an authenticator code. For password recovery, paste the original reset link or enter the reset code inside Armoury. If an authenticator is enrolled, recovery also requires an enrolled factor.

| Role or account state | Shared inventory | Account management |
| --- | --- | --- |
| Pending or disabled | Access blocked | None |
| Viewer | Browse, search, and view available photos | None |
| Admin | Viewer access plus editing inventory, managing photos, and restoring or permanently removing archived items | Approve and manage viewer access |
| Super admin | Same inventory permissions as an admin | Manage viewer access and assign or remove admin roles |

Hosted signup is invitation-only in the release configuration. On the Supabase free plan, Armoury supports the default one-time email links. Delivery depends on the project's sender settings and recipient eligibility. The app checks the link against its configured project, verifies the email address, and ignores the browser redirect. [Hosted email setup](deploy/ARMOURY_PRODUCTION.md#email-on-the-free-plan)

## Use the inventory

Swipe between spaces or use the bottom tabs. Armoury uses bundled JetBrains Mono and offers light and dark themes in Config.

| Space | What goes there |
| --- | --- |
| Home | Counts and a consolidated view of the catalog |
| Crate | Materials and parts such as extrusions, motors, and chassis pieces |
| Toolkit | Reusable tools such as multimeters, soldering irons, and wire strippers |
| Cupboard | Hardware and consumables such as screws, capacitors, and heat-shrink tubing |

- **Find items.** Tap **SEARCH_** or double-tap an open area. Use text and category filters to narrow the results.
- **Add or edit.** With edit access, tap **+ ADD** or open a card. Record the name, category, quantity, status, and relevant details. Add a photo from the camera or gallery. The **−** and **+** controls record stock adjustments.
- **Review activity.** Open **Config → Recent Activity** for shared changes and their actor, device, and time. Locally queued edits appear in shared activity after the server accepts them.
- **Archive and restore.** **PURGE** on a component card moves the item to Archive. Open **Config → Archive** to review deleted items. Admins can restore or permanently remove them during the seven-day retention period.

## Offline work and sync

Armoury stores approved inventory and pending edits in on-device SQLite. With an established session, you can browse the last synced catalog offline and, with edit access, queue changes. First sign-in, approval, and retrieval of photos that are missing from the local cache need a connection.

When the app is active and connected, it pushes queued operations and pulls shared changes by server revision. Operation IDs let the server recognize retries, edits apply to the fields you changed, and stock adjustments use atomic deltas. After an item is archived, a stale edit cannot recreate it. The server rechecks current account and device access on sync. Rejected edits can be preserved locally while the device continues receiving approved changes. If syncing fails, keep the original installation and ask an admin to review access before clearing app data.

## Export, import, and backups

- **Export from the app.** Open **Config → Download Inventory + Photos (.ZIP)**. The export contains `inventory.csv` with item details and timestamps, plus photos under `images/` referenced by relative paths. The archive may contain private inventory. Store it in an approved location.
- **Import as an operator.** Use the CSV importer for a reviewed initial inventory package. By default it validates locally and makes no backend requests. It checks timestamps and photo references, rejects conflicting records, and supports a readback check after the upload. The runbook covers staging, project selection, and verification. [Initial inventory procedure](deploy/ARMOURY_PRODUCTION.md#initial-inventory)
- **Back up the backend.** Keep separate PostgreSQL and private Storage backups. The app export is a portable inventory snapshot. Database and Storage backups are needed to recover access records, sync history, and the full hosted state. [Production and distribution procedure](deploy/ARMOURY_PRODUCTION.md#production-and-android-distribution)

~~~sh
python tool/import_inventory.py "/path/to/inventory.zip"
~~~

## Architecture

Flutter renders state from Riverpod ViewModels. Repositories read and write SQLite and queue local changes. The sync coordinator sends those operations through Supabase RPCs and applies the shared revision feed. PostgreSQL holds the shared record and enforces account roles, device access, and privileged authentication. Private Supabase Storage serves images through the media gateway.

| Path | Responsibility |
| --- | --- |
| [`lib/screens`](lib/screens) and [`lib/widgets`](lib/widgets) | Sign-in, catalog, detail views, and settings |
| [`lib/providers`](lib/providers) and [`lib/models`](lib/models) | App state, actions, and inventory models |
| [`lib/core/database`](lib/core/database), [`lib/core/repositories`](lib/core/repositories), and [`lib/core/sync`](lib/core/sync) | Local database, queued operations, and shared change feed |
| [`lib/services`](lib/services) | Authentication, MFA, password recovery, and inventory packages |
| [`supabase/migrations`](supabase/migrations) and [`supabase/functions`](supabase/functions) | Schema, access rules, inventory RPCs, media gateway, cleanup worker, and email help page |
| [`test`](test), [`supabase/tests`](supabase/tests), and [`tool`](tool) | Flutter regression tests, database and Auth tests, and import tooling |
| [`android`](android) and [`.github/workflows`](.github/workflows) | Android packaging, CI, and controlled releases |
| [`backend`](backend) and [`compose.yaml`](compose.yaml) | Legacy FastAPI and Compose reference |

## Develop and test locally

Install Flutter 3.50.1, JDK 17, the Android SDK and emulator, Node.js 24, Docker, and Python 3.11 or later. The version pins and CI setup are in the [validation workflow](.github/workflows/build_release.yml).

~~~sh
git clone https://github.com/aritraghosh2005/armoury_app.git
cd armoury_app
flutter pub get --enforce-lockfile
npm ci
~~~

For local email testing, set `enable_signup = true` under `[auth.email]` in your disposable local checkout to enable the email provider. Keep `enable_signup = false` and `enable_anonymous_sign_ins = false` under `[auth]` to retain invitation-only access. This is the same local setup the CI workflow verifies. Keep this config change out of commits and hosted projects. Restart the local stack if you change its Auth configuration.

~~~sh
npx --no-install supabase start
npx --no-install supabase status
~~~

Use operator-created test invitations and read the emails in Mailpit at `http://127.0.0.1:55425`.

Copy the local **publishable** key from the status output into `LOCAL_PUBLISHABLE_KEY` in your shell. The Android emulator uses `10.0.2.2` to contact the host. The API uses port `55421`.

~~~sh
flutter run --dart-define=SUPABASE_URL=http://10.0.2.2:55421 --dart-define="SUPABASE_PUBLISHABLE_KEY=$LOCAL_PUBLISHABLE_KEY"
~~~

Use `$env:LOCAL_PUBLISHABLE_KEY` in the command above in PowerShell. Release builds use the configured HTTPS Supabase project URL and its publishable key. Keep database passwords, service role keys, SMTP credentials, and signing material out of the app and Git.

~~~sh
flutter analyze
flutter test
python -m unittest discover -s tool
npx --no-install supabase test db
~~~

GitHub CI also checks the deployment guards and Edge Function types, applies the migrations to a disposable local database, and exercises invitation, approval, MFA, password recovery, permission changes, retries, and private photo access. Use a fresh disposable stack for the end-to-end smoke test. [CI workflow](.github/workflows/build_release.yml)

## Release and deployment

The Git repository contains the 1.1 release candidate. Build 2012 was signed and verified on a 16 KB Android emulator. Staging has the reviewed database changes and validated inventory. Production distribution still requires a hosted rollout and acceptance. Use the approved staging build for testing.

1. Run the validation checks and review the hosted backend workflow in plan mode against the pinned staging project.
2. Apply the reviewed migrations and functions to staging. Test email delivery, account permissions, private photos, sync, and an Android upgrade. Review whether the production project is shared with other services before scheduling cutover.
3. Verify database and Storage backups and rehearse recovery. Coordinate production migrations, invite and owner acceptance, and distribution of the approved candidate.
4. Use the protected Android release workflow to build a signed APK, an Android App Bundle, and SHA-256 checksums. The workflow verifies the package, version code, signing certificate, native architectures, and 16 KB compatibility. Verify the artifacts and real-device behavior before distributing the APK or publishing the bundle.

[Hosted backend workflow](.github/workflows/deploy_supabase.yml) · [Signed Android build workflow](.github/workflows/build_release.yml) · [Production runbook](deploy/ARMOURY_PRODUCTION.md)

## Troubleshooting

| What you see | What to do |
| --- | --- |
| A browser opens or shows `localhost:3000` | Return to the app. Request a fresh sign-in email and paste its unopened action link. For an unconfirmed invitation that has expired, ask the operator for a fresh invitation. |
| Pending approval | Ask a team admin to approve the invited email address in the correct environment. |
| Sign-in succeeds but items are missing | Confirm that the app is connected to the intended environment and let it sync. Check the appropriate space and clear any search filter. |
| An edit or photo has not reached another device | Reconnect and check shared activity and the other device. Keep the local installation and photos if an edit is still pending or was rejected. |
| Android refuses an update | Verify the package, signing certificate, and version code with the operator. Keep the old installation and its data available. |
| Local sign-in email is absent | Check that the local email provider is enabled for the disposable stack, and open Mailpit on the host. |

Developed by **Team Orcus**. Report reproducible bugs with the build number and environment. Keep sign-in links, credentials, and private inventory out of public issues. [GitHub issues](https://github.com/aritraghosh2005/armoury_app/issues)
