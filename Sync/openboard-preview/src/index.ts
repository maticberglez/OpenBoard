import { DurableObject, env, exports } from "cloudflare:workers";

const limit = 24 * 1024 * 1024;
const chunk = 512 * 1024;

export default {
	async fetch(request: Request): Promise<Response> {
		const url = new URL(request.url);
		const auth = request.headers.get("authorization") ?? "";
		const expected = "Bearer " + env.TOKEN;
		const encoder = new TextEncoder();
		const supplied = encoder.encode(auth);
		if (
			!env.TOKEN ||
			env.TOKEN.length < 40 ||
			url.pathname !== "/v1/board" ||
			url.search ||
			supplied.length !== expected.length ||
			!crypto.subtle.timingSafeEqual(supplied, encoder.encode(expected))
		) {
			return new Response(null, { status: 403 });
		}
		return exports.Board.getByName("preview").fetch(request);
	},
} satisfies ExportedHandler;

export class Board extends DurableObject {
	private sql = this.ctx.storage.sql;
	constructor(ctx: DurableObjectState, environment: Env) {
		super(ctx, environment);
		this.sql.exec(
			"CREATE TABLE IF NOT EXISTS parts (part INTEGER PRIMARY KEY, tag TEXT NOT NULL, data BLOB NOT NULL)",
		);
	}
	async fetch(request: Request): Promise<Response> {
		let body: ArrayBuffer | undefined;
		if (request.method === "PUT") {
			const size = Number(request.headers.get("content-length"));
			if (size < 28 || size > limit) {
				return new Response(null, { status: 413 });
			}
			body = await request.arrayBuffer();
			if (body.byteLength !== size) {
				return new Response(null, { status: 400 });
			}
		} else if (request.method !== "GET") {
			return new Response(null, { status: 405 });
		}
		// All reads and the conditional write below are synchronous, after the last await.
		const tag = this.sql
			.exec<{ tag: string }>("SELECT tag FROM parts WHERE part=0")
			.toArray()[0]?.tag;
		const headers = new Headers({
			"Cache-Control": "private, no-store, no-transform",
			"Content-Type": "application/octet-stream",
		});
		if (body) {
			const valid = tag
				? request.headers.get("if-match") === tag
				: request.headers.get("if-none-match") === "*";
			if (!valid) {
				return new Response(null, { status: 412 });
			}
			const next = '"' + crypto.randomUUID() + '"';
			const bytes = body;
			this.ctx.storage.transactionSync(() => {
				this.sql.exec("DELETE FROM parts");
				for (let i = 0; i < bytes.byteLength; i += chunk) {
					this.sql.exec("INSERT INTO parts VALUES (?,?,?)", i, next, bytes.slice(i, i + chunk));
				}
			});
			headers.set("ETag", next);
			return new Response(null, { headers });
		}
		if (!tag) {
			return new Response(null, { status: 204, headers });
		}
		headers.set("ETag", tag);
		if (request.headers.get("if-none-match") === tag) {
			return new Response(null, { status: 304, headers });
		}
		const size = this.sql
			.exec<{ size: number }>("SELECT SUM(length(data)) AS size FROM parts")
			.one().size;
		const bytes = new Uint8Array(size);
		for (const row of this.sql.exec<{ part: number; data: ArrayBuffer }>(
			"SELECT part,data FROM parts ORDER BY part",
		)) {
			bytes.set(new Uint8Array(row.data), row.part);
		}
		return new Response(bytes, { headers });
	}
}
