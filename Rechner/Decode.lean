import Lean.Data.Json
import Sanri.History
import Rechner.Diagnose

/-! JSON の要求を sanri の `Context` に直す。
書かれていない事実を既定値で補わない。足りない事実（`missing`）と扱えない理由（`reasons`）を
途中で止まらずに集める。形の誤りは `Except` のエラーにする。 -/
namespace Rechner

open Lean
open Sanri.CaseStudies.OutpatientBloodTests
open Sanri.MedicalFee
open Sanri.History (Date)

structure Reason where
  code : String
  detail : Option String := none

structure Findings where
  missing : Array String := #[]
  reasons : Array Reason := #[]

structure Test where
  id : String
  code : String
  draw : Nat
  /-- `none` は血算。 -/
  item : Option ChemistryItem

structure Request where
  id : Option String
  tests : Array Test
  context : Context

abbrev Decode := StateT Findings (Except String)

def missing (fact : String) : Decode Unit :=
  modify fun s => { s with missing := s.missing.push fact }

def outOfScope (code : String) (detail : Option String := none) : Decode Unit :=
  modify fun s => { s with reasons := s.reasons.push ⟨code, detail⟩ }

/-- 項目名の書き誤りを「事実の不足」と取り違えないよう、知らない項目を拒む。 -/
def object (path : String) (allowed : List String) (json : Json) : Except String Json := do
  let fields ← (json.getObj?).mapError fun _ => s!"{path}: オブジェクトではない"
  for (key, _) in fields.toList do
    unless allowed.contains key do throw s!"{path}: 知らない項目 {key}"
  return json

/-- 項目が無いか null なら `none`、形が違えばエラー。 -/
def field? (α : Type) [FromJson α] (json : Json) (path key : String) : Except String (Option α) :=
  match json.getObjVal? key with
  | .error _ | .ok .null => return none
  | .ok value => (some <$> (fromJson? value : Except String α)).mapError
      fun _ => s!"{path}{key}: 値の形が違う"

def required (α : Type) [FromJson α] (json : Json) (path key : String) : Except String α := do
  let some value ← field? α json path key | throw s!"{path}{key}: 必須の項目が無い"
  return value

/-- 事実が無ければ不足として記録し、評価には使わない仮の値で続ける。 -/
def fact (α : Type) [FromJson α] (json : Json) (path key : String) (placeholder : α) :
    Decode α := do
  match ← field? α json path key with
  | some value => return value
  | none => missing (path ++ key); return placeholder

def child (json : Json) (key : String) (allowed : List String) : Except String Json := do
  match json.getObjVal? key with
  | .error _ | .ok .null => return Json.mkObj []
  | .ok value => object key allowed value

def parseDate (path text : String) : Except String Date := do
  let digits (s : String) (n : Nat) : Option Nat :=
    if s.length == n && s.all Char.isDigit then s.toNat? else none
  let date := match text.splitOn "-" with
    | [y, m, d] => do Date.ofParts (← digits y 4) (← digits m 2) (← digits d 2)
    | _ => none
  let some date := date | throw s!"{path}: 日付ではない {text}"
  return date

/-- 採血例の規則を確認した診療日。sanri の基準日 2026-10-22 と同じ通知が有効な月に限る。 -/
def supportedDate (date : Date) : Bool := date.year == 2026 && date.month.index.val == 9

def categoryNames : List (String × SpecimenJudgment.Category) :=
  [("urineFecal", .urineFecal), ("geneticChromosomal", .geneticChromosomal),
   ("hematological", .hematological), ("biochemicalI", .biochemicalI),
   ("biochemicalII", .biochemicalII), ("immunological", .immunological),
   ("microbiological", .microbiological)]

def itemNames : List (String × ChemistryItem) :=
  [("bun", .bun), ("creatinine", .creatinine), ("ast", .ast), ("alt", .alt),
   ("totalProtein", .totalProtein), ("albumin", .albumin), ("gammaGT", .gammaGT),
   ("uricAcid", .uricAcid)]

/-- 検査と、測定法から分かる事実（アルブミンの改良BCP法、クレアチニンのヤッフェ法）。 -/
structure Tests where
  tests : Array Test := #[]
  albuminByModifiedBCP : Option Bool := none
  creatinineByJaffe : Option Bool := none

def decodeTests (json : Json) : Decode Tests := do
  let mut result : Tests := {}
  let mut ids : List String := []
  for entry in ← required (Array Json) json "" "tests" do
    let entry ← object "tests[]" ["id", "code", "draw", "method"] entry
    let id ← required String entry "tests[]." "id"
    let path := s!"tests[{id}]."
    if ids.contains id then throw s!"tests: id の重複 {id}"
    ids := id :: ids
    let code ← required String entry path "code"
    let draw ← fact Nat entry path "draw" 0
    let method ← field? String entry path "method"
    let item := itemNames.lookup code
    if code != "cbc" && item.isNone then
      outOfScope "unknownTest" code
      continue
    let duplicate := result.tests.any fun t =>
      t.code == code && (code == "cbc" || t.draw == draw)
    if duplicate then outOfScope "duplicateTest" id
    result := { result with tests := result.tests.push ⟨id, code, draw, item⟩ }
    let known ← match item, method with
      | some .albumin, none | some .creatinine, none => do missing (path ++ "method"); pure none
      | some .albumin, some "modifiedBCP" => pure (some true)
      | some .albumin, some "bcg" | some .albumin, some "other" => pure (some false)
      | some .creatinine, some "jaffe" => pure (some true)
      | some .creatinine, some "enzymatic" | some .creatinine, some "other" => pure (some false)
      | some .albumin, some m | some .creatinine, some m => throw s!"{path}method: 知らない測定法 {m}"
      | _, _ => pure none
    if let some value := known then
      let merge (old : Option Bool) : Decode (Option Bool) := do
        if old == some (!value) then outOfScope "mixedMethods" code
        return some value
      if item == some .albumin then
        result := { result with albuminByModifiedBCP := ← merge result.albuminByModifiedBCP }
      else
        result := { result with creatinineByJaffe := ← merge result.creatinineByJaffe }
  return result

