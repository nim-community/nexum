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

  # ------------------------------------------------------------------
  # Signals & components for keyed lists, form props, and SVG
  # ------------------------------------------------------------------
  let isDisabledSig = signal(true)
  let inputTextSig = signal("initial")
  let svgShow = signal(true)
  let sharedTick = signal(0)
  let rows = signal(@[(id: 1, label: "one"), (id: 2, label: "two"), (id: 3, label: "three")])

  proc propBool(e: Element; name: cstring): bool {.importjs: "#[#]".}
  proc jsGetPropStr(e: Element; name: cstring): cstring {.importjs: "#[#]".}
  proc hasAttr(e: Element; name: cstring): bool {.importjs: "#.hasAttribute(#)".}
  proc nsOf(e: Element): cstring {.importjs: "#.namespaceURI".}

  proc FormBitsView(): Node =
    buildHtml:
      `div`(id = "form-bits"):
        button(id = "bool-btn", disabled = isDisabledSig()): "toggle"
        input(id = "prop-input", value = inputTextSig())

  proc SvgView(): Node =
    buildHtml:
      svg(viewBox = "0 0 24 24", class = "icon"):
        if svgShow():
          circle(cx = "12", cy = "12", r = "10")
        g:
          path(d = "M0 0L10 10")

  proc KeyedListView(): Node =
    buildHtml:
      `div`(id = "keyed-wrap"):
        `ul`(id = "keyed-ul"):
          for row in rows():
            li(key = row.id, class = "k-row"):
              span(class = "k-label"): row.label
              span(class = "k-tick"): $sharedTick()
          `p`(id = "keyed-after"): "after-rows"

  let compRows = signal(@[(id: 10, label: "a"), (id: 20, label: "b")])
  let kiRows = signal(@[(id: 1, label: "s1"), (id: 2, label: "s2")])

  proc KeyRowComp(label: string): Node =
    buildHtml:
      li(class = "comp-row"): $label

  proc KeyCompList(): Node =
    buildHtml:
      `ul`(id = "comp-ul"):
        for row in compRows():
          KeyRowComp(key = row.id, label = row.label)
        `p`(id = "comp-tail"): "tail"

  island:
    proc KeyedHydrateIsland*(props: JsonNode): Node =
      buildHtml:
        `div`(id = "kh-root"):
          for row in kiRows():
            li(key = row.id, class = "kh-li"): $row.label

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

  # ------------------------------------------------------------------
  # 5. Boolean attributes and value property binding
  # ------------------------------------------------------------------
  step("mount form bits and verify boolean property + attribute initially true"):
    let panel = document.createElement(cstring"div")
    panel.setAttr(cstring"id", cstring"form-host")
    document.body.appendChild(panel)
    panel.appendChild(FormBitsView())
    let btn = panel.querySelector(cstring"#bool-btn")
    check(propBool(btn, cstring"disabled"), "button.disabled should be true initially")
    check(hasAttr(btn, cstring"disabled"), "disabled attribute should be present initially")
    let inp = panel.querySelector(cstring"#prop-input")
    check($jsGetPropStr(inp, cstring"value") == "initial", "input value property should start as initial")

  step("set disabled false and update value signal"):
    isDisabledSig.set(false)
    inputTextSig.set("from-signal")
  step("verify disabled property and attribute removed, value property updated"):
    let btn = byId("bool-btn")
    check(not propBool(btn, cstring"disabled"), "button.disabled should be false after signal change")
    check(not hasAttr(btn, cstring"disabled"), "disabled attribute should be removed when false")
    let inp = byId("prop-input")
    check($jsGetPropStr(inp, cstring"value") == "from-signal", "input.value property should sync to from-signal")

  # ------------------------------------------------------------------
  # 6. SVG namespace creation via createElementNS (including inside if)
  # ------------------------------------------------------------------
  step("mount SVG view and verify SVG namespace on svg/circle/g/path"):
    let svgHost = document.createElement(cstring"div")
    document.body.appendChild(svgHost)
    svgHost.appendChild(SvgView())
    let svgEl = svgHost.querySelector(cstring"svg")
    let circleEl = svgHost.querySelector(cstring"circle")
    check(svgEl != nil and circleEl != nil, "svg and circle should exist in DOM")
    check($nsOf(svgEl) == "http://www.w3.org/2000/svg", "svg namespaceURI mismatch")
    check($nsOf(circleEl) == "http://www.w3.org/2000/svg", "circle inside if must also be in SVG namespace")
    for pathEl in svgHost.querySelectorAll(cstring"path"):
      check($nsOf(pathEl) == "http://www.w3.org/2000/svg", "path namespaceURI must be SVG")

  step("toggle svgShow false removes circle and re-adds on true"):
    svgShow.set(false)
  step("verify circle removed"):
    check(document.querySelector(cstring"circle") == nil, "circle should be removed when svgShow=false")
  step("re-enable svgShow"):
    svgShow.set(true)
  step("verify circle restored in SVG namespace"):
    let c2 = document.querySelector(cstring"circle")
    check(c2 != nil and $nsOf(c2) == "http://www.w3.org/2000/svg", "restored circle must be SVG namespace")

  # ------------------------------------------------------------------
  # 7. Keyed `for` list reconciliation (key attribute on row element)
  # ------------------------------------------------------------------
  var savedLis: seq[Element] = @[]
  var removedTickSpan: Element

  step("mount keyed list and capture initial li nodes"):
    let keyHost = document.createElement(cstring"div")
    document.body.appendChild(keyHost)
    keyHost.appendChild(KeyedListView())
    let ul = byId("keyed-ul")
    savedLis = ul.querySelectorAll(cstring"li")
    check(savedLis.len == 3, "initial keyed list should render 3 li nodes")
    check(byId("keyed-after") != nil, "trailing node present")
    check(t(savedLis[0].querySelector(cstring"span.k-label")) == "one", "first row label should be one")

  step("reorder keyed list [3, 1, 2]"):
    rows.set(@[(id: 3, label: "three"), (id: 1, label: "one"), (id: 2, label: "two")])
  step("verify reorder moved exact same DOM li nodes into right order before trailing p"):
    let ul = byId("keyed-ul")
    let nowLis = ul.querySelectorAll(cstring"li")
    check(nowLis.len == 3, "still 3 li nodes after reorder")
    check(nowLis[0] == savedLis[2] and nowLis[1] == savedLis[0] and nowLis[2] == savedLis[1],
      "keyed reorder must reuse and move the existing li DOM nodes")
    check(h(ul).find("keyed-after") > h(ul).find("three"), "trailing after-rows must stay after items")

  step("verify reused row inner effects still alive after list re-run"):
    sharedTick.set(1)
  step("check inner tick text updated to 1 in moved rows"):
    check(t(savedLis[0].querySelector(cstring"span.k-tick")) == "1",
      "reused row inner effect should still update text, got: " & t(savedLis[0].querySelector(cstring"span.k-tick")))

  step("remove two rows and insert new one: keys [4, 2]"):
    removedTickSpan = savedLis[0].querySelector(cstring"span.k-tick") # row id=1 is removed by keys [4, 2]
    rows.set(@[(id: 4, label: "four"), (id: 2, label: "two")])
  step("verify removal/new insertion order"):
    let nowLis = byId("keyed-ul").querySelectorAll(cstring"li")
    check(nowLis.len == 2, "list should now have 2 rows")
    check(nowLis[1] == savedLis[1], "row id=2 must be reused at index 1")
    check(t(nowLis[0].querySelector(cstring"span.k-label")) == "four", "new row id=4 inserted at index 0")
  step("change sharedTick and ensure removed row effect no longer runs"):
    sharedTick.set(99)
  step("verify removed row tick stayed 1 and surviving row tick updated to 99"):
    check(t(removedTickSpan) == "1", "removed row inner effect must be disposed (tick should stay 1)")
    let lisNow = byId("keyed-ul").querySelectorAll(cstring"li")
    check(t(lisNow[1].querySelector(cstring"span.k-tick")) == "99", "surviving row tick should be 99")

  # 8. Component `key` argument (stripped from call) and post-hydration keyed update
  step("mount component keyed list and capture component roots"):
    let ch = document.createElement(cstring"div")
    document.body.appendChild(ch)
    ch.appendChild(KeyCompList())
    let lis = byId("comp-ul").querySelectorAll(cstring"li")
    check(lis.len == 2, "component keyed list initial 2 rows")
    check(byId("comp-ul").innerHTML.len > 0, "component list html non-empty")

  step("reorder component keys [20, 10] reuses component DOM"):
    compRows.set(@[(id: 20, label: "b"), (id: 10, label: "a")])
  step("verify component root DOM order swapped and reused"):
    let ul = byId("comp-ul")
    let lisNow = ul.querySelectorAll(cstring"li")
    check(lisNow.len == 2, "still 2 component li rows")
    check(t(lisNow[0]) == "b" and t(lisNow[1]) == "a", "component rows in new order, html=" & h(ul))

  let khHost = document.createElement(cstring"div")
  document.body.appendChild(khHost)
  step("hydrate island containing keyed for and then update list"):
    khHost.innerHTML = "<!--nexum-island start=\"KeyedHydrateIsland\" props='{}'-->" &
      "<div id=\"kh-root\"><!--nexum:for--><li class=\"kh-li\">s1</li><li class=\"kh-li\">s2</li><!--/nexum:for--></div>" &
      "<!--nexum-island end=\"KeyedHydrateIsland\"-->"
    let khRootBefore = khHost.querySelector(cstring"#kh-root")
    hydrateDocument(khHost)
    check(khHost.querySelector(cstring"#kh-root") == khRootBefore, "keyed island root preserved on hydration")
    kiRows.set(@[(id: 2, label: "s2"), (id: 3, label: "s3")])
  step("verify post-hydration keyed list rebuild leaves no duplicate SSR nodes"):
    let lis = khHost.querySelectorAll(cstring"li")
    check(lis.len == 2, "after post-hydration update expect 2 li nodes, got " & $lis.len)
    check(t(lis[0]) == "s2" and t(lis[1]) == "s3", "post-hydration list text mismatch: " & t(khHost))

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
