# 要求と結果の JSON（0.1）

この形は電子カルテと算定エンジンの境目です。0.x の間は変わることがあります。

## 要求

```json
{
  "schema": "rechner.request/0.1",
  "id": "visit-1",
  "serviceDate": "2026-10-22",
  "patient": {"ageYears": 40},
  "setting": {"kind": "outpatient", "insuredCare": true, "noOtherBundling": true},
  "tests": [
    {"id": "t0", "code": "cbc", "draw": 1},
    {"id": "t1", "code": "bun", "draw": 1},
    {"id": "t2", "code": "creatinine", "draw": 1, "method": "enzymatic"},
    {"id": "t3", "code": "ast", "draw": 1},
    {"id": "t4", "code": "alt", "draw": 1},
    {"id": "t5", "code": "totalProtein", "draw": 1},
    {"id": "t6", "code": "albumin", "draw": 1, "method": "modifiedBCP"},
    {"id": "t7", "code": "gammaGT", "draw": 1},
    {"id": "t8", "code": "uricAcid", "draw": 1}
  ],
  "collection": {"kind": "venous", "fromCircuit": false, "duringSurgery": false, "sharedProcedureClaimed": false},
  "history": {"from": "2026-10-01", "to": "2026-10-22", "judgments": [], "venousCollectionClaimed": []}
}
```

| 項目 | 内容 |
|---|---|
| `id` | 任意。結果にそのまま返す |
| `serviceDate` | 診療日。2026-10 だけに対応する |
| `patient.ageYears` | 診療日の満年齢 |
| `setting.kind` | `outpatient` だけに対応する |
| `setting.insuredCare` | 保険診療か |
| `setting.noOtherBundling` | ほかの包括、加算、委託が関わらないことを確かめたか |
| `tests[]` | その日に実施した検査。`draw` は採血の行為を区別する番号で、採血管の番号ではない |
| `tests[].code` | `cbc` `bun` `creatinine` `ast` `alt` `totalProtein` `albumin` `gammaGT` `uricAcid` |
| `tests[].method` | `creatinine` は `enzymatic` `jaffe` `other`、`albumin` は `modifiedBCP` `bcg` `other`。この 2 つには必須 |
| `collection.kind` | `venous` だけに対応する |
| `collection.fromCircuit` | 血液回路から採ったか |
| `collection.duringSurgery` | 手術に当たって採ったか |
| `collection.sharedProcedureClaimed` | 同じ日に、処置の部にもある共通の項目を処置として算定するか |
| `history.from` / `history.to` | 同じ患者、同じ保険医療機関の履歴を、もれなく確認した期間 |
| `history.judgments[]` | 判断料の区分と、その月に初めて実施した日 |
| `history.venousCollectionClaimed` | 静脈採血の採取料を算定した日 |

書かれていない事実は不足として扱い、既定値で補いません。知らない項目名は書き誤りとみなして拒みます。

- 当月の判断料を決めるには、月初から診療日の前日までの確認が要ります（`history.month`）。
- 当日の採取料を決めるには、診療日当日の確認が要ります（`history.day`）。
- 履歴が 0 件のときは、空の配列を明示します。
- 判断料の履歴は、算定した日ではなく実施した日で渡します。診療日と同じ日付は、当日の実施とみなします。

## 結果

```json
{
  "basis": {"ruleDate": "2026-10-22", "sanri": "1e93851519e492ca583b2862781b6b0c1c935d7c"},
  "excluded": [],
  "id": "visit-1",
  "lines": [{"part": "bloodCount", "points": 21, "rules": ["primary/D005/item/5", "notice/D005/paragraph/4"]}, {"part": "chemistry", "points": 99, "rules": ["unclassified/outpatient-chemistry-composition", "notice/D007/paragraph/4"]}, {"part": "judgment", "points": 269, "rules": ["unclassified/outpatient-judgment-composition", "notice/D026/paragraph/2"]}, {"part": "collection", "points": 40, "rules": ["unclassified/outpatient-collection-composition"]}],
  "schema": "rechner.result/0.1",
  "sources": {"notice/D005/paragraph/4": {"document": "保医発0305第6号・別添1", "edition": "2026-10-07訂正後", "location": "PDF338頁 D005(4)", "url": "https://www.mhlw.go.jp/content/12400000/001757385.pdf"}},
  "status": "determined",
  "total": 429
}
```

上の例の `sources` は、紙面のため 1 件だけにしています。

- `lines[].rules` は sanri の規則の ID で、`sources` に文書、版、位置、URL があります。
- `excluded` は、実施したが算定から外れた検査です。
- `basis.sanri` は使った sanri のコミット、`basis.ruleDate` は規則を照合した診療日です。

| `reasons[].code` | 意味 |
|---|---|
| `serviceDate` | 規則を確認していない診療日 |
| `ageUnderSix` | 6 歳未満 |
| `notOutpatient` / `notInsuredCare` / `otherBundling` | 前提の外 |
| `collectionKind` | 静脈以外の採取 |
| `unknownTest` | 扱っていない検査。`detail` にコード |
| `duplicateTest` | 同じ採血での同じ検査の反復、または血算の反復 |
| `mixedMethods` | 同じ検査を違う測定法で行った |
| `noChargeableTest` | 算定できる検査が残らない |
