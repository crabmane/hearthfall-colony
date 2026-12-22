// Fetches the pictures and fonts that assets.lock.json lists and git leaves out,
// for a machine without the Manus tools:
//
//   node tools/restore_assets.mjs
//
// Every file is checked against the size and hash in the list before it is written,
// and files that are already right are left alone.

import { createHash } from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const AT_ONCE = 8;
const TRIES = 3;
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const read = (name) => JSON.parse(fs.readFileSync(path.join(root, name), "utf8"));
const wanted = Object.entries(read("assets.lock.json").assets);
const site = read("site/game-sharing.json").publicationOrigin;
const wrong = [];
let fetched = 0;

const matches = (bytes, asset) => bytes.length === asset.size && `sha256:${createHash("sha256").update(bytes).digest("hex")}` === asset.sha256;

async function restore([name, asset]) {
  const file = path.join(root, name);
  if (fs.existsSync(file) && matches(fs.readFileSync(file), asset)) return;
  const address = new URL(asset.path, site);
  let problem = "";
  for (let attempt = 1; attempt <= TRIES; attempt++) {
    try {
      const answer = await fetch(address, { signal: AbortSignal.timeout(60_000) });
      if (!answer.ok) throw new Error(`the server answered ${answer.status}`);
      const bytes = Buffer.from(await answer.arrayBuffer());
      if (!matches(bytes, asset)) throw new Error("the file is not the one in the list");
      fs.mkdirSync(path.dirname(file), { recursive: true });
      fs.writeFileSync(file, bytes);
      fetched += 1;
      return;
    } catch (error) {
      problem = error.cause?.message ?? error.message;
    }
  }
  wrong.push(`${name}: ${problem} (${address})`);
}

const queue = [...wanted];
await Promise.all(Array.from({ length: AT_ONCE }, async () => {
  while (queue.length > 0) await restore(queue.shift());
}));
console.log(`${wanted.length - wrong.length} of ${wanted.length} files are in place, ${fetched} of them fetched now.`);
if (wrong.length > 0) {
  console.error(wrong.join("\n"));
  process.exit(1);
}
