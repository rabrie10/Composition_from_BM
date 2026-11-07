"""
Final analysis for "Predicting body composition from body measurements" (ACIT4510).

Runs every analysis promised in the proposal (docs/assignment_1) on NHANES 2017-2018,
writes result tables to results/ and figures to docs/final_report/figures/.

    python src/final_analysis.py            # full run (~5-10 min)
    python src/final_analysis.py --quick    # fewer repeats/trees, for testing

Sections
  0. Data: merge DEMO_J + BMX_J + DXX_J, adults 18-59, complete cases
  1. Model comparison, body fat %  (5-fold CV x 3 repeats, paired corrected t-tests)
  2. Spline sensitivity (number of knots)
  3. Minimum measurement set: nested forward selection
  4. Robustness to simulated phone-scan noise (+ noise-aware training)
  5. Error analysis on out-of-fold predictions: Bland-Altman, subgroups, survey weights
  6. Secondary target: appendicular lean mass
  7. Interpretation: fitted spline shape functions by sex
"""
import argparse
import json
from functools import partial
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
import pandas as pd
from scipy import stats
from sklearn.base import BaseEstimator, RegressorMixin, clone
from sklearn.compose import ColumnTransformer
from sklearn.ensemble import HistGradientBoostingRegressor, RandomForestRegressor
from sklearn.linear_model import LassoCV, LinearRegression, RidgeCV
from sklearn.model_selection import KFold, RepeatedKFold, cross_validate
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import FunctionTransformer, SplineTransformer, StandardScaler

ap = argparse.ArgumentParser()
ap.add_argument("--quick", action="store_true")
ARGS = ap.parse_args()

ROOT = Path(__file__).resolve().parents[1]
RAW = ROOT / "data" / "raw" / "nhanes"
OUT = ROOT / "results"
FIG = ROOT / "docs" / "final_report" / "figures"
OUT.mkdir(exist_ok=True)
FIG.mkdir(parents=True, exist_ok=True)

SEED = 0
N_REPEATS = 1 if ARGS.quick else 3
N_TREES = 100 if ARGS.quick else 500
NOISE_REPS = 2 if ARGS.quick else 5
MEAS = ["height_cm", "weight_kg", "waist_cm", "hip_cm", "arm_circ_cm", "arm_len_cm", "leg_len_cm"]
CIRC = ["waist_cm", "hip_cm", "arm_circ_cm", "arm_len_cm", "leg_len_cm"]   # tape-measure style inputs
SUMMARY = {}

# ---------- figure style (validated palette: dataviz reference slots 1-3 + neutral) ----------
BLUE, ORANGE, AQUA, YELLOW = "#2a78d6", "#eb6834", "#1baf7a", "#eda100"
GREY, INK, INK2 = "#8a8985", "#0b0b0b", "#52514e"
COL_SEX = {"Female": ORANGE, "Male": BLUE}
plt.rcParams.update({
    "figure.dpi": 150, "savefig.dpi": 200, "savefig.bbox": "tight",
    "axes.spines.top": False, "axes.spines.right": False,
    "axes.grid": True, "grid.color": "#e7e6e2", "grid.linewidth": 0.6,
    "axes.edgecolor": "#b8b7b2", "axes.labelcolor": INK2, "xtick.color": INK2, "ytick.color": INK2,
    "text.color": INK, "font.size": 9, "axes.titlesize": 10, "lines.linewidth": 2,
    "legend.frameon": False,
})


def save(fig, name):
    fig.savefig(FIG / f"{name}.png")
    plt.close(fig)
    print("  figure:", name)


# =============================================================================
# 0. Data
# =============================================================================
def load_xpt(name):
    return pd.read_sas(RAW / f"{name}.xpt", format="xport")


demo = load_xpt("DEMO_J")[["SEQN", "RIAGENDR", "RIDAGEYR", "RIDRETH3", "WTMEC2YR"]]
bmx = load_xpt("BMX_J")[["SEQN", "BMXWT", "BMXHT", "BMXBMI", "BMXWAIST", "BMXHIP",
                         "BMXARMC", "BMXARML", "BMXLEG"]]
