import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import http from "node:http";
import {pathToFileURL} from "node:url";

const input = JSON.parse(readFileSync(0, "utf8"));
const {chromium} = await import(pathToFileURL(process.env.HANMOTO_PLAYWRIGHT_MODULE).href);
const origin = port => `http://127.0.0.1:${port}`;

function pageServer() {
  return http.createServer((_request, response) => {
    response.writeHead(200, {"Content-Type": "text/html; charset=utf-8"});
    response.end("<!doctype html><title>Hanmoto management interface fixture</title>");
  });
}

function listen(server, port) {
  return new Promise((resolve, reject) => server.once("error", reject).listen(port, "127.0.0.1", resolve));
}

const allowed = pageServer();
const foreign = pageServer();
let browser;
try {
  await Promise.all([listen(allowed, input.uiPort), listen(foreign, input.foreignPort)]);
  browser = await chromium.launch();
  const page = await browser.newPage();
  await page.goto(origin(input.uiPort));
  const fixture = {api: origin(input.serverPort), token: input.ownerToken, publication: input.publication, key: input.key};

  const result = await page.evaluate(async ({api, token, publication, key}) => {
    async function call(path, {method = "GET", attempt, body, binary = false, expected = 200} = {}) {
      const headers = {Authorization: `Bearer ${token}`};
      if (attempt) headers["Idempotency-Key"] = `${key}-${attempt}`;
      if (body !== undefined) headers["Content-Type"] = binary ? "application/octet-stream" : "application/json";
      let response;
      try {
        response = await fetch(api + path, {method, headers, body: binary ? body : JSON.stringify(body)});
      } catch (error) {
        throw new Error(`Allowed origin ${method} ${path} failed: ${error.name}`);
      }
      const result = await response.json();
      if (response.status !== expected) throw new Error(`${method} ${path}: ${response.status} ${result.code ?? ""}`);
      return {data: result, contentType: response.headers.get("Content-Type")};
    }

    const {data: session} = await call("/v1/session");
    const route = `/v1/publications/${publication}`;
    await call(route, {method: "PUT", attempt: "create", body: {title: "Browser interface upload"}});
    const missing = await call(route + "/current", {expected: 404});
    const bytes = new TextEncoder().encode("<p>Revision uploaded from Chromium</p>\n");
    const hash = new Uint8Array(await crypto.subtle.digest("SHA-256", bytes));
    const digest = Array.from(hash, byte => byte.toString(16).padStart(2, "0")).join("");
    const {data: prepared} = await call(route + "/uploads", {
      method: "POST", attempt: "revision",
      body: {entryPath: "index.html", files: [{path: "index.html", sha256: digest, size: bytes.length, mediaType: "text/html"}]},
    });
    const {data: staged} = await call(`${route}/uploads/${prepared.uploadId}/${digest}`, {
      method: "PUT", attempt: "revision", binary: true, body: new Blob([bytes]),
    });
    const {data: published} = await call(route + "/publish", {
      method: "POST", attempt: "revision", body: {uploadId: prepared.uploadId, setCurrent: true},
    });
    const {data: current} = await call(route + "/current");
    return {session, missing, digest, prepared, staged, published, current};
  }, fixture);

  assert.equal(result.session.kind, "person");
  assert(result.session.capabilities.includes("create_publication"));
  assert.match(result.missing.contentType, /^application\/problem\+json\b/);
  assert.equal(result.missing.data.code, "publication_unavailable");
  assert.deepEqual(result.prepared.missing, [result.digest]);
  assert.equal(result.staged.staged, true);
  assert.equal(result.published.sequence, 1);
  assert.equal(result.current.revision, result.published.revision);

  await page.goto(origin(input.foreignPort));
  const rejection = await page.evaluate(async ({api, token}) => {
    try {
      await fetch(api + "/v1/session", {headers: {Authorization: `Bearer ${token}`}});
      return null;
    } catch (error) {
      return error.name;
    }
  }, fixture);
  assert.equal(rejection, "TypeError");
} catch (error) {
  process.stderr.write(String(error.stack ?? error).replaceAll(input.ownerToken, "[secret]") + "\n");
  process.exitCode = 1;
} finally {
  await browser?.close();
  await Promise.all([allowed, foreign].map(server => new Promise(resolve => server.close(resolve))));
}
