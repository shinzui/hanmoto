import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {join} from "node:path";
import {pathToFileURL} from "node:url";

const input = JSON.parse(readFileSync(0, "utf8"));
const {chromium, webkit} = await import(pathToFileURL(process.env.HANMOTO_PLAYWRIGHT_MODULE).href);
const browser = input.engine === "webkit"
  ? await webkit.launch({proxy: {server: input.proxy}})
  : await chromium.launch({
  args: [
    "--host-resolver-rules=MAP *.test 127.0.0.1",
    "--no-proxy-server",
    `--ignore-certificate-errors-spki-list=${input.fingerprint}`,
  ],
});
const sessionPath = "/app/api/v1/session";
const cookieName = "__Host-hanmoto";

async function newPage() {
  const context = await browser.newContext({ignoreHTTPSErrors: input.engine === "webkit"});
  const page = await context.newPage();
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
  assert.equal((await reader.goto(callback)).status(), 200);
  assert.equal(new URL(reader.url()).pathname, "/");
  await stranger.context().addCookies([login]);
  assert.equal((await stranger.goto(callback)).status(), 400);
  assert.equal((await stranger.goto(input.viewer + sessionPath)).status(), 401);

  const identity = await reader.evaluate(async path => {
    const response = await fetch(path, {headers: {Authorization: "Bearer caller", "X-En-Biscuit": "caller"}});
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
  const emitted = new URL(input.pinnedUrl);
  assert.equal(emitted.origin, input.viewer);
  const pinned = emitted.pathname;
  const latest = pinned.slice(0, pinned.lastIndexOf("/revisions/"));
  const reader = await newPage();
  const frame = reader.frameLocator("iframe");
  const stage = (page, suffix) => page.waitForResponse(response => {
    const url = new URL(response.url());
    return url.origin === input.viewer && url.pathname === "/app/api/v1" + suffix;
  }).then(async response => ({
    status: response.status(),
    code: response.ok() ? undefined : (await response.json().catch(() => ({}))).code,
    origin: await response.request().headerValue("origin"),
    hasReferrer: Boolean(await response.request().headerValue("referer")),
  }));
  const [publication, revision, grant] = await Promise.all([
    stage(reader, latest),
    stage(reader, pinned),
    stage(reader, pinned + "/view-grant"),
    openThroughViewer(reader, pinned, "Reader"),
  ]);
  assert.deepEqual([publication.status, revision.status, grant.status], [200, 200, 200],
    JSON.stringify({publication, revision, grant}));
  assert.equal(grant.origin, input.viewer);
  assert.equal(grant.hasReferrer, false);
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
  const [latestPublication, current, currentGrant] = await Promise.all([
    stage(reader, latest),
    stage(reader, latest + "/current"),
    stage(reader, latest + "/revisions/" + input.current + "/view-grant"),
    reader.goto(input.viewer + latest),
  ]);
  assert.deepEqual([latestPublication.status, current.status, currentGrant.status], [200, 200, 200],
    JSON.stringify({latestPublication, current, currentGrant}));
  assert.equal(currentGrant.origin, input.viewer);
  assert.equal(currentGrant.hasReferrer, false);
  await frame.getByText("Second member revision").waitFor();
  assert.equal(new URL(reader.url()).pathname, latest);
  console.log(JSON.stringify({
    browser: browser.browserType().name(), version: browser.version(), viewer: input.viewer,
    pinned: [publication.status, revision.status, grant.status],
    current: [latestPublication.status, current.status, currentGrant.status],
  }));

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

async function publishingAcceptance() {
  const id = input.publication;
  const manage = "/manage/publications/" + id;
  const reader = await newPage();
  const folder = join(input.directory, "browser-bundle");
  await signIn(reader);
  await reader.getByRole("link", {name: "Member publication", exact: true}).waitFor();
  assert.equal(await reader.getByRole("link", {name: "New publication"}).count(), 0);
  assert.equal(await reader.getByText("Private to the owner").count(), 0);
  assert.equal(await reader.locator(`[href*="${input.otherPublication}"]`).count(), 0);
  const search = reader.getByLabel("Search publications");
  await search.fill("Member");
  await search.press("Enter");
  await reader.waitForURL(input.viewer + "/?q=Member");
  const historyRequests = [];
  reader.on("request", request => {
    if (new URL(request.url()).pathname.endsWith(id + "/revisions")) historyRequests.push(request.url());
  });
  await reader.getByRole("link", {name: "Member publication", exact: true}).click();
  await reader.getByRole("link", {name: "pilot"}).waitFor();
  assert.equal(await reader.getByRole("link", {name: "Publish a revision"}).count(), 0);
  assert.deepEqual(historyRequests, []);
  await reader.getByRole("link", {name: "Latest revision"}).click();
  await reader.frameLocator("iframe").getByText("Second member revision").waitFor();
  await reader.goto(input.viewer + manage + "?q=Member");
  await reader.getByRole("link", {name: "pilot"}).click();
  await reader.frameLocator("iframe").getByText("First member revision").waitFor();
  await reader.goto(input.viewer + manage + "?q=Member");
  await reader.getByRole("link", {name: "Publications", exact: true}).click();
  await reader.getByRole("link", {name: "Member publication", exact: true}).waitFor();
  assert.equal(await search.inputValue(), "Member");
  await search.fill("Private");
  await search.press("Enter");
  await reader.getByText("No publications match your search.").waitFor();
  await reader.getByRole("button", {name: "Clear search"}).click();
  await reader.getByRole("link", {name: "Member publication", exact: true}).waitFor();
  assert.equal(await status(reader, "/app/api/v1/publications/pub_00000000000000000000000001", {
    method: "PUT", headers: {"Content-Type": "application/json", "Idempotency-Key": "reader-denied-create"},
    body: JSON.stringify({title: "Reader cannot create"}),
  }), 403);

  const owner = await newPage();
  await owner.setViewportSize({width: 390, height: 780});
  await signIn(owner, "/", "Owner");
  await owner.getByRole("link", {name: "New publication"}).press("Enter");
  await owner.getByLabel("Title", {exact: true}).fill("Browser-authored publication");
  const folderPicker = owner.getByLabel("Folder", {exact: true});
  await folderPicker.setInputFiles(join(input.directory, "missing-entry"));
  await owner.getByText("Choose a folder with a top-level index.html.").waitFor();
  assert.equal(await owner.getByRole("button", {name: "Publish", exact: true}).isDisabled(), true);
  await folderPicker.setInputFiles(folder);
  await owner.getByText("index.html · 2 files", {exact: false}).waitFor();
  const control = (page, command) => status(page, "/_fixture/session", {method: "POST", body: command});
  assert.equal(await control(owner, "refresh"), 204);
  assert.equal(await control(owner, "lose-publish"), 204);
  await owner.getByRole("button", {name: "Publish", exact: true}).press("Enter");
  await owner.getByText("Publishing was interrupted.", {exact: false}).waitFor();
  assert.equal(await owner.locator(":focus").getAttribute("id"), "publish-status");
  await owner.reload();
  await owner.getByText("Reselect the same files", {exact: false}).waitFor();
  await folderPicker.setInputFiles(folder);
  await owner.getByText("Ready to continue the pending upload.").waitFor();
  await owner.getByRole("button", {name: "Publish", exact: true}).press("Enter");
  await owner.getByRole("heading", {name: "Revision 1 published"}).waitFor();
  assert.equal(await owner.locator(":focus").getAttribute("id"), "publish-result");

  // Clipboard failure leaves a selected, copyable stable URL.
  await owner.evaluate(() => Object.defineProperty(navigator.clipboard, "writeText", {value: async () => { throw new Error("Denied"); }}));
  await owner.getByRole("button", {name: "Copy revision link"}).press("Enter");
  const revision = await owner.getByLabel("Revision link", {exact: true}).inputValue();
  assert.match(revision, /\/publications\/pub_[a-z0-9]+\/revisions\//);
  assert.equal(await owner.locator(":focus").getAttribute("id"), "revision-link");
  const publicationDetail = await owner.getByRole("link", {name: "Publication details"}).getAttribute("href");
  const createdId = publicationDetail.split("/").at(-1);
  await owner.getByRole("link", {name: "Open revision"}).press("Enter");
  const first = owner.frameLocator("iframe").getByText("Browser-authored publication");
  await first.waitFor();
  assert.equal(await first.evaluate(element => getComputedStyle(element).color), "rgb(14, 82, 169)");

  await owner.goto(input.viewer + publicationDetail);
  await owner.getByRole("link", {name: "Revision 1", exact: true}).waitFor();
  assert.equal(await owner.getByRole("link", {name: "Revision 1", exact: true}).count(), 1);
  await owner.getByRole("link", {name: "Publish a revision"}).click();
  await owner.getByLabel("HTML file", {exact: true}).waitFor();
  await owner.getByLabel("HTML file", {exact: true}).setInputFiles(join(input.directory, "second.html"));
  await owner.getByText("second.html · 1 files", {exact: false}).waitFor();
  await owner.getByRole("button", {name: "Publish", exact: true}).click();
  await owner.getByRole("heading", {name: "Revision 2 published"}).waitFor();
  await owner.getByRole("link", {name: "Publication details"}).click();
  await owner.getByRole("link", {name: "Publish a revision"}).click();
  await owner.getByLabel("HTML file", {exact: true}).waitFor();
  await owner.getByLabel("HTML file", {exact: true}).setInputFiles(join(input.directory, "third.html"));
  await owner.getByText("third.html · 1 files", {exact: false}).waitFor();
  assert.equal(await control(owner, "advance-current:" + createdId), 204);
  await owner.getByRole("button", {name: "Publish", exact: true}).click();
  const review = owner.getByRole("link", {name: "Review current revision"});
  await review.waitFor();
  assert.equal(await owner.getByRole("button", {name: "Publish", exact: true}).isDisabled(), true);
  const concurrent = await owner.context().newPage();
  await concurrent.goto(input.viewer + await review.getAttribute("href"));
  await concurrent.frameLocator("iframe").getByText("Concurrent current revision").waitFor();
  await concurrent.close();
  await owner.getByRole("button", {name: "Use this as the current revision"}).click();
  await owner.getByRole("button", {name: "Publish", exact: true}).click();
  await owner.getByRole("heading", {name: "Revision 4 published"}).waitFor();

  const editor = await newPage();
  await signIn(editor, manage + "?publish=1", "Editor");
  await editor.getByLabel("HTML file", {exact: true}).waitFor();
  await editor.getByLabel("HTML file", {exact: true}).setInputFiles(join(input.directory, "third.html"));
  await editor.getByText("third.html · 1 files", {exact: false}).waitFor();
  assert.equal(await control(editor, "remove-editor"), 204);
  await editor.getByRole("button", {name: "Publish", exact: true}).click();
  await editor.getByText("Your account no longer has permission to publish here.").waitFor();
}

async function shareAcceptance() {
  const id = input.publication;
  const detail = "/manage/publications/" + id;
  const endpoint = "/app/api/v1/publications/" + id + "/shares";
  const owner = await newPage();
  await signIn(owner, detail, "Owner");
  await owner.getByRole("link", {name: "pilot"}).waitFor();
  const share = owner.getByRole("button", {name: "Share", exact: true});
  await share.click();
  const dialog = owner.getByRole("dialog", {name: "Share publication"});
  const captureClipboard = () => owner.evaluate(() => Object.defineProperty(navigator.clipboard, "writeText", {
    value: async value => { window.copiedLink = value; }, configurable: true,
  }));
  await captureClipboard();
  await dialog.getByRole("button", {name: "Latest revision", exact: true}).click();
  await dialog.getByText("Link copied.").waitFor();
  const latest = await owner.evaluate(() => window.copiedLink);
  assert.equal(latest, input.viewer + "/publications/" + id);
  await dialog.getByLabel("Revision", {exact: true}).selectOption(input.pinned);
  await dialog.getByRole("button", {name: "This revision", exact: true}).click();
  const pinned = await owner.evaluate(() => window.copiedLink);
  assert.equal(pinned, latest + "/revisions/" + input.pinned);
  assert.equal(await dialog.getByRole("link", {name: /~g|\/s\//}).count(), 0);

  const control = command => status(owner, "/_fixture/session", {method: "POST", body: command});
  assert.equal(await control("advance-current:" + id), 204);
  const reader = await newPage();
  await signIn(reader, new URL(latest).pathname, "Reader");
  await reader.frameLocator("iframe").getByText("New latest after sharing").waitFor();
  await reader.goto(pinned);
  await reader.frameLocator("iframe").getByText("First member revision").waitFor();
  const unrelated = await newPage();
  await signIn(unrelated, new URL(pinned).pathname, "Other member");
  await unrelated.getByText("Ask the sender to check your access.", {exact: false}).waitFor();
  assert.equal(await unrelated.title(), "Hanmoto viewer");
  assert.equal(await unrelated.locator("iframe").count(), 0);

  await reader.goto(input.viewer + detail);
  await reader.getByRole("heading", {name: "Member publication"}).waitFor();
  assert.equal(await reader.getByRole("button", {name: "Share", exact: true}).count(), 0);
  const guestMutation = {
    method: "POST",
    headers: {"Content-Type": "application/json", "Idempotency-Key": "reader-guest-denied"},
    body: JSON.stringify({audience: "External", revision: input.pinned}),
  };
  assert.equal(await status(reader, endpoint, guestMutation), 403);

  await dialog.getByLabel("Expiry in hours").fill("2");
  await dialog.getByRole("button", {name: "Create guest link"}).click();
  await dialog.getByText("Guest link created.", {exact: true}).waitFor();
  await dialog.getByRole("button", {name: "Copy guest link"}).click();
  const guestLink = await owner.evaluate(() => window.copiedLink);
  assert.equal(new URL(guestLink).origin, input.guest);
  const active = dialog.getByRole("list", {name: "Active links"});
  await active.getByRole("listitem").waitFor();
  const shareId = await active.getByRole("listitem").getAttribute("data-share");
  assert.equal(await status(reader, endpoint + "/" + shareId, {method: "DELETE"}), 403);
  const listed = await owner.evaluate(async endpoint => await (await fetch(endpoint + "?status=active")).json(), endpoint);
  assert.equal(listed.edges.length, 1);
  assert.equal(listed.edges[0].node.share, shareId);
  assert.equal(Object.hasOwn(listed.edges[0].node, "url"), false);
  assert.equal(JSON.stringify(listed).includes(guestLink), false);

  const signedInGuest = await owner.context().newPage();
  assert.equal((await signedInGuest.goto(guestLink)).status(), 200);
  await signedInGuest.close();
  const guest = await newPage();
  assert.equal((await guest.goto(guestLink)).status(), 200);
  const first = guest.frameLocator("iframe").getByText("First member revision");
  await first.waitFor();
  assert.equal(await first.evaluate(element => getComputedStyle(element).color), "rgb(8, 60, 120)");
  await active.getByRole("button", {name: "Revoke", exact: true}).click();
  await dialog.getByText("Revocation blocks new visits.", {exact: false}).waitFor();
  await dialog.getByRole("button", {name: "Revoke link", exact: true}).click();
  await dialog.getByText("Link revoked.", {exact: true}).waitFor();
  const afterRevocation = await newPage();
  assert.equal((await afterRevocation.goto(guestLink)).status(), 404);
  await dialog.getByRole("button", {name: "Close", exact: true}).click();
  await dialog.waitFor({state: "hidden"});
  assert.equal(await owner.locator(":focus").textContent(), "Share");

  await share.click();
  await dialog.getByText("No active links.").waitFor();
  assert.equal(await control("lose-share"), 204);
  await dialog.getByRole("button", {name: "Create guest link"}).click();
  await dialog.getByText("Creation was interrupted.", {exact: false}).waitFor();
  await owner.reload();
  await share.click();
  await dialog.getByRole("button", {name: "Retry guest link creation"}).click();
  await dialog.getByText("The previous link was already issued.", {exact: false}).waitFor();
  await active.getByRole("listitem").waitFor();
  assert.equal(await active.getByRole("listitem").count(), 1);
  await dialog.getByRole("button", {name: "Revoke lost link"}).click();
  await dialog.getByRole("button", {name: "Revoke link", exact: true}).click();
  await dialog.getByText("Link revoked. Create a new guest link to replace it.").waitFor();
  await dialog.getByRole("button", {name: "Create guest link"}).click();
  await dialog.getByText("Guest link created.", {exact: true}).waitFor();
}

try {
  if (input.journey === "publish") {
    await publishingAcceptance();
  } else if (input.journey === "share") {
    await shareAcceptance();
  } else if (input.journey === "upgrade") {
    const reader = await newPage();
    await signIn(reader);
    await reader.getByRole("link", {name: "Member publication", exact: true}).click();
    await reader.getByRole("link", {name: "Latest revision", exact: true}).click();
    await reader.frameLocator("iframe").getByText("Published after the migration").waitFor();
  } else {
    if (input.engine !== "webkit") await sessionAcceptance();
    await viewerAcceptance();
  }
} catch (error) {
  process.stderr.write(String(error.stack ?? error) + "\n");
  process.exitCode = 1;
} finally {
  await browser.close();
}
