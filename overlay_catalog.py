#!/usr/bin/env python3
"""Stage 6F.4 rehearsal catalog-trust overlay + isolation assertions.

Lives OUTSIDE the app repo (workspace / rehearsal repo only); applied
to a disposable checkout of the pinned app commit in CI, never
committed to parkerlovealex/NEXORA-Browser.

  overlay_catalog.py --app <checkout> [--check-only]

BEFORE touching anything it asserts the checkout is production
exactly for every catalog-trust surface:
  * catalogKeys.ts slot 1 = nexora-catalog-1 with the production
    public key (SHA-256 of the base64 string), slot 2 empty;
  * catalogPointer.ts pointer URLs + asset-repo derivation are the
    production parkerlovealex/NEXORA ones;
  * catalogDiscovery.ts releases endpoint is production;
  * catalog_store.rs DISCOVERY_ENDPOINT / POINTER_PAGES_URL /
    POINTER_RAW_URL / RELEASE_LIST_ENDPOINT are production.
Any drift fails: a rehearsal build must never silently start from
something that is not production.

It then overlays exactly:
  * slot 2 <- nexora-catalog-rehearsal-1 + rehearsal public key
    (slot 1 stays byte-identical: this is the designed rotation-slot
    mechanism, and the rig proves a slot-2-signed chain activates
    while slot 1 trust is untouched);
  * pointer URLs (TS + Rust, both sources) ->
    raw.githubusercontent.com/SudiptoKumar/nexora-catalog-rehearsal/
    catalog-pointer/catalog-latest.json;
  * asset URL derivation + discovery/release-list endpoints ->
    SudiptoKumar/nexora-catalog-rehearsal.
Plus one build-only change: bundle.createUpdaterArtifacts
true -> false in tauri.conf.json (asserted before/after), so the
catalog rig build needs no Tauri updater signing key in the test
repo. The app version and updater endpoint stay production's
(2.3.0; production latest is older, so no app update is offered);
this rig tests catalog trust only, not app self-update (6E owns
that, with its own overlay/key). Nothing else changes. The Rust
asset-host allowlist (github.com / objects / release-assets)
already covers the test repo and is NOT widened.

AFTER assertions: slot 1 byte-identical, slot 2 exactly the
rehearsal key, no production catalog endpoint/repo string remains
in the four overlaid files, and the rehearsal key id appears
nowhere else in src/ or src-tauri/src/ (test trust cannot leak
into a second surface). --check-only runs only the BEFORE
assertions (dry-run against a production checkout).
"""
import argparse
import hashlib
import re
import sys
from pathlib import Path

PROD_KEY_ID = "nexora-catalog-1"
PROD_PUBKEY_B64 = "rX3KuDDgiworoiYGN1zM8PxniW0KTaO763uatWBcLSk="
PROD_PUBKEY_SHA256 = hashlib.sha256(PROD_PUBKEY_B64.encode()).hexdigest()
TEST_KEY_ID = "nexora-catalog-rehearsal-1"
TEST_PUBKEY_B64 = "6xt0XJH2KuHrHMOWC3yUPP6Hy/qHNpQW/cg26Hd7BFE="
TEST_PUBKEY_SHA256 = hashlib.sha256(TEST_PUBKEY_B64.encode()).hexdigest()

TEST_REPO = "SudiptoKumar/nexora-catalog-rehearsal"
TEST_POINTER_URL = (
    f"https://raw.githubusercontent.com/{TEST_REPO}"
    "/catalog-pointer/catalog-latest.json"
)
REPLACEMENTS = {
    "src/entities/catalog/model/catalogPointer.ts": [
        ("https://parkerlovealex.github.io/NEXORA/catalog-latest.json", TEST_POINTER_URL),
        ("https://raw.githubusercontent.com/parkerlovealex/NEXORA/catalog-pointer/catalog-latest.json", TEST_POINTER_URL),
        ("https://github.com/parkerlovealex/NEXORA/releases/download/", f"https://github.com/{TEST_REPO}/releases/download/"),
    ],
    "src/entities/catalog/model/catalogDiscovery.ts": [
        ("https://api.github.com/repos/parkerlovealex/NEXORA/releases/latest",
         f"https://api.github.com/repos/{TEST_REPO}/releases/latest"),
    ],
    "src-tauri/src/catalog_store.rs": [
        ("https://api.github.com/repos/parkerlovealex/NEXORA/releases/latest",
         f"https://api.github.com/repos/{TEST_REPO}/releases/latest"),
        ("https://parkerlovealex.github.io/NEXORA/catalog-latest.json", TEST_POINTER_URL),
        ("https://raw.githubusercontent.com/parkerlovealex/NEXORA/catalog-pointer/catalog-latest.json", TEST_POINTER_URL),
        ("https://api.github.com/repos/parkerlovealex/NEXORA/releases?per_page=100",
         f"https://api.github.com/repos/{TEST_REPO}/releases?per_page=100"),
        # cfg(test) fixture URL for validate_asset_url (host-only policy);
        # replaced too so no production catalog string survives anywhere.
        ("https://github.com/parkerlovealex/NEXORA/releases/download/x/devices.json",
         f"https://github.com/{TEST_REPO}/releases/download/x/devices.json"),
    ],
}
KEYS_FILE = "src/entities/catalog/model/catalogKeys.ts"
SLOT2_EMPTY = "{ slot: 2, keyId: null, publicKeyBase64: null }"
SLOT2_TEST = (
    "{\n"
    "    slot: 2,\n"
    f'    keyId: "{TEST_KEY_ID}",\n'
    f'    publicKeyBase64: "{TEST_PUBKEY_B64}",\n'
    "  }"
)
PROD_CATALOG_STRINGS = [
    "parkerlovealex.github.io/NEXORA",
    "raw.githubusercontent.com/parkerlovealex/NEXORA",
    "github.com/parkerlovealex/NEXORA/releases",
    "api.github.com/repos/parkerlovealex/NEXORA",
]


