import { DurableObject, env, exports } from "cloudflare:workers";

const limit = 24 * 1024 * 1024;
const pageSize = 1024 * 1024;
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
		this.sql.exec(
			"CREATE TABLE IF NOT EXISTS frames (token TEXT, part INTEGER, data BLOB, PRIMARY KEY(token,part))",
		);
		this.sql.exec(
			"CREATE TABLE IF NOT EXISTS checkpoints (slot TEXT PRIMARY KEY, token TEXT, tag TEXT, pages INTEGER)",
		);
	}
	async fetch(request: Request): Promise<Response> {
		let body: ArrayBuffer | undefined;
		const v2 = new URL(request.url).pathname === "/v2/board";
		const stage = v2 && request.method === "PATCH";
		if (request.method === "PUT" || stage) {
			const size = Number(request.headers.get("content-length"));
			if (!Number.isInteger(size) || size < (stage ? 1 : 28) || size > (stage ? pageSize : limit)) {
				return new Response(null, { status: 413 });
			}
			body = await request.arrayBuffer();
			if (body.byteLength !== size) {
				return new Response(null, { status: 400 });
			}
		} else if (request.method !== "GET" && !(v2 && request.method === "POST")) {
			return new Response(null, { status: 405 });
		}
		// All reads and the conditional write below are synchronous, after the last await.
		if (v2) {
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

	private root(slot: string) {
		return this.sql
			.exec<{ token: string; tag: string; pages: number }>(
				"SELECT token,tag,pages FROM checkpoints WHERE slot=?",
				slot,
			)
			.toArray()[0];
	}

	private frame(token: string, part: number) {
		return this.sql
			.exec<{ data: ArrayBuffer }>("SELECT data FROM frames WHERE token=? AND part=?", token, part)
			.one().data;
	}

	// One staging slot bounds interrupted uploads. Never touch the live chain until
	// the client has compared every stored page with its verified encrypted copy.
	private compact(
		request: Request,
		head: { seq: number; tag: string },
		body?: ArrayBuffer,
	): Response {
		const token = request.headers.get("X-OB-Upload") ?? "";
		const pages = Number(request.headers.get("X-OB-Pages"));
		if (!/^[a-f0-9-]{36}$/i.test(token) || !Number.isInteger(pages) || pages < 1 || pages > 1024) {
			return new Response(null, { status: 400 });
		}
		const live = this.root("live");
		const staged = this.root("stage");
		if (live?.token === token || live?.tag === head.tag) {
			return new Response(null, { status: 412 });
		}
		const part = Number(request.headers.get("X-OB-Part") ?? "-1");
		if (body && part === 0) {
			if (staged?.token === token) {
				return new Response(null, { status: 412 });
			}
			this.ctx.storage.transactionSync(() => {
				if (staged) {
					this.sql.exec("DELETE FROM frames WHERE token=?", staged.token);
				}
				this.sql.exec(
					"INSERT OR REPLACE INTO checkpoints VALUES('stage',?,?,?)",
					token,
					head.tag,
					pages,
				);
			});
		} else if (staged?.token !== token || staged.tag !== head.tag || staged.pages !== pages) {
			return new Response(null, { status: 412 });
		}
		if (body) {
			if (
				!Number.isInteger(part) ||
				part < 0 ||
				part >= pages ||
				(part < pages - 1 && body.byteLength !== pageSize)
			) {
				return new Response(null, { status: 400 });
			}
			this.sql.exec("INSERT INTO frames VALUES(?,?,?) ON CONFLICT DO NOTHING", token, part, body);
			return new Response(this.frame(token, part), { headers: { "Cache-Control": "no-store" } });
		}
		const stats = this.sql
			.exec<{ n: number; bytes: number }>(
				"SELECT COUNT(*) AS n,SUM(length(data)) AS bytes FROM frames WHERE token=?",
				token,
			)
			.one();
		if (stats.n !== pages || stats.bytes < 28) {
			return new Response(null, { status: 409 });
		}
		// Preserve the logical head ETag. Current clients continue without replay.
		this.ctx.storage.transactionSync(() => {
			this.sql.exec("DELETE FROM chunks");
			this.sql.exec("DELETE FROM revisions WHERE seq<?", head.seq);
			this.sql.exec("UPDATE revisions SET parent='',size=? WHERE seq=?", stats.bytes, head.seq);
			if (live) {
				this.sql.exec("DELETE FROM frames WHERE token=?", live.token);
			}
			this.sql.exec("DELETE FROM checkpoints WHERE slot='live'");
			this.sql.exec("UPDATE checkpoints SET slot='live' WHERE slot='stage'");
		});
		this.chainBytes = stats.bytes;
		return new Response(null, {
			status: 204,
			headers: { ETag: head.tag, "Cache-Control": "no-store" },
		});
	}

	private chainBytes?: number;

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
		if (request.method === "PATCH" || request.method === "POST") {
			if (!head || request.headers.get("If-Match") !== head.tag) {
				return new Response(null, { status: 412 });
			}
			return this.compact(request, head, body);
		}
		if (request.method === "GET" && head) {
			const base = this.sql
				.exec<{ seq: number; size: number; tag: string }>(
					"SELECT seq,size,tag FROM revisions WHERE parent=''",
				)
				.one();
			this.chainBytes ??= this.sql
				.exec<{ total: number }>("SELECT SUM(size) AS total FROM revisions")
				.one().total;
			headers.set("X-OB-Storage", String(this.sql.databaseSize));
			headers.set("X-OB-Bytes", String(this.chainBytes));
			headers.set("X-OB-Changes", String(head.seq - base.seq));
			headers.set("X-OB-Growth", String(this.chainBytes - base.size));
			const part = Number(request.headers.get("X-OB-Part") ?? "0");
			const parent = request.headers.get("If-None-Match");
			if (
				!parent ||
				(parent !== head.tag &&
					request.headers.has("X-OB-Recover") &&
					!this.sql.exec("SELECT 1 FROM revisions WHERE parent=?", parent).toArray().length)
			) {
				const live = this.root("live");
				if (live) {
					if (
						!Number.isInteger(part) ||
						part < 0 ||
						part >= live.pages ||
						(part > 0 && request.headers.get("If-Match") !== live.tag)
					) {
						return new Response(null, { status: 412 });
					}
					headers.set("ETag", live.tag);
					headers.set("X-OB-Pages", String(live.pages));
					return new Response(this.frame(live.token, part), { headers });
				}
			}
		}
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
			if (this.chainBytes !== undefined) {
				this.chainBytes += body.byteLength;
			}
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
