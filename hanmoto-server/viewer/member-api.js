export const byId = id => document.getElementById(id);
export const sessionUrl = "/session";
export const publicationApi = publication => "/publications/" + encodeURIComponent(publication);
export const latestPath = publication => publicationApi(publication);
export const pinnedPath = (publication, revision) => latestPath(publication) + "/revisions/" + encodeURIComponent(revision);
export const detailPath = publication => "/manage" + latestPath(publication);

export function link(label, href) {
  const anchor = document.createElement("a");
  anchor.textContent = label;
  anchor.href = href;
  return anchor;
}

export function signInLink() {
  return "/auth/login?" + new URLSearchParams({return: location.pathname + location.search});
}

export class RequestError extends Error {
  constructor(status, problem) {
    super(problem?.detail || "Hanmoto could not complete the request. Try again.");
    this.status = status;
    this.code = problem?.code;
    this.retryable = problem?.retryable === true || status >= 500 || status === 0;
    this.actualCurrent = problem?.actualCurrent;
  }
}

export async function api(path, {method = "GET", json, file, key, signal} = {}) {
  const headers = {Accept: "application/json, application/problem+json"};
  if (key) headers["Idempotency-Key"] = key;
  if (json !== undefined) headers["Content-Type"] = "application/json";
  if (file) headers["Content-Type"] = "application/octet-stream";
  let response;
  try {
    response = await fetch("/app/api/v1" + path, {
      method, headers, signal, cache: "no-store", credentials: "same-origin", redirect: "error",
      body: file ?? (json === undefined ? undefined : JSON.stringify(json)),
    });
  } catch (error) {
    if (error.name === "AbortError") throw error;
    throw new RequestError(0);
  }
  const body = await response.json().catch(() => undefined);
  if (!response.ok) throw new RequestError(response.status, body);
  return body;
}

export function pagePath(path, cursor, filters = {}) {
  const parameters = new URLSearchParams({first: "20", ...filters});
  if (cursor) parameters.set("after", cursor);
  return path + "?" + parameters;
}

export async function copyLink(value, fallback, feedback) {
  try {
    await navigator.clipboard.writeText(value);
    fallback.hidden = true;
    feedback.textContent = "Link copied.";
  } catch {
    fallback.hidden = false;
    const input = fallback.querySelector("input");
    input.value = value;
    input.focus();
    input.select();
    feedback.textContent = "Select and copy the link.";
  }
}
