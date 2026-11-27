# Patch 0010: `macros.getCheckOptions` reads the check options the compiler
# recorded on a routine's symbol (`PSym.options`). What a source scan cannot
# place is the point: a routine a macro or a template produces inside a push
# region carries that region's options with no pragma written near it.
#
#   nim c -r tests/get_check_options.nim        # prints ok
#   nim c -r --overflowChecks:off tests/get_check_options.nim
import std/macros

doAssert defined(nimHasGetCheckOptions)

macro opts(p: typed): untyped =
  ## The options of the routine symbol `p`.
  newLit(getCheckOptions(p))

macro optsOfDef(p: typed): untyped =
  ## The options of a routine definition (the `getImpl` shape a walker holds).
  newLit(getCheckOptions(p.getImpl))

macro optsOfCallee(call: typed): untyped =
  ## The options of the routine a call resolves to: a generic's instance.
  newLit(getCheckOptions(call[0]))

macro optsOfLambda(lam: typed): untyped =
  ## The options of a lambda, given as its definition (an `nkLambda`).
  var n = lam
  while n.kind in {nnkHiddenStdConv, nnkStmtListExpr}: n = n[^1]
  newLit(getCheckOptions(n))

macro emit(name: untyped): untyped =
  ## Defined outside every push region; its product is declared where it is
  ## expanded, under that place's options.
  result = quote do:
    proc `name`(a, b: int): int = a + b

template gen(name: untyped) =
  proc name(a, b: int): int = a + b

proc plain(a, b: int): int = a + b
proc genericClean[T](a, b: T): T = a + b

{.push overflowChecks: off.}
proc pushed(a, b: int): int = a + b
emit(fromMacro)
gen(fromTemplate)
proc genericPushed[T](a, b: T): T = a + b
macro emitInside(name: untyped): untyped =
  result = quote do:
    proc `name`(a, b: int): int = a + b
{.pop.}

emitInside(fromMacroAfterPop)

{.push.}
{.rangeChecks: off.}          # the statement form, in force to the pop
proc stmtOff(a: int): int = a
{.pop.}

{.push checks: off.}
proc allOff(a, b: int): int = a + b
{.pop.}

proc afterPop(a, b: int): int = a + b

# Each member, one at a time: flip exactly one option in a push region and
# require that exactly that member differs from the baseline. This pins the
# RoutineCheck order against the `order` array in vmops.nim end to end. A
# member is flipped off when the baseline has it on and on when it is off
# (nanChecks and infChecks default off).
{.push objChecks: off.}
proc flipObj(a: int): int = a
{.pop.}
{.push fieldChecks: off.}
proc flipField(a: int): int = a
{.pop.}
{.push rangeChecks: off.}
proc flipRange(a: int): int = a
{.pop.}
{.push boundChecks: off.}
proc flipBounds(a: int): int = a
{.pop.}
{.push overflowChecks: off.}
proc flipOverflow(a: int): int = a
{.pop.}
{.push nanChecks: on.}
proc flipNaN(a: int): int = a
{.pop.}
{.push infChecks: on.}
proc flipInf(a: int): int = a
{.pop.}
{.push staticBoundChecks: on.}
proc flipStaticBounds(a: int): int = a
{.pop.}
{.push styleChecks: off.}
proc flipStyle(a: int): int = a
{.pop.}
{.push assertions: off.}
proc flipAssert(a: int): int = a
{.pop.}

# The per-routine forms. On 2.2.10 neither `proc f() {.overflowChecks: off.}`
# (header) nor a bare `{.overflowChecks: off.}` statement inside a body
# compiles ("invalid pragma"), so neither can be recorded. The form that does
# compile inside a body is push/pop; it is the routine's own statement, not
# part of its recorded options (documented on getCheckOptions): the routine
# keeps the options in force at its declaration.
proc bodyPush(a, b: int): int =
  {.push overflowChecks: off.}
  result = a + b
  {.pop.}


