# Evidence-based reviews

Use the checked release candidate. An independent reviewer starts from the [regression cases](cases.json) and the artifacts. A human assesses the recorded interactions at their normal viewing size. Both identify a specific observation, file and line, film timestamp or test result for each score.

| Role | Criterion | 2 · Meets | 1 · Needs revision | 0 · Fails |
|---|---|---|---|---|
| Independent | claims | Every differentiating claim maps to current release behavior or a dated primary source. | One claim is ambiguous or tied to a different version. | A tested result contradicts a published claim. |
| Independent | privacy | Redaction, temporary OCR and copied payloads have direct evidence. Original and export behavior are explained accurately. | A relevant path lacks evidence. | A redacted export exposes original pixels, text, or another representation. |
| Independent | workflow | An end-to-end fixture demonstrates search, copy, edit or multi-paste in the stated order. | The fixture omits an important action or destination. | A demonstrated task produces the wrong output. |
| Human | legibility | The selection, controls and resulting text can be identified at normal desktop and mobile sizes. | One interaction needs close inspection or explanation. | The essential action cannot be identified. |
| Human | outcome | The viewer can name the task and what changed after watching once. | The result is visible but its connection to the action is unclear. | The result is absent, misleading, or disconnected from the advertised behavior. |

Any score below 2 returns **revise**. Reviewers should name the smallest correction and include the evidence that would resolve it. A technical pass cannot fill a human or independent rating. A missing review stays pending. The operator authorizes distribution separately.

Store reviews under `.build/evals/`. Supply the full candidate hash reported by the runner. In each role's section, record the reviewer identity and one object per criterion with an integer score and specific evidence. For example, the following is an unfilled template. Fill in the completed role before submitting. Omit a role that has not reviewed the candidate.

```json
{
  "candidate": "<candidate hash>",
  "independent": {
    "reviewer": "<reviewer>",
    "criteria": {
      "claims": {"score": null, "evidence": ""},
      "privacy": {"score": null, "evidence": ""},
      "workflow": {"score": null, "evidence": ""}
    }
  },
  "human": {
    "reviewer": "<reviewer>",
    "criteria": {
      "legibility": {"score": null, "evidence": ""},
      "outcome": {"score": null, "evidence": ""}
    }
  }
}
```
