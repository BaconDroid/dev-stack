import http from "node:http"
import net from "node:net"

const listenPort = Number(process.env.OPENCODE_COOKIE_SHIM_PORT || process.env.OPENCODE_SERVE_PORT || 4096)
const listenHost = process.env.OPENCODE_COOKIE_SHIM_HOST || "0.0.0.0"
const upstreamPort = Number(process.env.OPENCODE_COOKIE_SHIM_UPSTREAM_PORT || 4097)
const upstreamHost = process.env.OPENCODE_COOKIE_SHIM_UPSTREAM_HOST || "127.0.0.1"
const COOKIE_MAX_AGE = 400 * 24 * 60 * 60

const cookieName = (port) => (port ? `opencode_session_${port}` : "opencode_session")
const portOf = (host) => {
  const match = /:(\d+)$/.exec(host || "")
  return match ? Number(match[1]) : 80
}

function parseCookies(header) {
  const out = {}
  for (const line of (header || "").split(";")) {
    const eq = line.indexOf("=")
    if (eq > 0) out[line.slice(0, eq).trim()] = decodeURIComponent(line.slice(eq + 1).trim())
  }
  return out
}

function upstream(path, headers, method = "GET", body) {
  return new Promise((resolve, reject) => {
    const req = http.request({ host: upstreamHost, port: upstreamPort, path, method, headers }, (res) => {
      const chunks = []
      res.on("data", (c) => chunks.push(c))
      res.on("end", () => resolve({ status: res.statusCode || 502, headers: res.headers, body: Buffer.concat(chunks) }))
    })
    req.on("error", reject)
    if (body) req.write(body)
    req.end()
  })
}

function upstreamHeaders(req, url) {
  const headers = { ...req.headers }
  delete headers.cookie
  const token = parseCookies(req.headers.cookie)[cookieName(portOf(url.host))]
  if (token && !headers.authorization) {
    headers.authorization = `Basic ${Buffer.from(`opencode:${token}`).toString("base64")}`
  }
  headers.host = req.headers.host || `${upstreamHost}:${upstreamPort}`
  return headers
}

function publicOrigin(req) {
  const proto = String(req.headers["x-forwarded-proto"] || "http").split(",")[0].trim() || "http"
  return req.headers.host ? `${proto}://${req.headers.host}` : undefined
}

function rewriteLocation(location, req) {
  if (typeof location !== "string") return location
  const upstreamOrigin = `http://${upstreamHost}:${upstreamPort}`
  const origin = publicOrigin(req)
  return origin && location.startsWith(upstreamOrigin) ? `${origin}${location.slice(upstreamOrigin.length)}` : location
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, `http://${req.headers.host || "localhost"}`)
  const accept = req.headers.accept || ""
  const pairing = /^\/auth\/connect\/([^/]+)$/.exec(url.pathname)

  if (pairing && accept.includes("text/html") && req.method === "GET") {
    try {
      const response = await upstream(`/auth/connect/${pairing[1]}`, upstreamHeaders(req, url))
      const contentType = String(response.headers["content-type"] || "")
      if (response.status === 200 && /\bjson\b/i.test(contentType)) {
        const { token } = JSON.parse(response.body.toString("utf-8"))
        if (token) {
          res.writeHead(302, {
            location: "/",
            "cache-control": "no-store",
            "set-cookie": `${cookieName(portOf(req.headers.host))}=${token}; Path=/; HttpOnly; SameSite=Lax; Max-Age=${COOKIE_MAX_AGE}`,
          })
          res.end()
          return
        }
      }
      const headers = { ...response.headers }
      if (headers.location !== undefined) headers.location = rewriteLocation(headers.location, req)
      res.writeHead(response.status, headers)
      res.end(response.body)
      return
    } catch (error) {
      res.writeHead(502, { "content-type": "text/plain" })
      res.end(`cookie shim error: ${error}`)
      return
    }
  }

  if (req.method === "GET" && url.pathname === "/api/info") {
    try {
      const headers = upstreamHeaders(req, url)
      headers["accept-encoding"] = "identity"
      const response = await upstream(req.url, headers, req.method)
      const out = { ...response.headers }
      if (out.location !== undefined) out.location = rewriteLocation(out.location, req)
      delete out["transfer-encoding"]
      if (response.status === 200 && /\bjson\b/i.test(String(out["content-type"] || ""))) {
        try {
          const info = JSON.parse(response.body.toString("utf-8"))
          const origin = publicOrigin(req)
          if (origin && Array.isArray(info.urls)) info.urls = [origin]
          const body = Buffer.from(JSON.stringify(info))
          delete out["content-encoding"]
          out["content-length"] = String(body.length)
          res.writeHead(response.status, out)
          res.end(body)
          return
        } catch {}
      }
      res.writeHead(response.status, out)
      res.end(response.body)
      return
    } catch (error) {
      res.writeHead(502, { "content-type": "text/plain" })
      res.end(`cookie shim error: ${error}`)
      return
    }
  }

  const chunks = []
  for await (const chunk of req) chunks.push(chunk)
  const body = chunks.length ? Buffer.concat(chunks) : undefined
  const preq = http.request(
    { host: upstreamHost, port: upstreamPort, path: req.url, method: req.method, headers: upstreamHeaders(req, url) },
    (pres) => {
      const headers = { ...pres.headers }
      if (headers.location !== undefined) headers.location = rewriteLocation(headers.location, req)
      res.writeHead(pres.statusCode || 502, headers)
      pres.pipe(res)
    },
  )
  preq.on("error", (error) => {
    if (!res.headersSent) res.writeHead(502, { "content-type": "text/plain" })
    res.end(`cookie shim error: ${error}`)
  })
  if (body) preq.write(body)
  preq.end()
})

server.on("upgrade", (req, socket, head) => {
  const url = new URL(req.url, `http://${req.headers.host || "localhost"}`)
  const headers = upstreamHeaders(req, url)
  const upstreamSocket = net.connect(upstreamPort, upstreamHost, () => {
    const lines = [`${req.method} ${req.url} HTTP/${req.httpVersion}`]
    for (const [name, value] of Object.entries(headers)) {
      if (value !== undefined) lines.push(`${name}: ${Array.isArray(value) ? value.join(", ") : value}`)
    }
    upstreamSocket.write(lines.join("\r\n") + "\r\n\r\n")
    if (head?.length) upstreamSocket.write(head)
    socket.pipe(upstreamSocket).pipe(socket)
  })
  upstreamSocket.on("error", () => socket.destroy())
  socket.on("error", () => upstreamSocket.destroy())
})

server.listen(listenPort, listenHost, () => {
  console.log(`opencode cookie shim on ${listenHost}:${listenPort} -> ${upstreamHost}:${upstreamPort}`)
})
