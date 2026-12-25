## Nexum Compiler — Client Codegen: IR → DOM + Signal effects.
##
## Generates code like:
##   let n0 = document.createElement("div")
##   let n1 = document.createTextNode("")
##   n0.appendChild(n1)
##   createEffect(proc() = n1.textContent = $count())

import std/[macros, strutils]
import parser, analyzer

type
  ClientGenState* = object
    varCounter*: int

proc nextVar(s: var ClientGenState; prefix = "n"): string =
  result = prefix & $s.varCounter
  inc s.varCounter

proc genNode(ir: IrNode; state: var ClientGenState; parentVar: string;
             stmts: var seq[NimNode]): string

proc appendToParent(parentVar, childVar: string): NimNode =
  newCall(newDotExpr(ident(parentVar), ident"appendChild"), ident(childVar))

proc createDomCall(methName: string; args: openArray[NimNode]): NimNode =
  newCall(newDotExpr(ident"document", ident(methName)), args)

proc makeLoopNode(loopVars: seq[NimNode]; iterable: NimNode; bodyStmts: seq[NimNode]): NimNode =
  result = newNimNode(nnkForStmt)
  for v in loopVars:
    result.add(v)
  result.add(iterable)
  result.add(newStmtList(bodyStmts))

proc makeForNode(ir: IrNode; bodyStmts: seq[NimNode]): NimNode =
  result = makeLoopNode(ir.forVars, ir.forIterable, bodyStmts)



proc findKeyInCall(node: NimNode): NimNode =
  if node == nil: return nil
  for i in 1 ..< node.len:
    let arg = node[i]
    if arg.kind == nnkExprEqExpr and arg.len >= 2 and $arg[0] == "key":
      return arg[1]
  result = nil

proc findBodyKeyExpr(nodes: seq[IrNode]): NimNode =
  for ir in nodes:
    case ir.kind
    of nkElement:
      for at in ir.attrs:
        if at.name == "key":
          if at.kind == avStatic:
            return newLit(at.sval)
          elif at.kind == avDynamic:
            return at.dval
    of nkComponent, nkIsland:
      let k = findKeyInCall(ir.compProps)
      if k != nil: return k
    of nkFragment:
      let k = findBodyKeyExpr(ir.fragmentChildren)
      if k != nil: return k
    else:
      discard
  result = nil

proc buildIfStmt(ir: IrNode; state: var ClientGenState; targetParent: string): NimNode =
  var ifStmt = newTree(nnkIfStmt)
  for branch in ir.ifBranches:
    var branchStmts: seq[NimNode] = @[]
    for ch in branch.body:
      discard genNode(ch, state, targetParent, branchStmts)
    ifStmt.add(newTree(nnkElifBranch, branch.cond, newStmtList(branchStmts)))
  if ir.ifElse.len > 0:
    var elseStmts: seq[NimNode] = @[]
    for ch in ir.ifElse:
      discard genNode(ch, state, targetParent, elseStmts)
    ifStmt.add(newTree(nnkElse, newStmtList(elseStmts)))
  result = ifStmt

proc buildCaseStmt(ir: IrNode; state: var ClientGenState; targetParent: string): NimNode =
  var caseStmt = newTree(nnkCaseStmt, ir.caseDisc)
  for branch in ir.caseBranches:
    var branchStmts: seq[NimNode] = @[]
    for ch in branch.body:
      discard genNode(ch, state, targetParent, branchStmts)
    if branch.values.len == 0:
      caseStmt.add(newTree(nnkElse, newStmtList(branchStmts)))
    else:
      var ofBranch = newTree(nnkOfBranch)
      for v in branch.values:
        ofBranch.add(v)
      ofBranch.add(newStmtList(branchStmts))
      caseStmt.add(ofBranch)
  result = caseStmt

proc buildForStmt(ir: IrNode; state: var ClientGenState; targetParent: string): NimNode =
  var forBodyStmts: seq[NimNode] = @[]
  for ch in ir.forBody:
    discard genNode(ch, state, targetParent, forBodyStmts)
  result = makeForNode(ir, forBodyStmts)

