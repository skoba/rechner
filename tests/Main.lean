import Rechner
open Lean

/-! `tests/cases/*.json` の `request` をエンジンに渡し、`expect` に書いた項目がすべて一致するかを見る。
`expect` に無い項目は比べない。配列は長さと順序も比べる。 -/

partial def mismatch (path : String) (expected actual : Json) : List String :=
  match expected, actual with
  | .obj fields, _ => fields.toList.flatMap fun (key, value) =>
      match actual.getObjVal? key with
      | .ok found => mismatch s!"{path}.{key}" value found
      | .error _ => [s!"{path}.{key}: 項目が無い"]
  | .arr xs, .arr ys =>
      if xs.size != ys.size then [s!"{path}: 長さ {ys.size}（期待 {xs.size}） {actual.compress}"]
      else (xs.toList.zip ys.toList).zipIdx.flatMap fun ((x, y), i) => mismatch s!"{path}[{i}]" x y
  | _, _ => if expected == actual then [] else
      [s!"{path}: {actual.compress}（期待 {expected.compress}）"]

/-- 結果に書く sanri の版が、実際にビルドした版と一致するか。 -/
def revisionMatches : IO Bool := do
  let manifest ← IO.ofExcept (Json.parse (← IO.FS.readFile "lake-manifest.json"))
  let packages := ((manifest.getObjValD "packages").getArr?).toOption.getD #[]
  return packages.any fun p =>
    p.getObjValD "name" == "sanri" && p.getObjValD "rev" == Json.str Rechner.sanriRevision

def main : IO UInt32 := do
  let mut failed := 0
  unless ← revisionMatches do
    IO.println "FAIL sanriRevision が lake-manifest.json と違う"
    failed := 1
  let mut total := 0
  for entry in (← System.FilePath.readDir "tests/cases").qsort (·.fileName < ·.fileName) do
    let some cases := (Json.parse (← IO.FS.readFile entry.path)).toOption.bind (·.getArr?.toOption)
      | IO.println s!"{entry.fileName}: 読めない"; return 1
    for case in cases do
      total := total + 1
      let name := (case.getObjValAs? String "name").toOption.getD "?"
      let line := match case.getObjVal? "raw" with
        | .ok (.str raw) => raw
        | _ => (case.getObjValD "request").compress
      let problems := mismatch "$" (case.getObjValD "expect") (Rechner.respond line)
      unless problems.isEmpty do
        failed := failed + 1
        IO.println s!"FAIL {name}"
        for p in problems do IO.println s!"  {p}"
  IO.println s!"{total} 件を実行、失敗 {failed}"
  return if failed == 0 && total > 0 then 0 else 1
