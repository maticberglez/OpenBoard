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