proc buildByKind(ir: IrNode; kind: NodeKind; state: var ClientGenState; targetParent: string): NimNode =
  case kind
  of nkIf: result = buildIfStmt(ir, state, targetParent)
  of nkCase: result = buildCaseStmt(ir, state, targetParent)
  of nkFor: result = buildForStmt(ir, state, targetParent)
  else: result = newStmtList()

proc nimHasLoopControl(n: NimNode): bool =
  case n.kind
  of nnkBreakStmt, nnkContinueStmt:
    return true
  of nnkForStmt, nnkWhileStmt, nnkProcDef, nnkLambda, nnkFuncDef,
     nnkMethodDef, nnkIteratorDef, nnkTemplateDef, nnkMacroDef:
    return false
  else:
    for ch in n:
      if nimHasLoopControl(ch):
        return true
  false

proc irHasLoopControl(nodes: seq[IrNode]): bool =
  for ir in nodes:
    case ir.kind
    of nkStmt:
      if nimHasLoopControl(ir.expr): return true
    of nkIf:
      for b in ir.ifBranches:
        if irHasLoopControl(b.body): return true
      if irHasLoopControl(ir.ifElse): return true
    of nkCase:
      for b in ir.caseBranches:
        if irHasLoopControl(b.body): return true
    of nkFragment:
      if irHasLoopControl(ir.fragmentChildren): return true
    of nkElement:
      if irHasLoopControl(ir.children): return true
    else:
      discard
  false

proc hasFreeLoopControl(ir: IrNode; kind: NodeKind): bool =
  case kind
  of nkIf:
    for b in ir.ifBranches:
      if irHasLoopControl(b.body): return true
    return irHasLoopControl(ir.ifElse)
  of nkCase:
    for b in ir.caseBranches:
      if irHasLoopControl(b.body): return true
  else:
    discard
  false

proc kindText(kind: NodeKind): string =
  case kind
  of nkIf: "if"
  of nkCase: "case"
  else: "for"

proc genReactiveBlock(startText, endText: string; parentVar: string;
                      ir: IrNode; kind: NodeKind;
                      state: var ClientGenState; stmts: var seq[NimNode]): string =
  ## Emits paired comment anchors around a signal-driven block.
  ## Initial hydration binds existing SSR nodes; later runs replace the range.
  let startVar = state.nextVar("startA")
  let endVar = state.nextVar("endA")
  let fragVar = state.nextVar("frag")
  let currVar = state.nextVar("curr")
  let nxtVar = state.nextVar("nxt")

  # Generate bind statements before CSR statements so variable names are deterministic.
  let bindStmt = buildByKind(ir, kind, state, parentVar)
  let buildStmt = buildByKind(ir, kind, state, fragVar)

  stmts.add(newLetStmt(ident(startVar), createDomCall("createComment", [newLit(startText)])))
  stmts.add(appendToParent(parentVar, startVar))
  stmts.add(newVarStmt(ident(endVar), newCall(ident"Node", newNilLit())))

  let cleanupStmt = newStmtList(
    newVarStmt(ident(currVar), newDotExpr(ident(startVar), ident"nextSibling")),
    newTree(nnkWhileStmt,
      newTree(nnkInfix, ident"and",
        newTree(nnkInfix, ident"!=", ident(currVar), newNilLit()),
        newTree(nnkInfix, ident"!=", ident(currVar), ident(endVar))
      ),
      newStmtList(
        newLetStmt(ident(nxtVar), newDotExpr(ident(currVar), ident"nextSibling")),
        newCall(ident"removeChild", newDotExpr(ident(currVar), ident"parentNode"), ident(currVar)),
        newAssignment(ident(currVar), ident(nxtVar))
      )
    )
  )

  let elseBody = newStmtList(
    cleanupStmt,
    newLetStmt(ident(fragVar), createDomCall("createDocumentFragment", [])),
    buildStmt,
    newCall(ident"insertBefore",
      newDotExpr(ident(startVar), ident"parentNode"), ident(fragVar), ident(endVar))
  )

  let effectBody = newStmtList(
    newTree(nnkIfStmt,
      newTree(nnkElifBranch, ident"nexumHydrating", newStmtList(bindStmt)),
      newTree(nnkElse, elseBody))
  )

  stmts.add(newCall(ident"createEffect", newProc(body = effectBody, procType = nnkLambda)))

  stmts.add(newAssignment(ident(endVar), createDomCall("createComment", [newLit(endText)])))
  stmts.add(appendToParent(parentVar, endVar))
  result = startVar

