import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {pathToFileURL} from "node:url";

const input = JSON.parse(readFileSync(0, "utf8"));
const {chromium} = await import(pathToFileURL(process.env.HANMOTO_PLAYWRIGHT_MODULE).href);
const browser = await chromium.launch({
  args: [
    "--host-resolver-rules=MAP *.test 127.0.0.1",
    "--no-proxy-server",
    `--ignore-certificate-errors-spki-list=${input.fingerprint}`,
  ],
});
const sessionPath = "/app/api/v1/session";
const cookieName = "__Host-hanmoto";

async function newPage() {
  const page = await browser.newPage();
  page.setDefaultTimeout(7_000);
  return page;
}

async function status(page, path, options = {}) {
  return page.evaluate(async ({path, options}) => (await fetch(path, options)).status, {path, options});
}

async function signIn(page, destination = "/", label = "Reader") {
  await page.goto(input.viewer + "/auth/login?" + new URLSearchParams({return: destination}));
  if (new URL(page.url()).origin === input.issuer) {
    await page.getByRole("button", {name: label, exact: true}).click();
  }
  await page.waitForURL(input.viewer + destination);
}

async function sessionAcceptance() {
  const reader = await newPage();
  const stranger = await newPage();
  await reader.goto(input.viewer + sessionPath);
  assert.equal(await status(reader, sessionPath, {headers: {Authorization: "Bearer caller", "X-En-Biscuit": "caller"}}), 401);
  const foreign = await newPage();
  assert.equal((await foreign.goto(input.guest + sessionPath)).status(), 404);
  const config = await (await foreign.goto(input.issuer + "/.well-known/openid-configuration")).json();
  assert.equal(config.issuer, input.issuer);
  assert(config.code_challenge_methods_supported.includes("S256"));

  assert.equal(await status(reader, "/_fixture/session", {method: "POST", body: "hold-callback"}), 204);
  await reader.goto(input.viewer + "/auth/login?return=%2F");
  await reader.getByRole("button", {name: "Reader", exact: true}).click();
  const callback = await reader.getByRole("link", {name: "Continue to Hanmoto"}).getAttribute("href");
  assert(callback, "expected a real Shomei callback");
  const login = (await reader.context().cookies()).find(cookie => cookie.name === "__Host-hanmoto-login");
  const copied = await stranger.goto(callback);
  assert.equal(copied.status(), 400);
  assert.equal((await reader.goto(callback)).status(), 404); // M1 has no catalog page.
  assert.equal(new URL(reader.url()).pathname, "/");
  await stranger.context().addCookies([login]);
  assert.equal((await stranger.goto(callback)).status(), 400);
  assert.equal((await stranger.goto(input.viewer + sessionPath)).status(), 401);

  const identity = await reader.evaluate(async path => {
    const response = await fetch(path, {headers: {Authorization: "Bearer caller"}});
    return {identity: await response.json(), cache: response.headers.get("Cache-Control")};
  }, sessionPath);
  assert.equal(identity.identity.subject, input.subject);
  assert.equal(identity.identity.kind, "person");
  assert(!identity.identity.capabilities.includes("administer"));
  assert.equal(identity.cache, "private, no-store");
  const session = (await reader.context().cookies(input.viewer)).filter(cookie => cookie.name === cookieName);
  assert.equal(session.length, 1);
  assert.equal(session[0].domain, new URL(input.viewer).hostname);
  assert.equal(session[0].path, "/");
  assert.equal(session[0].secure, true);
  assert.equal(session[0].httpOnly, true);
  assert.equal(session[0].sameSite, "Lax");
  assert.equal(session[0].value.length, 43);
  assert.deepEqual(await reader.evaluate(() => [Object.keys(localStorage), Object.keys(sessionStorage), document.cookie]), [[], [], ""]);

  const control = command => status(reader, "/_fixture/session", {method: "POST", body: command});
  assert.equal(await control("refresh"), 204);
  assert.equal(await control("outage"), 204);
  assert.equal(await status(reader, sessionPath), 503);
  assert.equal(await control("recover"), 204);
  assert.deepEqual(await Promise.all([status(reader, sessionPath), status(reader, sessionPath)]), [200, 200]);
  assert.equal(await status(reader, "/auth/logout", {method: "POST"}), 204);
  assert.equal(await status(reader, sessionPath), 401);
  await signIn(reader);
  assert.equal(await status(reader, sessionPath), 200);
  assert.equal(await control("revoke"), 204);
  assert.equal(await status(reader, sessionPath), 401);
  await signIn(reader);
  assert.equal(await control("expire"), 204);
  assert.equal(await status(reader, sessionPath), 401);
  assert.equal((await foreign.goto(input.viewer + "/auth/login?return=https%3A%2F%2Fexample.test")).status(), 400);
}

