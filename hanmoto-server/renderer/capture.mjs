import { readSync, writeSync, readlinkSync, readFileSync, readdirSync } from "node:fs"
import { createConnection } from "node:net"
import { pathToFileURL } from "node:url"
import { setTimeout as delay } from "node:timers/promises"

const origin = "https://render.invalid"
const prefix = "/~g/render/"
const maxLine = 64 * 1024
const maxAsset = 25_000_000
const maxImage = 262_144
const viewport = { width: 1280, height: 800 }
const captureScale = 1.5
let input = Buffer.alloc(0)
const scratch = Buffer.alloc(8192)

function receive() {
  const count = readSync(0, scratch)
  if (!count) throw new Error("protocol")
  return scratch.subarray(0, count)
}

function readMessage() {
  while (true) {
    const end = input.indexOf(10)
    if (end >= 0 && end <= maxLine) {
      const message = JSON.parse(input.subarray(0, end).toString("utf8"))
      input = input.subarray(end + 1)
      return message
    }
    if (input.length > maxLine) throw new Error("protocol")
    input = Buffer.concat([input, receive()])
  }
}

function readBody(length) {
  if (!Number.isSafeInteger(length) || length < 0 || length > maxAsset) {
    throw new Error("protocol")
  }
  const body = Buffer.allocUnsafe(length)
  let offset = 0
  while (offset < length) {
    if (!input.length) input = receive()
    const count = Math.min(input.length, length - offset)
    input.copy(body, offset, 0, count)
    input = input.subarray(count)
    offset += count
  }
  return body
}

function write(buffer) {
  let offset = 0
  while (offset < buffer.length) offset += writeSync(1, buffer, offset)
}

function send(message) {
  const encoded = Buffer.from(JSON.stringify(message) + "\n")
  if (encoded.length > maxLine) throw new Error("limit")
  write(encoded)
}

function parsed(raw) {
  const url = new URL(raw)
  if (url.origin !== origin || url.username || url.password || !url.pathname.startsWith(prefix)) {
    return null
  }
  url.hash = ""
  return url
}