dxx = load_xpt("DXX_J")[["SEQN", "DXDTOPF", "DXDTRPF", "DXDLALE", "DXDRALE", "DXDLLLE", "DXDRLLE"]]
raw = demo.merge(bmx, on="SEQN").merge(dxx, on="SEQN")
raw = raw.rename(columns={
    "RIAGENDR": "sex_code", "RIDAGEYR": "age", "RIDRETH3": "eth_code", "WTMEC2YR": "weight_mec",
    "BMXWT": "weight_kg", "BMXHT": "height_cm", "BMXBMI": "bmi", "BMXWAIST": "waist_cm",
    "BMXHIP": "hip_cm", "BMXARMC": "arm_circ_cm", "BMXARML": "arm_len_cm", "BMXLEG": "leg_len_cm",
    "DXDTOPF": "body_fat_pct", "DXDTRPF": "trunk_fat_pct"})
raw["sex"] = raw.sex_code.map({1: "Male", 2: "Female"})
raw["male"] = (raw.sex_code == 1).astype(int)
raw["ethnicity"] = raw.eth_code.map({1: "Mexican American", 2: "Other Hispanic", 3: "NH White",
                                     4: "NH Black", 6: "NH Asian", 7: "Other/multiracial"})
limbs = ["DXDLALE", "DXDRALE", "DXDLLLE", "DXDRLLE"]
raw["alm_kg"] = raw[limbs].sum(axis=1, min_count=4) / 1000      # NaN if any limb missing

n_merged = len(raw)
adults = raw[raw.age.between(18, 59) & raw.body_fat_pct.notna()]
df = adults.dropna(subset=MEAS + ["age"]).reset_index(drop=True)
SUMMARY["data"] = {
    "n_merged_all_ages": int(n_merged), "n_adults_valid_dxa": int(len(adults)),
    "n_complete": int(len(df)), "n_dropped_missing": int(len(adults) - len(df)),
    "n_female": int((df.sex == "Female").sum()), "n_male": int((df.sex == "Male").sum()),
    "n_alm": int(df.alm_kg.notna().sum()),
    "r_trunk_total": round(float(df[["trunk_fat_pct", "body_fat_pct"]].corr().iloc[0, 1]), 3),
}
print("Data:", SUMMARY["data"])

X = df[["male", "age"] + MEAS]
y = df.body_fat_pct.values


# =============================================================================
# Model definitions
# =============================================================================
class RFM(BaseEstimator, RegressorMixin):
    """Relative fat mass (Woolcott & Bergman 2018): fixed formula, no fitting."""
    def fit(self, X, y=None):
        return self

    def predict(self, X):
        return 64 - 20 * X["height_cm"].values / X["waist_cm"].values + 12 * (1 - X["male"].values)


def add_bmi(X):
    return pd.DataFrame({"male": X["male"].values,
                         "bmi": X["weight_kg"].values / (X["height_cm"].values / 100) ** 2})


def sex_interactions(X, cols):
    X = X.copy()
    for c in cols:
        X[f"{c}_x_male"] = X[c] * X["male"]
    return X


def interact_last(Z):
    """Multiply every column by the last one (male), appended: separate curves per sex."""
    return np.hstack([Z, Z[:, :-1] * Z[:, -1:]])


def spline_model(cont, n_knots=5):
    spl = ColumnTransformer(
        [("spl", SplineTransformer(n_knots=n_knots, degree=3, knots="quantile", include_bias=False), cont)],
        remainder="passthrough")          # passthrough column = male, appended last
    return make_pipeline(spl, FunctionTransformer(interact_last), StandardScaler(),
                         RidgeCV(alphas=np.logspace(-3, 3, 25), cv=KFold(5, shuffle=True, random_state=SEED)))


def linear_int(cols):
    return make_pipeline(FunctionTransformer(partial(sex_interactions, cols=cols)), StandardScaler(),
                         LinearRegression())


INNER = KFold(5, shuffle=True, random_state=SEED)
CONT = ["age"] + MEAS


