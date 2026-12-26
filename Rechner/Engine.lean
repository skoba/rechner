import Rechner.Decode

/-! 要求を評価し、結果を JSON にする。 -/
namespace Rechner

open Lean
open Sanri.Logic (SourceRef)
open Sanri.CaseStudies.OutpatientBloodTests
open Sanri.MedicalFee

/-- 依存している sanri のコミット。`lake-manifest.json` と一致することをテストで見る。 -/
def sanriRevision := "1e93851519e492ca583b2862781b6b0c1c935d7c"

/-- 規則を照合した sanri の基準診療日。 -/
def ruleDate := "2026-10-22"

def bloodCountRules := ["primary/D005/item/5", "notice/D005/paragraph/4"]
def chemistryRules := ["unclassified/outpatient-chemistry-composition", "notice/D007/paragraph/4"]
def judgmentRules := ["unclassified/outpatient-judgment-composition", "notice/D026/paragraph/2"]
def collectionRules := ["unclassified/outpatient-collection-composition"]

/-- 結果で引く条項と出典。sanri の規則から取り、ここに出典を書き写さない。 -/
def sources : List (String × SourceRef) :=
  rules.map (fun r => (r.id, r.source)) ++
    BloodChemistry.eligibilityRules.map (fun r => (r.id, r.source))

/-- 採血例の規則はすべて、いずれかの内訳の根拠として示される。 -/
example : (rules.map (·.id)).all
    (bloodCountRules ++ chemistryRules ++ judgmentRules ++ collectionRules).contains = true := by
  decide

structure Excluded where
  test : Test
  reason : String
  rules : List String

/-- 測定法の要件で算定から外れた検査。 -/
def excluded (r : Request) : List Excluded :=
  r.tests.toList.filterMap fun t => do
    let item ← t.item
    guard (eligible r.context item == some false)
    match item with
    | .creatinine => some ⟨t, "creatinineByJaffe", ["notice/D007/paragraph/4"]⟩
    | _ => some ⟨t, "albuminMethodNotListed", ["primary/D007/item/1"]⟩

inductive Outcome where
  | determined (breakdown : Breakdown) (excluded : List Excluded)
  | undetermined (missing : Array String)
  | unsupported (reasons : Array Reason) (missing : Array String)

def Gap.fact : Gap → String
  | .albuminMethod => "albumin.method"
  | .creatinineMethod => "creatinine.method"
  | .monthHistory => "history.month"
  | .dayHistory => "history.day"

def Outside.code : Outside → String
  | .duplicateTest => "duplicateTest"
  | .notVenous => "collectionKind"
  | .inpatient => "notOutpatient"
  | .underSix => "ageUnderSix"
  | .notInsured => "notInsuredCare"
  | .notCollected => "notCollected"

/-- 復号で見つかった理由を先に返し、残りを sanri の評価に渡す。 -/
def evaluate (r : Request) (found : Findings) : Outcome :=
  let out := excluded r
  if !found.reasons.isEmpty then .unsupported found.reasons found.missing
  else if out.length == r.tests.size then .unsupported #[⟨"noChargeableTest", none⟩] found.missing
  else if !found.missing.isEmpty then .undetermined found.missing
  else match assess r.context with
    | some breakdown => .determined breakdown out
    | none =>
      -- `no_reason_iff_assessed` により、次の二つが同時に空になることはない。
      let reasons := (outside r.context).map fun o => (⟨o.code, none⟩ : Reason)
      if reasons.isEmpty then .undetermined ((gaps r.context).map Gap.fact).toArray
      else .unsupported reasons.toArray #[]

private def encodeSource (s : SourceRef) : Json := Json.mkObj <|
  [("document", toJson s.identifier), ("edition", toJson s.edition),
   ("location", toJson s.location)] ++ (s.url.map fun u => ("url", toJson u)).toList

private def encodeMissing (facts : Array String) : Json :=
  .arr (facts.map fun f => Json.mkObj [("fact", toJson f)])

private def encodeReason (r : Reason) : Json := Json.mkObj <|
  ("code", toJson r.code) :: (r.detail.map fun d => ("detail", toJson d)).toList

private def encodeOutcome : Outcome → List (String × Json)
  | .determined b out =>
    let line (part : String) (points : Nat) (ids : List String) : Json :=
      Json.mkObj [("part", toJson part), ("points", toJson points), ("rules", toJson ids)]
    let used := bloodCountRules ++ chemistryRules ++ judgmentRules ++ collectionRules ++
      out.flatMap (·.rules)
    [("status", toJson "determined"), ("total", toJson b.total),
     ("lines", .arr #[line "bloodCount" b.count bloodCountRules,
       line "chemistry" b.chemistry chemistryRules, line "judgment" b.judgment judgmentRules,
       line "collection" b.collection collectionRules]),
     ("excluded", .arr (out.map fun e => Json.mkObj
       [("id", toJson e.test.id), ("code", toJson e.test.code), ("reason", toJson e.reason),
        ("rules", toJson e.rules)]).toArray),
     ("sources", Json.mkObj (used.eraseDups.filterMap fun id =>
       (sources.lookup id).map fun s => (id, encodeSource s)))]
  | .undetermined facts => [("status", toJson "undetermined"), ("missing", encodeMissing facts)]
  | .unsupported reasons facts =>
    [("status", toJson "unsupported"), ("reasons", .arr (reasons.map encodeReason))] ++
      if facts.isEmpty then [] else [("missing", encodeMissing facts)]

/-- 1件の要求（JSON の文字列）に答える。どの入力にも必ず `status` を返す。 -/
def respond (line : String) : Json :=
  let result := do
    let json ← Json.parse line
    let (request, found) ← (decode json).run {}
    return (request.id, encodeOutcome (evaluate request found))
  let (id, fields) := match result with
    | .ok (id, fields) => (id, fields)
    | .error message => (none, [("status", toJson "invalid"), ("message", toJson message)])
  Json.mkObj <| [("schema", toJson "rechner.result/0.1"), ("basis", Json.mkObj
    [("sanri", toJson sanriRevision), ("ruleDate", toJson ruleDate)])] ++
    (id.map fun i => ("id", toJson i)).toList ++ fields

end Rechner
