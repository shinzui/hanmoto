const form = document.querySelector("#open");
const tokenInput = document.querySelector("#token");
const title = document.querySelector("#title");
const revisionLabel = document.querySelector("#revision");
const status = document.querySelector("#status");
const actions = document.querySelector("#actions");
const fullScreen = document.querySelector("#full-screen");
const documentSlot = document.querySelector("#document");
const contentOrigin = document.querySelector("#viewer").dataset.contentOrigin;
const [, , publication, , pinned] = location.pathname.split("/");
const resource = "/v1/publications/" + encodeURIComponent(publication);

let token;
let frame;
let request;

function clearView() {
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
    headers: {Authorization: "Bearer " + token, Accept: "application/json, application/problem+json"},
    mode: "same-origin",
    credentials: "omit",
    redirect: "error",
    cache: "no-store",
  });
  if (response.ok) return response.json();
  const messages = {
    401: "The Shomei access token was rejected. Enter a valid token.",
    403: "You do not have access to this revision.",
    404: "This publication or revision is unavailable.",
  };
  throw new Error(messages[response.status] ?? "Hanmoto could not open the revision. Try again.");
}

async function openRevision() {
  request?.abort();
  const current = new AbortController();
  request = current;
  clearView();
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
    title.textContent = document.title = details.title;
    revisionLabel.textContent = "Revision " + revision.sequence + (details.current === revision.revision ? " · Current" : "");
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
  } catch (error) {
    if (request !== current) return;
    token = undefined;
    form.hidden = false;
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

document.querySelector("#refresh").addEventListener("click", () => void openRevision());
document.querySelector("#close").addEventListener("click", () => {
  token = undefined;
  clearView();
  status.textContent = "";
  form.hidden = false;
  tokenInput.focus();
});

window.addEventListener("message", event => {
  if (frame && event.source === frame.contentWindow && event.origin === "null"
      && event.data?.type === "hanmoto.grant.expired.v1") {
    // Authored scripts can send this same signal. Require a reader action
    // before using the application credential again.
    fullScreen.removeAttribute("href");
    status.textContent = "Refresh access to request a new viewer link.";
  }
});

window.addEventListener("pagehide", () => {
  request?.abort();
  request = undefined;
  token = undefined;
  clearView();
  tokenInput.value = "";
  form.hidden = false;
  form.querySelector("button").disabled = false;
  status.textContent = "";
});
