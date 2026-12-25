## JS runtime tests for CSR, reactive control flow, island hydration (and
## mismatch remount fallback), and client-side router navigation.
##
## Run with:
##   nim js --path:src -o:/tmp/nexum_test_csr.js tests/test_csr_js.nim
##   node -r tests/node_dom.cjs /tmp/nexum_test_csr.js

when defined(js):
  import std/[tables, strutils]
  import nexum

  proc exitProcess(code: int) {.importjs: "process.exit(#)".}
  proc setLocationPath(p: cstring) {.importjs: "window.location.pathname = #".}
  proc fireWindowEvent(name: cstring) {.importjs: "globalThis.__testDom.dispatchWindow(#)".}
  proc clickLink(el: Element; meta = false): bool {.
    importjs: "(function(el, meta){ return el.dispatchEvent({type: 'click', button: 0, metaKey: meta, ctrlKey: false, shiftKey: false, altKey: false}) })(#, #)".}
  proc clickEl(el: Element) {.
    importjs: "#.dispatchEvent({type: 'click', button: 0, metaKey: false, ctrlKey: false, shiftKey: false, altKey: false})".}
  proc historyPushedLen(dummy: bool): int {.importjs: "(# ? globalThis.__testDom.history.pushed.length : 0)".}

  proc t(n: Node): string = $n.textContent
  proc h(e: Element): string = $e.innerHTML

  proc check(cond: bool; msg: string) =
    if not cond:
      echo "FAIL: ", msg
      exitProcess(1)

  let count = signal(0)
  let flag = signal(true)
  let altFlag = signal(false)
  let mode = signal(0)
  let items = signal(@["a", "b"])
  let condA = signal(true)
  let sigA = signal(1)
  let sigB = signal(10)
  var depRuns = 0

  let hCount = signal(0)
  let hFlag = signal(true)
  let mCount = signal(0)

  proc CounterView(): Node =
    buildHtml:
      `div`(class = "counter"):
        button(id = "inc-btn", onclick = proc(ev: Event) = count.set(count() + 1)): "inc"
        span(id = "count-val"): $count()
        `div`(class = "branch-zone"):
          if flag():
            `div`(id = "branch-a"):
              span(id = "inner-dyn"): $count()
              "A"
          elif altFlag():
            `div`(id = "branch-b"): "B"
          else:
            `div`(id = "branch-c"): "C"
          footer(id = "after-if"): "after-if"
        `div`(class = "case-zone"):
          case mode()
          of 0:
            span(class = "m0"): "zero"
          of 1:
            span(class = "m1"): "one"
          else:
            span(class = "m2"): "other"
        `ul`(id = "list"):
          for x in items():
            li(class = "it"): $x
          `p`(id = "after-list"): "after-list"
        `div`(id = "multi-loop"):
          for i, x in items():
            span: $i & ":" & x
        `div`(id = "loop-continue"):
          for x in items():
            if x == "b":
              continue
            span(class = "kept"): x

  proc MultiRoot(): Node =
    buildHtml:
      span(class = "mr"): "one"
      span(class = "mr"): "two"

  island:
    proc HydrateCounter*(props: JsonNode): Node =
      buildHtml:
        `div`(class = "hc"):
          button(id = "h-btn", onclick = proc(ev: Event) = hCount.set(hCount() + 1)): "inc"
          span(id = "h-val"): $hCount()
          if hFlag():
            `p`(id = "h-p"): "yes"
          span(id = "h-after"): "after"

  island:
    proc MismatchIsland*(props: JsonNode): Node =
      buildHtml:
        `div`(class = "m"):
          button(id = "m-btn", onclick = proc(ev: Event) = mCount.set(mCount() + 1)): "new"

  type StepFn = proc()
  var steps: seq[StepFn] = @[]

  template step(name: string, body: untyped) =
    steps.add(proc() =
      echo "[STEP] ", name
      body
    )

  proc byId(id: string): Element =
    document.querySelector(cstring("#" & id))

  let app = initApp()
  let csrRoot = document.createElement(cstring"div")
  csrRoot.setAttr(cstring"id", cstring"csr-app")
  document.body.appendChild(csrRoot)

  step("default startClient mounts CSR into empty root without SSR markers"):
    app.config.rootId = "csr-app"
    startClient(app, proc(): Node = CounterView())
    check(csrRoot.querySelectorAll(cstring"button").len == 1, "CSR root should contain button")
    check(h(csrRoot).contains("after-list"), "CSR mounted trailing content")

  step("click button increments count after microtask"):
    clickEl(csrRoot.querySelector(cstring"#inc-btn"))
  step("verify count text updated"):
    check(t(csrRoot.querySelector(cstring"#count-val")) == "1", "count-val should be 1 after click")

  step("toggle if branch to else"):
    flag.set(false)
  step("verify else branch renders and stays before after-if"):
    let zone = csrRoot.querySelector(cstring"div.branch-zone")
    check(h(zone).contains("branch-c"), "else branch should render branch-c")
    check(h(zone).find("branch-c") < h(zone).find("after-if"), "branch-c before after-if")

  step("switch elif branch"):
    altFlag.set(true)
  step("verify elif branch-b shown and branch-c replaced"):
    let zone = csrRoot.querySelector(cstring"div.branch-zone")
    check(h(zone).contains("branch-b"), "elif branch-b should render")
    check(not h(zone).contains("branch-c"), "branch-c should be removed")

  step("restore if branch and bump count"):
    flag.set(true)
    altFlag.set(false)
    count.set(7)
  step("verify inner dynamic text in restored branch = 7"):
    check(t(byId("inner-dyn")) == "7", "inner-dyn should be 7, got " & t(byId("inner-dyn")))

  step("case branch updates"):
    mode.set(2)
  step("verify case branch m2"):
    check(h(csrRoot.querySelector(cstring"div.case-zone")).contains("m2"), "case else branch m2 expected")

  step("for list update keeps trailing sibling after list items"):
    items.set(@["c", "d", "e"])
  step("verify for order, multi-var loop and continue filter"):
    let listHtml = h(byId("list"))
    let pC = listHtml.find(">c</li>")
    let pE = listHtml.find(">e</li>")
    let pAfter = listHtml.find("after-list")
    check(pC >= 0 and pE > pC, "list items c..e should exist in order")
    check(pE < pAfter, "list items must render before after-list, html: " & listHtml)
    check(t(byId("multi-loop")) == "0:c1:d2:e", "multi-var for text mismatch: " & t(byId("multi-loop")))
    check(t(byId("loop-continue")) == "cde", "loop continue filter mismatch: " & t(byId("loop-continue")))

  step("set items containing b to test continue skip"):
    items.set(@["a", "b", "c"])
  step("verify continue skips b"):
    check(t(byId("loop-continue")) == "ac", "continue should skip b -> ac, got: " & t(byId("loop-continue")))

  step("multi-root buildHtml component returns Node"):
    let frag = MultiRoot()
    check(frag != nil, "multi-root component should return a Node")

  step("conditional effect initial run"):
    createEffect(proc() =
      if condA():
        discard sigA()
      else:
        discard sigB()
      inc depRuns
    )
    check(depRuns == 1, "initial effect run = 1, got " & $depRuns)
  step("sigB change must not fire while condA true"):
    sigB.set(11)
  step("check depRuns still 1"):
    check(depRuns == 1, "effect should not subscribe to sigB while condA=true; depRuns=" & $depRuns)
  step("flip condA false -> effect re-runs once"):
    condA.set(false)
  step("check depRuns = 2 and change sigA"):
    check(depRuns == 2, "depRuns after condA false should be 2, got " & $depRuns)
    sigA.set(99)
  step("sigA ignored now; change sigB"):
    check(depRuns == 2, "sigA should be unsubscribed; depRuns=" & $depRuns)
    sigB.set(12)
  step("check depRuns = 3"):
    check(depRuns == 3, "depRuns after sigB change should be 3, got " & $depRuns)

  let hydHost = document.createElement(cstring"div")
  document.body.appendChild(hydHost)
  var ssrDiv: Element
  var ssrBtn: Element

  step("hydrate matching island preserves DOM identity"):
    hydHost.innerHTML = "<!--nexum-island start=\"HydrateCounter\" props='{}'-->" &
      "<div class=\"hc\"><button id=\"h-btn\">inc</button><span id=\"h-val\">0</span>" &
      "<!--nexum:if--><p id=\"h-p\">yes</p><!--/nexum:if-->" &
      "<span id=\"h-after\">after</span></div><!--nexum-island end=\"HydrateCounter\"-->"
    ssrDiv = hydHost.querySelector(cstring"div.hc")
    ssrBtn = hydHost.querySelector(cstring"#h-btn")
    hydrateDocument(hydHost)
    check(hydHost.querySelector(cstring"div.hc") == ssrDiv, "hydration must not replace island root div")
    check(hydHost.querySelector(cstring"#h-btn") == ssrBtn, "hydration must not replace SSR button")
    clickEl(ssrBtn)
  step("hydrated island click updated text on preserved span"):
    check(t(hydHost.querySelector(cstring"#h-val")) == "1", "hydrated counter should update to 1")

  step("hydrated island reactive if toggles off"):
    hFlag.set(false)
  step("verify h-p removed while h-after preserved"):
    check(hydHost.querySelector(cstring"#h-p") == nil, "h-p should be removed")
    check(h(ssrDiv).find("h-val") < h(ssrDiv).find("h-after"), "h-after must stay after h-val")
  step("re-enable hFlag"):
    hFlag.set(true)
  step("verify h-p restored before h-after"):
    let htmlStr = h(ssrDiv)
    let iP = htmlStr.find("id=\"h-p\"")
    let iAfter = htmlStr.find("id=\"h-after\"")
    check(iP >= 0 and iAfter > iP, "h-p must be restored before h-after, got: " & htmlStr)

  let mismatchHost = document.createElement(cstring"div")
  document.body.appendChild(mismatchHost)
  step("hydrate mismatching island falls back to CSR remount"):
    mismatchHost.innerHTML = "<!--nexum-island start=\"MismatchIsland\" props='{}'-->" &
      "<div class=\"m\"><span id=\"stale\">server</span></div><!--nexum-island end=\"MismatchIsland\"-->"
    hydrateDocument(mismatchHost)
    check(mismatchHost.querySelector(cstring"#stale") == nil, "mismatch fallback should remove stale SSR span")
    let mBtn = mismatchHost.querySelector(cstring"#m-btn")
    check(mBtn != nil, "mismatch fallback should mount client button")
    clickEl(mBtn)
  step("remounted island is interactive"):
    check(mCount() == 1, "remounted island button click should increment mCount")
    check(t(mismatchHost).contains("new"), "remounted island DOM intact")

  let router = newRouter()
  router.addRoute("/", proc(params: Table[string, string]): Node =
    buildHtml:
      `div`(id = "page-home"): "home"
  )
  router.addRoute("/user/:id", proc(params: Table[string, string]): Node =
    let idStr = params.getOrDefault("id", "")
    buildHtml:
      `div`(id = "page-user"): "user:" & idStr
  )
  let appRoot = document.createElement(cstring"div")
  appRoot.setAttr(cstring"id", cstring"app")
  document.body.appendChild(appRoot)

  step("router startClient CSR initial mount on empty root"):
    setLocationPath("/")
    startClient(initApp(), router)
    check(t(appRoot) == "home", "initial route should render home, got: " & t(appRoot))

  step("navigate with query and hash matches route and strips params"):
    navigate("/user/42?tab=bio#top")
  step("verify param id = 42"):
    check(t(appRoot) == "user:42", "route should render user:42, got: " & t(appRoot))

  step("same-origin link click intercepted and routed"):
    let a = document.createElement(cstring"a")
    a.setAttr(cstring"href", cstring"/user/7?from=link")
    document.body.appendChild(a)
    discard clickLink(a)
  step("verify link navigation updated route and history"):
    check(t(appRoot) == "user:7", "link click should route to user:7, got: " & t(appRoot))
    check(historyPushedLen(true) > 0, "history.pushState should have been called")

  step("external link click is not intercepted"):
    let ext = document.createElement(cstring"a")
    ext.setAttr(cstring"href", cstring"https://example.com/other")
    document.body.appendChild(ext)
    let notPrevented = clickLink(ext)
    check(notPrevented, "external link click should not be prevented")

  step("popstate uses current location pathname"):
    setLocationPath("/user/99")
    fireWindowEvent("popstate")
  step("verify popstate route"):
    check(t(appRoot) == "user:99", "popstate should render user:99, got: " & t(appRoot))

  var stepsRun = 0
  proc runNext() =
    if steps.len == 0:
      echo "ALL JS CSR TESTS PASSED (", stepsRun, " steps)"
      exitProcess(0)
    let s = steps[0]
    steps.delete(0)
    inc stepsRun
    s()
    discard setTimeout(proc() = runNext(), 0)

  runNext()
else:
  discard
