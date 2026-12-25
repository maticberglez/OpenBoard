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
			!["/v1/board", "/v2/board"].includes(url.pathname) ||
			url.search ||
			supplied.length !== expected.length ||
			!crypto.subtle.timingSafeEqual(supplied, encoder.encode(expected))
		) {
			return new Response(null, { status: 403 });
		}
		return exports.Board.getByName(url.pathname === "/v2/board" ? "preview-v2" : "preview").fetch(
			request,
		);
	},
} satisfies ExportedHandler;

export class Board extends DurableObject {
	private sql = this.ctx.storage.sql;
	constructor(ctx: DurableObjectState, environment: Env) {
		super(ctx, environment);
		this.sql.exec(
			"CREATE TABLE IF NOT EXISTS parts (part INTEGER PRIMARY KEY, tag TEXT NOT NULL, data BLOB NOT NULL)",
		);
		this.sql.exec(
			"CREATE TABLE IF NOT EXISTS revisions (seq INTEGER PRIMARY KEY, parent TEXT UNIQUE, tag TEXT UNIQUE, size INTEGER)",
		);
		this.sql.exec(
			"CREATE TABLE IF NOT EXISTS chunks (seq INTEGER, part INTEGER, data BLOB, PRIMARY KEY(seq,part))",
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
		if (new URL(request.url).pathname === "/v2/board") {
			return this.revision(request, body);
		}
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

	// Keep an encrypted chain. Each client asks for the first revision it
	// hasn't seen. A stale writer must fetch and merge before appending.
	private revision(request: Request, body?: ArrayBuffer): Response {
		const head = this.sql
			.exec<{ seq: number; tag: string }>("SELECT seq,tag FROM revisions ORDER BY seq DESC LIMIT 1")
			.toArray()[0];
		const headers = new Headers({
			"Cache-Control": "private, no-store, no-transform",
			"Content-Type": "application/octet-stream",
		});
		if (body) {
			if (
				head
					? request.headers.get("if-match") !== head.tag
					: request.headers.get("if-none-match") !== "*"
			) {
				return new Response(null, { status: 412 });
			}
			const tag = '"' + crypto.randomUUID() + '"';
			const seq = (head?.seq ?? 0) + 1;
			this.ctx.storage.transactionSync(() => {
				this.sql.exec(
					"INSERT INTO revisions VALUES(?,?,?,?)",
					seq,
					head?.tag ?? "",
					tag,
					body.byteLength,
				);
				for (let i = 0; i < body.byteLength; i += chunk) {
					this.sql.exec("INSERT INTO chunks VALUES(?,?,?)", seq, i, body.slice(i, i + chunk));
				}
			});
			headers.set("ETag", tag);
			return new Response(null, { headers });
		}
		if (!head) {
			return new Response(null, { status: 204, headers });
		}
		const parent = request.headers.get("if-none-match") ?? "";
		if (parent === head.tag) {
			headers.set("ETag", head.tag);
			return new Response(null, { status: 304, headers });
		}
		const entry = this.sql
			.exec<{ seq: number; tag: string; size: number }>(
				"SELECT seq,tag,size FROM revisions WHERE parent=?",
				parent,
			)
			.toArray()[0];
		if (!entry) {
			return new Response(null, { status: 409, headers });
		}
		const bytes = new Uint8Array(entry.size);
		for (const row of this.sql.exec<{ part: number; data: ArrayBuffer }>(
			"SELECT part,data FROM chunks WHERE seq=? ORDER BY part",
			entry.seq,
		)) {
			bytes.set(new Uint8Array(row.data), row.part);
		}
		headers.set("ETag", entry.tag);
		return new Response(bytes, { headers });
	}
}
