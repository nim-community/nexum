## Nexum Runtime — Thin DOM abstraction for JS target.
## Wraps js/dom with hydration-aware DOM creation.

when not defined(js):
  {.error: "dom.nim targets JS only".}

import js/dom as stdDom

# Re-export types from std/js/dom
export stdDom.Node, stdDom.Element, stdDom.Document, stdDom.Event, stdDom.Window
export stdDom.NodeType, stdDom.ClassList, stdDom.Style, stdDom.BoundingRect
export stdDom.KeyboardEvent, stdDom.MouseEvent, stdDom.UIEvent
export stdDom.TimeOut, stdDom.Interval
export stdDom.AddEventListenerOptions, stdDom.ScrollIntoViewOptions

# Re-export ClassList methods with specific names to avoid ambiguity
proc classListAdd*(e: Element, class: cstring) {.importjs: "#.classList.add(#)".}
proc classListRemove*(e: Element, class: cstring) {.importjs: "#.classList.remove(#)".}
proc classListContains*(e: Element, class: cstring): bool {.importjs: "#.classList.contains(#)".}
proc classListToggle*(e: Element, class: cstring): bool {.importjs: "#.classList.toggle(#)".}

# Re-export globals
export stdDom.document, stdDom.window

# Re-export non-conflicting procs
export stdDom.querySelector, stdDom.querySelectorAll
export stdDom.getElementById
export stdDom.addEventListener, stdDom.removeEventListener
export stdDom.preventDefault, stdDom.stopImmediatePropagation, stdDom.stopPropagation
export stdDom.closest
export stdDom.scrollIntoView
export stdDom.getBoundingClientRect
export stdDom.setTimeout, stdDom.clearTimeout, stdDom.setInterval, stdDom.clearInterval
export stdDom.encodeURIComponent, stdDom.decodeURIComponent
export stdDom.requestAnimationFrame, stdDom.cancelAnimationFrame

# ---------------------------------------------------------------------------
# Hydration mode: intercept DOM creation to reuse existing SSR nodes
# ---------------------------------------------------------------------------

var nexumHydrating*: bool = false
var nexumHydrateQueue*: seq[Node] = @[]
var nexumHydrateIndex*: int = 0
var nexumHydrationMismatch*: bool = false

proc tagName*(e: Element): cstring {.importjs: "#.tagName".}
proc tagNameEq(e: Element; tag: cstring): bool {.importjs: "#.tagName.toLowerCase() === #.toLowerCase()".}

proc startHydration*(root: Element) =
  ## Enter hydration mode for an island root.
  nexumHydrating = true
  nexumHydrationMismatch = false
  nexumHydrateQueue = @[]
  nexumHydrateIndex = 0
  var stack = @[Node(root)]
  while stack.len > 0:
    let n = stack.pop()
    nexumHydrateQueue.add(n)
    for i in countdown(n.childNodes.len - 1, 0):
      stack.add(n.childNodes[i])

proc stopHydration*() =
  ## Exit hydration mode and clean up.
  nexumHydrating = false
  nexumHydrateQueue = @[]
  nexumHydrateIndex = 0

# ---------------------------------------------------------------------------
# Hydration-aware DOM creation wrappers
# ---------------------------------------------------------------------------

proc jsCreateElement(d: Document; tag: cstring): Element {.importjs: "#.createElement(#)".}
proc createElement*(d: Document; tag: cstring): Element =
  if nexumHydrating:
    if nexumHydrateIndex < nexumHydrateQueue.len:
      let n = nexumHydrateQueue[nexumHydrateIndex]
      if n.nodeType == ElementNode:
        let el = cast[Element](n)
        if tagNameEq(el, tag):
          inc nexumHydrateIndex
          return el
    nexumHydrationMismatch = true
  jsCreateElement(d, tag)

proc jsCreateTextNode(d: Document; text: cstring): Node {.importjs: "#.createTextNode(#)".}
proc createTextNode*(d: Document; text: cstring): Node =
  if nexumHydrating:
    if nexumHydrateIndex < nexumHydrateQueue.len:
      let n = nexumHydrateQueue[nexumHydrateIndex]
      if n.nodeType == TextNode:
        inc nexumHydrateIndex
        return n
    nexumHydrationMismatch = true
  jsCreateTextNode(d, text)

