discard """
  matrix: "--mm:orc --exceptions:setjmp -d:release; --mm:orc --exceptions:setjmp -d:danger; --mm:arc --exceptions:setjmp -d:release; --mm:orc --exceptions:goto -d:release"
  output: '''
scopeLocal: 1000
temporary: 1000
sinkParam: 0 1000
innerWrite: 1000
'''
"""

# Under --exceptions:setjmp a scope with destructors is wrapped in a hidden
# try whose setjmp runs before the body's first write of the scope's locals.
# The cleanup reads them after the longjmp, so they must be volatile
# (C11 7.13.2.1p3); otherwise an optimised build keeps them in callee-saved
# registers, the longjmp restores the values they had at the setjmp, and the
# cleanup destroys nothing. A by-value sink parameter the body moves from is
# reset after the setjmp, so the cleanup reads its stale pre-move value and
# destroys what the body handed on: a double free.

type
  O = object
    pad: array[8, int]
  Obj = ref O
  E = object of CatchableError

var destroyed = 0
proc `=destroy`(x: O) = inc destroyed

var acc: int

proc raiser(n: int) {.noinline.} =
  if n >= 0: raise (ref E)(msg: "x")

proc scopeLocal(n: int) =
  let x = Obj()
  acc += x.pad[0]
  raiser(n)

proc borrow(x: Obj; n: int) {.noinline.} =
  acc += x.pad[0]
  raiser(n)

proc temporary(n: int) =
  borrow(Obj(), n)

var keep: seq[Obj]

proc sinkParam(x: sink Obj; n: int) =
  keep.add x
  raiser(n)

proc callSinkParam(n: int) =
  sinkParam(Obj(), n)

proc innerWrite(n: int) =
  var x: Obj
  for i in 0 .. 0:
    x = Obj()
    acc += x.pad[i]
    raiser(n)

proc run(name: string; f: proc (n: int) {.nimcall.}) =
  let d0 = destroyed
  for i in 0 ..< 1000:
    try: f(1)
    except E: discard
  echo name, ": ", destroyed - d0

run("scopeLocal", scopeLocal)
run("temporary", temporary)
block:
  # every object is owned by `keep`: none may be destroyed until it lets go
  let d0 = destroyed
  for i in 0 ..< 1000:
    try: callSinkParam(1)
    except E: discard
  let during = destroyed - d0
  keep.setLen 0
  echo "sinkParam: ", during, " ", destroyed - d0 - during
run("innerWrite", innerWrite)