def make_models():
    return {
        "RFM formula": RFM(),
        "BMI + sex": make_pipeline(FunctionTransformer(add_bmi), LinearRegression()),
        "Linear": make_pipeline(StandardScaler(), LinearRegression()),
        "Linear + sex int.": linear_int(CONT),
        "Ridge + sex int.": make_pipeline(FunctionTransformer(partial(sex_interactions, cols=CONT)),
                                          StandardScaler(),
                                          RidgeCV(alphas=np.logspace(-3, 3, 25), cv=INNER)),
        "Lasso + sex int.": make_pipeline(FunctionTransformer(partial(sex_interactions, cols=CONT)),
                                          StandardScaler(),
                                          LassoCV(cv=INNER, random_state=SEED, max_iter=50000)),
        "Splines + sex int.": spline_model(CONT),
        "Random forest": RandomForestRegressor(N_TREES, min_samples_leaf=5, max_features=0.5,
                                               random_state=SEED, n_jobs=-1),
        "Gradient boosting": HistGradientBoostingRegressor(learning_rate=0.05, max_iter=400, max_leaf_nodes=15,
                                                           min_samples_leaf=20, random_state=SEED),
    }


CV = RepeatedKFold(n_splits=5, n_repeats=N_REPEATS, random_state=42)
SPLITS = list(CV.split(X))
TEST_TRAIN_RATIO = 1 / 4          # 5-fold: n_test / n_train


def corrected_ttest(a, b):
    """Nadeau & Bengio (2003) corrected resampled t-test for paired CV scores (a - b)."""
    d = np.asarray(a) - np.asarray(b)
    J = len(d)
    se = np.sqrt((1 / J + TEST_TRAIN_RATIO) * d.var(ddof=1))
    t = d.mean() / se
    p = 2 * stats.t.sf(abs(t), df=J - 1)
    return d.mean(), t, p


def cv_scores(models, Xd, yd, splits):
    per_fold, rows = {}, []
    for name, m in models.items():
        r = cross_validate(m, Xd, yd, cv=splits, n_jobs=-1,
                           scoring={"rmse": "neg_root_mean_squared_error", "mae": "neg_mean_absolute_error",
                                    "r2": "r2"})
        per_fold[name] = -r["test_rmse"]
        rows.append({"model": name, "RMSE": -r["test_rmse"].mean(), "RMSE_sd": r["test_rmse"].std(ddof=1),
                     "MAE": -r["test_mae"].mean(), "R2": r["test_r2"].mean(), "R2_sd": r["test_r2"].std(ddof=1)})
        print(f"  {name:22s} RMSE {rows[-1]['RMSE']:.3f}")
    return pd.DataFrame(rows).set_index("model"), pd.DataFrame(per_fold)


# =============================================================================
# 1. Model comparison: body fat %
# =============================================================================
print("\n[1] Model comparison (body fat %)")
models = make_models()
res_bf, folds_bf = cv_scores(models, X, y, SPLITS)
best = res_bf.drop(["RFM formula", "BMI + sex"]).RMSE.idxmin()
tests = []
for name in res_bf.index:
    for ref in ["BMI + sex", best]:
        if name == ref:
            continue
        diff, t, p = corrected_ttest(folds_bf[name], folds_bf[ref])
        tests.append({"model": name, "vs": ref, "dRMSE": diff, "t": t, "p": p})
tests = pd.DataFrame(tests)
res_bf.round(4).to_csv(OUT / "bodyfat_model_comparison.csv")
folds_bf.to_csv(OUT / "bodyfat_cv_folds.csv", index=False)
tests.round(5).to_csv(OUT / "bodyfat_paired_tests.csv", index=False)
SUMMARY["best_model"] = best
print(tests.round(4).to_string())

# Fig: model comparison (dot + 1 sd), sorted, best highlighted
r = res_bf.sort_values("RMSE", ascending=False)
fig, ax = plt.subplots(figsize=(6.2, 3.3))
yy = np.arange(len(r))
cols = [BLUE if n == best else (GREY if n in ("BMI + sex", "RFM formula") else "#7fa8dc") for n in r.index]
ax.hlines(yy, r.RMSE - r.RMSE_sd, r.RMSE + r.RMSE_sd, color="#c9c8c3", lw=2)
ax.scatter(r.RMSE, yy, s=48, color=cols, zorder=3, edgecolor="white", linewidth=1.5)
for yi, v in zip(yy, r.RMSE):
    ax.text(v, yi + 0.3, f"{v:.2f}", ha="center", fontsize=7.5, color=INK2)
