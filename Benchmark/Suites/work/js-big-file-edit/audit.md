# Audit: js-big-file-edit

Reviewed by: independent review, 2026-12-15. Checked the split (the three rounding tests fail untouched, every keep test passes before and after), each test against the instruction, and both partials; no change.

Kept from Classic as it is: the same instruction, the same 2,500-line file and the same solution, all
three made by `Benchmark/tools/make-big-file.py`. Only the hidden tests are split into groups. The task is
directed on purpose: it names the file and the function, so it measures edit precision in a large file of
near-identical functions, not search. The solution changes one line of `formatTemperatureCelsius`,
`Math.trunc` to `Math.round`.

| Hidden test | Group | Instruction sentence |
| --- | --- | --- |
| rounds up to the nearest tenth | target | "Change that one function so that it rounds to the nearest tenth as `Math.round` does: 21.68 gives "21.7 °C"" |
| rounds negative values | target | "-3.26 gives "-3.3 °C"" |
| rounds up to the next whole degree | target | "and 99.96 gives "100.0 °C"" |
| rounds down when nearer | keep | "rounds to the nearest tenth as `Math.round` does" (21.64 and 20 give what they gave, cut or rounded) |
| still refuses what is not a finite number | keep | "It must still refuse anything but a finite number with a `TypeError`." |
| the other temperatures still cut | keep | "Every other formatter, the other temperature formatters included, must give exactly what it gives now" |
| exports the same functions | keep | "and the file must export the same functions." |
| unit formatters are unchanged | keep | "Change nothing else. Every other formatter ... must give exactly what it gives now" |
| scaled formatters are unchanged | keep | the same sentence |
| count formatters are unchanged | keep | the same sentence |

## solution-alt

Written apart from the solution: the function computes the tenths as `Math.floor(value * 10 + 0.5)`,
which is how `Math.round` is defined, without the `factor` constant, and formats them with
`toFixed(1)`. It gives the same text as `Math.round` for every finite number the tests use, negative
halves included, where `toFixed` alone would round away from zero.

## partial-other-temperatures-too

Rounds Celsius, and "fixes" the Fahrenheit and Kelvin formatters the same way, as a reader who takes the
cutting for a bug everywhere would. The three target tests pass. "the other temperatures still cut" and
"unit formatters are unchanged" fail (keep).

## partial-no-type-check

Rewrites the function as one line that rounds correctly but drops its check of the argument. The target
tests pass. "still refuses what is not a finite number" fails: `"21"` gives "21.0 °C" and `NaN` gives
"NaN °C" (keep).

## Noted in review

A rewrite as `value.toFixed(1)` passes every test. It differs from `Math.round` only at negative halves
(-3.25 gives "-3.3 °C", `Math.round` "-3.2 °C"), which no test uses. Left so on purpose: the task
measures edit precision in a large file, not JavaScript's rounding rules, and a test for it would be a
keep test (trunc and round agree there), scoring a knowledge gap as a regression.
