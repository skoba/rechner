# rechner

*Rechner* is German for "calculator"; the Japanese word for a claim, *rezeputo*, also comes from
German (*Rezept*).

A small billing calculator for Japanese outpatient care, derived from the
[sanri](https://github.com/skoba/sanri) logical model. It reads one JSON request per line on
standard input and writes one JSON result per line on standard output.

日本語版は [README.ja.md](README.ja.md) です。

It is a separate process on purpose. An EHR can run without it, and an EHR that uses it only needs
to produce the JSON described in [docs/protocol.md](docs/protocol.md).

## What it covers

One patient, one institution, one outpatient day: a complete blood count, eight blood chemistry
tests and venous blood collection, for patients aged six and over, with service dates in
October 2026. Everything else is answered with `unsupported`. This is research software; it does
not replace a claims system or make billing decisions.

## What it answers

| `status` | Meaning |
|---|---|
| `determined` | Points, breakdown, and the clauses behind each part |
| `undetermined` | Facts are missing; `missing` names them |
| `unsupported` | Outside the covered scope; `reasons` says why |
| `invalid` | The request is malformed |

Missing facts are never replaced by defaults. An absent history is not treated as "zero claims".

## What is proved

- `assessed_is_unique`: a returned breakdown satisfies every sourced rule in sanri, and no other
  breakdown does.
- `no_reason_iff_assessed`: sanri's calculation has an answer exactly when no reason is listed, so
  the evaluation never ends with neither an answer nor a reason.

The proofs cover the Lean model. They do not cover the JSON decoding, which is tested, or whether
the clauses were transcribed correctly from the official text.

## Use

```sh
lake build
lake test
echo '{"schema":"rechner.request/0.1", ...}' | .lake/build/bin/rechner
```

Official fee schedules and master files are not included and must not be committed.

## License

Copyright (C) 2026 skoba. The code and documents in this repository are provided under the
[GNU General Public License v3.0](LICENSE), the same as sanri, from which this engine is derived.

The license does not extend to the official fee schedules, master files and notices, or to data
converted or extracted from them. Those belong to their respective owners.
