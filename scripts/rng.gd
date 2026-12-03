class_name DungeonRng
extends RefCounted
## Deterministic mulberry32 stream, bit-exact with the JavaScript original.
##
## All arithmetic is kept in the unsigned 32-bit range so the same seed gives
## the same sequence as `mulberry32()` in the three.js version.

const MASK32 := 0xFFFFFFFF

var _a: int


func _init(seed_value: int) -> void:
	_a = seed_value & MASK32


## 32-bit integer multiply (JavaScript Math.imul), result as unsigned 32-bit.
## Split into 16-bit halves so the product never overflows a 64-bit int.
static func imul(x: int, y: int) -> int:
	x &= MASK32
	y &= MASK32
	var lo := (x & 0xFFFF) * y
	var hi := (((x >> 16) * y) & 0xFFFF) << 16
	return (lo + hi) & MASK32


## JavaScript Math.round: halves round toward +infinity.
static func js_round(v: float) -> int:
	return int(floor(v + 0.5))


## Next float in [0, 1).
func raw() -> float:
	_a = (_a + 0x6D2B79F5) & MASK32
	var t := imul(_a ^ (_a >> 15), 1 | _a)
	t = ((t + imul(t ^ (t >> 7), 61 | t)) & MASK32) ^ t
	return float((t ^ (t >> 14)) & MASK32) / 4294967296.0


## Float in [a, b).
func f(a: float, b: float) -> float:
	return a + raw() * (b - a)


## Integer in [a, b] (inclusive), same formula as the original.
func i(a: int, b: int) -> int:
	return a + int(floor(raw() * float(b - a + 1)))


func pick(arr: Array):
	return arr[int(floor(raw() * arr.size()))]


func chance(p: float) -> bool:
	return raw() < p