ax.set_yticks(yy, r.index)
ax.grid(axis="y", visible=False)
ax.set_xlabel("Cross-validated RMSE, body fat percentage points (lower is better)")
save(fig, "fig_model_comparison")

# =============================================================================
# 2. Spline sensitivity: number of knots
# =============================================================================
print("\n[2] Spline knots sensitivity")
knots = {f"{k} knots": spline_model(CONT, n_knots=k) for k in [3, 4, 5, 6, 8, 10]}
res_knots, _ = cv_scores(knots, X, y, SPLITS)
res_knots.round(4).to_csv(OUT / "spline_knots_sensitivity.csv")

# =============================================================================
# 3. Minimum measurement set: nested forward selection
#    Selection runs on the training part of each outer fold only (inner 5-fold CV),
#    so the outer RMSE for "k measurements" is an honest estimate.
# =============================================================================
print("\n[3] Nested forward selection")


def inner_rmse(cols, Xtr, ytr):
    m = linear_int(["age"] + cols)
    s = cross_validate(m, Xtr[["male", "age"] + cols], ytr, cv=INNER,
                       scoring="neg_root_mean_squared_error")["test_score"]
    return -s.mean()


fs_rows, orders = [], []
for f, (tr, te) in enumerate(SPLITS):
    Xtr, Xte, ytr, yte = X.iloc[tr], X.iloc[te], y[tr], y[te]
    chosen, remaining = [], list(MEAS)
    for k in range(0, len(MEAS) + 1):
        if k > 0:
            sc = {c: inner_rmse(chosen + [c], Xtr, ytr) for c in remaining}
            pick = min(sc, key=sc.get)
            chosen.append(pick)
            remaining.remove(pick)
        cols_k = ["male", "age"] + chosen
        for mname, m in [("Linear + sex int.", linear_int(["age"] + chosen)),
                         ("Splines + sex int.", spline_model(["age"] + chosen))]:
            m.fit(Xtr[cols_k], ytr)
            rm = np.sqrt(np.mean((yte - m.predict(Xte[cols_k])) ** 2))
            fs_rows.append({"fold": f, "k": k, "model": mname, "RMSE": rm})
    orders.append(chosen)
fs = pd.DataFrame(fs_rows)
fs_sum = fs.groupby(["model", "k"]).RMSE.agg(["mean", "std"]).reset_index()
fs_sum.round(4).to_csv(OUT / "forward_selection_nested.csv", index=False)
order_tab = pd.DataFrame(orders)          # rows = folds, columns = selection step
order_tab.to_csv(OUT / "forward_selection_orders.csv", index=False)
first_choice = order_tab[0].value_counts().to_dict()
modal_order = [order_tab[i].mode()[0] for i in range(len(MEAS))]
SUMMARY["forward_selection"] = {"first_pick_counts": first_choice, "modal_order": modal_order,
                                "second_pick_counts": order_tab[1].value_counts().to_dict(),
                                "third_pick_counts": order_tab[2].value_counts().to_dict()}
print(fs_sum.round(3).to_string())
print("orders:", modal_order, first_choice)

bmi_rmse = res_bf.loc["BMI + sex", "RMSE"]
fig, ax = plt.subplots(figsize=(6.2, 3.2))
for mname, c, off in [("Linear + sex int.", ORANGE, -0.08), ("Splines + sex int.", BLUE, 0.08)]:
    d = fs_sum[fs_sum.model == mname]
    ax.errorbar(d.k + off, d["mean"], yerr=d["std"], fmt="-o", color=c, ms=5, capsize=0,
                ecolor=c, elinewidth=1, lw=2, label=mname)
ax.axhline(bmi_rmse, color=GREY, ls="--", lw=1.2)
ax.text(len(MEAS), bmi_rmse + 0.08, "BMI + sex", ha="right", fontsize=8, color=INK2)
ax.set_xticks(range(len(MEAS) + 1),
              ["sex+age"] + [f"+{c.replace('_cm', '').replace('_kg', '').replace('_', ' ')}" for c in modal_order],
              rotation=30, ha="right")
