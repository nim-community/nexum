## Nexum Runtime — Hydration: scanning SSR markers and attaching signal bindings.
##
## SSR outputs comments like:
##   <!--nexum-island start="Counter_7a3f" props='{...}'-->
##   <button>0</button>
##   <!--nexum-island end="Counter_7a3f"-->
##
## Hydration reads these, finds the root Element, and mounts the island
## without destroying the existing DOM.

when not defined(js):
  {.error: "hydrate.nim targets JS only".}

import std/[json, strutils, options, tables]
import dom, ../core/scope

type
  IslandMarker* = object
    id*: string
    props*: JsonNode
    startComment*: Node
    endComment*: Node
    rootElement*: Element

  HydrationError* = object of CatchableError

const
  IslandStartPrefix = "nexum-island start=\""
  IslandEndPrefix = "nexum-island end=\""

# ---------------------------------------------------------------------------
# Marker scanning
# ---------------------------------------------------------------------------

proc parseIslandStart(text: string): Option[IslandMarker] =
  ## Extract id and props from start comment text.
  if not text.startsWith(IslandStartPrefix):
    return none[IslandMarker]()

  let idStart = IslandStartPrefix.len
  let idEnd = text.find('"', idStart)
  if idEnd < 0:
    return none[IslandMarker]()
  let id = text[idStart ..< idEnd]

  let propsPrefix = " props='"
  let propsStart = text.find(propsPrefix, idEnd)
  if propsStart < 0:
    return none[IslandMarker]()

  let propsValStart = propsStart + propsPrefix.len
  let propsValEnd = text.find('\'', propsValStart)
  if propsValEnd < 0:
    return none[IslandMarker]()
  let propsStr = text[propsValStart ..< propsValEnd]

  try:
    let props = parseJson(propsStr)
    some(IslandMarker(id: id, props: props))
  except JsonParsingError:
    none[IslandMarker]()

proc scanIslands*(root: Node): seq[IslandMarker] =
  ## Walks all comment nodes under `root` looking for Nexum island markers.
  result = @[]
  var stack: seq[Node] = @[root]

  while stack.len > 0:
    let node = stack.pop()
    if node.nodeType == CommentNode:
      let text = $node.nodeValue
      if text.startsWith(IslandStartPrefix):
        let parsed = parseIslandStart(text)
        if parsed.isSome:
          var marker = parsed.get
          marker.startComment = node
          var curr = node.nextSibling
          while curr != nil:
            if curr.nodeType == ElementNode and marker.rootElement == nil:
              marker.rootElement = cast[Element](curr)
            elif curr.nodeType == CommentNode:
              let endText = $curr.nodeValue
              if endText.startsWith(IslandEndPrefix):
                let expected = IslandEndPrefix & marker.id & "\""
                if endText == expected:
                  marker.endComment = curr
                  break
            curr = curr.nextSibling
          if marker.endComment != nil and marker.rootElement != nil:
            result.add(marker)

    let children = node.childNodes
    for i in countdown(children.high, 0):
      stack.add(children[i])

# ---------------------------------------------------------------------------
# Hydration entry
# ---------------------------------------------------------------------------

type
  IslandFactory* = proc(props: JsonNode, root: Element): Node {.closure.}

var islandRegistry*: Table[string, IslandFactory]

proc registerIsland*(id: string; factory: IslandFactory) =
  islandRegistry[id] = factory

proc runIslandFactory(factory: IslandFactory; props: JsonNode; root: Element;
                      hydrating: bool): Node =
  if hydrating:
    startHydration(root)
    try:
      result = factory(props, root)
    finally:
      stopHydration()
  else:
    result = factory(props, root)

proc hydrateIsland*(marker: IslandMarker) =
  ## Binds an island to its existing SSR DOM. If binding fails or mismatches,
  ## disposes partial work, clears the SSR nodes between markers, and remounts.
  if marker.rootElement == nil or marker.startComment == nil or marker.endComment == nil:
    return
  let factory = islandRegistry.getOrDefault(marker.id)
  if factory == nil:
    return

  let hydScope = newScope()
  var failed = false
  try:
    discard runInScope(hydScope, proc(): Node =
      runIslandFactory(factory, marker.props, marker.rootElement, true)
    )
  except CatchableError:
    failed = true
  if nexumHydrationMismatch:
    failed = true

  if failed:
    hydScope.dispose()
    stopHydration()
    nexumHydrationMismatch = false
    let parent = marker.startComment.parentNode
    if parent != nil:
      var curr = marker.startComment.nextSibling
      while curr != nil and curr != marker.endComment:
        let nxt = curr.nextSibling
        removeChild(curr.parentNode, curr)
        curr = nxt
      let mountScope = newScope()
      let fresh = runInScope(mountScope, proc(): Node =
        runIslandFactory(factory, marker.props, marker.rootElement, false)
      )
      if fresh != nil:
        insertBefore(parent, fresh, marker.endComment)

proc hydrateDocument*(root: Node = document) =
  ## Scans and hydrates all islands under `root` (defaults to the whole document).
  let islands = scanIslands(root)
  for im in islands:
    hydrateIsland(im)