async function capture(browser, entry) {
  const context = await browser.newContext({
    viewport,
    deviceScaleFactor: captureScale,
    serviceWorkers: "block",
    acceptDownloads: false,
  })
  const page = await context.newPage()
  const cdp = await context.newCDPSession(page)
  let failure
  let requestedEntry = false
  let committedEntry = false
  let requestCount = 0
  const fail = reason => { failure ??= reason }
  const checkPage = () => {
    if (failure) throw new Error(failure)
    if (parsed(page.url())?.href !== entry) throw new Error("navigation")
  }

  await cdp.send("Page.enable")
  const { frameTree } = await cdp.send("Page.getFrameTree")
  const mainFrame = frameTree.frame.id
  cdp.on("Page.frameNavigated", ({ frame }) => {
    if (frame.id !== mainFrame) return
    if (committedEntry || parsed(frame.url)?.href !== entry) fail("navigation")
    committedEntry = true
  })
  page.on("popup", () => fail("navigation"))
  page.on("download", () => fail("navigation"))
  page.on("crash", () => fail("exit"))
  page.on("close", () => fail("exit"))
  await context.routeWebSocket("**/*", socket => socket.close())
  await context.route("**/*", async route => {
    try {
      const request = route.request()
      const url = parsed(request.url())
      const method = request.method()
      if (request.isNavigationRequest()) {
        if (!url || url.href !== entry || requestedEntry ||
            request.frame() !== page.mainFrame() || method !== "GET") {
          fail("navigation")
          await route.abort()
          return
        }
        requestedEntry = true
      }
      if (!url || (method !== "GET" && method !== "HEAD")) {
        await route.abort()
        return
      }
      if (++requestCount > 4000) throw new Error("limit")
      send({ kind: "asset", method, path: url.pathname })
      const { status, headers, length } = readMessage()
      const body = readBody(length)
      if (status >= 400 && ["image", "font", "stylesheet"].includes(request.resourceType())) {
        fail("entry")
      }
      await route.fulfill({ status, headers, body })
    } catch (error) {
      fail(error.message === "limit" ? "limit" : "entry")
      await route.abort().catch(() => {})
    }
  })

  const response = await page.goto(entry, { waitUntil: "load", timeout: 10_000 })
  if (!response || response.status() !== 200 || response.url() !== entry ||
      !/^text\/html(?:\s*;|$)/i.test(response.headers()["content-type"] ?? "")) {
    throw new Error(failure ?? "entry")
  }
  if (!committedEntry) throw new Error("entry")
  await delay(3000)
  checkPage()
  const { executionContextId } = await cdp.send("Page.createIsolatedWorld", { frameId: mainFrame })
  const { exceptionDetails } = await cdp.send("Runtime.evaluate", {
    contextId: executionContextId,
    awaitPromise: true,
    expression: `(async () => {
      window.scrollTo({ top: 0, left: 0, behavior: "instant" })
      await document.fonts.ready
      await Promise.all(Array.from(document.images, image => {
        const rect = image.getBoundingClientRect()
        if (rect.bottom > 0 && rect.right > 0 && rect.top < innerHeight && rect.left < innerWidth &&
            (image.currentSrc || image.getAttribute("src"))) return image.decode()
      }))
      await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))
    })()`,
  })
  if (exceptionDetails) throw new Error("entry")
  checkPage()
  for (const quality of [80, 65, 50, 35, 20, 10]) {
    const { data } = await cdp.send("Page.captureScreenshot", {
      format: "webp", quality, fromSurface: true, captureBeyondViewport: false,
      clip: { x: 0, y: 0, ...viewport, scale: captureScale },
    })
    checkPage()
    const image = Buffer.from(data, "base64")
    if (image.length <= maxImage) return image
  }
  throw new Error("too_large")
}

async function verifyLoopback(port) {
  await new Promise((resolve, reject) => {
    const socket = createConnection({ host: "127.0.0.1", port })
    socket.once("connect", () => { socket.destroy(); reject(new Error("exit")) })
    socket.once("error", resolve)
    socket.setTimeout(500, () => { socket.destroy(); resolve() })
  })
}

function procStatus(path) {
  return Object.fromEntries(readFileSync(path, "utf8").split("\n")
    .filter(line => line.includes(":")).map(line => {
      const offset = line.indexOf(":")
      return [line.slice(0, offset), line.slice(offset + 1).trim()]
    }))
}

async function verifySandbox(browser) {
  const session = await browser.newBrowserCDPSession()
  const { processInfo } = await session.send("SystemInfo.getProcessInfo")
  const renderers = new Set(processInfo.filter(info => info.type === "renderer").map(info => info.id))
  const browserPid = processInfo.find(info => info.type === "browser")?.id
  const driverStatus = procStatus("/proc/self/status")
  const ownPid = Number(driverStatus.Pid)
  const depth = driverStatus.NSpid.split(/\s+/).length
  const statuses = []
  for (const name of readdirSync("/proc")) {
    if (!/^\d+$/.test(name)) continue
    try {
      const status = procStatus(`/proc/${name}/status`)
      const ids = status.NSpid.split(/\s+/).map(Number)
      statuses.push({ pid: Number(name), id: ids[depth - 1], depth: ids.length, status })
    } catch (error) {
      if (error.code !== "ENOENT" && error.code !== "ESRCH") throw error
    }
  }
  const byPid = new Map(statuses.map(info => [info.pid, info]))
  function descendantOf(info, pid) {
    for (let ancestor = byPid.get(Number(info.status.PPid)); ancestor; ancestor = byPid.get(Number(ancestor.status.PPid))) {
      if (ancestor.pid === pid) return true
    }
    return false
  }
  const browserStatus = statuses.find(info => info.id === browserPid && info.depth === depth && descendantOf(info, ownPid))
  if (!browserStatus) throw new Error("Chromium browser process not found")
  const args = readFileSync(`/proc/${browserStatus.pid}/cmdline`, "utf8").split("\0")
  if (args.some(arg => /^(--no-sandbox|--disable-namespace-sandbox|--disable-seccomp-filter-sandbox)(=|$)/.test(arg))) {
    throw new Error("Chromium launched with a sandbox-disabling switch")
  }
  if (!statuses.some(info => renderers.has(info.id) && info.depth > depth &&
      descendantOf(info, browserStatus.pid) && info.status.Seccomp === "2" &&
      info.status.NoNewPrivs === "1" &&
      Number(info.status.Seccomp_filters) > Number(browserStatus.status.Seccomp_filters))) {
    throw new Error("Chromium renderer lacks its namespace or seccomp sandbox")
  }
}

