## Nexum Compiler — Server Codegen: IR → fast string builder.
##
## Generates code like:
##   ctx.write("<div class=\"x\">")
##   ctx.writeEscaped($count())
##   ctx.write("</div>")

import std/macros
import parser, analyzer

## HTML void elements: no children, no closing tag (HTML5 spec).
const voidElements* = ["area", "base", "br", "col", "embed", "hr", "img",
                       "input", "link", "meta", "param", "source", "track", "wbr"]

proc isVoidTag*(tag: string): bool =
  for v in voidElements:
    if tag == v: return true
  false

proc genNode(ir: IrNode; stmts: var seq[NimNode]) =
  case ir.kind
  of nkElement:
    stmts.add(newCall(
      newDotExpr(ident"ctx", ident"write"),
      newLit("<" & ir.tag)
    ))
    for at in ir.attrs:
      if at.name == "key":
        continue
      case at.kind
      of avStatic:
        stmts.add(newCall(
          newDotExpr(ident"ctx", ident"write"),
          newLit(" " & at.name & "=\"" & at.sval & "\"")
        ))
      of avDynamic:
        stmts.add(newCall(
          newDotExpr(ident"ctx", ident"write"),
          newLit(" " & at.name & "=\"")
        ))
        stmts.add(newCall(
          newDotExpr(ident"ctx", ident"writeEscaped"),
          newCall(ident"$", at.dval)
        ))
        stmts.add(newCall(
          newDotExpr(ident"ctx", ident"write"),
          newLit("\"")
        ))
      of avEvent:
        # Events are client-only; skip on server
        discard
    let isVoid = isVoidTag(ir.tag)
    stmts.add(newCall(
      newDotExpr(ident"ctx", ident"write"),
      newLit(">")
    ))
    if not isVoid:
      for ch in ir.children:
        genNode(ch, stmts)
      stmts.add(newCall(
        newDotExpr(ident"ctx", ident"write"),
        newLit("</" & ir.tag & ">")
      ))

  of nkText:
    if ir.textExpr != nil:
      stmts.add(newCall(
        newDotExpr(ident"ctx", ident"writeText"),
        newCall(ident"$", ir.textExpr)
      ))
    else:
      stmts.add(newCall(
        newDotExpr(ident"ctx", ident"write"),
        newLit(ir.textStatic)
      ))

  of nkExpr:
    stmts.add(newCall(
      newDotExpr(ident"ctx", ident"writeText"),
      newCall(ident"$", ir.expr)
    ))

  of nkStmt:
    stmts.add(ir.expr)

  of nkComponent:
    stmts.add(newCall(
      newDotExpr(ident"ctx", ident"write"),
      stripKeyArgs(ir.compProps)
    ))

  of nkIsland:
    var tableConstr = newTree(nnkTableConstr)
    for (key, val) in ir.islandProps:
      if key == "key":
        continue
      tableConstr.add(newTree(nnkExprColonExpr, newLit(key), val))
    var propsExpr: NimNode
    if tableConstr.len > 0:
      propsExpr = newCall(ident"%*", tableConstr)
    else:
      propsExpr = newCall(ident"newJObject")
    stmts.add(newCall(
      newDotExpr(ident"ctx", ident"writeIslandStart"),
      newLit(ir.compType),
      propsExpr
    ))
    stmts.add(newCall(
      newDotExpr(ident"ctx", ident"write"),
      newCall(ident(ir.compType), propsExpr)
    ))
    stmts.add(newCall(
      newDotExpr(ident"ctx", ident"writeIslandEnd"),
      newLit(ir.compType)
    ))

  of nkFragment:
    if ir.fragmentChildren.len == 0:
      stmts.add(newCall(newDotExpr(ident"ctx", ident"write"), newLit"<!--fragment-->"))
    else:
      for ch in ir.fragmentChildren:
        genNode(ch, stmts)

  of nkIf:
    stmts.add(newCall(newDotExpr(ident"ctx", ident"write"), newLit"<!--nexum:if-->"))
    var ifStmt = newTree(nnkIfStmt)
    for branch in ir.ifBranches:
      var branchStmts: seq[NimNode] = @[]
      for ch in branch.body:
        genNode(ch, branchStmts)
      ifStmt.add(newTree(nnkElifBranch, branch.cond, newStmtList(branchStmts)))
    if ir.ifElse.len > 0:
      var elseStmts: seq[NimNode] = @[]
      for ch in ir.ifElse:
        genNode(ch, elseStmts)
      ifStmt.add(newTree(nnkElse, newStmtList(elseStmts)))
    stmts.add(ifStmt)
    stmts.add(newCall(newDotExpr(ident"ctx", ident"write"), newLit"<!--/nexum:if-->"))

  of nkFor:
    stmts.add(newCall(newDotExpr(ident"ctx", ident"write"), newLit"<!--nexum:for-->"))
    var forBodyStmts: seq[NimNode] = @[]
    for ch in ir.forBody:
      genNode(ch, forBodyStmts)
    var forNode = newNimNode(nnkForStmt)
    for v in ir.forVars:
      forNode.add(v)
    forNode.add(ir.forIterable)
    forNode.add(newStmtList(forBodyStmts))
    stmts.add(forNode)
    stmts.add(newCall(newDotExpr(ident"ctx", ident"write"), newLit"<!--/nexum:for-->"))

  of nkCase:
    stmts.add(newCall(newDotExpr(ident"ctx", ident"write"), newLit"<!--nexum:case-->"))
    var caseStmt = newTree(nnkCaseStmt, ir.caseDisc)
    for branch in ir.caseBranches:
      if branch.values.len == 0:
        var elseStmts: seq[NimNode] = @[]
        for ch in branch.body:
          genNode(ch, elseStmts)
        caseStmt.add(newTree(nnkElse, newStmtList(elseStmts)))
      else:
        var ofBranch = newTree(nnkOfBranch)
        for v in branch.values:
          ofBranch.add(v)
        var branchStmts: seq[NimNode] = @[]
        for ch in branch.body:
          genNode(ch, branchStmts)
        ofBranch.add(newStmtList(branchStmts))
        caseStmt.add(ofBranch)
    stmts.add(caseStmt)
    stmts.add(newCall(newDotExpr(ident"ctx", ident"write"), newLit"<!--/nexum:case-->"))

proc genServer*(ir: IrNode; analysis: TemplateAnalysis): NimNode =
  ## Returns a Nim AST block that writes HTML into a `ctx: RenderContext`.
  var stmts: seq[NimNode] = @[]
  genNode(ir, stmts)
  result = newStmtList()
  for s in stmts:
    result.add(s)
