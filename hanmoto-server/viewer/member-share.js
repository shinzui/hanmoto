import {api, byId, copyLink, latestPath, link, pagePath, pinnedPath, publicationApi, sessionUrl, signInLink} from "./member-api.js";

const expiresFormat = new Intl.DateTimeFormat(undefined, {dateStyle: "medium", timeStyle: "short"});

function button(label, action) {
  const control = document.createElement("button");
  control.type = "button";
  control.textContent = label;
  control.addEventListener("click", action);
  return control;
}

function expiresAt(timestamp) {
  return expiresFormat.format(new Date(timestamp));
}

export function mountShare(actions, session, summary, capabilities) {
  const internal = capabilities.includes("share_internal");
  const external = capabilities.includes("share_external");
  const manage = capabilities.includes("manage");
  if (!(internal || external) || !summary.current) return;

  const publication = summary.publication;
  const storageKey = "hanmoto:share:" + session.subject + ":" + publication;
  const endpoint = publicationApi(publication) + "/shares";
  const dialog = byId("share-dialog");
  const revision = byId("share-revision");
  const expiry = byId("guest-expiry");
  const create = byId("create-guest");
  const revokeLost = byId("revoke-lost-guest");
  const guestResult = byId("guest-result");
  const memberFallback = byId("member-link-label");
  const guestFallback = byId("guest-link-label");
  const feedback = byId("share-feedback");
  const signIn = byId("share-sign-in");
  const list = byId("active-links");
  const more = byId("more-active-links");
  const retry = byId("retry-active-links");
  const confirmation = byId("revoke-confirmation");
  const confirm = byId("confirm-revoke");
  const choices = new Map();
  let {pending, lost} = loadState();
  let guestUrl;
  let guestShare;
  let cursor;
  let revocation;
  let listRequest;
  let busy = false;

  function loadState() {
    try {
      return JSON.parse(sessionStorage.getItem(storageKey)) ?? {};
    } catch {
      return {};
    }
  }

  function saveState() {
    try {
      if (pending || lost) sessionStorage.setItem(storageKey, JSON.stringify({pending, lost}));
      else sessionStorage.removeItem(storageKey);
    } catch {
      // Keep the pending key for a retry within this page.
    }
  }

  function addRevision(item) {
    if (choices.has(item.revision)) return;
    const label = "Revision " + item.sequence + (item.revision === summary.current.revision ? " · Current" : "");
    choices.set(item.revision, label);
    revision.add(new Option(label, item.revision));
    if (pending?.body.revision === item.revision) revision.value = item.revision;
  }

  function announce(message, focus = false) {
    feedback.textContent = message;
    signIn.hidden = true;
    if (focus) feedback.focus();
  }

  function report(error, message) {
    if (error.status === 401) {
      announce("Your session expired. Sign in to continue.", true);
      signIn.href = signInLink();
      signIn.hidden = false;
    } else if (error.status === 403 || error.status === 404) {
      announce("You no longer have access to this sharing action.", true);
    } else {
      announce(message, true);
    }
  }

  function updateControls() {
    const pendingWrite = Boolean(pending);
    create.disabled = busy || Boolean(lost) || !revision.value;
    revision.disabled = expiry.disabled = busy || pendingWrite;
    confirm.disabled = busy;
    create.textContent = pendingWrite ? "Retry guest link creation" : "Create guest link";
    revokeLost.hidden = !(lost && manage);
    byId("close-share").disabled = busy;
  }

  function clearGuestUrl() {
    guestUrl = guestShare = undefined;
    guestResult.hidden = guestFallback.hidden = true;
    guestFallback.querySelector("input").value = "";
  }

  function showGuest(result) {
    const url = new URL(result.url);
    if (url.protocol !== "https:" || url.origin === location.origin || url.username || url.password
        || !/^\/s\/[A-Za-z0-9_-]{43}$/.test(url.pathname) || url.search || url.hash) {
      throw new Error("Invalid guest link");
    }
    guestUrl = url.href;
    guestShare = result.share;
    byId("guest-result-expiry").textContent = "Expires " + expiresAt(result.expiresAt);
    guestResult.hidden = false;
    announce("Guest link created.", true);
  }

  function line(item) {
    const row = document.createElement("li");
    row.dataset.share = item.share;
    const label = item.followCurrent ? "Latest revision" : choices.get(item.revision) ?? item.revision;
    row.append(item.audience === "External" ? "Guest link · " : "Internal link · ");
    row.append(item.revision ? link(label, pinnedPath(publication, item.revision)) : label);
    const time = document.createElement("small");
    time.textContent = "Expires " + expiresAt(item.expiresAt);
    row.append(time);
    if (manage) row.append(button("Revoke", event => beginRevocation(item, event.currentTarget)));
    return row;
  }

  async function readActive(reset = false) {
    if (!internal) return;
    listRequest?.abort();
    const request = new AbortController();
    listRequest = request;
    more.disabled = true;
    retry.hidden = true;
    if (reset) {
      cursor = undefined;
      list.replaceChildren();
      more.hidden = true;
      byId("no-active-links").hidden = true;
    }
    try {
      const page = await api(pagePath(endpoint, cursor, {status: "active"}), {signal: request.signal});
      if (request !== listRequest || !dialog.open) return;
      list.append(...page.edges.map(({node}) => line(node)));
      cursor = page.pageInfo.hasNextPage ? page.pageInfo.endCursor : undefined;
      more.hidden = !cursor;
      byId("no-active-links").hidden = list.children.length > 0;
    } catch (error) {
      if (request !== listRequest || error.name === "AbortError") return;
      report(error, "Hanmoto could not load the active links. Try again.");
      retry.hidden = error.status === 401;
    } finally {
      if (request === listRequest) more.disabled = false;
    }
  }

  function beginRevocation(item, target) {
    revocation = {item, target};
    const label = item.revision ? choices.get(item.revision) ?? item.revision : "Latest revision";
    byId("revoke-target").textContent = "Revoke the link for " + label + ", expiring " + expiresAt(item.expiresAt) + "?";
    confirmation.hidden = false;
    confirm.focus();
  }

  async function verifySubject() {
    const current = await api(sessionUrl);
    if (current.subject !== session.subject) {
      throw Object.assign(new Error("The signed-in account changed"), {status: 401});
    }
  }

  addRevision(summary.current);
  if (pending?.body.revision && !choices.has(pending.body.revision)) {
    choices.set(pending.body.revision, "Pending revision");
    revision.add(new Option("Pending revision", pending.body.revision));
    revision.value = pending.body.revision;
  }
  const share = button("Share", () => {
    dialog.showModal();
    if (pending) {
      revision.value = pending.body.revision;
      expiry.value = pending.body.expiresInSeconds ? pending.body.expiresInSeconds / 3600 : "";
      announce("Retry the pending request to recover its link status.");
    } else if (lost) {
      announce(manage
        ? "The previous link was already issued. Revoke it before creating a replacement."
        : "The previous link was already issued. Ask a manager to revoke it and create a replacement.");
    }
    updateControls();
    void readActive(true);
  });
  actions.append(share);
  byId("member-share").hidden = !internal;
  byId("guest-share").hidden = !external;
  byId("guest-listing").hidden = !internal;
  byId("close-share").addEventListener("click", () => dialog.close());
  dialog.addEventListener("cancel", event => { if (busy) event.preventDefault(); });
  dialog.addEventListener("close", () => {
    listRequest?.abort();
    clearGuestUrl();
    memberFallback.hidden = true;
    memberFallback.querySelector("input").value = "";
    confirmation.hidden = true;
    revokeLost.hidden = true;
    revocation = undefined;
    announce("");
    share.focus();
  });
  byId("copy-latest").addEventListener("click", () =>
    void copyLink(new URL(latestPath(publication), location.origin).href, memberFallback, feedback));
  byId("copy-pinned").addEventListener("click", () =>
    void copyLink(new URL(pinnedPath(publication, revision.value), location.origin).href, memberFallback, feedback));
  byId("copy-guest").addEventListener("click", () => {
    if (guestUrl) void copyLink(guestUrl, guestFallback, feedback);
  });
  more.addEventListener("click", () => void readActive());
  retry.addEventListener("click", () => void readActive(true));

  create.addEventListener("click", async () => {
    if (!expiry.checkValidity()) {
      expiry.reportValidity();
      return;
    }
    const seconds = expiry.value ? expiry.valueAsNumber * 3600 : null;
    if (seconds !== null && !Number.isSafeInteger(seconds)) {
      announce("Enter a valid expiry in hours.", true);
      return;
    }
    busy = true;
    clearGuestUrl();
    updateControls();
    try {
      await verifySubject();
      pending ??= {
        key: crypto.randomUUID(),
        body: {audience: "External", revision: revision.value, expiresInSeconds: seconds},
      };
      saveState();
      const result = await api(endpoint, {method: "POST", key: pending.key, json: pending.body});
      const pinned = pending.body.revision;
      if (result.url) {
        showGuest(result);
      } else {
        lost = {...result, revision: pinned};
        announce(manage
          ? "The previous link was already issued. Revoke it before creating a replacement."
          : "The previous link was already issued. Ask a manager to revoke it and create a replacement.", true);
      }
      pending = null;
      saveState();
      void readActive(true);
    } catch (error) {
      if (error.status === 400) {
        pending = null;
        saveState();
      }
      report(error, error.retryable || !error.status
        ? "Creation was interrupted. Retry to recover the same request."
        : error.message);
    } finally {
      busy = false;
      updateControls();
    }
  });
  revokeLost.addEventListener("click", event => {
    if (lost) beginRevocation(lost, event.currentTarget);
  });
  byId("cancel-revoke").addEventListener("click", () => {
    confirmation.hidden = true;
    revocation.target.focus();
    revocation = undefined;
  });
  confirm.addEventListener("click", async () => {
    if (!revocation) return;
    const item = revocation.item;
    busy = true;
    updateControls();
    try {
      await verifySubject();
      await api(endpoint + "/" + encodeURIComponent(item.share), {method: "DELETE"});
      if (item.share === guestShare) clearGuestUrl();
      const replacing = lost?.share === item.share;
      if (replacing) {
        lost = undefined;
        saveState();
      }
      revocation = undefined;
      confirmation.hidden = true;
      announce(replacing ? "Link revoked. Create a new guest link to replace it." : "Link revoked.", true);
      void readActive(true);
    } catch (error) {
      report(error, "Hanmoto could not revoke this link. Try again.");
    } finally {
      busy = false;
      updateControls();
    }
  });

  return addRevision;
}
