## Nexum App — Application bootstrap.

import router
when defined(js):
  import runtime/[dom, hydrate]
  import core/scope

type
  AppConfig* = object
    rootId*: string = "app"       ## DOM root id for client mount
    enableHydration*: bool = true ## if true, scan for SSR markers
    enableIslands*: bool = true   ## if true, only hydrate marked islands
    port*: int = 3000             ## Server port
    staticDir*: string = "dist"   ## Static files directory

  App* = ref object
    config*: AppConfig

proc initApp*(config = AppConfig()): App =
  App(config: config)

# ---------------------------------------------------------------------------
# Client
# ---------------------------------------------------------------------------

when defined(js):
  proc readHydratedData(): string =
    let script = document.querySelector(cstring"#__nexum_data")
    if script != nil:
      result = $script.textContent
    else:
      result = ""

  proc startClient*(app: App; renderFn: proc(): Node) =
    ## Client entry point without routing. Hydrates SSR islands when present
    ## and hydration is enabled; otherwise performs a pure CSR mount into root.
    let root = document.querySelector(cstring("#" & app.config.rootId))
    if root == nil:
      raise newException(ValueError, "Root element #" & app.config.rootId & " not found")
    if app.config.enableHydration and app.config.enableIslands and scanIslands(root).len > 0:
      hydrateDocument()
    else:
      root.innerHTML = ""
      let mountScope = newScope()
      let node = runInScope(mountScope, proc(): Node = renderFn())
      root.appendChild(node)

  proc startClient*(app: App; router: Router) =
    ## Client entry point with isomorphic router. Hydrates SSR islands on the
    ## initial page when present, otherwise renders routes client-side.
    let root = document.querySelector(cstring("#" & app.config.rootId))
    if root == nil:
      raise newException(ValueError, "Root element #" & app.config.rootId & " not found")

    var currentRouteScope: Scope = nil
    proc renderRoute(url: string) =
      let (route, params) = router.match(url)
      if route.loader != nil:
        currentRouteData = route.loader()
      else:
        currentRouteData = ""
      if currentRouteScope != nil:
        currentRouteScope.dispose()
      let routeScope = newScope()
      currentRouteScope = routeScope
      root.innerHTML = ""
      let node = runInScope(routeScope, proc(): Node = route.handler(params))
      root.appendChild(node)

    onNavigate = proc(url: string) =
      renderRoute(url)

    setupPopstateListener()
    setupLinkListener()

    if app.config.enableHydration and app.config.enableIslands and scanIslands(root).len > 0:
      currentRouteData = readHydratedData()
      hydrateDocument()
    else:
      renderRoute(locationFullPath())

# ---------------------------------------------------------------------------
# Server
# ---------------------------------------------------------------------------

else:
  import std/[net, os, mimetypes, strutils]

  proc startServer*(app: App; router: Router) =
    ## Minimal synchronous HTTP server.
    ## Serves static files from `config.staticDir` and routes dynamic
    ## requests through the provided Router.
    let socket = newSocket()
    socket.setSockOpt(OptReuseAddr, true)
    socket.bindAddr(Port(app.config.port))
    socket.listen()

    let mimeDb = newMimetypes()

    echo "Nexum server listening on http://localhost:" & $app.config.port

    while true:
      var client = newSocket()
      socket.accept(client)

      var buf = newString(4096)
      let received = client.recv(buf, 4096)
      if received <= 0:
        client.close()
        continue

      let requestLine = buf.splitLines()[0]
      let parts = requestLine.split(' ')
      if parts.len < 2:
        client.close()
        continue

      let path = parts[1]
      let staticPath = app.config.staticDir / path

      var response: string
      if fileExists(staticPath):
        let ext = splitFile(staticPath).ext
        let mime = mimeDb.getMimetype(ext)
        let content = readFile(staticPath)
        response = "HTTP/1.1 200 OK\r\nContent-Type: " & mime & "\r\nContent-Length: " & $content.len &
            "\r\nConnection: close\r\n\r\n" & content
      else:
        let (route, params) = router.match(path)
        if route.loader != nil:
          currentRouteData = route.loader()
        else:
          currentRouteData = ""
        var html = route.handler(params)
        if currentRouteData.len > 0:
          html.add "<script id=\"__nexum_data\" type=\"application/json\">"
          html.add currentRouteData
          html.add "</script>"
        response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: " & $html.len &
            "\r\nConnection: close\r\n\r\n" & html

      client.send(response)
      client.close()
