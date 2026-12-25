import { exports } from "cloudflare:workers";
import { expect, it } from "vite-plus/test";

it("denies anonymous requests", async () => {
	expect((await exports.default.fetch("https://example.com/v1/board")).status).toBe(403);
});
it("checks revisions before replacing multipart ciphertext", async () => {
	const stub = exports.Board.getByName("multipart-cas");
	const url = "https://example.com/v1/board";
	expect((await stub.fetch(url)).status).toBe(204);
	const body = new Uint8Array(6_300_000).fill(71);
	const put = { method: "PUT", body, headers: { "If-None-Match": "*" } };
	const first = await stub.fetch(url, put);
	expect(first.status).toBe(200);
	const tag = first.headers.get("ETag")!;
	expect((await stub.fetch(url, put)).status).toBe(412);
	expect((await stub.fetch(url, { headers: { "If-None-Match": tag } })).status).toBe(304);
	const received = new Uint8Array(await (await stub.fetch(url)).arrayBuffer());
	expect(received.length === body.length && received.every((x) => x === 71)).toBe(true);
	expect((await stub.fetch(url, { ...put, headers: { "If-Match": tag } })).status).toBe(200);
});

it("replays missing revisions in sequence and refuses stale writers", async () => {
	const stub = exports.Board.getByName("delta-test");
	const url = "https://example.com/v2/board";
	const first = await stub.fetch(url, {
		method: "PUT",
		body: new Uint8Array(6_500_000),
		headers: { "If-None-Match": "*" },
	});
	const tag = first.headers.get("ETag")!;
	const edit = { method: "PUT", body: new Uint8Array(125), headers: { "If-Match": tag } };
	const next = await stub.fetch(url, edit);
	expect(next.status).toBe(200);
	expect((await stub.fetch(url, edit)).status).toBe(412);
	expect((await stub.fetch(url)).headers.get("ETag")).toBe(tag);
	const get = (token: string) => stub.fetch(url, { headers: { "If-None-Match": token } });
	expect((await (await get(tag)).arrayBuffer()).byteLength).toBe(125);
	expect((await get(next.headers.get("ETag")!)).status).toBe(304);
	expect((await get('"unknown"')).status).toBe(409);
});

it("keeps the active chain through interrupted, incomplete and stale snapshot uploads", async () => {
	const stub = exports.Board.getByName("compact");
	const url = "https://example.com/v2/board";
	const send = (method: string, headers: Record<string, string>, body?: Uint8Array<ArrayBuffer>) =>
		stub.fetch(url, { method, headers, body });
	const add = async (parent?: string) =>
		(
			await send(
				"PUT",
				parent ? { "If-Match": parent } : { "If-None-Match": "*" },
				new Uint8Array(900_000),
			)
		).headers.get("ETag")!;
	const a = await add();
	const b = await add(a);
	const old = start(b);
	const first = new Uint8Array(1024 * 1024).fill(13);
	const last = new Uint8Array(234).fill(57);
	const stage = (headers: Record<string, string>, part: number, bytes: Uint8Array<ArrayBuffer>) =>
		send("PATCH", { ...headers, "X-OB-Part": String(part) }, bytes);
	expect((await stage(old, 0, first)).status).toBe(200);
	expect((await send("POST", old)).status).toBe(409);
	expect((await stub.fetch(url)).headers.get("ETag")).toBe(a);
	const c = await add(b);
	expect((await stage(old, 1, last)).status).toBe(412);
	expect((await send("POST", old)).status).toBe(412);
	const active = start(c);
	expect((await stage(active, 0, first)).status).toBe(200);
	expect(new Uint8Array(await (await stage(active, 1, last)).arrayBuffer())[0]).toBe(57);
	expect((await send("POST", active)).status).toBe(204);
	const poll = await send("GET", { "If-None-Match": c });
	expect(poll.status).toBe(304);
	expect(Number(poll.headers.get("X-OB-Storage"))).toBeGreaterThan(0);
	expect(poll.headers.get("X-OB-Changes")).toBe("0");
	expect(Number(poll.headers.get("X-OB-Bytes"))).toBe(first.length + last.length);
	const stale = await send("GET", { "If-None-Match": a, "X-OB-Recover": "1" });
	expect(stale.headers.get("ETag")).toBe(c);
	expect(new Uint8Array(await stale.arrayBuffer())[0]).toBe(13);
	expect((await send("GET", { "If-Match": a, "X-OB-Part": "1" })).status).toBe(412);
	expect(
		new Uint8Array(await (await send("GET", { "If-Match": c, "X-OB-Part": "1" })).arrayBuffer())[0],
	).toBe(57);
	const d = await add(c);
	expect((await send("GET", { "If-None-Match": c })).headers.get("ETag")).toBe(d);
	const again = { ...start(d), "X-OB-Pages": "1" };
	expect((await stage(again, 0, last)).status).toBe(200);
	expect((await send("POST", again)).status).toBe(204);
	expect((await stub.fetch(url)).headers.get("ETag")).toBe(d);
});

const start = (tag: string) => ({
	"If-Match": tag,
	"X-OB-Upload": crypto.randomUUID(),
	"X-OB-Pages": "2",
});
