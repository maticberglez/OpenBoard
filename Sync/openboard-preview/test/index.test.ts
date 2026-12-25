import { exports } from "cloudflare:workers";
import { expect, it } from "vite-plus/test";

it("denies anonymous requests", async () => {
	expect((await exports.default.fetch("https://example.com/v1/board")).status).toBe(403);
});
it("checks revisions before replacing multipart ciphertext", async () => {
	const stub = exports.Board.getByName("test");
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
