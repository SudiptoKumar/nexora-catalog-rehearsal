#!/usr/bin/env python3
"""Build the 6F.4 rehearsal catalog chain (TEST trust only).

Chain, based on the real bundled seq-3 artifacts of the pinned app
checkout (public/catalog/):
  seq 4   ordinary,        id 2026.12.18.1, tag catalog-2026.12.18.1
          bundled artifacts carried forward, identity re-issued only.
  seq 100 removal-bearing, id 2026.12.18.2, tag catalog-2026.12.18.2
          removes exactly: device redmi-14c, template
          messenger-android-appua-kt-v1, browser version opera-136
          (windows+macos). Smallest multiple of 100 above 4 (and
          above bundled 3, so a direct 3 -> 100 step is also valid).

Manifests are built and signed with the production publisher's own
functions (~/workspace/nexora-browser/publisher/publish_catalog.py):
JCS-canonical manifest, Ed25519 over
b"nexora-catalog-manifest-v1" + 0x00 + canonical bytes, detached
envelope {key_id, algorithm, signature}. Signing key: the
rehearsal-only key (default ~/workspace/nexora-browser/keys/
nexora-catalog-rehearsal.key), key id nexora-catalog-rehearsal-1.
The production catalog key is never read by this script.

Outputs under chain/seq4/, chain/seq100/ (release assets) and
chain/pointer-*.json (discovery pointer variants). Re-running
rebuilds byte-identical assets (Ed25519 is deterministic).
"""
import argparse
import hashlib
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path.home() / "workspace/nexora-browser/publisher"))
import publish_catalog as pub  # noqa: E402

KEY_ID = "nexora-catalog-rehearsal-1"
SEQ4_ID = "2026.12.18.1"
SEQ100_ID = "2026.12.18.2"
REMOVED_DEVICE = "redmi-14c"
REMOVED_TEMPLATE = "messenger-android-appua-kt-v1"
REMOVED_BROWSER = ("opera", "136.0.0.0")  # -> removedBrowserVersions ["opera-136"]
NOTE = ("REHEARSAL ONLY (Stage 6F.4): signed with the test catalog key "
        "nexora-catalog-rehearsal-1 for the removal-bearing activation "
        "rig. Not a production catalog release; production builds do "
        "not trust this key.")


def read_web(directory: Path) -> dict:
    return {k: (directory / name).read_bytes() for k, name in pub.ARTIFACTS.items()}


def predecessor(directory: Path, manifest_name="catalog-manifest.json") -> dict:
    web = read_web(directory)
    manifest = pub.strict_loads((directory / manifest_name).read_text("utf-8"))
    return {
        "parsed": {k: pub.load_artifact(v) for k, v in web.items()},
        "manifest": manifest,
        "sequence": manifest["releaseSequence"],
        "releaseId": manifest["catalogReleaseId"],
    }


def dump_artifact(obj) -> bytes:
    return (json.dumps(obj, indent=2, sort_keys=True) + "\n").encode("utf-8")


def removal_web(seq4_files: dict) -> dict:
    """Seq-4 artifacts with exactly the three named removals applied."""
    devices = pub.load_artifact(seq4_files["devices.json"])
    before = len(devices["android"])
    devices["android"] = [d for d in devices["android"] if d["id"] != REMOVED_DEVICE]
    assert len(devices["android"]) == before - 1, "device removal did not apply once"

    templates = pub.load_artifact(seq4_files["ua_templates.json"])
    before = len(templates["records"])
    templates["records"] = [r for r in templates["records"] if r["id"] != REMOVED_TEMPLATE]
    assert len(templates["records"]) == before - 1, "template removal did not apply once"
    for row in templates["coverage"]:
        if row["app"] == "messenger":
            row["platforms"]["android"] = "not-collected"

    desktop = pub.load_artifact(seq4_files["desktop-catalog.json"])
    browser, version = REMOVED_BROWSER
    for platform in ("windows", "macos"):
        versions = desktop["platforms"][platform]["browsers"][browser]["versions"]
        kept = [v for v in versions if v["uaVersion"] != version]
        assert len(kept) == len(versions) - 1, f"{platform} browser removal failed"
        desktop["platforms"][platform]["browsers"][browser]["versions"] = kept

    return {
        "desktop": dump_artifact(desktop),
        "devices": dump_artifact(devices),
        "uaTemplates": dump_artifact(templates),
    }


