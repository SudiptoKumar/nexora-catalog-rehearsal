# nexora-catalog-rehearsal — Stage 6F.4 test catalog trust

**TEST ONLY.** This repository holds the rehearsal catalog signing
trust for NEXORA Browser Stage 6F.4 (installed removal-bearing
catalog activation), authorized by Karn on 2026-12-18. Nothing here
is production: production builds trust only slot 1
(`nexora-catalog-1`) and the production pointer in
`parkerlovealex/NEXORA`; they reject everything signed here as an
untrusted key id (verified locally with the app's own verifier).

## Chain

Built from the real bundled seq-3 catalog artifacts with the
production publisher's logic (`build_chain.py`):

| Release | Sequence | Type | Notes |
|---|---|---|---|
| `catalog-2026.12.18.1` | 4 | ordinary | bundled artifacts, identity re-issued |
| `catalog-2026.12.18.2` | 100 | removal-bearing | removes `redmi-14c`, `messenger-android-appua-kt-v1`, `opera-136` (authenticated `breakingChanges` in the signed manifest) |

Signed with the rehearsal-only Ed25519 key
`nexora-catalog-rehearsal-1`
(public key `6xt0XJH2KuHrHMOWC3yUPP6Hy/qHNpQW/cg26Hd7BFE=`).
The private key lives only as this repo's Actions secret
`CATALOG_REHEARSAL_SIGNING_KEY` and in the owner's local key store;
it is never committed. `chain/chain-summary.json` pins every asset
hash; `verify_chain.mjs` re-verifies signatures/hashes/schema with
the app's own TypeScript verifier.

Discovery pointer: branch `catalog-pointer`, file
`catalog-latest.json` (phase A = seq4; the rig flips it to seq100
mid-run and resets it afterwards). Pointer variants are in `chain/`.

## Overlay (rehearsal build only)

`overlay_catalog.py` is applied to a disposable checkout of the
pinned app commit in CI — never committed to the app repo. It
asserts the checkout is production-configured exactly, then
overlays slot 2 with the rehearsal key (slot 1 byte-identical),
points pointer/discovery/asset URLs at this repo, and flips
`createUpdaterArtifacts` off so no updater signing key is needed
here. Post-overlay assertions fail the build if any production
catalog string survives or test trust leaks to another surface.

## Workflows

- `publish-chain.yml` — (re)publish the two catalog releases +
  pointer branch from `chain/` (idempotent).
- `catalog-rig.yml` — build the overlay app from a pinned app
  commit, install on a Windows runner, run `rig-catalog.ps1`:
  seq4 stage/activate, seq100 removal-required stage, decline
  (Cancel + Discard, active unchanged), approve → atomic commit →
  restart seq100 active, rollback → seq4, re-stage removal chain.
  `build_only: true` dry-runs the build half.
