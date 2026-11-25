// Authored scripts share this document. A selection is untrusted evidence.
// The shell must bind the message port to the current iframe and revision.
let port;
addEventListener("message", (event) => {
  if (port || event.source !== parent || !allowedShells.includes(event.origin)) return;
  if (event.data?.type !== "hanmoto.selection.connect.v1" || event.ports.length !== 1) return;
  port = event.ports[0];
  port.onmessage = (message) => {
    if (message.data?.type !== "hanmoto.selection.read.v1") return;
    const selection = getSelection();
    if (!selection || selection.rangeCount !== 1 || selection.isCollapsed) return;
    const range = selection.getRangeAt(0);
    const candidate = normalizedRange(range);
    if (candidate) port.postMessage({type: "hanmoto.selection.v1", ...candidate});
  };
  port.postMessage({type: "hanmoto.selection.ready.v1"});
});

function normalizedRange(range) {
  const walk = document.createTreeWalker(document.documentElement, NodeFilter.SHOW_TEXT, {
    acceptNode(node) {
      for (let element = node.parentElement; element; element = element.parentElement) {
        if (element.matches('head,script,style,template,[hidden]')
          || element.getAttribute("aria-hidden")?.trim().toLowerCase() === "true"
          || element.style?.display === "none"
          || element.style?.visibility === "hidden"
          || element.style?.contentVisibility === "hidden") return NodeFilter.FILTER_REJECT;
      }
      return NodeFilter.FILTER_ACCEPT;
    },
  });
  const start = range.startContainer;
  const end = range.endContainer;
  let before = "", selected = "", after = "", inside = false, finished = false, found = false;
  for (let node; (node = walk.nextNode());) {
    const text = node.data;
    if (finished) {
      after += text;
      if (after.length > 1024) break;
    } else if (node === start && node === end) {
      before += text.slice(0, range.startOffset);
      selected += text.slice(range.startOffset, range.endOffset);
      after += text.slice(range.endOffset);
      found = finished = true;
    } else if (node === start) {
      before += text.slice(0, range.startOffset);
      selected += text.slice(range.startOffset);
      inside = found = true;
    } else if (node === end && inside) {
      selected += text.slice(0, range.endOffset);
      after += text.slice(range.endOffset);
      inside = false;
      finished = true;
    } else if (inside) {
      selected += text;
    } else {
      before = (before + text).slice(-1024);
    }
    if (selected.length > 4096) return null;
  }
  if (!found || !finished) return null;
  const normalize = (value) => value.replace(/\s+/gu, " ");
  const normalized = normalize(selected);
  const quote = normalized.trim();
  if (!quote) return null;
  const prefix = normalize(before + (normalized.startsWith(" ") ? " " : "")).trimStart().slice(-128);
  const suffix = normalize((normalized.endsWith(" ") ? " " : "") + after).trimEnd().slice(0, 128);
  return {quote, prefix, suffix};
}
