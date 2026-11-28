import {api, byId, copyLink, detailPath, latestPath, link, pinnedPath, publicationApi, sessionUrl, signInLink} from "./member-api.js";

const mediaTypes = {
  html: "text/html", htm: "text/html", css: "text/css", js: "text/javascript", mjs: "text/javascript",
  json: "application/json", svg: "image/svg+xml", png: "image/png", jpg: "image/jpeg", jpeg: "image/jpeg",
  gif: "image/gif", webp: "image/webp", avif: "image/avif", woff: "font/woff", woff2: "font/woff2",
  txt: "text/plain", wasm: "application/wasm",
};

function typeId() {
  const bytes = crypto.getRandomValues(new Uint8Array(16));
  let time = Date.now();
  // UUIDv7 payload, encoded in the 26-character lowercase TypeID alphabet.
  for (let index = 5; index >= 0; index -= 1) {
    bytes[index] = time % 256;
    time = Math.floor(time / 256);
  }
  bytes[6] = (bytes[6] & 15) | 112;
  bytes[8] = (bytes[8] & 63) | 128;
  const alphabet = "0123456789abcdefghjkmnpqrstvwxyz";
  let value = 0n;
  for (const byte of bytes) value = (value << 8n) | BigInt(byte);
  let suffix = "";
  for (let index = 0; index < 26; index += 1) {
    suffix = alphabet[Number(value & 31n)] + suffix;
    value >>= 5n;
  }
  return "pub_" + suffix;
}

async function readBundle(files, directory) {
  if (!files.length) throw new Error("Choose an HTML file or a folder.");
  if (files.length > 2000) throw new Error("Choose at most 2,000 files.");
  const total = files.reduce((sum, file) => sum + file.size, 0);
  if (total > 100_000_000) throw new Error("Choose a bundle of at most 100 MB.");
  const entries = [];
  const paths = new Set();
  for (const file of files) {
    const name = directory ? file.webkitRelativePath.split("/").slice(1).join("/") : file.name;
    const path = name.normalize("NFC");
    if (/[\p{Cc}\\]/u.test(path) || path.split("/").some(part => part === "" || part === "." || part === "..") || paths.has(path)) {
      throw new Error("The bundle contains an invalid or duplicate path.");
    }
    if (file.size > 25_000_000) throw new Error("Each file must be 25 MB or smaller.");
    paths.add(path);
    const extension = path.split(".").at(-1).toLowerCase();
    entries.push({path, file, mediaType: Object.hasOwn(mediaTypes, extension) ? mediaTypes[extension] : "application/octet-stream"});
  }
  const entryPath = directory ? "index.html" : entries[0].path;
  if (!entries.some(entry => entry.path === entryPath && entry.mediaType === "text/html")) {
    throw new Error(directory ? "Choose a folder with a top-level index.html." : "Choose a single HTML file.");
  }
  entries.sort((left, right) => left.path < right.path ? -1 : left.path > right.path ? 1 : 0);
  const manifest = {entryPath, files: []};
  const byDigest = new Map();
  for (const entry of entries) {
    const digest = await crypto.subtle.digest("SHA-256", await entry.file.arrayBuffer());
    const sha256 = Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, "0")).join("");
    manifest.files.push({path: entry.path, sha256, size: entry.file.size, mediaType: entry.mediaType});
    byDigest.set(sha256, entry.file);
  }
  return {manifest, byDigest, total};
}

function readIntent(key) {
  try {
    return JSON.parse(sessionStorage.getItem(key));
  } catch {
    return null;
  }
}

function persistIntent(key, intent) {
  try {
    if (intent) sessionStorage.setItem(key, JSON.stringify(intent));
    else sessionStorage.removeItem(key);
  } catch {
    // Keep the in-memory intent available when browser storage is disabled.
  }
}

