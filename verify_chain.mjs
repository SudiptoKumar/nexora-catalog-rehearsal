// Verify the rehearsal chain with the app's OWN verification logic
// (catalogVerify.ts + catalogLoader.ts + catalogPointer.ts from the
// pinned checkout), injecting the rehearsal slot-2 key exactly as the
// overlay build will. Also asserts the production slot table alone
// REJECTS the test manifests (test trust is not production trust).
//
// Usage: node verify_chain.mjs [appCheckout] [chainDir]
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { homedir } from "node:os";

const app = process.argv[2] ?? join(homedir(), "workspace/nexora-browser/v2.3.0-stage6/f64");
const chain = process.argv[3] ?? join(import.meta.dirname, "chain");
const model = join(app, "src/entities/catalog/model");
const { pathToFileURL } = await import("node:url");
const imp = (f) => import(pathToFileURL(join(model, f)).href);
const { verifySignedCatalogManifest } = await imp("catalogVerify.ts");
const { validateCatalogSnapshot } = await imp("catalogLoader.ts");
const { parseCatalogPointer, pointerManifestPrecheck } = await imp("catalogPointer.ts");
const { CATALOG_PUBLIC_KEY_SLOTS } = await imp("catalogKeys.ts");
import { createHash } from "node:crypto";

// Public key only (safe to embed; matches overlay_catalog.py).
const pub = "6xt0XJH2KuHrHMOWC3yUPP6Hy/qHNpQW/cg26Hd7BFE=";
const rehearsalSlots = [
  CATALOG_PUBLIC_KEY_SLOTS[0],
  { slot: 2, keyId: "nexora-catalog-rehearsal-1", publicKeyBase64: pub },
];
// Production table constructed explicitly: in CI the app checkout
// already carries the overlay, so its imported slot 2 is populated.
const productionSlots = [
  CATALOG_PUBLIC_KEY_SLOTS[0],
  { slot: 2, keyId: null, publicKeyBase64: null },
];
const sha = (b) => createHash("sha256").update(b).digest("hex");
let failures = 0;
const check = (name, cond, extra = "") => {
  console.log(`${cond ? "PASS" : "FAIL"} ${name}${extra ? " — " + extra : ""}`);
  if (!cond) failures++;
};

for (const [dir, seq, type] of [["seq4", 4, "ordinary"], ["seq100", 100, "removal-bearing"]]) {
  const manifest = readFileSync(join(chain, dir, "catalog-manifest.json"));
  const sig = readFileSync(join(chain, dir, "catalog-manifest.sig"));
  const ok = await verifySignedCatalogManifest(manifest, sig, rehearsalSlots);
  check(`${dir} signature verifies under rehearsal slot 2`, ok.ok === true,
    ok.ok ? `keyId=${ok.keyId} slot=${ok.slot} type=${ok.releaseType}` : ok.error);
  if (ok.ok) {
    check(`${dir} sequence/type`, ok.manifest.releaseSequence === seq && ok.releaseType === type);
    if (type === "removal-bearing") {
      check("seq100 authenticated removal lists",
        JSON.stringify(ok.breakingChanges) === JSON.stringify({
          removedDevices: ["redmi-14c"],
          removedBrowserVersions: ["opera-136"],
          removedTemplates: ["messenger-android-appua-kt-v1"],
        }), JSON.stringify(ok.breakingChanges));
    }
  }
  const prod = await verifySignedCatalogManifest(manifest, sig, productionSlots);
  check(`${dir} REJECTED by production slots alone`, prod.ok === false, prod.ok ? "" : prod.error);

  const snap = await validateCatalogSnapshot({
    manifest,
    desktop: readFileSync(join(chain, dir, "desktop-catalog.json")),
    devices: readFileSync(join(chain, dir, "devices.json")),
    uaTemplates: readFileSync(join(chain, dir, "ua_templates.json")),
  });
  check(`${dir} snapshot validates (hashes/schema/identity)`, snap.ok === true,
    snap.ok ? `release=${snap.snapshot.releaseId} seq=${snap.snapshot.releaseSequence} android=${snap.snapshot.counts.androidDevices} templates=${snap.snapshot.counts.templates}` : snap.error);
}

const now = Date.parse("2026-12-18T06:00:00Z");
for (const name of ["pointer-seq4.json", "pointer-seq100.json", "pointer-seq100-direct.json"]) {
  const bytes = readFileSync(join(chain, name));
  const parsed = parseCatalogPointer(bytes, now);
  check(`${name} parses under app pointer schema`, parsed.ok === true, parsed.ok ? `seq=${parsed.pointer.releaseSequence} history=${parsed.pointer.history.length}` : parsed.error);
  if (parsed.ok) {
    const dir = parsed.pointer.releaseSequence === 100 ? "seq100" : "seq4";
    const manifest = readFileSync(join(chain, dir, "catalog-manifest.json"));
    check(`${name} manifest precheck`, pointerManifestPrecheck(parsed.pointer, manifest, sha(manifest)) === null);
  }
}
console.log(failures === 0 ? "ALL CHECKS PASS" : `${failures} FAILURES`);
process.exit(failures === 0 ? 0 : 1);