proc genControlFlow(ir: IrNode; state: var ClientGenState; parentVar: string;
                    stmts: var seq[NimNode]; startText, endText: string;
                    kind: NodeKind): string =
  if parentVar == "":
    let fragVar = state.nextVar("rootFrag")
    stmts.add(newLetStmt(ident(fragVar), createDomCall("createDocumentFragment", [])))
    discard genNode(ir, state, fragVar, stmts)
    return fragVar

  if hasFreeLoopControl(ir, kind):
    # Preserve break/continue targeting an enclosing template loop.
    let markerVar = state.nextVar("anchor")
    stmts.add(newLetStmt(ident(markerVar), createDomCall("createComment", [newLit(kindText(kind))])))
    stmts.add(appendToParent(parentVar, markerVar))
    stmts.add(buildByKind(ir, kind, state, parentVar))
    return markerVar

  result = genReactiveBlock(startText, endText, parentVar, ir, kind, state, stmts)

proc substituteIdents(n: NimNode; names, replacements: seq[string]): NimNode =
  if n.kind == nnkIdent:
    let s = $n
    for i in 0 ..< names.len:
      if s == names[i]:
        return ident(replacements[i])
    return n
  result = copyNimNode(n)
  for i, ch in n:
    # Skip field selectors (`x.field`) and keyword argument labels (`name = v`).
    if (n.kind == nnkDotExpr and i == 1) or (n.kind == nnkExprEqExpr and i == 0):
      result.add(ch)
    else:
      result.add(substituteIdents(ch, names, replacements))

proc addUntypedVar(stmts: var seq[NimNode]; name: string; typ: NimNode) =
  stmts.add(newTree(nnkVarSection, newTree(nnkIdentDefs, ident(name), typ, newEmptyNode())))

