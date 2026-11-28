import {api, byId, detailPath, latestPath, link, pagePath, pinnedPath, publicationApi, sessionUrl, signInLink} from "./member-api.js";
import {startPublishing} from "./member-publish.js";
import {mountShare} from "./member-share.js";

const title = byId("title");
const status = byId("status");
const retry = byId("retry");
const renew = byId("renew-session");
const actions = byId("publication-actions");
const query = new URLSearchParams(location.search);
const catalogBack = query.get("q") ? "/?" + new URLSearchParams({q: query.get("q")}) : "/";
const publication = location.pathname.startsWith("/manage/publications/") ? location.pathname.split("/").at(-1) : null;

function announce(message, {focus = false, retryAction} = {}) {
  status.textContent = message;
  retry.hidden = !retryAction;
  retry.onclick = retryAction ?? null;
  renew.hidden = true;
  if (focus) status.focus();
}

function showError(error, retryAction) {
  if (error.name === "AbortError") return;
  if (error.status === 401) {
    announce("Your Hanmoto session expired. Sign in to continue.", {focus: true});
    renew.href = signInLink();
    renew.hidden = false;
  } else if (error.status === 403 || error.status === 404) {
    announce("This publication is unavailable. Ask the sender to check your access.", {focus: true});
  } else {
    announce("Hanmoto could not load this page. Try again.", {focus: true, retryAction});
  }
}

function setTitle(value) {
  title.textContent = value;
  document.title = value + " · Hanmoto";
}

function addRow(list, anchor, detail) {
  const row = document.createElement("li");
  row.append(anchor);
  if (detail) {
    const secondary = document.createElement("small");
    secondary.textContent = detail;
    row.append(secondary);
  }
  list.append(row);
}

function browse(session) {
  byId("catalog").hidden = false;
  if (session.capabilities.includes("create_publication")) actions.append(link("New publication", "/manage/new"));
  const form = byId("search");
  const field = byId("query");
  const clear = byId("clear-search");
  const list = byId("publication-list");
  const more = byId("more-publications");
  field.value = query.get("q") ?? "";
  let search = field.value;
  let cursor;
  let controller;

  async function load(reset = false) {
    controller?.abort();
    const request = new AbortController();
    controller = request;
    more.disabled = true;
    if (reset) {
      list.replaceChildren();
      cursor = undefined;
      more.hidden = true;
    }
    announce("Loading publications…");
    const filters = {q: search};
    try {
      const result = await api(pagePath("/publications", cursor, filters), {signal: request.signal});
      if (controller !== request) return;
      for (const {node} of result.edges) {
        const target = detailPath(node.publication) + (search ? "?" + new URLSearchParams({q: search}) : "");
        addRow(list, link(node.title, target), node.current ? node.description : "Draft");
      }
      cursor = result.pageInfo.hasNextPage ? result.pageInfo.endCursor : undefined;
      more.hidden = !cursor;
      announce(list.children.length ? "" : (search ? "No publications match your search." : "No publications shared with you yet."));
    } catch (error) {
      if (controller === request) showError(error, () => void load(reset));
    } finally {
      if (controller === request) more.disabled = false;
    }
  }

  function changeSearch() {
    search = field.value.trim();
    clear.hidden = !search;
    history.replaceState(null, "", search ? "/?" + new URLSearchParams({q: search}) : "/");
    void load(true);
  }
  form.addEventListener("submit", event => {
    event.preventDefault();
    changeSearch();
  });
  clear.addEventListener("click", () => {
    field.value = "";
    field.focus();
    changeSearch();
  });
  more.addEventListener("click", () => void load());
  clear.hidden = !search;
  void load(true);
}

async function revisions(path, section, list, more, render, showEmpty = false) {
  let cursor;
  async function load() {
    more.disabled = true;
    try {
      const result = await api(pagePath(path, cursor));
      for (const {node} of result.edges) render(list, node);
      cursor = result.pageInfo.hasNextPage ? result.pageInfo.endCursor : undefined;
      more.hidden = !cursor;
      section.hidden = !(showEmpty || list.children.length);
    } catch (error) {
      showError(error, () => void load());
    } finally {
      more.disabled = false;
    }
  }
  more.addEventListener("click", () => void load());
  await load();
}

async function detail(session) {
  const path = publicationApi(publication);
  const {summary, capabilities} = await api(path);
  const canPublish = capabilities.includes("publish");
  setTitle(summary.title);
  if (query.get("publish") === "1" && canPublish) {
    setTitle("Publish a revision");
    byId("back").href = detailPath(publication) + (query.get("q") ? "?" + new URLSearchParams({q: query.get("q")}) : "");
    byId("back").textContent = summary.title;
    startPublishing(session, summary);
    return;
  }
  if (query.get("publish") === "1" && !canPublish) {
    announce("You do not have permission to publish a revision.", {focus: true});
  } else {
    announce("");
  }
  byId("detail").hidden = false;
  if (summary.description) {
    byId("description").textContent = summary.description;
    byId("description").hidden = false;
  }
  const current = byId("current");
  if (summary.current) {
    current.append(link("Latest revision", latestPath(publication)), " · Revision " + summary.current.sequence);
  } else {
    current.textContent = "Draft · No published revision";
  }
  if (canPublish) {
    const target = new URLSearchParams({publish: "1"});
    if (query.get("q")) target.set("q", query.get("q"));
    actions.append(link(summary.current ? "Publish a revision" : "Resume publishing", detailPath(publication) + "?" + target));
  }
  const addShareRevision = mountShare(actions, session, summary, capabilities);
  await Promise.all([
    revisions(path + "/labels", byId("labels"), byId("label-list"), byId("more-labels"), (list, item) => {
      addRow(list, link(item.label, pinnedPath(publication, item.revision)), "Revision " + item.sequence);
      addShareRevision?.(item);
    }),
    capabilities.includes("view_history") && revisions(path + "/revisions", byId("history"), byId("revision-list"),
      byId("more-revisions"), (list, item) => {
        addRow(list, link("Revision " + item.sequence, pinnedPath(publication, item.revision)), item.message);
        addShareRevision?.(item);
      }),
  ]);
}

async function start() {
  byId("home").href = catalogBack;
  byId("back").href = catalogBack;
  byId("back").hidden = location.pathname === "/";
  try {
    const session = await api(sessionUrl);
    byId("sign-out").hidden = false;
    if (location.pathname === "/") {
      browse(session);
    } else if (publication) {
      await detail(session);
    } else if (session.capabilities.includes("create_publication")) {
      setTitle("New publication");
      startPublishing(session, null);
    } else {
      announce("You do not have permission to create a publication.", {focus: true});
    }
  } catch (error) {
    showError(error, () => location.reload());
  }
}

byId("sign-out").addEventListener("click", async () => {
  try {
    const response = await fetch("/auth/logout", {method: "POST", credentials: "same-origin", redirect: "error"});
    if (!response.ok) throw new Error("Sign-out unavailable");
    location.assign("/auth/signed-out");
  } catch {
    announce("Hanmoto could not sign you out. Try again.", {focus: true});
  }
});

void start();
