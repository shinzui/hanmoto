const form = document.querySelector("#open");
const tokenInput = document.querySelector("#token");
const title = document.querySelector("#title");
const revisionLabel = document.querySelector("#revision");
const status = document.querySelector("#status");
const actions = document.querySelector("#actions");
const fullScreen = document.querySelector("#full-screen");
const documentSlot = document.querySelector("#document");
const shell = document.querySelector("#viewer");
const contentOrigin = shell.dataset.contentOrigin;
const member = shell.dataset.member === "true";
const signIn = document.querySelector("#sign-in");
const retry = document.querySelector("#retry");
form.hidden = member;
document.querySelector("#catalog").hidden = !member;
signIn.href = "/auth/login?" + new URLSearchParams({return: location.pathname});
const [, , publication, , pinned] = location.pathname.split("/");
const resource = (member ? "/app/api" : "") + "/v1/publications/" + encodeURIComponent(publication);

let token;
let frame;
let request;
let expiryTimer;

function clearView() {
  clearTimeout(expiryTimer);
  frame = undefined;
  documentSlot.replaceChildren();
  actions.hidden = true;
  fullScreen.removeAttribute("href");
  title.textContent = document.title = "Hanmoto viewer";
  revisionLabel.hidden = true;
}

async function read(path, method, signal) {
  const response = await fetch(resource + path, {
    method,
    signal,
    headers: {
      Accept: "application/json, application/problem+json",
      ...(member ? {} : {Authorization: "Bearer " + token}),
    },
    // A no-referrer document can otherwise send Origin: null on WebKit POSTs.
    // The URL is a local path and the viewer CSP restricts connections to self.
    mode: "cors",
    credentials: member ? "same-origin" : "omit",
    redirect: "error",
    cache: "no-store",
  });
  if (response.ok) return response.json();
  const messages = {
    401: member ? "Sign in with Labs to open this publication." : "The Shomei access token was rejected. Enter a valid token.",
    403: "This publication or revision is unavailable. Ask the sender to check your access.",
    404: "This publication or revision is unavailable. Ask the sender to check your access.",
  };
  throw Object.assign(new Error(messages[response.status] ?? "Hanmoto could not open the revision. Try again."), {status: response.status});
}

async function openRevision() {
  request?.abort();
  const current = new AbortController();
  request = current;
  clearView();
  retry.hidden = signIn.hidden = true;
  retry.textContent = "Try again";
  status.textContent = "Opening publication…";
  const submit = form.querySelector("button");
  submit.disabled = true;
  try {
    const [details, revision] = await Promise.all([
      read("", "GET", current.signal),
      read(pinned ? "/revisions/" + encodeURIComponent(pinned) : "/current", "GET", current.signal),
    ]);
    if (request !== current) return;
    const grant = await read("/revisions/" + encodeURIComponent(revision.revision) + "/view-grant", "POST", current.signal);
    if (request !== current) return;
    const url = new URL(grant.url);
    if (url.origin !== contentOrigin || url.username || url.password || !url.pathname.startsWith("/~g/")) {
      throw new Error("Hanmoto returned an invalid content link.");
    }
    title.textContent = document.title = details.summary.title;
    revisionLabel.textContent = "Revision " + revision.sequence + (details.summary.current?.revision === revision.revision ? " · Current" : "");
    revisionLabel.hidden = false;
    fullScreen.href = url.href;
    frame = document.createElement("iframe");
    frame.title = "Published document";
    frame.setAttribute("sandbox", "allow-scripts");
    frame.referrerPolicy = "no-referrer";
    frame.src = url.href;
    documentSlot.replaceChildren(frame);
    form.hidden = true;
    actions.hidden = false;
    status.textContent = "";
    const expires = Date.parse(grant.expiresAt);
    if (member && Number.isFinite(expires)) expiryTimer = setTimeout(markExpired, Math.max(0, expires - Date.now()));
  } catch (error) {
    if (request !== current) return;
    token = undefined;
    form.hidden = member;
    signIn.hidden = !member || error.status !== 401;
    retry.hidden = !member || [401, 403, 404].includes(error.status);
    status.textContent = error instanceof TypeError || error instanceof SyntaxError
      ? "Hanmoto could not open the revision. Try again."
      : error.message;
  } finally {
    if (request === current) {
      request = undefined;
      submit.disabled = false;
    }
  }
}

form.addEventListener("submit", event => {
  event.preventDefault();
  token = tokenInput.value.trim();
  tokenInput.value = "";
  if (token) void openRevision();
});

function markExpired() {
  if (!frame) return;
  fullScreen.removeAttribute("href");
  status.textContent = "Refresh access to request a new viewer link.";
}

document.querySelector("#refresh").addEventListener("click", () => void openRevision());
retry.addEventListener("click", () => void openRevision());
document.querySelector("#close").addEventListener("click", () => {
  token = undefined;
  clearView();
  status.textContent = "";
  form.hidden = member;
  if (member) {
    retry.hidden = false;
    retry.textContent = "Open publication";
    retry.focus();
  } else {
    tokenInput.focus();
  }
});

window.addEventListener("message", event => {
  if (frame && event.source === frame.contentWindow && event.origin === "null"
      && event.data?.type === "hanmoto.grant.expired.v1") {
    // Authored scripts can send this same signal. Require a reader action
    // before using the application credential again.
    markExpired();
  }
});

window.addEventListener("pagehide", () => {
  request?.abort();
  request = undefined;
  token = undefined;
  clearView();
  tokenInput.value = "";
  form.hidden = member;
  form.querySelector("button").disabled = false;
  status.textContent = "";
});

window.addEventListener("pageshow", event => {
  if (event.persisted && member) {
    retry.hidden = false;
    retry.textContent = "Refresh access";
  }
});
if (member) void openRevision();
