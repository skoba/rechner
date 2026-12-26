import Sanri.CaseStudies.OutpatientBloodTests

/-! sanri の `assess` は、答えが無いとき `none` だけを返す。
ここでは `none` の理由を列挙し、理由が無いことと答えがあることの同値を証明する。
これにより「答えも理由も返らない」状態が起こらない。 -/
namespace Rechner

open Sanri.CaseStudies.OutpatientBloodTests
open Sanri.MedicalFee

/-- 事実の不足。確かめれば答えが決まりうる。 -/
inductive Gap where
  | albuminMethod | creatinineMethod | monthHistory | dayHistory
  deriving DecidableEq, Repr

/-- モデルが扱う範囲の外にある。 -/
inductive Outside where
  | duplicateTest | notVenous | inpatient | underSix | notInsured | notCollected
  deriving DecidableEq, Repr

def gaps (c : Context) : List Gap :=
  (if c.albuminByModifiedBCP = none ∧ c.chemistry.any (·.item == .albumin) then [.albuminMethod] else []) ++
  (if c.creatinineByJaffe = none ∧ c.chemistry.any (·.item == .creatinine) then [.creatinineMethod] else []) ++
  (if c.earlierTestCategoriesThisMonth = none then [.monthHistory] else []) ++
  (if c.d400AlreadyChargedToday = none then [.dayHistory] else [])

def outside (c : Context) : List Outside :=
  (if c.chemistry.eraseDups ≠ c.chemistry then [.duplicateTest] else []) ++
  (if c.collection.item ≠ .venousBlood then [.notVenous] else []) ++
  (if c.collection.inpatient = true then [.inpatient] else []) ++
  (if c.collection.ageYears < 6 then [.underSix] else []) ++
  (if c.collection.insuranceMedicalInstitution = false then [.notInsured] else []) ++
  (if c.collection.performed = false then [.notCollected] else [])

private theorem ite_nil {p : Prop} [Decidable p] {a : α} :
    (if p then [a] else []) = [] ↔ ¬ p := by
  split <;> simp_all

private theorem eligible_isSome (c : Context) (i : ChemistryItem) :
    (eligible c i).isSome ↔
      (i = .albumin → c.albuminByModifiedBCP ≠ none) ∧
      (i = .creatinine → c.creatinineByJaffe ≠ none) := by
  cases i <;> simp [eligible, ChemistryItem.toBloodChemistry, BloodChemistry.Draw.eligible,
    Option.isSome_iff_ne_none]

private theorem filterM_isSome (f : α → Option Bool) (xs : List α) :
    (xs.filterM f).isSome ↔ ∀ x ∈ xs, (f x).isSome := by
  induction xs with
  | nil => exact ⟨fun _ => by simp, fun _ => rfl⟩
  | cons x rest ih =>
    cases hx : f x with
    | none => simp [Sanri.Logic.option_filterM_cons, hx]
    | some b =>
      cases hr : rest.filterM f <;> simp [hr] at ih <;>
        cases b <;> simp [Sanri.Logic.option_filterM_cons, hx, hr] <;> simpa using ih

private theorem chemistryItems_isSome (c : Context) :
    (chemistryItems c).isSome ↔ c.chemistry.eraseDups = c.chemistry ∧
      ∀ m ∈ c.chemistry, (eligible c m.item).isSome := by
  by_cases h : c.chemistry.eraseDups = c.chemistry <;>
    simp [chemistryItems, h, filterM_isSome]

private theorem judgmentPoints_isSome (count) (items) (earlier) :
    (judgmentPoints count items earlier).isSome := by
  simp [judgmentPoints, SpecimenJudgment.points, SpecimenJudgment.assess]

private theorem collectionPoints_isSome (c : SpecimenCollection.Context) (charged : Bool) :
    (collectionPoints c charged).isSome ↔ c.item = .venousBlood ∧ c.inpatient = false ∧
      6 ≤ c.ageYears ∧ c.insuranceMedicalInstitution = true ∧ c.performed = true := by
  by_cases hi : c.item = .venousBlood <;> by_cases ha : 6 ≤ c.ageYears <;>
    cases hn : c.inpatient <;> cases hm : c.insuranceMedicalInstitution <;>
    cases hp : c.performed <;>
    simp [collectionPoints, hi, ← Nat.not_le, ha, hn, hm, hp,
      SpecimenCollection.points, SpecimenCollection.assess]
  cases hs : c.duringSurgery <;> cases hc : c.commonProcedureClaimedSameDay <;>
    cases hb : c.bloodCircuitSampling <;> cases hd : c.dailyAlreadyClaimed <;> cases charged <;>
    simp [SpecimenCollection.notSeparateReason, SpecimenCollection.eligible,
      SpecimenCollection.isD400, SpecimenCollection.isDaily, SpecimenCollection.isSeries]

/-- 理由が一つも無いことと、sanri の計算が答えを返すことは同値である。 -/
theorem no_reason_iff_assessed (c : Context) :
    gaps c = [] ∧ outside c = [] ↔ ∃ b, assess c = some b := by
  have split : (∃ b, assess c = some b) ↔ (chemistryItems c).isSome ∧
      c.earlierTestCategoriesThisMonth ≠ none ∧ ∃ charged,
        c.d400AlreadyChargedToday = some charged ∧
        (collectionPoints c.collection charged).isSome := by
    cases hi : chemistryItems c <;> cases he : c.earlierTestCategoriesThisMonth <;>
      cases hd : c.d400AlreadyChargedToday <;> simp [assess, hi, he, hd]
    rename_i items earlier charged
    have hj := judgmentPoints_isSome c.bloodCount items earlier
    obtain ⟨p, hp⟩ := Option.isSome_iff_exists.mp hj
    cases hs : collectionPoints c.collection charged <;> simp [hp]
  rw [split, chemistryItems_isSome]
  simp only [eligible_isSome, collectionPoints_isSome, gaps, outside, List.append_eq_nil_iff,
    ite_nil, List.any_eq_true, beq_iff_eq]
  cases hd : c.d400AlreadyChargedToday <;> simp <;> grind

/-- 返した内訳は、sanri の出典付き規則をすべて満たす唯一の内訳である。 -/
theorem assessed_is_unique {c : Context} {b : Breakdown} (h : assess c = some b) :
    Sanri.Logic.Satisfies rules c b ∧ ∀ other, Sanri.Logic.Satisfies rules c other → other = b :=
  ⟨(assessed_iff c b).mpr h, fun _ ho =>
    Option.some.inj ((satisfies_implies_assessed ho).symm.trans h)⟩

end Rechner
