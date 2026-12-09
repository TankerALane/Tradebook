// Entry point of the tradebook-fetcher container.
import { main } from "./index.js";
import { log, errorText } from "./log.js";

main().catch((e) => {
    log("fatal", { error: errorText(e) });
    process.exit(1);
});