async function openThroughViewer(page, path, role) {
  await page.goto(input.viewer + path);
  await page.getByRole("button", {name: role, exact: true}).click();
  await page.waitForURL(input.viewer + path);
}

async function viewerAcceptance() {
  const latest = "/publications/" + input.publication;
  const pinned = latest + "/revisions/" + input.pinned;
  const reader = await newPage();
  const frame = reader.frameLocator("iframe");
  await openThroughViewer(reader, pinned, "Reader");
  const first = frame.getByText("First member revision");
  await first.waitFor();
  assert.equal(await first.evaluate(element => getComputedStyle(element).color), "rgb(8, 60, 120)");
  assert.equal(await reader.locator("iframe").getAttribute("sandbox"), "allow-scripts");
  assert.equal(await reader.locator("h1").textContent(), "Member publication");
  assert(await reader.locator("#token").isHidden());
  let grants = 0;
  reader.on("request", request => {
    if (request.url().endsWith("/view-grant")) grants += 1;
  });
  await frame.getByRole("button", {name: "Signal grant expiry"}).click();
  await reader.getByText("Refresh access to request a new viewer link.").waitFor();
  assert.equal(await reader.getByRole("link", {name: "Open full screen"}).count(), 0);
  assert.equal(grants, 0);
  await reader.getByRole("button", {name: "Refresh access"}).click();
  await first.waitFor();
  assert.equal(grants, 1);
  await reader.goto(input.viewer + latest);
  await frame.getByText("Second member revision").waitFor();
  assert.equal(new URL(reader.url()).pathname, latest);

  // Keep only the issuer session and reopen a stable link.
  assert.equal(await status(reader, "/auth/logout", {method: "POST"}), 204);
  await reader.goto(input.viewer + latest);
  await reader.waitForURL(input.viewer + latest);
  await frame.getByText("Second member revision").waitFor();

  const denied = await newPage();
  await openThroughViewer(denied, latest, "Other member");
  const deniedMessage = denied.getByText("Ask the sender to check your access.", {exact: false});
  await deniedMessage.waitFor();
  assert.equal(await denied.locator("iframe").count(), 0);
  assert.equal(await denied.title(), "Hanmoto viewer");
  assert.equal(await denied.getByText("Member publication", {exact: true}).count(), 0);
  await denied.goto(input.viewer + pinned);
  await deniedMessage.waitFor();

  const control = command => status(reader, "/_fixture/session", {method: "POST", body: command});
  assert.equal(await control("move-label"), 204);
  await reader.goto(input.viewer + pinned);
  await reader.getByText("Ask the sender to check your access.", {exact: false}).waitFor();
  assert.equal(await reader.locator("iframe").count(), 0);
  const editor = await newPage();
  await openThroughViewer(editor, pinned, "Editor");
  await editor.frameLocator("iframe").getByText("First member revision").waitFor();
  assert.equal(await control("remove-viewer"), 204);
  await reader.goto(input.viewer + latest);
  await reader.getByText("Ask the sender to check your access.", {exact: false}).waitFor();
  assert.equal(await reader.locator("iframe").count(), 0);
}

try {
  await sessionAcceptance();
  await viewerAcceptance();
} catch (error) {
  process.stderr.write(String(error.stack ?? error) + "\n");
  process.exitCode = 1;
} finally {
  await browser.close();
}
