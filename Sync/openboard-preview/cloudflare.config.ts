import { bindings, defineConfig, exports } from "cf/config";
import * as entrypoint from "./src/index.ts" with { type: "cf-worker" };

export default defineConfig({
	worker: {
		name: "openboard-preview",
		compatibilityDate: "2026-12-17",
		entrypoint,
		observability: { enabled: false },
		previewUrls: false,
		workersDev: true,
		exports: { Board: exports.durableObject({ storage: "sqlite" }) },
		env: { TOKEN: bindings.secret() },
	},
});