async function verifyPixels(browser, image) {
  const context = await browser.newContext()
  try {
    const page = await context.newPage()
    const samples = await page.evaluate(async data => {
      const icon = new Image()
      icon.src = "data:image/webp;base64," + data
      await icon.decode()
      if (icon.width !== 1920 || icon.height !== 1200) return []
      const canvas = document.createElement("canvas")
      canvas.width = icon.width
      canvas.height = icon.height
      const ctx = canvas.getContext("2d")
      ctx.drawImage(icon, 0, 0)
      return [[900, 60], [900, 600], [90, 360], [900, 1170]].map(([x, y]) =>
        Array.from(ctx.getImageData(x, y, 1, 1).data).slice(0, 3))
    }, image.toString("base64"))
    const expected = [[0, 0, 255], [0, 255, 0], [255, 255, 0], [0, 255, 0]]
    if (samples.length !== expected.length || samples.some((rgb, i) =>
      rgb.some((value, c) => Math.abs(value - expected[i][c]) > 12))) {
      throw new Error("entry")
    }
  } finally {
    await context.close()
  }
}

let browser
let failure
let image
let version
// The parent owns the hard deadline. This watchdog also lets a direct fixture
// driver close its own detached browser before the parent has to stop it.
const watchdog = setTimeout(() => { void browser?.close().catch(() => {}) }, 19_000)
try {
  const { entry, parentNetwork, probePort } = readMessage()
  if (parentNetwork != null) {
    const interfaces = readFileSync("/proc/net/dev", "utf8").split("\n").slice(2)
      .filter(line => line.includes(":")).map(line => line.split(":")[0].trim())
    if (process.pid !== 1 || readlinkSync("/proc/self/ns/net") === parentNetwork ||
        interfaces.length !== 1 || interfaces[0] !== "lo") throw new Error("exit")
    if (probePort != null) await verifyLoopback(probePort)
  }
  if (parsed(entry)?.href !== entry) throw new Error("entry")
  const [modulePath, executablePath] = process.argv.slice(2)
  const { chromium } = await import(pathToFileURL(modulePath))
  browser = await chromium.launch({
    executablePath,
    chromiumSandbox: true,
    args: ["--hide-scrollbars"],
    timeout: 8000,
  })
  version = browser.version()
  image = await capture(browser, entry)
  if (probePort != null) {
    if (parentNetwork != null) await verifySandbox(browser)
    await verifyPixels(browser, image)
  }
} catch (error) {
  const reasons = ["entry", "navigation", "exit", "limit", "too_large"]
  failure = error.name === "TimeoutError" ? "timeout" :
    reasons.includes(error.message) ? error.message : "exit"
  if (process.env.HANMOTO_CAPTURE_DIAGNOSTIC === "1") console.error(error)
} finally {
  try {
    await browser?.close()
  } catch {
    failure ??= "exit"
  }
  clearTimeout(watchdog)
}
if (failure) send({ kind: "failure", reason: failure })
else {
  send({ kind: "image", length: image.length, version })
  // The final image can exceed the capacity of the stdout pipe.
  process.stdout.write(image)
}