/-- 同じ患者・同じ保険医療機関の履歴。`from`〜`to` は、もれなく確認した期間を表す。 -/
def decodeHistory (json : Json) (day : Date) :
    Decode (Option (List SpecimenJudgment.Category) × Option Bool) := do
  let history ← child json "history" ["from", "to", "judgments", "venousCollectionClaimed"]
  let date (key : String) : Except String (Option Date) := do
    match ← field? String history "history." key with
    | none => return none
    | some text => some <$> parseDate s!"history.{key}" text
  let first ← date "from"
  let last ← date "to"
  if let (some a, some b) := (first, last) then
    if b.key < a.key then throw "history: to が from より前"
  -- `key` は日順の符号。月初は日の部分が 0 になる。
  let monthStart := day.key - day.day.val
  let covers (a b : Nat) : Bool := match first, last with
    | some x, some y => x.key ≤ a && b ≤ y.key
    | _, _ => false
  let judgments ← field? (Array Json) history "history." "judgments"
  let mut earlier : List SpecimenJudgment.Category := []
  for entry in judgments.getD #[] do
    let entry ← object "history.judgments[]" ["category", "firstPerformed"] entry
    let name ← required String entry "history.judgments[]." "category"
    let some category := categoryNames.lookup name
      | throw s!"history.judgments[]: 知らない区分 {name}"
    let performed ← parseDate "history.judgments[].firstPerformed"
      (← required String entry "history.judgments[]." "firstPerformed")
    if monthStart ≤ performed.key && performed.key < day.key then earlier := category :: earlier
  let claimed ← field? (Array String) history "history." "venousCollectionClaimed"
  let claimedDates : Array Date ←
    ((claimed.getD #[]).mapM (parseDate "history.venousCollectionClaimed") : Except String _)
  let monthKnown := judgments.isSome && covers monthStart (max monthStart (day.key - 1))
  let dayKnown := claimed.isSome && covers day.key day.key
  unless monthKnown do missing "history.month"
  unless dayKnown do missing "history.day"
  return (if monthKnown then some earlier else none,
    if dayKnown then some (claimedDates.any (·.key == day.key)) else none)

def decode (json : Json) : Decode Request := do
  let json ← object "$" ["schema", "id", "serviceDate", "patient", "setting", "tests",
    "collection", "history"] json
  let schema ← required String json "" "schema"
  unless schema == "rechner.request/0.1" do throw s!"schema: 知らない版 {schema}"
  let id ← field? String json "" "id"
  let day ← parseDate "serviceDate" (← required String json "" "serviceDate")
  unless supportedDate day do outOfScope "serviceDate"
  let patient ← child json "patient" ["ageYears"]
  let age ← fact Nat patient "patient." "ageYears" 20
  if age < 6 then outOfScope "ageUnderSix"
  let setting ← child json "setting" ["kind", "insuredCare", "noOtherBundling"]
  unless (← fact String setting "setting." "kind" "outpatient") == "outpatient" do
    outOfScope "notOutpatient"
  unless ← fact Bool setting "setting." "insuredCare" true do outOfScope "notInsuredCare"
  unless ← fact Bool setting "setting." "noOtherBundling" true do outOfScope "otherBundling"
  let tests ← decodeTests json
  let collection ← child json "collection"
    ["kind", "fromCircuit", "duringSurgery", "sharedProcedureClaimed"]
  unless (← fact String collection "collection." "kind" "venous") == "venous" do
    outOfScope "collectionKind"
  let circuit ← fact Bool collection "collection." "fromCircuit" false
  let surgery ← fact Bool collection "collection." "duringSurgery" false
  let shared ← fact Bool collection "collection." "sharedProcedureClaimed" false
  let (earlier, charged) ← decodeHistory json day
  return {
    id, tests := tests.tests
    context := {
      bloodCount := if tests.tests.any (·.item.isNone) then
        [.redCells, .whiteCells, .hemoglobin, .hematocrit, .platelets] else []
      chemistry := tests.tests.toList.filterMap fun t => t.item.map (⟨t.draw, ·⟩)
      albuminByModifiedBCP := tests.albuminByModifiedBCP
      creatinineByJaffe := tests.creatinineByJaffe
      earlierTestCategoriesThisMonth := earlier
      d400AlreadyChargedToday := charged
      collection := {
        item := .venousBlood, ageYears := age, bloodCircuitSampling := circuit
        duringSurgery := surgery, commonProcedureClaimedSameDay := shared } } }

end Rechner
