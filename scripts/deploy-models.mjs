/**
 * Create Ceramic models from a folder of model definitions (*.json).
 *
 *   yarn models:deploy <folder> [--out=<file>] [--env=<file> [--env-prefix=VITE_CERAMIC_]]
 *
 * Signs with the global seed in orbisdb-settings.json and creates each model
 * on the node set there (ceramic.node; run `yarn ceramic:bridge` when that is
 * a ceramic-one). OrbisDB sees the new model streams on its indexing feed and
 * creates a table for each. Prints name -> model id, and writes the mapping to
 * --out (default .ceramic-bridge/deployed-models.json). With --env, also sets
 * <prefix><MODEL_NAME>_MODEL=<id> in that env file (e.g. PlayerProfile ->
 * VITE_CERAMIC_PLAYER_PROFILE_MODEL), updating lines in place.
 *
 * Model ids depend on the network: on `inmemory` they are gone after
 * ceramic-one restarts, so deploy again then.
 */
import { existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { CeramicClient } from "@ceramicnetwork/http-client";
import { Model } from "@ceramicnetwork/stream-model";
import { DID } from "dids";
import { Ed25519Provider } from "key-did-provider-ed25519";
import { getResolver } from "key-did-resolver";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const args = process.argv.slice(2);
const folder = args.find((a) => !a.startsWith("--"));
const opt = (name) => args.find((a) => a.startsWith(`--${name}=`))?.slice(name.length + 3);
const out = opt("out") ?? join(root, ".ceramic-bridge/deployed-models.json");
const envFile = opt("env");
const envPrefix = opt("env-prefix") ?? "VITE_CERAMIC_";

if (!folder) {
  console.error("Usage: yarn models:deploy <folder of model .json files> [--out=<file>]");
  process.exit(1);
}

const settings = JSON.parse(readFileSync(join(root, "orbisdb-settings.json"), "utf8"));
const { node, seed } = settings.configuration?.ceramic ?? {};
if (!node || !seed) {
  console.error("orbisdb-settings.json needs configuration.ceramic.node and .seed");
  process.exit(1);
}

// Same formats as parseDidSeed: a hex string or a JSON array of bytes.
const parsed = (() => { try { return JSON.parse(seed); } catch { return seed; } })();
const seedBytes = Array.isArray(parsed) ? Uint8Array.from(parsed) : Uint8Array.from(Buffer.from(String(seed).replace(/^0x/, ""), "hex"));
const did = new DID({ provider: new Ed25519Provider(seedBytes), resolver: getResolver() });
await did.authenticate();
const ceramic = new CeramicClient(node);
ceramic.did = did;

const deployed = {};
let failed = 0;
for (const file of readdirSync(folder).filter((f) => f.endsWith(".json")).sort()) {
  const definition = JSON.parse(readFileSync(join(folder, file), "utf8"));
  try {
    const model = await Model.create(ceramic, definition);
    deployed[definition.name] = model.id.toString();
    console.log(`${definition.name.padEnd(20)} ${model.id}`);
  } catch (e) {
    failed++;
    console.error(`${file}: ${e.message}`);
  }
}

mkdirSync(dirname(out), { recursive: true });
writeFileSync(out, JSON.stringify({ node, controller: did.id, deployedAt: new Date().toISOString(), models: deployed }, null, 2) + "\n");
console.log(`Wrote ${Object.keys(deployed).length} model ids to ${out}`);

if (envFile) {
  const snake = (name) => name.replace(/([a-z0-9])([A-Z])/g, "$1_$2").toUpperCase();
  const values = Object.fromEntries(Object.entries(deployed).map(([name, id]) => [`${envPrefix}${snake(name)}_MODEL`, id]));
  const lines = existsSync(envFile) ? readFileSync(envFile, "utf8").split("\n") : [];
  for (const [key, value] of Object.entries(values)) {
    const i = lines.findIndex((l) => l.startsWith(`${key}=`));
    if (i >= 0) lines[i] = `${key}=${value}`;
    else lines.splice(lines.length && lines[lines.length - 1] === "" ? lines.length - 1 : lines.length, 0, `${key}=${value}`);
  }
  writeFileSync(envFile, lines.join("\n").replace(/\n*$/, "\n"));
  console.log(`Set ${Object.keys(values).length} model ids in ${envFile}`);
}
process.exit(failed ? 1 : 0);