export function startPublishing(session, summary) {
  const isNew = !summary;
  const form = byId("publish-form");
  const title = byId("publication-title");
  const submit = byId("publish");
  const discard = byId("discard-intent");
  const status = byId("publish-status");
  const selection = byId("selection");
  const file = byId("html-file");
  const folder = byId("html-folder");
  const conflict = byId("conflict");
  const renew = byId("renew-session");
  const namespace = "hanmoto:publish:" + session.subject + ":";
  let storageKey = namespace + (summary?.publication ?? "new");
  let pending = readIntent(storageKey);
  if (!pending && summary) {
    const other = readIntent(namespace + "new");
    if (other?.publication === summary.publication) {
      pending = other;
      storageKey = namespace + "new";
    }
  }
  let expectedCurrent = pending ? pending.expectedCurrent : (summary?.current?.revision ?? null);
  let bundle;
  let uploading = false;
  let selecting = false;
  let fileChange = 0;
  let actualCurrent;

  byId("status").textContent = "";
  byId("publishing").hidden = false;
  byId("title-field").hidden = !isNew;
  title.required = isNew;
  if (pending && isNew) title.value = pending.title;

  function announce(message, focus = false) {
    status.textContent = message;
    if (focus) status.focus();
  }

  function updateControls() {
    submit.disabled = uploading || selecting || !bundle || !conflict.hidden;
    discard.hidden = !pending;
    discard.disabled = uploading;
    title.disabled = uploading || Boolean(pending);
    file.disabled = folder.disabled = uploading;
  }

  function save() {
    persistIntent(storageKey, pending);
    updateControls();
  }

  function abandon() {
    if (pending?.created && isNew) {
      // A recorded draft can be reused explicitly from its detail page.
      status.replaceChildren("The draft remains in Publications. ", link("Open draft", detailPath(pending.publication)));
    } else {
      announce("");
    }
    pending = null;
    conflict.hidden = true;
    renew.hidden = true;
    expectedCurrent = summary?.current?.revision ?? null;
    save();
  }

  if (pending) announce("Reselect the same files to continue your pending upload.");
  updateControls();
  discard.addEventListener("click", abandon);

  async function select(input, other, directory) {
    const generation = ++fileChange;
    bundle = undefined;
    selecting = true;
    other.value = "";
    selection.textContent = "Checking files…";
    updateControls();
    try {
      const chosen = await readBundle(Array.from(input.files), directory);
      if (generation !== fileChange) return;
      if (pending && JSON.stringify(pending.manifest) !== JSON.stringify(chosen.manifest)) {
        throw new Error("These files differ from the pending upload. Reselect the original files or discard the pending upload.");
      }
      bundle = chosen;
      selection.textContent = chosen.manifest.entryPath + " · " + chosen.manifest.files.length
        + " files · " + new Intl.NumberFormat().format(chosen.total) + " bytes";
      announce(pending ? "Ready to continue the pending upload." : "");
    } catch (error) {
      if (generation !== fileChange) return;
      selection.textContent = "";
      announce(error.message, true);
    } finally {
      if (generation === fileChange) {
        selecting = false;
        updateControls();
      }
    }
  }

  file.addEventListener("change", () => void select(file, folder, false));
  folder.addEventListener("change", () => void select(folder, file, true));
  byId("accept-current").addEventListener("click", () => {
    pending.expectedCurrent = expectedCurrent = actualCurrent;
    pending.revisionKey = crypto.randomUUID();
    pending.staged = [];
    conflict.hidden = true;
    announce("Current revision confirmed. Publish again to continue.", true);
    save();
  });

  form.addEventListener("submit", async event => {
    event.preventDefault();
    if (submit.disabled) return;
    if (isNew && !title.value.trim()) {
      announce("Enter a publication title.", true);
      return;
    }

    uploading = true;
    renew.hidden = true;
    updateControls();
    try {
      const currentSession = await api(sessionUrl);
      if (currentSession.subject !== session.subject) {
        announce("The signed-in account changed. Reload this page before continuing.", true);
        return;
      }
      pending ??= {
        publication: summary?.publication ?? typeId(), title: title.value.trim(), created: Boolean(summary),
        createKey: crypto.randomUUID(), revisionKey: crypto.randomUUID(),
        expectedCurrent, manifest: bundle.manifest, staged: [],
      };
      save();
      const path = publicationApi(pending.publication);
      if (!pending.created) {
        announce("Creating publication…");
        await api(path, {method: "PUT", json: {title: pending.title}, key: pending.createKey});
        pending.created = true;
        save();
      }
      announce("Preparing upload…");
      const prepared = await api(path + "/uploads", {method: "POST", json: pending.manifest, key: pending.revisionKey});
      const missing = prepared.missing.filter(digest => !pending.staged.includes(digest));
      for (const [index, digest] of missing.entries()) {
        announce("Uploading file " + (index + 1) + " of " + missing.length + "…");
        const staged = await api(path + "/uploads/" + encodeURIComponent(prepared.uploadId) + "/" + digest, {
          method: "PUT", file: bundle.byDigest.get(digest), key: pending.revisionKey,
        });
        if (!staged.staged) throw new Error("A file could not be staged. Try again.");
        pending.staged.push(digest);
        save();
      }
      announce("Publishing revision…");
      const result = await api(path + "/publish", {
        method: "POST", key: pending.revisionKey,
        json: {uploadId: prepared.uploadId, setCurrent: true, expectedCurrent: {revision: pending.expectedCurrent}},
      });
      pending = null;
      save();
      showResult(result);
    } catch (error) {
      if (error.status === 401) {
        announce("Sign in to continue. Your pending upload will be available after sign-in.", true);
        renew.href = signInLink();
        renew.hidden = false;
      } else if (error.code === "current_conflict" && pending) {
        actualCurrent = error.actualCurrent ?? null;
        byId("conflict-message").textContent = "The latest revision changed while you were publishing. Review the current revision before using it as the new precondition.";
        byId("conflict-link").replaceChildren(actualCurrent
          ? link("Review current revision", pinnedPath(pending.publication, actualCurrent)) : "There is currently no published revision.");
        conflict.hidden = false;
        announce("The current revision changed.", true);
      } else if (error.code === "upload_expired" && pending) {
        pending.revisionKey = crypto.randomUUID();
        pending.staged = [];
        save();
        announce("The upload expired. Publish again to upload any missing files.", true);
      } else if (error.code === "upload_missing" && pending) {
        pending.staged = [];
        save();
        announce("Some staged files are unavailable. Publish again to upload them.", true);
      } else if (error.status === 403) {
        announce("Your account no longer has permission to publish here.", true);
      } else {
        announce(error.retryable ? "Publishing was interrupted. Try again to continue the same upload." : error.message, true);
      }
    } finally {
      uploading = false;
      updateControls();
    }
  });
}

function showResult(result) {
  const path = pinnedPath(result.publication, result.revision);
  const returned = new URL(result.viewerUrl, location.origin);
  const revision = returned.origin === location.origin && returned.pathname === path && !returned.search && !returned.hash
    ? returned.href : new URL(path, location.origin).href;
  byId("publish-form").hidden = true;
  byId("published-heading").textContent = "Revision " + result.sequence + " published";
  byId("open-revision").href = revision;
  byId("open-latest").href = latestPath(result.publication);
  byId("publication-detail").href = detailPath(result.publication);
  if (result.externalFollowCount > 0) {
    const follow = byId("external-follow-count");
    follow.textContent = result.externalFollowCount + (result.externalFollowCount === 1
      ? " existing guest link now opens this revision." : " existing guest links now open this revision.");
    follow.hidden = false;
  }
  byId("copy-revision").addEventListener("click", () => void copyLink(revision, byId("revision-link-label"), byId("copy-feedback")));
  const region = byId("publish-result");
  region.hidden = false;
  region.focus();
}
