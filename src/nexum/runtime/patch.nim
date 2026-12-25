## Nexum Runtime — Patch / Mount: attaching components to DOM nodes.
##
## Unlike VDOM diff, this is a one-time structural walk to bind
## compiled component shapes to real DOM.

when not defined(js):
  {.error: "patch.nim targets JS only".}

import dom, ../core/signals, ../core/scope

type
  MountPoint* = ref object
    root*: Node
    scope*: Scope

proc mount*(target: Element; builder: proc(): Node): MountPoint =
  ## Replaces target contents with a freshly built DOM subtree.
  target.innerHTML = ""
  let root = builder()
  target.appendChild(root)
  MountPoint(root: root)

proc unmount*(mp: MountPoint) =
  if mp.root != nil and mp.root.parentNode != nil:
    mp.root.parentNode.removeChild(mp.root)
  if mp.scope != nil:
    mp.scope.dispose()
  mp.root = nil
  mp.scope = nil

# ---------------------------------------------------------------------------
# Keyed list reconciliation (used by `for` loops with a `key` attribute)
# ---------------------------------------------------------------------------

type
  ItemBuilder* = proc(targetParent: Node; owner: Effect) {.closure.}
  KeyedItemRange* = object
    key*: string
    first*: Node   ## item start comment
    last*: Node    ## item end comment
    owner*: Effect ## detached effect owner keeping row effects alive across list re-runs

proc removeItemRange(r: KeyedItemRange) =
  var n = r.first
  while n != nil:
    let nxt = n.nextSibling
    let parent = n.parentNode
    let isLast = (n == r.last)
    if parent != nil:
      dom.removeChild(parent, n)
    if isLast:
      break
    n = nxt

proc collectItemRange(r: KeyedItemRange): seq[Node] =
  result = @[]
  var n = r.first
  while n != nil:
    result.add(n)
    if n == r.last:
      break
    n = n.nextSibling

proc patchKeyedChildren*(
  startMarker: Node;
  endMarker: Node;
  newKeys: seq[string];
  renderItem: proc(index: int; targetParent: Node; owner: Effect) {.closure.};
  ranges: var seq[KeyedItemRange]) =
  ## Reconciles DOM children between `startMarker` and `endMarker` against `newKeys`.
  ## Matching items keep their DOM nodes and inner effect owners; new items are
  ## rendered via `renderItem`; removed items have their owners and nodes disposed.
  let parent = startMarker.parentNode
  if parent == nil:
    return

  var used = newSeq[bool](ranges.len)
  var matched = newSeq[int](newKeys.len)
  for i in 0 ..< newKeys.len:
    matched[i] = -1
    for j in 0 ..< ranges.len:
      if not used[j] and ranges[j].key == newKeys[i]:
        matched[i] = j
        used[j] = true
        break

  if ranges.len == 0:
    # Initial CSR build or first update after hydration: clear existing SSR block nodes.
    var n = startMarker.nextSibling
    while n != nil and n != endMarker:
      let nxt = n.nextSibling
      dom.removeChild(parent, n)
      n = nxt
  else:
    for j in 0 ..< ranges.len:
      if not used[j]:
        disposeEffectOwner(ranges[j].owner)
        removeItemRange(ranges[j])

  var nextRanges: seq[KeyedItemRange] = @[]
  var cursor: Node = startMarker
  for i in 0 ..< newKeys.len:
    let refNode = cursor.nextSibling
    if matched[i] >= 0:
      let r = ranges[matched[i]]
      let nodesInRange = collectItemRange(r)
      # Skip move entirely if this range is already immediately after cursor.
      if nodesInRange.len == 0 or nodesInRange[0] != refNode:
        for n in nodesInRange:
          dom.insertBefore(parent, n, refNode)
      cursor = r.last
      nextRanges.add(r)
    else:
      let frag = dom.createDocumentFragment(document)
      let sA = dom.createComment(document, cstring"item")
      let eA = dom.createComment(document, cstring"/item")
      dom.appendChild(frag, sA)
      let owner = Effect()
      renderItem(i, frag, owner)
      dom.appendChild(frag, eA)
      dom.insertBefore(parent, frag, refNode)
      cursor = eA
      nextRanges.add(KeyedItemRange(key: newKeys[i], first: sA, last: eA, owner: owner))

  ranges = nextRanges