def fail(msg):
    print(f"::error::overlay_catalog: {msg}", file=sys.stderr)
    raise SystemExit(1)


def sha(text):
    return hashlib.sha256(text.encode()).hexdigest()


def slot1_block(keys_text):
    m = re.search(r"\{\s*slot: 1,.*?\n  \}", keys_text, re.S)
    if not m:
        fail("catalogKeys.ts: slot 1 block not found")
    return m.group(0)


TAURI_CONF = "src-tauri/tauri.conf.json"


def assert_production(app: Path) -> dict:
    texts = {}
    for rel in [KEYS_FILE, TAURI_CONF, *REPLACEMENTS]:
        p = app / rel
        if not p.is_file():
            fail(f"missing file in app checkout: {rel}")
        texts[rel] = p.read_text(encoding="utf-8")
    keys = texts[KEYS_FILE]
    if f'keyId: "{PROD_KEY_ID}"' not in keys:
        fail("catalogKeys.ts: production slot-1 key id not found")
    if PROD_PUBKEY_B64 not in keys or sha(PROD_PUBKEY_B64) != PROD_PUBKEY_SHA256:
        fail("catalogKeys.ts: production slot-1 public key mismatch")
    if SLOT2_EMPTY not in keys:
        fail("catalogKeys.ts: slot 2 is not empty (not production config)")
    if TEST_KEY_ID in keys or TEST_PUBKEY_B64 in keys:
        fail("catalogKeys.ts: rehearsal trust already present pre-overlay")
    for rel, pairs in REPLACEMENTS.items():
        for prod, _test in pairs:
            if texts[rel].count(prod) != 1:
                fail(f"{rel}: expected exactly one production string {prod!r}, "
                     f"found {texts[rel].count(prod)}")
    if texts[TAURI_CONF].count('"createUpdaterArtifacts": true') != 1:
        fail("tauri.conf.json: createUpdaterArtifacts is not production true")
    print("overlay_catalog: isolation OK (production catalog config exactly)")
    print(f"overlay_catalog: production slot-1 pubkey sha256 {PROD_PUBKEY_SHA256}")
    return texts


def overlay(app: Path) -> None:
    texts = assert_production(app)
    slot1_before = slot1_block(texts[KEYS_FILE])

    keys = texts[KEYS_FILE].replace(SLOT2_EMPTY, SLOT2_TEST, 1)
    (app / KEYS_FILE).write_text(keys, encoding="utf-8")
    for rel, pairs in REPLACEMENTS.items():
        text = texts[rel]
        for prod, test in pairs:
            text = text.replace(prod, test, 1)
        (app / rel).write_text(text, encoding="utf-8")
    conf = texts[TAURI_CONF].replace(
        '"createUpdaterArtifacts": true', '"createUpdaterArtifacts": false', 1)
    (app / TAURI_CONF).write_text(conf, encoding="utf-8")

    # ---- assertions AFTER overlay ----
    keys2 = (app / KEYS_FILE).read_text(encoding="utf-8")
    if slot1_block(keys2) != slot1_before:
        fail("slot 1 changed during overlay (must stay byte-identical)")
    if f'keyId: "{TEST_KEY_ID}"' not in keys2 or TEST_PUBKEY_B64 not in keys2:
        fail("slot 2 does not hold the rehearsal key exactly")
    if SLOT2_EMPTY in keys2:
        fail("slot 2 still empty after overlay")
    for rel in [KEYS_FILE, *REPLACEMENTS]:
        text = (app / rel).read_text(encoding="utf-8")
        for prod in PROD_CATALOG_STRINGS:
            if prod in text:
                fail(f"{rel}: production catalog string survives overlay: {prod}")
    for rel, pairs in REPLACEMENTS.items():
        text = (app / rel).read_text(encoding="utf-8")
        for _prod, test in pairs:
            if test not in text:
                fail(f"{rel}: rehearsal endpoint missing after overlay: {test}")
    conf2 = (app / TAURI_CONF).read_text(encoding="utf-8")
    if conf2.count('"createUpdaterArtifacts": false') != 1:
        fail("tauri.conf.json: createUpdaterArtifacts not false after overlay")
    # Test trust must exist on exactly one surface.
    leaks = []
    for root in (app / "src", app / "src-tauri" / "src"):
        for p in root.rglob("*"):
            if p.is_file() and p.suffix in (".ts", ".tsx", ".rs", ".json"):
                if p == app / KEYS_FILE:
                    continue
                try:
                    if TEST_KEY_ID in p.read_text(encoding="utf-8", errors="ignore"):
                        leaks.append(str(p.relative_to(app)))
                except OSError:
                    pass
    if leaks:
        fail(f"rehearsal key id leaked outside catalogKeys.ts: {leaks}")
    print(f"overlay_catalog: slot 2 -> {TEST_KEY_ID} (pubkey sha256 {TEST_PUBKEY_SHA256})")
    print(f"overlay_catalog: pointer -> {TEST_POINTER_URL}")
    print(f"overlay_catalog: catalog repo -> {TEST_REPO}")
    print("overlay_catalog: POST-OVERLAY ASSERTIONS PASS")


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--app", type=Path, required=True)
    ap.add_argument("--check-only", action="store_true",
                    help="assert production config only, change nothing")
    args = ap.parse_args()
    if args.check_only:
        assert_production(args.app)
        print("overlay_catalog: CHECK-ONLY PASS (nothing changed)")
    else:
        overlay(args.app)


if __name__ == "__main__":
    main()
