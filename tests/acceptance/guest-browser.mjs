import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {createHash, X509Certificate} from "node:crypto";
import {readFileSync} from "node:fs";
import http from "node:http";
import https from "node:https";
import {join} from "node:path";
import {pathToFileURL} from "node:url";

const input = JSON.parse(readFileSync(0, "utf8"));
const {chromium} = await import(pathToFileURL(process.env.HANMOTO_PLAYWRIGHT_MODULE).href);
const key = join(input.directory, "guest-tls-key.pem");
const cert = join(input.directory, "guest-tls-cert.pem");
execFileSync("openssl", [
  "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
  "-subj", "/CN=Hanmoto guest fixture",
  "-addext", "subjectAltName=DNS:guest.hanmoto.test,DNS:*.publication-content.test",
  "-keyout", key, "-out", cert,
], {stdio: "ignore"});
const certificate = readFileSync(cert);
const fingerprint = createHash("sha256")
  .update(new X509Certificate(certificate).publicKey.export({type: "spki", format: "der"}))
  .digest("base64");

let browser;
let leakedCookie = false;
const server = https.createServer({key: readFileSync(key), cert: certificate}, (req, res) => {
  const content = req.headers.host?.endsWith(`.publication-content.test:${input.port}`);
  if (content && req.headers.cookie) leakedCookie = true;
  const upstream = http.request({
    host: "127.0.0.1", port: content ? input.gateway : input.management,
    method: req.method, path: req.url, headers: req.headers,
  }, response => {
    res.writeHead(response.statusCode, response.headers);
    response.pipe(res);
  });
  upstream.on("error", () => res.destroy());
  req.pipe(upstream);
});

try {
  await new Promise((resolve, reject) => server.once("error", reject).listen(input.port, "127.0.0.1", resolve));
  browser = await chromium.launch({
    args: ["--host-resolver-rules=MAP *.test 127.0.0.1", "--no-proxy-server", `--ignore-certificate-errors-spki-list=${fingerprint}`],
  });
  const guest = await browser.newPage();
  guest.setDefaultTimeout(6_000);
  await guest.context().addCookies([{name: "viewer_fixture", value: "secret", url: new URL(input.url).origin}]);
  const response = await guest.goto(input.url);
  assert.equal(response.status(), 200);
  assert.equal(response.headers()["referrer-policy"], "no-referrer");
  assert.equal(await guest.locator("h1").textContent(), "Machine");
  const embedded = guest.frameLocator("iframe");
  await embedded.getByText("Second revision").waitFor();
  assert.equal(await embedded.locator("body").getAttribute("data-isolation"), "blocked");
  assert.equal(leakedCookie, false);
  const popup = guest.waitForEvent("popup");
  await guest.getByRole("link", {name: "Open full screen"}).click();
  const fullScreen = await popup;
  await fullScreen.getByText("Second revision").waitFor();
  assert.equal(await fullScreen.locator("body").getAttribute("data-isolation"), "blocked");
} catch (error) {
  process.stderr.write(String(error.stack ?? error).replace(/\/(?:~g|s)\/[^/\s"']+/gu, "/[secret]") + "\n");
  process.exitCode = 1;
} finally {
  await browser?.close();
  await new Promise(resolve => server.close(resolve));
}