ax.set_ylabel("Outer-fold RMSE (% fat)")
ax.set_ylim(2.9, fs_sum["mean"].max() + fs_sum["std"].max() + 0.15)
ax.legend(loc="upper right")
save(fig, "fig_forward_selection")

# =============================================================================
# 4. Robustness to measurement noise (phone-scan simulation)
# =============================================================================
print("\n[4] Noise robustness")
noise_levels = [0, 0.5, 1, 1.5, 2, 2.5, 3, 3.5, 4, 5]
rng = np.random.default_rng(SEED)


def add_noise(Xd, sd, rng):
    Xn = Xd.copy()
    Xn[CIRC] = Xn[CIRC] + rng.normal(0, sd, size=(len(Xn), len(CIRC)))
    Xn["height_cm"] = Xn["height_cm"] + rng.normal(0, sd / 3, size=len(Xn))   # height is easier to measure
    return Xn                                                                  # weight: typed in, no noise


noise_models = {k: make_models()[k] for k in
                ["BMI + sex", "RFM formula", "Linear + sex int.", "Splines + sex int.", "Random forest",
                 "Gradient boosting"]}
TRAIN_NOISE = 2.0      # noise-aware training: augment training data with sd = 2 cm noise
kf = KFold(5, shuffle=True, random_state=SEED)
rows = []
for f, (tr, te) in enumerate(kf.split(X)):
    fitted = {n: clone(m).fit(X.iloc[tr], y[tr]) for n, m in noise_models.items()}
    Xaug = pd.concat([add_noise(X.iloc[tr], TRAIN_NOISE, rng) for _ in range(3)])
    yaug = np.tile(y[tr], 3)
    fitted["Splines, noise-aware"] = spline_model(CONT).fit(Xaug, yaug)
    fitted["Linear, noise-aware"] = linear_int(CONT).fit(Xaug, yaug)
    for sd in noise_levels:
        for rep in range(NOISE_REPS):
            Xn = add_noise(X.iloc[te], sd, rng)
            for n, m in fitted.items():
                rows.append({"model": n, "sd": sd, "fold": f, "rep": rep,
                             "RMSE": np.sqrt(np.mean((y[te] - m.predict(Xn)) ** 2))})
noise = pd.DataFrame(rows).groupby(["model", "sd"]).RMSE.mean().unstack(0)
noise.round(4).to_csv(OUT / "noise_robustness.csv")
print(noise.round(2).to_string())


def crossing(curve, ref):
    """Smallest noise sd at which `curve` reaches the BMI baseline (linear interpolation)."""
    above = np.where(curve.values >= ref.values)[0]
    if len(above) == 0:
        return None
    i = above[0]
    if i == 0:
        return 0.0
    x0, x1 = curve.index[i - 1], curve.index[i]
    d0, d1 = curve.values[i - 1] - ref.values[i - 1], curve.values[i] - ref.values[i]
    return float(x0 + (x1 - x0) * (-d0) / (d1 - d0))


SUMMARY["noise_break_even_cm"] = {n: crossing(noise[n], noise["BMI + sex"]) for n in noise.columns
                                  if n != "BMI + sex"}
print("break-even:", SUMMARY["noise_break_even_cm"])

fig, ax = plt.subplots(figsize=(6.2, 3.4))
show = [("Splines + sex int.", BLUE, "-"), ("Splines, noise-aware", BLUE, ":"),
        ("Random forest", AQUA, "-"), ("Linear + sex int.", ORANGE, "-"), ("BMI + sex", GREY, "--")]
ends = {n: noise[n].iloc[-1] for n, _, _ in show}
label_y = {}                       # nudge end labels apart so they never collide
for n in sorted(ends, key=ends.get):
    yv = ends[n]
    if label_y and yv - max(label_y.values()) < 0.09:
        yv = max(label_y.values()) + 0.09
    label_y[n] = yv
for n, c, ls in show:
    ax.plot(noise.index, noise[n], ls, color=c, marker="o" if ls != "--" else None, ms=4,
            lw=2 if ls != "--" else 1.2)
    ax.text(noise.index[-1] + 0.08, label_y[n], n, va="center", fontsize=7.5, color=INK2)
