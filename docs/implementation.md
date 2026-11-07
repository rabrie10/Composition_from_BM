# Implementation log

Every change to code, data processing or reports in this repository is recorded here (newest first).

Documents: `docs/assignment_1/` is the **project proposal** (data description, max 2 pages).
`docs/final_report/` is the final report.

---

## 2026-11-07 — Full research pipeline and final report

### New files
| File | Purpose |
|---|---|
| `src/final_analysis.py` | One reproducible script for all analyses in the proposal. It reads the raw `.xpt` files directly (it does not depend on the notebooks). `--quick` gives a fast test run. |
| `results/*.csv`, `results/summary.json`, `results/run_log.txt` | Every number used in the report |
| `docs/final_report/figures/fig_*.png` | 6 new figures (model comparison, spline shapes, forward selection, noise, Bland–Altman) |
| `docs/final_report/report.tex` / `.pdf` | Final report, 9 pages |

Run it with `python src/final_analysis.py`. A full run takes about 5–10 minutes, with fixed seeds and the same CV splits for every model.

### Analyses (script sections)
0. **Data.** DEMO_J + BMX_J + DXX_J, adults 18–59 with valid DXA body fat (2452), complete cases n = 2403
   (1245 F / 1158 M). ALM uses `min_count=4` (n = 2316). Ethnicity (`RIDRETH3`) and the MEC weight (`WTMEC2YR`) are added for the error analysis.
1. **Model comparison.** Nine models: RFM formula, BMI + sex, linear, linear/ridge/lasso + sex interactions,
   quantile-knot splines + sex interactions (ridge, inner CV), RF (500 trees), HistGB. Evaluated with 5-fold CV × 3 repeats.
   Pairwise tests use the **Nadeau–Bengio corrected resampled t-test**, since a naive paired t-test over CV folds is anti-conservative.
2. **Spline knots sensitivity** (3–10 knots).
3. **Nested forward selection.** Measurements are chosen by inner CV inside each outer training fold, then scored on the outer
   fold with linear and spline models. This replaces notebook 02's non-nested version, which selected and scored on the same data.
4. **Noise robustness.** Gaussian noise of 0–5 cm on circumferences and lengths, height σ/3, weight 0, 5 folds × 5 repetitions.
   Adds **noise-aware training** (σ = 2 cm augmentation, 3 copies) for the spline and linear models, and the break-even noise level against BMI.
5. **Out-of-fold error analysis.** Bland–Altman (bias, limits of agreement, regression-to-mean slope), RMSE and bias
   by sex, ethnicity, BMI class and age group, plus a survey-weight sensitivity check (weighted evaluation and a weighted fit).
6. **Appendicular lean mass**, using the same models and CV.
7. **Spline shape functions** by sex, with other inputs at the sex-specific median.

### Key results
- Best model: **Splines + sex int., RMSE 3.19 pp, R² 0.861**. This compares with BMI + sex 4.20 and RFM 4.00 (both p < 1e-4), RF 3.32 (p = 0.004) and GB 3.39.
- Forward selection is stable in all 15 folds: waist → height → hip → weight → arm circ → leg → arm length.
  With 4 measurements RMSE is 3.20, the same as the full model. Waist alone gives 3.65, which already beats BMI.
- Noise break-even against BMI: splines 3.7 cm, linear 4.3 cm, RFM 3.2 cm. RF, GB and the noise-aware models do not reach BMI within 5 cm.
- Bland–Altman limits of agreement are ±6.3 pp (splines) vs ±8.2 pp (BMI).
- Bias persists for NH Asian participants (+1.34 pp, under-predicted).
- ALM: splines 1.54 kg (R² 0.94) vs BMI 3.03 kg. Linear + sex int. is equivalent (1.55).
- Survey weights do not change the conclusions.
- **New finding:** 10 spline knots bring back the instability (RMSE 3.63 ± 1.32). Keep 3–6 knots.

### Report checks
- Every number in `report.tex` was checked against `results/`.
- Wording fixes after review: no "every subset size" claim at k = 0, height is no longer called a circumference, the basis count is corrected, and the noise claim is limited to models trained on clean data.
- Compiles with `latexmk -pdf` to 9 pages, with no errors, overfull boxes or undefined references.

### Note on git
Commit b9c2875 had added `docs/` to `.gitignore`, which hid the new report figures and this log. At the user's request
`.gitignore` now ignores only `data/` and LaTeX build by-products (`*.aux`, `*.fdb_latexmk`, `*.fls`, `*.log`, `*.out`,
`*.synctex.gz`), so `docs/` (including PDFs and figures), `src/` and `results/` can be tracked. The assignment_1 build
files that were committed earlier stay tracked until they are removed with `git rm --cached`.

---

## 2026-11-07 — Fix unstable spline model (notebook 02)

### Problem
*Splines + sex interactions* in `notebooks/02_nhanes_modelling.ipynb` had CV RMSE 23.8 ± 55 (R² −49).
One fold reached RMSE 58, and the noise experiment exploded (RMSE > 1000).

### Root cause
`SplineTransformer(n_knots=5)` used **uniform** knots. On right-skewed variables (weight, waist, hip),
the outer basis functions are supported by almost no participants, so within a training fold some
basis columns (and their × male interactions) are almost constant (SD ≈ 0). `StandardScaler` divides
by that near-zero SD. A test participant who falls on such a basis then gets a huge standardised value,
and the ridge prediction explodes. Changing `extrapolation` did not help (tested). Removing the scaler or
using quantile knots did.

