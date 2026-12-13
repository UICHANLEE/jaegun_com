import { createHash } from "node:crypto";
import { readdirSync, readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

import {
  COMMUNITY_DOCUMENT,
  CURRENT_LEGAL_DOCUMENTS,
  FROZEN_COMMUNITY_DOCUMENT_2026_08_27,
  FROZEN_PRIVACY_DOCUMENT_2026_08_27,
  LEGAL_DOCUMENT_REGISTRY,
  LEGAL_DOCUMENT_SHA256_BY_KEY_VERSION,
  PRIVACY_DOCUMENT,
  canonicalLegalDocumentText,
} from "../../apps/web/src/data/legalDocuments.ts";

const repositoryRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const migrationDirectory = path.join(repositoryRoot, "supabase/migrations");
const migrationFiles = readdirSync(migrationDirectory, { withFileTypes: true })
  .filter((entry) => entry.isFile() && /^\d{12,14}_[a-z0-9_]+\.sql$/.test(entry.name))
  .map((entry) => ({
    name: entry.name,
    sql: readFileSync(path.join(migrationDirectory, entry.name), "utf8")
      .replace(/--[^\r\n]*/g, " ")
      .replace(/\/\*[\s\S]*?\*\//g, " "),
  }))
  .sort((left, right) => left.name.localeCompare(right.name));

const fiveDocumentMigrations = new Map([
  ["2026-08-30", "202608300015_launch_legal_disclosures.sql"],
  ["2026-10-14", "20261014053015_google_auth_consent_rollout.sql"],
  ["2026-11-23", "20261123000500_apple_auth_consent_rollout.sql"],
  ["2026-12-05", "20261205034049_update_support_contact_consent.sql"],
]);
const routePrefixes = {
  privacy_policy: "privacy",
  sensitive_information: "sensitive",
  overseas_transfer: "overseas",
  terms_of_service: "terms",
  community_guidelines: "community",
};
const canonicalRows = [
  ...LEGAL_DOCUMENT_REGISTRY.flatMap((document) => {
    const migration = fiveDocumentMigrations.get(document.version);
    return migration ? [{
      document,
      migration,
      databaseTitle: document.title,
      localeColumnPresent: true,
      documentUrl: `/legal/${routePrefixes[document.key]}/${document.version}`,
    }] : [];
  }),
  {
    document: FROZEN_PRIVACY_DOCUMENT_2026_08_27,
    migration: "202608270011_release_safety_privacy.sql",
    databaseTitle: "개인정보 처리방침",
    localeColumnPresent: false,
    documentUrl: "/legal/privacy/2026-08-27",
  },
  {
    document: FROZEN_COMMUNITY_DOCUMENT_2026_08_27,
    migration: "202608270011_release_safety_privacy.sql",
    databaseTitle: "공동체 이용규칙",
    localeColumnPresent: false,
    documentUrl: "/legal/community/2026-08-27",
  },
];
const failures = [];

function sqlLiteral(value) {
  return `'${value.replaceAll("'", "''")}'`;
}

function escapeRegex(value) {
  return value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

for (const row of canonicalRows) {
  const { document } = row;
  const digest = createHash("sha256")
    .update(canonicalLegalDocumentText(document), "utf8")
    .digest("hex");
  const digestKey = `${document.key}@${document.version}`;

  if (LEGAL_DOCUMENT_SHA256_BY_KEY_VERSION[digestKey] !== digest) {
    failures.push(`${digestKey}: exported digest registry does not match canonical UTF-8 JSON (${digest})`);
  }

  const tupleValues = [
    document.key,
    document.version,
    ...(row.localeColumnPresent ? ["ko-KR"] : []),
    row.databaseTitle,
    row.documentUrl,
    digest,
  ];
  const tuplePrefix = tupleValues
    .map((value) => escapeRegex(sqlLiteral(value)))
    .join("\\s*,\\s*");
  const canonicalRow = new RegExp(`\\(\\s*${tuplePrefix}\\s*,`);
  const matches = migrationFiles.filter(({ sql }) => canonicalRow.test(sql));

  if (matches.length !== 1 || matches[0]?.name !== row.migration) {
    failures.push(
      `${digestKey}: expected one canonical row in ${row.migration} with ${digest}; found ${matches.map(({ name }) => name).join(", ") || "none"}`,
    );
  }
}

// The native bundle supports both sides of the Apple rollout. Compare the
// actual bundled text and digest, not just its claimed SHA-256 field.
const nativeVersions = new Set(["2026-10-14", "2026-11-23", "2026-12-05"]);
const nativeExpected = new Map(
  canonicalRows.map(({ document }) => document)
    .filter(({ version }) => nativeVersions.has(version))
    .map((document) => [`${document.key}@${document.version}`, document]),
);
const nativeRows = JSON.parse(readFileSync(path.join(repositoryRoot, "apps/ios-native/Resources/LegalDocuments.json"), "utf8"));
for (const document of nativeRows) {
  const key = `${document.key}@${document.version}`;
  const expected = nativeExpected.get(key);
  if (!expected
    || document.eyebrow !== expected.eyebrow
    || document.sha256 !== LEGAL_DOCUMENT_SHA256_BY_KEY_VERSION[key]
    || canonicalLegalDocumentText(document) !== canonicalLegalDocumentText(expected)) {
    failures.push(`${key}: native legal copy does not match a unique canonical consent document`);
  }
  nativeExpected.delete(key);
}
for (const key of nativeExpected.keys()) {
  failures.push(`${key}: canonical consent document is missing from the native bundle`);
}

// Guard the public current exports explicitly so a future refactor cannot omit
// privacy/community from the current five-row registry by accident.
if (!CURRENT_LEGAL_DOCUMENTS.includes(PRIVACY_DOCUMENT)
  || !CURRENT_LEGAL_DOCUMENTS.includes(COMMUNITY_DOCUMENT)
  || CURRENT_LEGAL_DOCUMENTS.length !== 5) {
  failures.push("current legal document registry must contain exactly five documents");
}

if (failures.length) {
  console.error("Consent document digest verification failed:");
  for (const failure of failures) console.error(`- ${failure}`);
  console.error("Change the legal version, immutable registry, migration row, and digest together.");
  process.exitCode = 1;
} else {
  console.log(`Consent document digests verified (${canonicalRows.length} database documents).`);
}