def write_release(out: Path, files: dict, report: dict, key_pem: bytes) -> dict:
    out.mkdir(parents=True, exist_ok=True)
    envelope = pub.sign_manifest(files["catalog-manifest.json"], key_pem, KEY_ID)
    assets = dict(files)
    assets["catalog-manifest.sig"] = envelope
    hashes = {}
    for name, data in sorted(assets.items()):
        (out / name).write_bytes(data)
        hashes[name] = {"sha256": hashlib.sha256(data).hexdigest(), "sizeBytes": len(data)}
    (out / "release-report.json").write_text(
        json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    return hashes


def pointer(release_id: str, sequence: int, manifest: bytes, history: list,
            published_at: str) -> bytes:
    doc = {
        "schemaVersion": 1,
        "catalogReleaseId": release_id,
        "releaseSequence": sequence,
        "releaseTag": f"catalog-{release_id}",
        "publishedAt": published_at,
        "manifest": {
            "file": "catalog-manifest.json",
            "sizeBytes": len(manifest),
            "sha256": hashlib.sha256(manifest).hexdigest(),
        },
        "history": history,
    }
    return (json.dumps(doc, indent=2, sort_keys=True) + "\n").encode("utf-8")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--bundled", type=Path,
                    default=Path.home() / "workspace/nexora-browser/v2.3.0-stage6/f64/public/catalog")
    ap.add_argument("--key", type=Path,
                    default=Path.home() / "workspace/nexora-browser/keys/nexora-catalog-rehearsal.key")
    ap.add_argument("--out", type=Path, default=Path(__file__).parent / "chain")
    ap.add_argument("--published-at", default="2026-12-18T00:00:00Z")
    args = ap.parse_args()

    key_pem = args.key.read_bytes()  # rehearsal key only; never printed
    bundled_web = read_web(args.bundled)
    bundled_pred = predecessor(args.bundled)
    assert bundled_pred["sequence"] == 3, bundled_pred["sequence"]

    files4, report4 = pub.build_release(
        bundled_web, bundled_pred, SEQ4_ID, KEY_ID, "ordinary", NOTE)
    assert report4["releaseSequence"] == 4 and not pub.has_removals(report4["diff"])
    hashes4 = write_release(args.out / "seq4", files4, report4, key_pem)

    seq4_pred = {
        "parsed": {k: pub.load_artifact(files4[name]) for k, name in pub.ARTIFACTS.items()},
        "manifest": pub.strict_loads(files4["catalog-manifest.json"].decode("utf-8")),
        "sequence": 4,
        "releaseId": SEQ4_ID,
    }
    files100, report100 = pub.build_release(
        removal_web(files4), seq4_pred, SEQ100_ID, KEY_ID, "removal-bearing", NOTE)
    assert report100["releaseSequence"] == 100
    assert report100["breakingChanges"] == {
        "removedDevices": [REMOVED_DEVICE],
        "removedBrowserVersions": ["opera-136"],
        "removedTemplates": [REMOVED_TEMPLATE],
    }, report100["breakingChanges"]
    hashes100 = write_release(args.out / "seq100", files100, report100, key_pem)

    hist4 = [{"releaseSequence": 4, "catalogReleaseId": SEQ4_ID,
              "releaseTag": f"catalog-{SEQ4_ID}"}]
    pointers = {
        # Phase A: bundled seq3 -> seq4 ordinary.
        "pointer-seq4.json": pointer(SEQ4_ID, 4, files4["catalog-manifest.json"],
                                     [], args.published_at),
        # Phase B (main rig): seq4 active -> seq100 removal-bearing;
        # also plans 3 -> 4 -> 100 for a fresh install.
        "pointer-seq100.json": pointer(SEQ100_ID, 100, files100["catalog-manifest.json"],
                                       hist4, args.published_at),
        # Variant: direct bundled seq3 -> seq100 single removal step
        # (decline leaves bundled active, no intermediate applied).
        "pointer-seq100-direct.json": pointer(SEQ100_ID, 100,
                                              files100["catalog-manifest.json"],
                                              [], args.published_at),
    }
    for name, data in pointers.items():
        (args.out / name).write_bytes(data)

    summary = {
        "keyId": KEY_ID,
        "seq4": {"releaseId": SEQ4_ID, "tag": f"catalog-{SEQ4_ID}", "assets": hashes4},
        "seq100": {"releaseId": SEQ100_ID, "tag": f"catalog-{SEQ100_ID}",
                   "breakingChanges": report100["breakingChanges"], "assets": hashes100},
        "pointers": {n: {"sha256": hashlib.sha256(d).hexdigest(), "sizeBytes": len(d)}
                     for n, d in pointers.items()},
    }
    (args.out / "chain-summary.json").write_text(
        json.dumps(summary, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    print(json.dumps(summary, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    sys.exit(main())
