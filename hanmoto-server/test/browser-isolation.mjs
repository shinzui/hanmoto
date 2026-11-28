import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {createHash, X509Certificate} from "node:crypto";
import {mkdtempSync, readFileSync, rmSync} from "node:fs";
import http from "node:http";
import https from "node:https";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {pathToFileURL} from "node:url";

const internalPort = Number(process.argv[2]);
const {chromium} = await import(pathToFileURL(process.env.HANMOTO_PLAYWRIGHT_MODULE).href);
const work = mkdtempSync(join(tmpdir(), "hanmoto-browser-certificate-"));
const key = join(work, "key.pem");
const cert = join(work, "certificate.pem");

let browser;
let server;
try {
  execFileSync("openssl", [
    "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
    "-subj", "/CN=Hanmoto browser fixture",
    "-addext", "subjectAltName=DNS:ui.app.test,DNS:evil.app.test,DNS:*.content.test",
    "-keyout", key, "-out", cert,
  ], {stdio: "ignore"});
  const certificate = readFileSync(cert);
  const fingerprint = createHash("sha256")
    .update(new X509Certificate(certificate).publicKey.export({type: "spki", format: "der"}))
    .digest("base64");

  let grants;
  let apiRequests = 0;
  const selectorRequests = [];
  let contentCookies = false;
  server = https.createServer({key: readFileSync(key), cert: certificate}, (req, res) => {
    const host = req.headers.host?.split(":")[0] ?? "";
    const content = host.endsWith(".content.test");
    if (content || /^\/(publications|viewer|v1)\//u.test(req.url)) {
      if (content) contentCookies ||= (req.headers.cookie ?? "").includes("kikan_session");
      const upstream = http.request(
        {host: "127.0.0.1", port: internalPort, method: req.method, path: req.url, headers: req.headers},
        response => {
          res.writeHead(response.statusCode, response.headers);
          response.pipe(res);
        },
      );
      upstream.on("error", () => res.destroy());
      req.pipe(upstream);
      return;
    }
    if (req.url === "/api/sensitive") {
      apiRequests++;
      res.writeHead(200, {"Content-Type": "text/plain"});
      res.end("session data");
      return;
    }
    if (req.url === "/fixture-selection" && req.method === "POST") {
      let body = "";
      req.setEncoding("utf8");
      req.on("data", chunk => { body += chunk; });
      req.on("end", () => {
        selectorRequests.push(JSON.parse(body));
        res.writeHead(req.headers.authorization === "Bearer viewer-fixture-token" ? 204 : 401);
        res.end();
      });
      return;
    }
    res.writeHead(200, {
      "Content-Type": "text/html; charset=utf-8",
      "Set-Cookie": "kikan_session=fixture-session; Secure; SameSite=Lax; Path=/",
    });
    res.end(shell(grants));
  });
  await new Promise((resolve, reject) => server.once("error", reject).listen(0, "127.0.0.1", resolve));
  const port = server.address().port;
  const shellUrl = `https://ui.app.test:${port}`;
  const result = await fetch(`http://127.0.0.1:${internalPort}/.fixture/${port}`);
  assert.equal(result.status, 200);
  grants = await result.json();
  const contentHost = new URL(grants.entry).hostname;
  const otherHost = new URL(grants.other).hostname;

  browser = await chromium.launch({
    args: ["--host-resolver-rules=MAP *.test 127.0.0.1", "--no-proxy-server", `--ignore-certificate-errors-spki-list=${fingerprint}`],
  });
  const page = await browser.newPage();
  page.setDefaultTimeout(6_000);
  const assetResponses = new Map();
  const assetFailures = [];
  page.on("requestfailed", request => {
    const url = new URL(request.url());
    if (url.hostname.endsWith(".content.test")) {
      assetFailures.push(request.resourceType() + " " + request.failure().errorText);
    }
  });
  page.on("response", response => {
    const url = new URL(response.url());
    if (url.hostname.endsWith(".content.test")) {
      assetResponses.set(url.pathname.split("/").at(-1), response.status());
    }
  });
  await page.goto(shellUrl);
  assert.match(await page.evaluate(() => document.cookie), /kikan_session=fixture-session/);

  const rendered = page.frameLocator("#publication");
  await rendered.locator("#quote").waitFor();
  const renderedFrame = page.frames().find(frame => new URL(frame.url()).hostname === contentHost);
  const peerFrame = page.frames().find(frame => new URL(frame.url()).hostname === otherHost);
  assert.ok(renderedFrame && peerFrame, "distinct publication origins");
  const authored = await renderedFrame.evaluate(() => ({
    loaded: window.wasLoaded,
    parentCookie: window.readParent,
    storage: window.localAvailability,
    color: getComputedStyle(document.querySelector("#quote")).color,
  }));
  assert.deepEqual(authored, {
    loaded: true,
    parentCookie: "blocked",
    storage: "blocked",
    color: "rgb(14, 82, 169)",
  }, assetFailures.join(", "));
  assert.equal(assetResponses.get("page.js"), 200);
  assert.equal(assetResponses.get("style.css"), 200);
  const fonts = await renderedFrame.evaluate(async () => (await document.fonts.load('16px Fixture', 'H')).map(face => face.status));
  assert.deepEqual(fonts, ["loaded"]);
  assert.equal(assetResponses.get("fixture.woff2"), 200);
  assert.equal(await renderedFrame.evaluate(async origin => {
    try { await fetch(origin + "/api/sensitive", {credentials: "include"}); return "read"; }
    catch { return "blocked"; }
  }, shellUrl), "blocked");
  assert.equal(apiRequests, 0);
  assert.equal(await renderedFrame.evaluate(() => {
    try { return parent.frames[1].document.body.innerText; }
    catch { return "blocked"; }
  }), "blocked");
  assert.equal(await renderedFrame.evaluate(origin => window.open(origin, "_blank") === null, shellUrl), true);
  assert.equal(page.url(), shellUrl + "/");

  const bridgedIllegally = await renderedFrame.evaluate(async () => {
    const channel = new MessageChannel();
    return await new Promise(resolve => {
      channel.port1.onmessage = () => resolve(true);
      window.postMessage({type: "hanmoto.selection.connect.v1"}, "*", [channel.port2]);
      setTimeout(() => resolve(false), 250);
    });
  });
  assert.equal(bridgedIllegally, false);
  await renderedFrame.evaluate(() => {
    addEventListener("message", event => {
      if (event.data?.type === "hanmoto.selection.connect.v1") window.fixtureOldPort = event.ports[0];
    });
  });
  await renderedFrame.locator("#quote").evaluate(node => {
    const range = document.createRange();
    range.selectNodeContents(node);
    getSelection().removeAllRanges();
    getSelection().addRange(range);
  });
  const selection = await page.evaluate(() => window.readPublicationSelection());
  assert.deepEqual(selection, {
    type: "hanmoto.selection.v1", canonicalTextVersion: "hanmoto-canonical-text/1",
    start: 2, end: 14, quote: "Serving HTML", prefix: "🧭 ", suffix: " tail",
  });
  assert.deepEqual(selectorRequests, [{revision: grants.revision, candidate: selection}]);
  await page.evaluate(() => window.replacePublicationFrame());
  await page.frameLocator("#publication").locator("#quote").filter({hasText: "New revision"}).waitFor();
  await renderedFrame.evaluate(candidate => window.fixtureOldPort.postMessage(candidate), selection);
  await page.waitForFunction(() => window.ignoredSelection === true);
  assert.equal(selectorRequests.length, 1);

  const direct = await browser.newPage();
  await direct.goto(grants.entry);
  assert.equal(await direct.locator("#quote").textContent(), "Serving   HTML");
  assert.equal(await direct.evaluate(() => window.localAvailability), "blocked");
  assert.equal(contentCookies, false);

  const untrusted = await browser.newPage();
  await untrusted.goto(`https://evil.app.test:${port}`);
  assert.equal(await untrusted.frameLocator("#publication").locator("#quote").count(), 0);

  const member = await browser.newPage();
  const memberRoute = shellUrl + "/publications/" + grants.publication;
  await member.goto(memberRoute);
  assert.equal(await member.locator("h1").textContent(), "Hanmoto viewer");
  await openMember("invalid-token");
  await member.getByRole("status").filter({hasText: "access token was rejected"}).waitFor();
  assert.equal(await member.locator("iframe").count(), 0);
  await openMember("viewer-fixture-token");
  await member.frameLocator("iframe").locator("#quote").waitFor();
  assert.equal(await member.locator("h1").textContent(), "Browser report");
  assert.equal(await member.locator("#revision").textContent(), "Revision 1 · Current");
  assert.equal(await member.locator("iframe").getAttribute("sandbox"), "allow-scripts");
  assert.equal(await member.locator("#token").inputValue(), "");
  const popupPromise = member.waitForEvent("popup");
  await member.getByRole("link", {name: "Open full screen"}).click();
  const fullScreen = await popupPromise;
  await fullScreen.locator("#quote").waitFor();
  await fullScreen.close();

  await member.goto(memberRoute + "/revisions/" + grants.revision);
  await openMember("viewer-fixture-token");
  await member.frameLocator("iframe").locator("#quote").waitFor();
  assert.equal((await fetch(`http://127.0.0.1:${internalPort}/.fixture/advance/6`)).status, 204);
  const memberFrame = member.frames().find(frame => new URL(frame.url()).hostname === contentHost);
  assert.ok(memberFrame, "the viewer uses the same isolated content origin");
  const expiredMemberGrant = await memberFrame.goto(await member.locator("iframe").getAttribute("src"));
  assert.equal(expiredMemberGrant.status(), 410);
  await member.getByRole("status").filter({hasText: "request a new viewer link"}).waitFor();
  await member.getByRole("button", {name: "Refresh access"}).click();
  await member.frameLocator("iframe").locator("#quote").waitFor();
  assert.equal((await fetch(`http://127.0.0.1:${internalPort}/.fixture/revoke-member`)).status, 204);
  await member.getByRole("button", {name: "Refresh access"}).click();
  await member.getByRole("status").filter({hasText: "Ask the sender to check your access"}).waitFor();
  assert.equal(await member.locator("iframe").count(), 0);
  assert.equal(await member.locator("h1").textContent(), "Hanmoto viewer");

  async function openMember(token) {
    await member.getByLabel("Shomei access token").fill(token);
    await member.getByRole("button", {name: "Open publication"}).click();
  }

  assert.equal((await fetch(`http://127.0.0.1:${internalPort}/.fixture/withdraw`)).status, 204);
  assert.equal((await fetch(`http://127.0.0.1:${internalPort}/.fixture/advance/36`)).status, 204);
  const withdrawn = await direct.reload();
  assert.equal(withdrawn.status(), 404);
  assert.equal((await fetch(`http://127.0.0.1:${internalPort}/.fixture/advance/601`)).status, 204);
  const nextFrame = page.frames().find(frame => frame.url() === grants.nextEntry + "guide/index.html");
  assert.ok(nextFrame);
  await nextFrame.goto(grants.nextEntry);
  await page.waitForFunction(() => window.publicationExpired === true);
  assert.match(await nextFrame.locator("body").innerText(), /Return to the viewer to refresh it/);
} catch (error) {
  process.stderr.write(String(error.stack ?? error).replace(/\/~g\/[^/\s"']+/gu, "/~g/[grant]") + "\n");
  process.exitCode = 1;
} finally {
  await browser?.close();
  await new Promise(resolve => server ? server.close(resolve) : resolve());
  rmSync(work, {recursive: true});
}

function shell(grants) {
  return `<!doctype html>
  <iframe id="publication" sandbox="allow-scripts" src="${grants.entry}"></iframe>
  <iframe id="peer" sandbox="allow-scripts" src="${grants.other}"></iframe>
  <script>
    let active = {frame: document.querySelector("#publication"), revision: ${JSON.stringify(grants.revision)}};
    addEventListener("message", event => {
      if (event.origin === "null" && event.source === active.frame.contentWindow
        && event.data?.type === "hanmoto.grant.expired.v1") window.publicationExpired = true;
    });
    window.replacePublicationFrame = () => {
      // Keep the old document alive to exercise an already-issued port delivering late.
      active.frame.id = "superseded";
      active.frame.hidden = true;
      const frame = document.createElement("iframe");
      frame.id = "publication";
      frame.setAttribute("sandbox", "allow-scripts");
      frame.src = ${JSON.stringify(grants.nextEntry)};
      active = {frame, revision: ${JSON.stringify(grants.nextRevision)}};
      document.body.append(frame);
    };
    window.readPublicationSelection = () => new Promise((resolve, reject) => {
      const bound = active;
      const currentWindow = bound.frame.contentWindow;
      const channel = new MessageChannel();
      const timer = setTimeout(() => {
        channel.port1.close();
        reject(new Error("No verified selection response"));
      }, 3000);
      bound.frame.addEventListener("load", () => {
        clearTimeout(timer);
        channel.port1.close();
        reject(new Error("The publication frame changed"));
      }, {once: true});
      channel.port1.onmessage = async ({data}) => {
        if (active !== bound || bound.frame.contentWindow !== currentWindow) {
          channel.port1.close();
          window.ignoredSelection = true;
          return;
        }
        if (data.type === "hanmoto.selection.ready.v1") {
          channel.port1.postMessage({type: "hanmoto.selection.read.v1"});
        } else if (data.type === "hanmoto.selection.v1" && typeof data.quote === "string") {
          clearTimeout(timer);
          try {
            const response = await fetch("/fixture-selection", {
              method: "POST",
              headers: {Authorization: "Bearer viewer-fixture-token", "Content-Type": "application/json"},
              body: JSON.stringify({revision: bound.revision, candidate: data}),
            });
            if (!response.ok) throw new Error("Fixture selection request failed");
            resolve(data);
          } catch (error) {
            reject(error);
          }
        }
      };
      currentWindow.postMessage({type: "hanmoto.selection.connect.v1"}, "*", [channel.port2]);
    });
  </script>`;
}
