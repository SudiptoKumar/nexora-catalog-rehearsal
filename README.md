<div align="center">

<img src=".github/assets/logo.svg" alt="NEXORA Catalog Rehearsal logo" width="112" height="112" />

# NEXORA Catalog Rehearsal

**TEST ONLY — rehearsal catalog trust for Stage 6F.4.**

Holds the rehearsal signing trust for installed removal-bearing catalog activation. Nothing here is production; production builds reject everything signed here.

[![Live](https://img.shields.io/badge/Live-GitHub-111111?style=for-the-badge&logo=vercel&logoColor=white)](https://github.com/SudiptoKumar/nexora-catalog-rehearsal)
[![TEST%20ONLY](https://img.shields.io/badge/TEST%20ONLY-111111?style=for-the-badge)](#tech-stack)

**[Open NEXORA Catalog Rehearsal](https://github.com/SudiptoKumar/nexora-catalog-rehearsal)**

</div>

## Screenshots

<div align="center">

<img src=".github/assets/screenshot-desktop.png" alt="NEXORA Catalog Rehearsal desktop screenshot" width="820" />

| Phone |
| :---: |
| <img src=".github/assets/screenshot-phone.png" alt="NEXORA Catalog Rehearsal phone screenshot" width="300" /> |

</div>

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

## Privacy and safety

- Test/diagnostic scope only; no production data.
- Secrets live in GitHub Actions secrets, never in the repository.

## Tech stack

| Layer | Technology |
| --- | --- |
| Status | TEST ONLY, not production |
| Signing | Ed25519 rehearsal key |
| CI | GitHub Actions publish and rig workflows |

## Author

**Sudipto Kumar (Karn)**

[Portfolio](https://sudiptokumar.vercel.app) · [GitHub](https://github.com/SudiptoKumar) · [LinkedIn](https://www.linkedin.com/in/sudipto-kumar) · [Support](https://buymeacoffee.com/sudiptokumar)

## Features

| Feature | What it does |
| --- | --- |
| Chain | Seq 4 ordinary and seq 100 removal-bearing catalog releases |
| Signing | Rehearsal-only Ed25519 key, private key only in Actions secret |
| Verification | verify_chain.mjs re-verifies with the app's own verifier |
| Overlay | Applied only to disposable CI checkouts, never the app repo |

## How it works

See the detailed notes below — this repository is a test/diagnostic aid for NEXORA, not a public product.

## Project structure

```text
.github/   Workflows and README assets
README.md  This file
```
