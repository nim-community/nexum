import nexum
import std/unittest

suite "Signals":
  test "basic get/set":
    let s = signal(42)
    check s() == 42
    s.set(100)
    check s() == 100

  test "effect tracks signal":
    let s = signal(1)
    var called = 0
    createEffect(proc() =
      discard s()
      inc called
    )
    check called == 1
    s.set(2)
    check called == 2

  test "memo caches computed value":
    let s = signal(5)
    let m = memo(proc(): int = s() * 2)
    check m() == 10
    s.set(7)
    check m() == 14

  test "untrack prevents dependency registration":
    let s = signal(1)
    var called = 0
    createEffect(proc() =
      discard untrack(proc(): int = s())
      inc called
    )
    check called == 1
    s.set(2)
    check called == 1 # effect should not rerun

  test "batch queues updates":
    let a = signal(1)
    let b = signal(2)
    var called = 0
    createEffect(proc() =
      discard a()
      discard b()
      inc called
    )
    check called == 1
    batch(proc() =
      a.set(10)
      b.set(20)
    )
    check called == 2 # should only run once after batch

  test "onCleanup registers cleanup":
    var cleaned = false
    createEffect(proc() =
      onCleanup(proc() =
        cleaned = true
      )
    )
    check cleaned == false

  test "effect re-tracks conditional dependencies":
    let useA = signal(true)
    let a = signal(1)
    let b = signal(10)
    var runs = 0
    createEffect(proc() =
      if useA():
        discard a()
      else:
        discard b()
      inc runs
    )
    check runs == 1
    b.set(11)
    check runs == 1
    useA.set(false)
    check runs == 2
    a.set(2)
    check runs == 2
    b.set(12)
    check runs == 3

  test "re-running outer effect disposes nested effects":
    let outerSig = signal(true)
    let innerSig = signal(0)
    var innerRuns = 0
    var innerCleanups = 0
    createEffect(proc() =
      if outerSig():
        createEffect(proc() =
          onCleanup(proc() = inc innerCleanups)
          discard innerSig()
          inc innerRuns
        )
    )
    check innerRuns == 1
    outerSig.set(false)
    check innerCleanups == 1
    innerSig.set(1)
    check innerRuns == 1  # old nested effect was disposed; none replaced it