proc jsCreateComment(d: Document; text: cstring): Node {.importjs: "#.createComment(#)".}
proc createComment*(d: Document; text: cstring): Node =
  if nexumHydrating:
    if nexumHydrateIndex < nexumHydrateQueue.len:
      let n = nexumHydrateQueue[nexumHydrateIndex]
      if n.nodeType == CommentNode and $n.nodeValue == $text:
        inc nexumHydrateIndex
        return n
    nexumHydrationMismatch = true
  jsCreateComment(d, text)

proc jsCreateElementNS(d: Document; ns, tag: cstring): Element {.importjs: "#.createElementNS(#, #)".}
proc createElementNS*(d: Document; ns, tag: cstring): Element =
  if nexumHydrating:
    if nexumHydrateIndex < nexumHydrateQueue.len:
      let n = nexumHydrateQueue[nexumHydrateIndex]
      if n.nodeType == ElementNode:
        let el = cast[Element](n)
        if tagNameEq(el, tag):
          inc nexumHydrateIndex
          return el
    nexumHydrationMismatch = true
  jsCreateElementNS(d, ns, tag)

proc createDocumentFragment*(d: Document): Node {.importjs: "#.createDocumentFragment()".}

proc applyBoolAttr(el: Element; name: cstring; value: bool) {.
  importjs: "(function(el, name, val){ if (name in el) { el[name] = val; } if (val) { el.setAttribute(name, ''); } else { el.removeAttribute(name); } })(#, #, #)".}

proc applyValueAttr(el: Element; name: cstring; value: cstring) {.
  importjs: "(function(el, name, val){ if (name === 'value') { el.value = val; } else { el.setAttribute(name, val); } })(#, #, #)".}

proc applyAttr*(el: Element; name: cstring; value: bool) =
  ## Applies a dynamic boolean attribute: syncs the DOM property when present
  ## and toggles the HTML boolean attribute.
  applyBoolAttr(el, name, value)

proc applyAttr*(el: Element; name: cstring; value: string) =
  ## Applies a dynamic string attribute; `value` is synced via the DOM property.
  applyValueAttr(el, name, cstring(value))

proc applyAttr*(el: Element; name: cstring; value: cstring) =
  applyValueAttr(el, name, value)

proc applyAttr*[T](el: Element; name: cstring; value: T) =
  applyValueAttr(el, name, cstring($value))

proc jsAppendChild(parent, child: Node) {.importjs: "#.appendChild(#)".}
proc appendChild*(parent, child: Node) =
  if nexumHydrating:
    if child.nodeType == CommentNode:
      return
    if child.nodeType == DocumentFragmentNode:
      return
    if child.parentNode == parent:
      return
    if child.parentNode != nil:
      return
  jsAppendChild(parent, child)

proc jsRemoveChild(parent, child: Node) {.importjs: "#.removeChild(#)".}
proc removeChild*(parent, child: Node) =
  jsRemoveChild(parent, child)

proc insertBefore*(parent, newChild, refChild: Node) {.importjs: "#.insertBefore(#, #)".}
proc replaceChild*(parent, newChild, oldChild: Node) {.importjs: "#.replaceChild(#, #)".}

proc setAttr*(e: Element; name, value: cstring) {.importjs: "#.setAttribute(#, #)".}
proc removeAttr*(e: Element; name: cstring) {.importjs: "#.removeAttribute(#)".}
proc getAttr*(e: Element; name: cstring): cstring {.importjs: "#.getAttribute(#)".}
proc className*(e: Element): cstring {.importjs: "#.className".}
proc `className=`*(e: Element; v: cstring) {.importjs: "#.className = #".}
proc nodeValue*(n: Node): cstring {.importjs: "#.nodeValue".}

proc textContent*(n: Node): cstring {.importjs: "#.textContent".}
proc `textContent=`*(n: Node; v: cstring) {.importjs: "#.textContent = #".}
proc innerHTML*(e: Element): cstring {.importjs: "#.innerHTML".}
proc `innerHTML=`*(e: Element; v: cstring) {.importjs: "#.innerHTML = #".}

proc target*(ev: Event): Element {.importjs: "#.target".}
proc value*(e: Element): cstring {.importjs: "#.value".}
proc `value=`*(e: Element; v: cstring) {.importjs: "#.value = #".}

proc appendValue*[T](parent: Node; value: T) =
  ## Appends a template expression result: DOM Nodes directly, other values as text nodes.
  when T is Node:
    dom.appendChild(parent, value)
  else:
    dom.appendChild(parent, dom.createTextNode(document, cstring($value)))
