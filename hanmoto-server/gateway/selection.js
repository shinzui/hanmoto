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
          || normalize(element.getAttribute("aria-hidden") ?? "").replace(/^ +| +$/g, "").toLowerCase() === "true"
          || hiddenStyle(element.getAttribute("style"))) return NodeFilter.FILTER_REJECT;
      }
      return NodeFilter.FILTER_ACCEPT;
    },
  });
  let before = "", selected = "", after = "";
  for (let node; (node = walk.nextNode());) {
    const text = node.data;
    if (range.comparePoint(node, text.length) < 0) {
      before += text;
    } else if (range.comparePoint(node, 0) > 0) {
      after += text;
    } else {
      const start = node === range.startContainer ? range.startOffset : 0;
      const end = node === range.endContainer ? range.endOffset : text.length;
      before += text.slice(0, start);
      selected += text.slice(start, end);
      after += text.slice(end);
    }
    if (selected.length > 4096) return null;
  }

  const normalized = normalize(selected);
  const quote = normalized.replace(/^ +| +$/g, "");
  if (!quote || /[\uD800-\uDFFF]/u.test(quote)) return null;

  const leading = normalize(before + (normalized.startsWith(" ") ? " " : "")).replace(/^ +/, "");
  const trailing = normalize((normalized.endsWith(" ") ? " " : "") + after).replace(/ +$/, "");
  const prefix = Array.from(leading).slice(-32).join("");
  const suffix = Array.from(trailing).slice(0, 32).join("");
  const start = Array.from(leading).length;
  const end = start + Array.from(quote).length;
  return {canonicalTextVersion: "hanmoto-canonical-text/1", start, end, quote, prefix, suffix};
}

// Match Data.Char.isSpace in the stored map, including Unicode space separators.
function normalize(value) {
  return value.replace(/[\u0009-\u000d\p{Zs}]+/gu, " ");
}

function hiddenStyle(value) {
  return normalize(value ?? "").replaceAll(" ", "").toLowerCase().split(";").some(declaration =>
    ["display:none", "visibility:hidden", "content-visibility:hidden"].includes(declaration.replace(/!important$/, "")));
}