### Change
```python
SplineTransformer(n_knots=n_knots, degree=3, knots="quantile", include_bias=False)
```
- `knots="quantile"`: each basis covers a similar number of participants, so no column is degenerate.
- `include_bias=False`: drops the basis that is exactly collinear with the intercept.
- Also corrected the comment on trunk fat to r = 0.95.

### New results (5-fold CV × 3 repeats; re-run headless, so figures 4, 5 and 8 are regenerated)
| Model | RMSE before | RMSE after |
|---|---|---|
| Splines + sex interactions | 23.766 ± 55.4 | **3.190 ± 0.093** (R² 0.861, the best model) |
| Random forest | 3.322 | 3.322 (unchanged) |
| BMI + sex | 4.203 | 4.203 (unchanged) |

- Residuals (fig 5) now use the spline model, since it is the best interpretable model: MAE is 2.56 for women and 2.45 for men, with no bias.
- Noise robustness (fig 8): the spline model is the best model at ≤ 2 cm noise, but it degrades faster than
  the random forest. It is 4.40 at 4 cm and 5.26 at 5 cm, which is worse than BMI + sex (4.20) above about 3.5 cm.
  This is a trade-off worth discussing in the final report.
- Appendicular lean mass (now from the fixed CSV): the linear and spline models with sex interactions reach an RMSE
  of about 1.55 kg (R² 0.94), against 3.03 kg for BMI + sex. The old values (3.6 kg) were distorted by the
  missing-limb bug.
- Forward selection and the lasso path are unchanged.

### Proposal update
`docs/assignment_1/assignment1.tex`, *Planned analysis*: the preliminary result now reads
"3.19 for splines with sex interactions and 3.32 for random forest, versus 4.20 for BMI with sex".
Recompiled: still 2 pages, no errors.

As before, the outputs stored inside the `.ipynb` files are stale until the notebooks are re-run in Jupyter.

---

## 2026-11-07 — Assignment 1 (data description): verification and fixes

### Context
`docs/assignment_1/assignment1.tex` (the 2-page data description) was already drafted and compiled to 2 pages.
All numbers in it were re-checked against the raw NHANES files in `data/raw/nhanes/`
(`DEMO_J.xpt`, `BMX_J.xpt`, `DXX_J.xpt`) with an independent script.

### Verification results
| Quantity in report | Report | Recomputed | Status |
|---|---|---|---|
| Sample (adults 18–59, valid DXA body fat) | 2452 (1277 F / 1175 M) | 2452 (1277 / 1175) | ✅ |
| Complete cases after dropping missing measurements | 2403 (49 dropped) | 2403 | ✅ |
| Age, height, weight, BMI, waist, body fat mean (SD) by sex | Table 2 | identical | ✅ |
| r(BMI, fat) / r(waist, fat), women | 0.77 / 0.78 | 0.77 / 0.78 | ✅ |
| r(BMI, fat) / r(waist, fat), men | 0.76 / 0.83 | 0.76 / 0.83 | ✅ |
| Preliminary RMSE: random forest vs BMI + sex | 3.32 vs 4.20 | matches `02_nhanes_modelling.ipynb` output | ✅ |
| Appendicular lean mass, mean (SD) | F 17.5 (4.8), M 26.3 (5.7) | F 18.0 (4.1), M 26.7 (5.0) | ❌ fixed |
| r(trunk fat %, total fat %) | ≈ 1.0 | 0.954 | ❌ fixed |

### Fix 1 — appendicular lean mass treated missing limbs as 0 kg (bug)
- **File:** `notebooks/01_nhanes_exploration.ipynb` (variable-selection cell).
- **Problem:** `df[limb_cols].sum(axis=1)` skips NaN, so the 89 participants with at least one
  missing arm/leg DXA value got an appendicular lean mass that was too low (some 0 kg). This pulled
  the mean down and inflated the SD.
- **Change:** `df[limb_cols].sum(axis=1, min_count=4) / 1000`. The value is now NaN unless all four limbs are present.
- **Effect:** n with appendicular lean mass = 1223 women and 1140 men. Mean (SD): women 18.0 (4.1) kg,
  men 26.7 (5.0) kg. The body-fat target and every other number are unaffected.
- **Regenerated:** `data/processed/nhanes_body_composition_2017_18.csv` and `notebooks/figures/fig1–fig3`
  (by running the notebook's code cells with a headless Python runner, because Jupyter is not installed here).
  The outputs *stored inside* the `.ipynb` are still the old ones. Re-run the notebook in Jupyter to refresh them.

### Fix 2 — report text and table
- **File:** `docs/assignment_1/assignment1.tex`
  - Table 2: appendicular lean row changed to 18.0 (4.1) / 26.7 (5.0), with a footnote in the caption giving
    the complete-limb sample sizes.
  - Section 3: trunk-fat correlation changed from "r ≈ 1.0" to "r = 0.95". It is still excluded as leakage.
    The heatmap shows 1.0 only because it rounds to one decimal place.
- Recompiled with `latexmk -pdf`: `assignment1.pdf` is still 2 pages, with no errors or overfull boxes.

### Known open issues at the time (both resolved in the entry above)
- The spline model in notebook 02 was numerically unstable.
- Notebook 02's appendicular-lean results came from the buggy CSV.