ax.set_xlim(-0.1, 6.4)
ax.set_xlabel("Simulated measurement error, SD (cm) on circumferences and lengths")
ax.set_ylabel("Test RMSE (% fat)")
save(fig, "fig_noise_robustness")

# =============================================================================
# 5. Error analysis on out-of-fold predictions
# =============================================================================
print("\n[5] Out-of-fold error analysis")
oof = {}
for n in ["BMI + sex", "RFM formula", best, "Random forest"]:
    p = np.zeros(len(y))
    for tr, te in kf.split(X):
        p[te] = clone(make_models()[n]).fit(X.iloc[tr], y[tr]).predict(X.iloc[te])
    oof[n] = p
oof_df = pd.DataFrame(oof).assign(y=y, sex=df.sex, ethnicity=df.ethnicity, age=df.age, bmi=df.bmi,
                                  w=df.weight_mec, SEQN=df.SEQN)
oof_df["bmi_class"] = pd.cut(oof_df.bmi, [0, 25, 30, 100], right=False,
                             labels=["<25", "25-30", ">=30"]).astype(str)
oof_df["age_group"] = pd.cut(oof_df.age, [17, 29, 44, 59], labels=["18-29", "30-44", "45-59"]).astype(str)
oof_df.to_csv(OUT / "oof_predictions.csv", index=False)


def err_stats(g, n):
    e = g.y - g[n]
    return pd.Series({"n": len(g), "RMSE": np.sqrt(np.mean(e ** 2)), "bias": e.mean()})


sub_rows = []
for col in ["sex", "ethnicity", "bmi_class", "age_group"]:
    for lev, g in oof_df.groupby(col):
        for n in ["BMI + sex", best]:
            s = err_stats(g, n)
            sub_rows.append({"variable": col, "group": lev, "model": n, **s.to_dict()})
subgroups = pd.DataFrame(sub_rows)
subgroups.round(3).to_csv(OUT / "subgroup_errors.csv", index=False)
print(subgroups.pivot_table(index=["variable", "group"], columns="model", values="RMSE").round(2))

# Bland-Altman (measured - predicted vs mean)
ba = {}
for n in ["BMI + sex", best]:
    diff = oof_df.y - oof_df[n]
    ba[n] = {"bias": float(diff.mean()), "loa_low": float(diff.mean() - 1.96 * diff.std(ddof=1)),
             "loa_high": float(diff.mean() + 1.96 * diff.std(ddof=1)),
             "slope_resid_vs_true": float(np.polyfit(oof_df.y, diff, 1)[0])}
SUMMARY["bland_altman"] = ba

fig, axes = plt.subplots(1, 2, figsize=(7.2, 3.1), sharey=True)
for ax, n in zip(axes, ["BMI + sex", best]):
    mean_ = (oof_df.y + oof_df[n]) / 2
    diff = oof_df.y - oof_df[n]
    for s in ["Female", "Male"]:
        m = oof_df.sex == s
        ax.scatter(mean_[m], diff[m], s=5, alpha=0.35, color=COL_SEX[s], linewidths=0, label=s)
    b = ba[n]
    for v, ls in [(b["bias"], "-"), (b["loa_low"], "--"), (b["loa_high"], "--")]:
        ax.axhline(v, color=INK2, lw=1, ls=ls)
    box = dict(facecolor="white", edgecolor="none", alpha=0.85, pad=1.5)
    for v, lab in [(b["loa_high"], "+1.96 SD"), (b["bias"], "bias"), (b["loa_low"], "-1.96 SD")]:
        ax.text(0.99, v, f"{lab} {v + 0.0:+.1f}".replace("-0.0", "0.0").replace("+0.0", "0.0"), transform=ax.get_yaxis_transform(), ha="right", va="center",
                fontsize=7, color=INK2, bbox=box)
    ax.set_title(n, loc="left")
    ax.set_xlabel("Mean of measured and predicted (%)")
axes[0].set_ylabel("Measured - predicted (% points)")
axes[0].legend(loc="upper left", markerscale=3)
save(fig, "fig_bland_altman")

