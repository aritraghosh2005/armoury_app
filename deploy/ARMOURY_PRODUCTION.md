# Armoury production runbook

Armoury uses hosted Supabase Auth, PostgreSQL and private Storage. Render/FastAPI/Compose are legacy, not used by the Flutter client. Do not shut down a legacy service before checking its other consumers. Transactional SMTP is a replaceable dependency configured in Supabase.

## Role model

| Account | Read inventory | Write inventory/photos | Approve/reject signup | Promote/demote admins |
| --- | --- | --- | --- | --- |
| Pending or disabled | No | No | No | No |
| Active viewer | Yes | No | No | No |
| Active admin | Yes | Yes | Yes, non-admin users | No |
| Active super admin | Yes | Yes | Yes | Yes |

The confirmed owner email bootstraps to Super Admin. Existing editors become viewers; none is promoted automatically. Only the Super Admin can assign or remove administrator access. The database checks current roles rather than user metadata or cached claims. Previously approved devices can work offline; changed permissions become known when a device reconnects. No remote write bypasses the server check.

## Staging and operations

1. Keep production and staging separate. Use synthetic records for routine tests. Restrict the approved inventory import to the owner's isolated private staging project and review active accounts before upload. Disable public signup, keep confirmation enabled and require MFA for operators. Check whether the website shares the project before changing Auth or roles.
2. Protect GitHub `staging` and `production` environments. Set verified, distinct repository variables `ARMOURY_STAGING_PROJECT_REF` and `ARMOURY_PRODUCTION_PROJECT_REF` at the repository level (not per environment). The unbound preflight reads those pins, then the protected job refuses to run if its project differs. Verify both from the owner dashboard; do not reuse production for staging. Set environment variable `SUPABASE_PROJECT_REF` and scoped secrets `SUPABASE_ACCESS_TOKEN` and `SUPABASE_DB_PASSWORD` for each. Run **Armoury hosted backend** with apply=false to check the exact target and planned migrations; then apply to staging. Compare migration history with any unpublished site or seed migrations before deploying. Do not reset or otherwise destroy data on a hosted project.
3. Stage tests: invalid OTP, confirmation, wait for approval, reject/reactivate, viewer permissions, admin write and ability limits, super-admin promotion/demotion while a second session is open, password recovery, two installations synchronizing offline edits and concurrent changes, image upload/display, archive/restore/purge and ZIP export. Confirm Android install and upgrade, and test real Auth mail before cutover. Log errors without secrets or user payloads.
4. Configure Edge Function secret `ARMOURY_MEDIA_GC_SECRET` in Supabase and the same value in Vault under `armoury_media_gc_secret` (at least 32 random characters). Set the Vault secret `armoury_project_url` to the confirmed project origin and enable pg_net. In each environment, schedule and verify this operator-only job:
```sql
select cron.schedule('armoury-media-gc', '*/10 * * * *', $job$
  select net.http_post(
    url := rtrim(project.decrypted_secret, '/') || '/functions/v1/armoury-media-gc',
    headers := jsonb_build_object('Content-Type','application/json',
      'X-Armoury-GC-Secret',token.decrypted_secret),
    body := '{}'::jsonb
  )
  from vault.decrypted_secrets project cross join vault.decrypted_secrets token
  where project.name='armoury_project_url' and token.name='armoury_media_gc_secret';
$job$);
```

The Archive SQL scheduler and the media worker schedule are separate. Inspect the worker's actual HTTP response and confirm the photo queue drained; a successful Cron record alone is not enough. Use only the dedicated worker trigger secret in pg_net request headers. [Supabase notes that database roles can read queued pg_net headers](https://supabase.com/kb/troubleshooting/database-roles-can-read-request-headers-queued-by-pg_net-ad6357); choose an external scheduler if your database-role trust model does not permit this.

## Email on the free plan

Deploy the static `armoury-email-help` function and confirm its public GET response before setting the hosted Auth Site URL to `https://<project-ref>.supabase.co/functions/v1/armoury-email-help`. Never push the entire local Auth configuration to a hosted project. Confirm signup is disabled and the email provider and confirmation are enabled. Preview changes and allow only the intended properties.

With the default sender, check delivery to each authorized pilot recipient. Default emails contain a one-use link. Copy the original link without opening it and paste it into the corresponding invitation, sign-in or recovery field in the app. The app verifies the token with the configured project, ignores the redirect address and checks the account email. Never share links or codes. A browser click can consume the token. Use a new email for sign-in or reset. Custom code templates are optional and may require a separate provider. Do not assume the default sender can reach all teammates.

## Initial inventory

Use Python 3.11+ on a trusted operator machine with the private export outside the checkout. Dry runs never contact the backend. For hosted operations provide `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` in the process environment only. The exact destination must match the reviewed project reference.

~~~sh
python tool/import_inventory.py /private/inventory.zip
python tool/import_inventory.py /private/inventory.zip --apply <staging-ref>
python tool/import_inventory.py /private/inventory.zip --verify <staging-ref>
~~~