proc genKeyedFor(ir: IrNode; keyExpr: NimNode; state: var ClientGenState;
                 parentVar: string; stmts: var seq[NimNode]): string =
  let startVar = state.nextVar("startA")
  let endVar = state.nextVar("endA")
  let rangesVar = state.nextVar("keyedRanges")
  let loopDataVar = state.nextVar("loopData")
  let newKeysVar = state.nextVar("newKeys")
  let buildersVar = state.nextVar("builders")
  let idxVar = state.nextVar("itemIdx")
  let targetVar = state.nextVar("itemTarget")
  let ownerVar = state.nextVar("itemOwner")
  let factoryVar = state.nextVar("makeBuilder")

  # Hydration binds the initial SSR block via existing queue-aware DOM creation.
  let bindStmt = buildForStmt(ir, state, parentVar)

  # Factory proc takes each loop variable by value (fresh frame per call) and
  # references fresh parameter identifiers substituted into generated item code,
  # avoiding shared loop-variable capture slots. New items render under their own
  # effect owner (`owner`) so reused rows keep live inner bindings across re-runs.
  var itemBodyStmts: seq[NimNode] = @[]
  for ch in ir.forBody:
    discard genNode(ch, state, targetVar, itemBodyStmts)

  var origNames: seq[string] = @[]
  var paramNames: seq[string] = @[]
  var factoryParams: seq[NimNode] = @[ident"ItemBuilder"]
  var factoryArgs: seq[NimNode] = @[]
  for i, lv in ir.forVars:
    origNames.add($lv)
    let pName = state.nextVar("loopParam")
    paramNames.add(pName)
    factoryParams.add(newIdentDefs(ident(pName), ident"auto"))
    factoryArgs.add(ident($lv))

  let substitutedBody = substituteIdents(newStmtList(itemBodyStmts), origNames, paramNames)
  let builderLambda = newProc(
    params = @[newEmptyNode(),
      newIdentDefs(ident(targetVar), ident"Node"),
      newIdentDefs(ident(ownerVar), ident"Effect")],
    body = newStmtList(
      newCall(ident"runInEffectOwner", ident(ownerVar),
        newProc(body = newStmtList(substitutedBody), procType = nnkLambda))
    ),
    procType = nnkLambda
  )

  let factoryProc = newProc(name = ident(factoryVar), params = factoryParams,
    body = newStmtList(builderLambda), procType = nnkProcDef)

  let callBuilder = newCall(newTree(nnkBracketExpr, ident(buildersVar), ident(idxVar)),
    ident(targetVar), ident(ownerVar))
  let renderLambda = newProc(
    params = @[newEmptyNode(),
      newIdentDefs(ident(idxVar), ident"int"),
      newIdentDefs(ident(targetVar), ident"Node"),
      newIdentDefs(ident(ownerVar), ident"Effect")],
    body = newStmtList(callBuilder),
    procType = nnkLambda
  )

  let loopBody = @[
    newCall(newDotExpr(ident(newKeysVar), ident"add"), newCall(ident"$", keyExpr)),
    newCall(newDotExpr(ident(buildersVar), ident"add"),
      newCall(ident(factoryVar), factoryArgs))
  ]

  var csrStmts: seq[NimNode] = @[
    newLetStmt(ident(loopDataVar), ir.forIterable),
    factoryProc
  ]
  addUntypedVar(csrStmts, newKeysVar, newTree(nnkBracketExpr, ident"seq", ident"string"))
  addUntypedVar(csrStmts, buildersVar, newTree(nnkBracketExpr, ident"seq", ident"ItemBuilder"))
  csrStmts.add(makeLoopNode(ir.forVars, ident(loopDataVar), loopBody))
  csrStmts.add(newCall(ident"patchKeyedChildren",
    ident(startVar), ident(endVar), ident(newKeysVar), renderLambda, ident(rangesVar)))

  let effectBody = newStmtList(
    newTree(nnkIfStmt,
      newTree(nnkElifBranch, ident"nexumHydrating", newStmtList(bindStmt)),
      newTree(nnkElse, newStmtList(csrStmts)))
  )

  stmts.add(newLetStmt(ident(startVar), createDomCall("createComment", [newLit("nexum:for")])))
  stmts.add(appendToParent(parentVar, startVar))
  addUntypedVar(stmts, endVar, ident"Node")
  addUntypedVar(stmts, rangesVar, newTree(nnkBracketExpr, ident"seq", ident"KeyedItemRange"))
  stmts.add(newCall(ident"createEffect", newProc(body = effectBody, procType = nnkLambda)))

  stmts.add(newAssignment(ident(endVar), createDomCall("createComment", [newLit("/nexum:for")])))
  stmts.add(appendToParent(parentVar, endVar))
  result = startVar