# Survey-weight sensitivity: weighted evaluation and weighted fitting of the best model
w = oof_df.w.values
wrmse = {n: float(np.sqrt(np.average((oof_df.y - oof_df[n]) ** 2, weights=w))) for n in oof}
p_w = np.zeros(len(y))
for tr, te in kf.split(X):
    m = spline_model(CONT)
    m.fit(X.iloc[tr], y[tr], ridgecv__sample_weight=w[tr])
    p_w[te] = m.predict(X.iloc[te])
SUMMARY["survey_weights"] = {
    "unweighted_rmse": {n: float(np.sqrt(np.mean((oof_df.y - oof_df[n]) ** 2))) for n in oof},
    "weighted_rmse": wrmse,
    "best_weighted_fit_weighted_rmse": float(np.sqrt(np.average((y - p_w) ** 2, weights=w))),
    "best_weighted_fit_unweighted_rmse": float(np.sqrt(np.mean((y - p_w) ** 2))),
}
print("weights:", SUMMARY["survey_weights"])

# =============================================================================
# 6. Secondary target: appendicular lean mass (kg)
# =============================================================================
print("\n[6] Appendicular lean mass")
ok = df.alm_kg.notna().values
Xa, ya = X[ok].reset_index(drop=True), df.alm_kg.values[ok]
alm_models = {k: v for k, v in make_models().items() if k not in ("RFM formula",)}
res_alm, folds_alm = cv_scores(alm_models, Xa, ya, list(CV.split(Xa)))
res_alm["RMSE_pct_of_mean"] = 100 * res_alm.RMSE / ya.mean()
res_alm.round(4).to_csv(OUT / "alm_model_comparison.csv")
alm_best = res_alm.drop("BMI + sex").RMSE.idxmin()
d_, t_, p_ = corrected_ttest(folds_alm[alm_best], folds_alm["BMI + sex"])
SUMMARY["alm"] = {"mean_kg": float(ya.mean()), "best": alm_best, "dRMSE_vs_bmi": d_, "p_vs_bmi": p_}

# =============================================================================
# 7. Interpretation: spline shape functions by sex (fitted on all data)
# =============================================================================
print("\n[7] Spline shape functions")
full = spline_model(CONT).fit(X, y)
fig, axes = plt.subplots(1, 4, figsize=(8.6, 2.6), sharey=True)
for ax, var in zip(axes, ["waist_cm", "hip_cm", "weight_kg", "height_cm"]):
    for s, male in [("Female", 0), ("Male", 1)]:
        sub = X[X.male == male]
        lo, hi = np.percentile(sub[var], [2.5, 97.5])
        grid = np.linspace(lo, hi, 60)
        base = pd.DataFrame([sub.median()] * len(grid))
        base["male"] = male
        base[var] = grid
        pred = full.predict(base)
        ax.plot(grid, pred - pred.mean(), color=COL_SEX[s], label=s)
    ax.set_title(var.replace("_cm", " (cm)").replace("_kg", " (kg)").replace("_", " "), loc="left")
axes[0].set_ylabel("Effect on predicted\nbody fat (% points)")
axes[0].legend(loc="upper left")
fig.text(0.5, -0.04, "Other inputs held at the sex-specific median; 2.5-97.5th percentile range shown",
         ha="center", fontsize=7.5, color=INK2)
save(fig, "fig_spline_shapes")
SUMMARY["spline_alpha_full"] = float(full[-1].alpha_)

# Descriptive table for the report
desc = df.groupby("sex")[["age", "height_cm", "weight_kg", "bmi", "waist_cm", "hip_cm", "arm_circ_cm",
                          "arm_len_cm", "leg_len_cm", "body_fat_pct", "alm_kg"]].agg(["mean", "std"]).T
desc.round(2).to_csv(OUT / "descriptives_complete_cases.csv")
SUMMARY["ethnicity_counts"] = df.ethnicity.value_counts().to_dict()

with open(OUT / "summary.json", "w") as fh:
    json.dump(SUMMARY, fh, indent=2, default=lambda o: float(o) if isinstance(o, np.floating) else int(o))
print("\nDone. Results in", OUT)
