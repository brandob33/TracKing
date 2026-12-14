#!/usr/bin/env node
// Checks an incident export against its fingerprint: every file's SHA-256 must match
// MANIFEST.json, and MANIFEST.json's own SHA-256 must match FINGERPRINT.txt (and the one you
// emailed yourself). Usage: node verify.mjs <export folder>

import {createHash} from "node:crypto";
import {readFile} from "node:fs/promises";
import path from "node:path";

const folder = process.argv[2];
if (!folder) {
  console.log("Usage: node verify.mjs <export folder>");
  process.exit(1);
}
const sha = (bytes) => createHash("sha256").update(bytes).digest("hex");
const manifestText = await readFile(path.join(folder, "MANIFEST.json"));
const fingerprint = sha(manifestText);
const recorded = (await readFile(path.join(folder, "FINGERPRINT.txt"), "utf8")).match(/[0-9a-f]{64}/)?.[0];
let ok = fingerprint === recorded;
console.log(`MANIFEST.json fingerprint ${fingerprint} ${ok ? "matches" : "DOES NOT MATCH"} FINGERPRINT.txt`);
for (const file of JSON.parse(manifestText).files) {
  try {
    const actual = sha(await readFile(path.join(folder, file.path)));
    if (actual !== file.sha256) {
      ok = false;
      console.log(`CHANGED: ${file.path}`);
    }
  } catch {
    ok = false;
    console.log(`MISSING: ${file.path}`);
  }
}
console.log(ok ? "All files match. Compare the fingerprint with the one you emailed yourself." : "This export was changed.");
process.exit(ok ? 0 : 1);
