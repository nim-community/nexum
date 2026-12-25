version       = "0.2.0"
author        = "Nexum Contributors"
description   = "Compile-time reactive web framework for Nim with SSR & Islands"
license       = "AGPL-3.0"
srcDir        = "src"
bin           = @["nexum_cli"]

requires "nim >= 2.2.0"

task site, "Build the official site":
  exec "nim c -r --path:src src/nexum_cli.nim build"

task serve, "Serve the site locally for development":
  exec "nim c -r --path:src src/nexum_cli.nim serve"

task test, "Run C backend tests and Node-based JS runtime tests":
  for f in listFiles("tests"):
    if f.endsWith(".nim") and f.find("test_") >= 0 and not f.endsWith("test_csr_js.nim"):
      exec "nim c -r --hints:off " & f
  mkDir("nimcache")
  exec "nim js --hints:off --path:src -o:nimcache/nexum_test_csr.js tests/test_csr_js.nim"
  exec "node -r ./tests/node_dom.cjs nimcache/nexum_test_csr.js"
  rmFile("nimcache/nexum_test_csr.js")
