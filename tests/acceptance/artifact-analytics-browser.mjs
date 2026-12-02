import assert from "node:assert/strict";
import {createHash} from "node:crypto";
import {readFileSync} from "node:fs";
import {pathToFileURL} from "node:url";

const input = JSON.parse(readFileSync(0, "utf8"));
const {chromium} = await import(pathToFileURL(process.env.HANMOTO_PLAYWRIGHT_MODULE).href);
const browser = await chromium.launch({
  args: [
    "--host-resolver-rules=MAP *.test 127.0.0.1",
    "--no-proxy-server",
    "--ignore-certificate-errors-spki-list=" + input.fingerprint,
  ],
});
const origins = new Set([input.viewer, input.guest, input.issuer]);
const port = new URL(input.viewer).port;
const content = url => url.protocol === "https:" && url.port === port && url.hostname.endsWith(".publication-content.test");

async function read(url, text, {guest = false, baseline = false} = {}) {
  const page = await browser.newPage();
  page.setDefaultTimeout(8_000);
  const entries = [];
  let assets = 0;
  let unexpected = 0;
  page.on("request", request => {
    const url = new URL(request.url());
    if (!origins.has(url.origin) && !content(url)) unexpected += 1;
  });
  page.on("response", response => {
    const url = new URL(response.url());
    if (content(url) && url.pathname.startsWith("/~g/") && response.status() === 200 && response.request().method() === "GET") {
      if (url.pathname.endsWith("/index.html")) entries.push(response);
      if (url.pathname.endsWith("/style.css")) assets += 1;
    }
  });
  try {
    await page.goto(url);
    if (!guest) {
      await page.getByRole("button", {name: "Reader", exact: true}).click();
      await page.waitForURL(url);
    }
    const paragraph = page.frameLocator("iframe").getByText(text, {exact: true});
    await paragraph.waitFor();
    assert.equal(await paragraph.evaluate(el => getComputedStyle(el).color), "rgb(8, 60, 120)");
    assert.equal(await page.locator("iframe").getAttribute("sandbox"), "allow-scripts");
    await page.waitForLoadState("networkidle");
    assert.equal(entries.length, 1, "expected one entry response per journey");
    assert.equal(assets, 1, "expected a separate relative asset response");
    assert.equal(unexpected, 0, "browser contacted a host outside the reading flow");
    if (baseline) {
      assert.equal(createHash("sha256").update(await entries[0].body()).digest("hex"), input.baselineHash);
      const headers = await entries[0].allHeaders();
      for (const [name, value] of Object.entries(input.policyHeaders)) assert.equal(headers[name], value);
    }
    return entries[0].url();
  } finally {
    await page.close();
  }
}

async function reloadSignedEntry(signedUrl) {
  const url = new URL(signedUrl);
  assert.ok(content(url) && url.pathname.startsWith("/~g/") && url.pathname.endsWith("/index.html"),
            "expected a previously issued signed entry URL");
  const page = await browser.newPage();
  try {
    const response = await page.goto(signedUrl);
    assert.equal(response.status(), 200);
    assert.ok(response.url() === signedUrl, "the browser followed a different grant");
    assert.equal(createHash("sha256").update(await response.body()).digest("hex"), input.baselineHash);
    const headers = await response.allHeaders();
    for (const [name, value] of Object.entries(input.policyHeaders)) assert.equal(headers[name], value);
  } finally {
    await page.close();
  }
}

try {
  const current = input.viewer + "/publications/" + input.publication;
  const other = input.viewer + "/publications/" + input.other;
  if (input.issued) {
    await reloadSignedEntry(input.issued.member);
    await reloadSignedEntry(input.issued.guest);
    await read(other, "Analytics separate artifact");
    process.stdout.write("{}");
  } else {
    const member = await read(current, "Analytics current revision", {baseline: true});
    await read(current + "/revisions/" + input.pinned, "Analytics earlier revision");
    const guest = await read(input.share, "Analytics current revision", {guest: true});
    await read(other, "Analytics separate artifact");
    process.stdout.write(JSON.stringify({member, guest}));
  }
} catch (error) {
  const message = String(error.stack ?? error)
    .replace(/(\/(?:auth\/callback|oauth\/authorize|fixture\/sign-in))\?[^\s"'<>]+/gu, "$1?[secret]")
    .replace(/\/(?:~g|s)\/[^/\s"'<>]+/gu, "/[secret]");
  process.stderr.write(message + "\n");
  process.exitCode = 1;
} finally {
  await browser.close();
}