The ZIP must contain `inventory.csv` and one referenced photo per row under `images/`. The CSV omits internal IDs, so normalized UTC creation times identify rows. Duplicate instants are rejected. Keep the original export unchanged. The importer refuses to overwrite conflicting records, resurrect tombstones or replace stored bytes. After an interruption rerun with the same file. Verification checks every field and compares every downloaded photo byte. This is an initial catalog import, not a two-way sync or a replacement for a database backup. Review existing rows and unmatched identities before authorizing a production import.

## Ownership and migrations

Inspect the private allowlist before cutover. Historical migrations bootstrap the original identity. Never blindly replay them on a populated project with incomplete migration history. Compare deployed definitions, grants and constraints, review pending SQL and rehearse on a restored copy. If the allowlist would change unexpectedly, stop.

Keep the existing owner until the intended successor has a confirmed address, an independently verified password and authenticator, a working recovery path and a tested device. Review unsynced edits on all devices. Perform any authorized owner transfer as one audited server-side transaction, maintaining the single-owner constraint. Verify fresh and stale sessions before retiring other accounts.

## Production and Android distribution

1. Verify database and separate private Storage backups, and rehearse restoration. Never use an old backup to overwrite unreviewed newer writes. Compare the staging and production revisions and run the production dry-run. Preserve existing inventory and accounts; no schema reset, no DNS or billing changes without approval.
2. Protect `SUPABASE_PROJECT_REF`, `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` and `ANDROID_SIGNING_SHA256` as GitHub production environment variables; the app build requires the canonical HTTPS origin for that project reference. Set the keystore and passphrases as protected `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD` secrets. Match the existing Team Orcus signer for in-place updates. Phones with a debug-signed install may need to export local data before switching. Before enabling the build, record the verified application ID in `ANDROID_EXPECTED_APPLICATION_ID` and the highest observed version code across distributed APKs in `ANDROID_MAX_DISTRIBUTED_VERSION_CODE`. Set both as protected production environment variables; do not guess from `pubspec.yaml`. Dispatch with a larger `version_code`; both build formats receive the explicit number, and the signed APK's manifest is checked against the expected package and version before it can become an artifact.
3. Build and verify the signed APK/AAB with **Armoury validation and Android release** before role cutover. The workflow requires the intended certificate on the APK and on every payload entry in the AAB, an HTTPS backend and a Supabase publishable key. It generates SHA-256 checksums and artifacts; it does not publish automatically. Old clients do not understand Super Admin, so coordinate access to the signed upgrade with the backend cutover.
4. Apply reviewed production migrations and Edge Functions, verify the expected role and inventory flows with pilot accounts, then distribute. Roll back only to a compatible function/client; otherwise prefer a reviewed forward migration. Monitor Auth delivery, function failures and stalled media cleanup.
5. Do not seed until the owner supplies and approves the inventory. Validate an operator-only seed privately in staging, keep stable IDs and treat existing records/tombstones as authoritative. Never upload a ZIP or real inventory history to GitHub or put it in an APK.

References: [Supabase production checklist](https://supabase.com/docs/guides/deployment/going-into-prod), [deployment environments](https://supabase.com/docs/guides/deployment/managing-environments), [Storage schema](https://supabase.com/docs/guides/storage/schema/design), [Flutter Android release](https://docs.flutter.dev/deployment/android).

## Android upgrade and legacy data rehearsal

Android system backup and device transfer exclude private app state. Same-device upgrades should retain data; on a new device, sign in and sync, and use an explicit in-app export for any unsynced local-only data. Never transfer a sign-in session or device identity.

The workflow checks ZIP alignment for the APK and ELF alignment for the APK and AAB, and rejects recognized inventory or signing files in the payload. Still install and launch on a 16 KB device separately.

Do not assume the GitHub v1.0.0 download is the same as the later Team Orcus APK. The published v1.0.0 APK (SHA-256 3109ef53390862934f5985ecc940f262dbc5a200c017c6df6796d96d53b78f19) was verified as version code 1, Android Debug signer SHA-256 0f10de7c481aea4513dc4fb854df1ef677061e28ee2e0c1a8e9332c7eab786df, and used `com.orcus.armoury_flutter`; current source uses `com.armoury`. Verify the actual public APK's SHA-256 against GitHub's release asset metadata, then record package and version using `apkanalyzer apk summary` and signer using `apksigner verify --print-certs`. Repeat for the exact old APK used by a teammate and for the candidate. A matching package and signer (or valid signer rotation) and a higher candidate version code are required for the intended in-place upgrade. Never tell users to uninstall as a migration step.

- Matching package and signer: on a disposable device, install the old build, create a synthetic record with an image, then install the candidate over it. Verify the record and image after restart and exercise staging sync without duplicating the record. Use a test account and never connect the rehearsal to production.
- Different package: retain both apps. Export a ZIP containing a synthetic record and image from the exact old APK and verify the import into a clean candidate on a disposable device. Confirm the record and image survive restart. Test sync separately in staging as an approved admin; the internal legacy importer adds new records only and rejects conflicting data. The public Config screen is export-only. An unreviewed legacy ZIP is never a production restore or a seed source.
- Same package but different signer: preserve the old install and export. Test the export/import across two disposable devices or clean snapshots; do not uninstall on the original device to test compatibility.

Record results, baseline and candidate hashes, and whether the release is an in-place upgrade or requires an explicit migration before distributing it. If the old install or its exact APK is unavailable, label that upgrade path unverified.
