## Nexum Macros — @component and @island decorators.

import std/macros

# ---------------------------------------------------------------------------
# @component
# ---------------------------------------------------------------------------

macro component*(p: untyped): untyped =
  ## Marks a proc as a Nexum component.
  ## Wraps the body in a fresh Scope so that effects and cleanups
  ## are isolated per component instance.
  expectKind(p, nnkProcDef)
  result = p
  let body = p[^1]
  if body.kind == nnkEmpty:
    return
  # Wrap body in runInScope(newScope())
  let wrapped = newCall(
    ident"runInScope",
    newCall(ident"newScope"),
    newProc(body = body, procType = nnkLambda)
  )
  result[^1] = newStmtList(wrapped)

# ---------------------------------------------------------------------------
# @island
# ---------------------------------------------------------------------------

macro island*(p: untyped): untyped =
  ## Marks a proc as an interactive island.
  ## On the client, registers a hydration factory so that
  ## hydrateDocument() can attach signal bindings to the SSR'd DOM.
  var procDef = p
  if p.kind == nnkStmtList and p.len == 1:
    procDef = p[0]
  expectKind(procDef, nnkProcDef)

  # Define the proc normally
  result = newStmtList()
  result.add(procDef)

  when defined(js):
    let nameNode = procDef[0]
    let name = if nameNode.kind == nnkPostfix: $nameNode[1] else: $nameNode
    # Factory builds the island component with `props` and returns its root Node.
    # hydrateIsland wraps the call in startHydration/stopHydration when binding
    # existing SSR DOM, or calls it directly when remounting after a mismatch.
    let factory = newProc(
      params = @[ident"Node",
        newIdentDefs(ident"props", ident"JsonNode"),
        newIdentDefs(ident"root", ident"Element")],
      body = newStmtList(
        newCall(ident(name), ident"props")
      ),
      procType = nnkLambda
    )
    let regCall = newCall(ident"registerIsland", newLit(name), factory)
    result.add(regCall)
