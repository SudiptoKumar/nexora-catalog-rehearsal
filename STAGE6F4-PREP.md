# Stage 6F.4 preparation — rehearsal catalog trust infrastructure

Karn authorization 2026-12-18: "Yes — create test catalog key + repo
for removal test". Prepared 2026-12-18. Production catalog key,
pointer, releases and app repo untouched (assertions below).

## Repo

- `parkerlovealex/nexora-catalog-rehearsal` creation attempted first:
  impossible — parkerlovealex is a user account and the available
  credential is SudiptoKumar (org-create returned 404).
- Created instead, disclosed: **`SudiptoKumar/nexora-catalog-rehearsal`,
  public**, https://github.com/SudiptoKumar/nexora-catalog-rehearsal
  main `44dd8e7c0385ecb456abee262f8cfdf4691b218a` (23 files: chain,
  overlay, rig, workflows, README). Branch `catalog-pointer` holds
  `catalog-latest.json` (phase A = seq4).

## Test key

- Key id `nexora-catalog-rehearsal-1`, Ed25519, same format as
  production (PKCS8 PEM private, raw 32-byte public base64 in slot).
- Public key: `6xt0XJH2KuHrHMOWC3yUPP6Hy/qHNpQW/cg26Hd7BFE=`
  raw-bytes SHA-256 `722f4f6c61188e04187c87e9e2ceb7c9f2d33946c81ec8b33794e81b7ff1f2fb`;
  base64-string SHA-256 `0235f9c9b805c6ef31dec7cee95b2b52694155499476bd24e1c11b2fb1337aa6`.
- Private key only in: repo Actions secret
  `CATALOG_REHEARSAL_SIGNING_KEY` (sealed-box upload, listed back)
  and local `~/workspace/nexora-browser/keys/nexora-catalog-rehearsal.key`
  mode 600 (+ `.pub`). Never committed, never printed. Production
  private key never read.

## Chain (genuine, signed, published)

Built by `build_chain.py` using the production publisher's own
functions from the real bundled seq-3 artifacts; verified by
`verify_chain.mjs` with the app's own `catalogVerify.ts` /
`catalogLoader.ts` / `catalogPointer.ts` (15/15 PASS, including:
both manifests REJECTED by production slots alone as untrusted key
id; snapshots validate; pointers parse + manifest precheck).

- seq4 ordinary `2026.12.18.1` tag `catalog-2026.12.18.1`:
  bundled artifacts identity-re-issued only (44 android, 12 templates).
- seq100 removal-bearing `2026.12.18.2` tag `catalog-2026.12.18.2`:
  smallest multiple of 100 above 4 (also above bundled 3, so direct
  3→100 is a valid single step; `chain/pointer-seq100-direct.json`
  variant included). Authenticated `breakingChanges`:
  removedDevices `[redmi-14c]`, removedTemplates
  `[messenger-android-appua-kt-v1]`, removedBrowserVersions
  `[opera-136]` (43 android, 11 templates).
- Published via `publish-chain.yml` run 50175753680 (success):
  both releases non-draft/non-prerelease, 5 assets each, GitHub
  digests match local hashes; `releases/latest` = seq100 tag;
  unauthenticated raw pointer fetch = seq4 phase A; seq100 manifest
  download byte-identical (sha256 `5c3175e6…`).
- Asset hashes: `chain/chain-summary.json` (seq4 manifest
  `b9ff5433…` 974 B, sig `d37edb8e…`; seq100 manifest `5c3175e6…`
  1126 B, sig `491413ab…`; full table in the summary file).
- Only the 3 required artifacts per release (no uaCatalog /
  groupedIndex — both optional in the loader role registry).

## Overlay mechanism (`overlay_catalog.py`, workspace/test-repo only)

Asserts production config exactly first (slot1 key id + pubkey
sha256 `41fcb497…` of base64 string, slot2 empty, all production
pointer/discovery/asset strings exactly once,
createUpdaterArtifacts true), then overlays exactly:
slot2 ← rehearsal key (slot1 byte-identical — the designed
rotation-slot mechanism); pointer URLs (TS+Rust, both sources) →
`raw.githubusercontent.com/SudiptoKumar/nexora-catalog-rehearsal/catalog-pointer/catalog-latest.json`;
asset derivation + discovery/release-list endpoints → test repo;
`createUpdaterArtifacts` true→false (build-only, so no updater
signing key is needed in the test repo; version/endpoint stay
production's). Post-assertions: slot1 byte-identical, no production
catalog string survives in the 4 files, rehearsal key id nowhere
else in src/src-tauri. Rust asset-host allowlist unchanged
(github.com already covers the test repo). Dry-run PASS:
`--check-only` against pinned f64 checkout + full overlay on a
scratch copy. Never committed to the app repo.

## Rig (`catalog-rig.yml` + `rig-catalog.ps1`, test-repo side)

Manual dispatch, pinned app SHA input (default 2d486bfd…),
`build_only` input for dry-run. Build job: overlay → integrity →
frontend → chain verify with app verifier → NSIS. Rig job
(Windows): install; pointer seq4 → Check now → staged verified,
pointer absent → Activate → restart seq4 active; flip pointer
seq100 → removal-required status + authenticated lists in
staged.json, active/pointer byte-identical; Activate → confirmation
dialog lists removals → Cancel (decline: unchanged, staging kept)
→ Discard → re-stage; Activate → "Activate with these removals" →
atomic commit (current seq100, previous seq4) → restart seq100
active; Roll back → restart seq4 → re-stage removal chain →
Discard. Pointer reset to seq4 always() afterwards. Evidence:
notes, screenshots, catalog-store copies/inventories, summary.json.
Pointer CDN caching handled by bounded Check-now retries (45 s
cadence, 900 s windows).

## Production untouched assertions

Pinned checkout f64 at 2d486bfd…, `git status` clean, file hashes
unchanged before/after this preparation:
catalogKeys.ts `3e780e04…`, catalogPointer.ts `13dbe869…`,
catalog_store.rs `75b5587a…`. No production release/pointer/key
movement; test manifests verify as untrusted under production slots.

## Build dry-run

`catalog-rig.yml` build_only run **50177468481 SUCCESS** (pinned
2d486bfd…, ~28 min): overlay assertions, catalog integrity,
frontend build, chain verify with app verifier, NSIS bundle,
installer artifact `catalog-rig-installer` 17,750,147 B
sha256 `4b478f78…`. Two CI-only defects found+fixed on the way
(Windows ESM path in verify script; CRLF checkout of chain assets
→ `.gitattributes chain/** -text`; verify script now constructs
the production slot table explicitly since CI checkout is overlaid).

## NOT VERIFIED / blockers

- Installed rig not yet run end-to-end (parent runs after C1–C3
  merge, dispatch `catalog-rig.yml` with build_only=false).
- Rig UI text assumptions are the en i18n strings at the pinned
  commit; first real run may need label/timing adjustments
  (screenshots + UIA dumps are captured on failure).
- Catalog card auto-check/throttle behaviour on first launch is
  handled generically (wait-for-status + periodic Check now) but
  unproven installed.
- raw.githubusercontent pointer cache lag after mid-rig flip is
  bounded-retry handled, unproven installed.
