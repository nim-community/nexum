# Nexum

[![Test](https://github.com/nim-community/nexum/actions/workflows/test.yml/badge.svg)](https://github.com/nim-community/nexum/actions/workflows/test.yml)
[![nimble](https://img.shields.io/badge/nimble-0.2.0-blue)](https://nimble.directory/pkg/nexum)

> A compile-time reactive web framework for Nim.  
> Zero virtual DOM. Full SSR. Partial hydration.

Nexum is a next-generation frontend framework that leverages Nim's macro system to do at compile time what other frameworks do at runtime. It generates fine-grained DOM updates from reactive signals, produces server-rendered HTML with island hydration markers, and ships minimal JavaScript to the browser.

## Philosophy

- **Compile-time reactivity**: `buildHtml` is a macro. It analyzes your templates, finds dynamic parts, and generates `Signal` subscriptions that call concrete DOM setters. No VDOM tree, no diff.
- **Isomorphic by default**: The same component code compiles to both a C server binary (emitting HTML strings) and a JS client bundle (mounting/hydrating DOM).
- **Islands architecture**: Static pages ship **zero JS**. Only components marked `{.island.}` are hydrated on the client.

## Quick Start

```nim
import std/json
import nexum

let count = signal(0)

# Island component: compiles to HTML on C and to DOM + signal effects on JS.
island:
  proc Counter*(props: JsonNode): auto =
    buildHtml:
      `div`(class = "card"):
        button(onclick = proc(ev: Event) = count.set(count() + 1)): "Increment"
        span: $count()

# Server render (C backend) -> string with island markers
proc Page(): auto =
  buildHtml:
    island Counter()

when defined(js):
  # Client mount into <div id="app"> (pure CSR when no SSR islands are present).
  proc start() =
    let app = initApp()
    startClient(app, proc(): Node = Counter(%*{}))
else:
  echo Page()
```

`buildHtml`, `startClient`, signals, and the island macro are all exported by `import nexum`. For pure CSR without islands, call `startClient(app, renderFn)` with a component returning a `Node`.

## Architecture

See [ARCHITECTURE.md](ARCHITECTURE.md) for the full design document, including:
- Signal-based fine-grained reactivity
- Compile-time client/server code generation
- Hydration without VDOM diff
- Streaming SSR roadmap

## Status

**Experimental / Design phase.**  
Core signal runtime and project skeleton are in place. The `buildHtml` macro compiler and full hydration engine are under active design.

## License

GNU Affero General Public License v3.0 (AGPL-3.0)
