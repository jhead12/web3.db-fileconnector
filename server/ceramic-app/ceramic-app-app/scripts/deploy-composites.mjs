// Publishes the models in composites/, generates src/__generated__/ and has the
// node index them. Needs admin_seed.txt, and the node must list that key's DID
// as an admin. CERAMIC_URL picks the node [http://localhost:7007].
import { mkdirSync } from "fs";
import { writeComposite } from "./composites.mjs";

mkdirSync("./src/__generated__", { recursive: true });
const log = (message) => console.log(message);
await writeComposite({ info: log, succeed: log, fail: log });
process.exit(0);