# A push around one routine, with `checks: off`, then restored.
{.push checks: off.}
proc onlyThis(a, b: int): int = a + b
{.pop.}
proc nextOne(a, b: int): int = a + b

# Generic instantiated under a different push region than its declaration.
proc genericDecl[T](a, b: T): T = a + b       # declared with overflow on
{.push overflowChecks: off.}
discard genericDecl(1, 2)                      # instantiated with it off
{.pop.}

proc host(): int =
  {.push fieldChecks: off.}
  proc inner(a: int): int = a
  {.pop.}
  proc innerAfter(a: int): int = a
  doAssert opts(inner) == opts(host) - {rcFieldCheck}
  doAssert opts(innerAfter) == opts(host)
  inner(1) + innerAfter(1)

let base = opts(plain)
doAssert base == opts(afterPop)
doAssert base == optsOfDef(plain)
doAssert rcOverflowCheck in base, "run this test with overflow checks on"
doAssert rcRangeCheck in base and rcFieldCheck in base and rcBoundsCheck in base

doAssert opts(pushed) == base - {rcOverflowCheck}
doAssert optsOfDef(pushed) == base - {rcOverflowCheck}
doAssert opts(fromMacro) == base - {rcOverflowCheck}, $opts(fromMacro)
doAssert opts(fromTemplate) == base - {rcOverflowCheck}, $opts(fromTemplate)
doAssert opts(fromMacroAfterPop) == base, $opts(fromMacroAfterPop)
doAssert opts(stmtOff) == base - {rcRangeCheck}, $opts(stmtOff)
doAssert opts(allOff) * {rcObjCheck, rcFieldCheck, rcRangeCheck, rcBoundsCheck,
                         rcOverflowCheck, rcNaNCheck, rcInfCheck,
                         rcStaticBoundsCheck, rcStyleCheck, rcAssert} == {},
         $opts(allOff)

# A lambda is a routine definition whose name is its anonymous symbol.
doAssert optsOfLambda(proc(a: int): int = a + 1) == base
{.push overflowChecks: off.}
doAssert optsOfLambda(proc(a: int): int = a + 1) == base - {rcOverflowCheck}
{.pop.}

# A generic's instance takes the options of its declaration, not of the call.
{.push boundChecks: off.}
doAssert optsOfCallee(genericClean(1, 2)) == base
{.pop.}
doAssert optsOfCallee(genericPushed(1, 2)) == base - {rcOverflowCheck}

# A macro's own symbol is read too (where it was declared); a template has no
# options of its own and is refused.
doAssert opts(emitInside) == base - {rcOverflowCheck}
doAssert not compiles(opts(gen))

let flips = [(opts(flipObj), rcObjCheck), (opts(flipField), rcFieldCheck),
             (opts(flipRange), rcRangeCheck), (opts(flipBounds), rcBoundsCheck),
             (opts(flipOverflow), rcOverflowCheck), (opts(flipNaN), rcNaNCheck),
             (opts(flipInf), rcInfCheck),
             (opts(flipStaticBounds), rcStaticBoundsCheck),
             (opts(flipStyle), rcStyleCheck), (opts(flipAssert), rcAssert)]
for (got, member) in flips:
  doAssert (got - base) + (base - got) == {member},
           $member & ": differs by " & $((got - base) + (base - got))

# Push inside a body: not recorded on the routine.
doAssert opts(bodyPush) == base, $opts(bodyPush)
# push checks: off around a single routine, and restored after it.
doAssert opts(onlyThis) * {rcObjCheck, rcFieldCheck, rcRangeCheck,
                           rcBoundsCheck, rcOverflowCheck, rcAssert} == {}
doAssert opts(nextOne) == base
# Generic: the instance reports the declaration's options, not the push
# region it was instantiated under.
{.push overflowChecks: off.}
doAssert optsOfCallee(genericDecl(1'i8, 2'i8)) == base,
         $optsOfCallee(genericDecl(1'i8, 2'i8))
{.pop.}

doAssert host() == 2
doAssert not compiles(opts(42))

echo "ok"