proc genNode(ir: IrNode; state: var ClientGenState; parentVar: string;
             stmts: var seq[NimNode]): string =
  case ir.kind
  of nkElement:
    let varName = state.nextVar()
    if ir.isSvg:
      stmts.add(newLetStmt(
        ident(varName),
        createDomCall("createElementNS", [newLit("http://www.w3.org/2000/svg"), newLit(ir.tag)])
      ))
    else:
      stmts.add(newLetStmt(
        ident(varName),
        createDomCall("createElement", [newLit(ir.tag)])
      ))

    for at in ir.attrs:
      if at.name == "key":
        continue
      case at.kind
      of avStatic:
        stmts.add(newCall(
          newDotExpr(ident(varName), ident"setAttr"),
          newLit(at.name), newLit(at.sval)
        ))
      of avDynamic:
        let effectBody = newStmtList(
          newCall(ident"applyAttr", ident(varName), newLit(at.name), at.dval)
        )
        stmts.add(newCall(
          ident"createEffect",
          newProc(body = effectBody, procType = nnkLambda)
        ))
      of avEvent:
        var evName = at.name
        if evName.startsWith("on") and evName.len > 2:
          evName = evName[2..^1]
        stmts.add(newCall(
          newDotExpr(ident(varName), ident"addEventListener"),
          newLit(evName), at.handler
        ))

    for ch in ir.children:
      discard genNode(ch, state, varName, stmts)

    if parentVar != "":
      stmts.add(appendToParent(parentVar, varName))
    result = varName

  of nkText:
    let varName = state.nextVar()
    if ir.textExpr != nil:
      stmts.add(newLetStmt(
        ident(varName),
        createDomCall("createTextNode", [newLit""])
      ))
      let effectBody = newStmtList(
        newAssignment(
          newDotExpr(ident(varName), ident"textContent"),
          newCall(ident"cstring", newCall(ident"$", ir.textExpr))
        )
      )
      stmts.add(newCall(
        ident"createEffect",
        newProc(body = effectBody, procType = nnkLambda)
      ))
    else:
      stmts.add(newLetStmt(
        ident(varName),
        createDomCall("createTextNode", [newLit(ir.textStatic)])
      ))
    if parentVar != "":
      stmts.add(appendToParent(parentVar, varName))
    result = varName

  of nkExpr:
    let varName = state.nextVar()
    stmts.add(newLetStmt(ident(varName), ir.expr))
    if parentVar != "":
      stmts.add(newCall(ident"appendValue", ident(parentVar), ident(varName)))
    result = varName

  of nkStmt:
    stmts.add(ir.expr)
    result = ""

  of nkComponent:
    let varName = state.nextVar()
    stmts.add(newLetStmt(ident(varName), stripKeyArgs(ir.compProps)))
    if parentVar != "":
      stmts.add(appendToParent(parentVar, varName))
    result = varName

  of nkIsland:
    var propsJson: NimNode
    var tableConstr = newTree(nnkTableConstr)
    for (key, val) in ir.islandProps:
      if key == "key":
        continue
      tableConstr.add(newTree(nnkExprColonExpr, newLit(key), val))
    if tableConstr.len > 0:
      propsJson = newCall(ident"%*", tableConstr)
    else:
      propsJson = newCall(ident"newJObject")
    let varName = state.nextVar()
    let compCall = newCall(ident(ir.compType), propsJson)
    stmts.add(newLetStmt(ident(varName), compCall))
    if parentVar != "":
      stmts.add(appendToParent(parentVar, varName))
    result = varName

  of nkFragment:
    if ir.fragmentChildren.len == 0:
      let varName = state.nextVar()
      stmts.add(newLetStmt(ident(varName), createDomCall("createComment", [newLit"fragment"])))
      if parentVar != "":
        stmts.add(appendToParent(parentVar, varName))
      result = varName
    elif ir.fragmentChildren.len == 1:
      result = genNode(ir.fragmentChildren[0], state, parentVar, stmts)
    else:
      if parentVar != "":
        result = ""
        for ch in ir.fragmentChildren:
          let childVar = genNode(ch, state, parentVar, stmts)
          if result.len == 0 and childVar.len > 0:
            result = childVar
      else:
        let fragVar = state.nextVar("frag")
        stmts.add(newLetStmt(ident(fragVar), createDomCall("createDocumentFragment", [])))
        for ch in ir.fragmentChildren:
          discard genNode(ch, state, fragVar, stmts)
        result = fragVar

  of nkIf:
    result = genControlFlow(ir, state, parentVar, stmts,
      "nexum:if", "/nexum:if", nkIf)

  of nkFor:
    let keyExpr = findBodyKeyExpr(ir.forBody)
    if keyExpr != nil and parentVar != "":
      result = genKeyedFor(ir, keyExpr, state, parentVar, stmts)
    else:
      result = genControlFlow(ir, state, parentVar, stmts,
        "nexum:for", "/nexum:for", nkFor)

  of nkCase:
    result = genControlFlow(ir, state, parentVar, stmts,
      "nexum:case", "/nexum:case", nkCase)

proc genClient*(ir: IrNode; analysis: TemplateAnalysis): NimNode =
  ## Returns a Nim AST block that builds the DOM and wires signals.
  var state = ClientGenState()
  var stmts: seq[NimNode] = @[]
  let rootVar = genNode(ir, state, "", stmts)
  result = newStmtList()
  for s in stmts:
    result.add(s)
  result.add(ident(rootVar))
