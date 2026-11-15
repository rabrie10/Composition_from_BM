// =====================================================================
//  Final report - Statistical Learning (ACIT4510, OsloMet)
//  All numbers come from src/final_analysis.py -> results/*.csv, results/summary.json
//  Figures: docs/final_report/figures/
//  Compile:  typst compile report.typ   (or: typst watch report.typ)
// =====================================================================

// ---------- Page and text setup ----------
#set document(
  title: "Predicting Body Composition from Body Measurements",
  author: "Robel Weldemichael Ghebremedhin",
)
#set page(paper: "a4", margin: 2.2cm, numbering: "1")
#set text(font: "New Computer Modern", size: 11pt, lang: "en")
#set par(justify: true, first-line-indent: 0pt, spacing: 0.85em, leading: 0.6em)
#set heading(numbering: "1.1")
#show heading.where(level: 1): set block(above: 1.4em, below: 0.7em)
#show heading.where(level: 2): set block(above: 1.1em, below: 0.6em)
#set list(tight: true, indent: 0.4em)
#set enum(tight: true, indent: 0.4em)
#show link: set text(fill: black)

// ---------- Figures and tables ----------
#show figure.where(kind: table): set figure.caption(position: top)
#show figure.caption: set text(size: 9.5pt)
#show figure.caption: it => context [
  #text(weight: "bold")[#it.supplement #it.counter.display(it.numbering)#it.separator]#it.body
]
#show figure: set block(above: 1.2em, below: 1.2em)
#set table(stroke: none, inset: (x: 5pt, y: 3pt))
#show table: set text(size: 9.5pt)

// Booktabs-style rules
#let toprule = table.hline(stroke: 0.8pt)
#let midrule = table.hline(stroke: 0.5pt)
#let bottomrule = table.hline(stroke: 0.8pt)

// Run-in paragraph heading (like \paragraph in LaTeX)
#let para(title) = [*#title* ]

// =====================================================================
//  Title
// =====================================================================
#align(center)[
  #set par(justify: false)
  #set text(hyphenate: false)
  #text(size: 17pt, weight: "bold")[Predicting Body Composition from Body Measurements]
  #v(3pt)
  #text(size: 12pt)[
    How much better than BMI can simple measurements predict DXA body fat, \
    how many are needed, and how accurate must they be?
  ]
  #v(10pt)
  Robel Weldemichael Ghebremedhin \
  roghe3681\@oslomet.no \
  #text(size: 9.5pt)[Statistical Learning (ACIT4510), Master in Applied Computer and Information Technology, OsloMet]
  #v(6pt)
  #text(size: 9.5pt)[#datetime.today().display("[month repr:long] [day padding:none], [year]")]
]

// =====================================================================
//  Abstract
// =====================================================================
#v(6pt)
#pad(x: 1.2cm)[
  #set text(size: 10pt)
  #align(center)[*Abstract*]
  #v(2pt)
  Body mass index (BMI) is a poor proxy for body fat because it cannot separate fat from lean mass.
  Using 2403 adults aged 18--59 from NHANES 2017--2018 with whole-body DXA scans, I compared nine
  supervised regression models that predict DXA body fat percentage from sex, age and seven tape-measure-style
  body measurements. Models were evaluated with 5-fold cross-validation repeated three times and compared with a
  corrected resampled $t$-test. An additive cubic-spline model with sex-specific curves (a GAM-like ridge model)
  gave the lowest error, with $"RMSE" = 3.19$ percentage points (pp) and $R^2 = 0.86$. This is 24% lower than BMI with sex (4.20~pp)
  and 20% lower than the published Relative Fat Mass formula (4.00~pp), and it also beat random forest (3.32) and gradient boosting (3.39).
  Nested forward selection showed that four measurements (waist, height, hip and weight) achieve essentially the
  full-model accuracy (3.20~pp), and waist alone already beats BMI. In a simulation of phone-scan measurement
  error, the spline model stays better than BMI up to an error SD of about 3.7~cm. Training with noise-augmented
  data, or using a random forest, keeps the models better than BMI up to at least 5~cm, at a small cost in noise-free accuracy. The same
  measurements predict appendicular lean mass with $"RMSE" = 1.54$~kg ($R^2 = 0.94$), half the error of BMI.
  Errors are fairly even across sex, age and BMI groups. Body fat is, however, underestimated by about 1.3~pp in non-Hispanic Asian participants.
]

// =====================================================================
= Introduction
// =====================================================================
BMI ($"weight" \/ "height"^2$) is the standard screening measure for adiposity, but it does not
distinguish fat mass from muscle and bone. Two people with the same BMI can differ by more than 10 pp in body fat,
and the relationship depends strongly on sex (@fig-scatter). This matters because the health risks associated with
obesity are driven by excess fat, and in particular by fat stored around the abdomen, not by body weight as such.
A muscular person can be labelled overweight by BMI, while a person with a "normal" BMI can still carry a high
proportion of body fat and go unnoticed. A better estimate of body fat from cheap measurements would therefore be
useful both for individuals following their own health and for screening at scale.

Dual-energy X-ray absorptiometry (DXA) measures fat and lean mass accurately, but it requires a clinic, a scanner
and a small radiation dose. For a consumer fitness application, the practical question is whether a handful of body
measurements, of the kind a smartphone body scan could estimate, can recover most of what DXA measures.
This report addresses three research questions:

#enum(
  numbering: n => [*RQ#n*],
  [How much better than BMI (and than the published RFM formula) can body measurements predict
    DXA body fat percentage, and which model class works best?],
  [What is the minimum set of measurements needed?],
  [How robust are the models to the measurement error expected from a phone scan?],
)

A secondary target, appendicular lean mass (muscle in arms and legs), tests whether the same inputs also describe
lean tissue, which matters for training programmes.

// =====================================================================
= Data
// =====================================================================
== Source and sample
I use the 2017--2018 cycle of the U.S. National Health and Nutrition Examination Survey (NHANES)~@nhanes.
Three public files are joined on the participant identifier `SEQN`: `DEMO_J` (demographics and
survey weights), `BMX_J` (body measures taken by trained staff) and `DXX_J` (whole-body DXA).
DXA was offered to participants aged 8--59, excluding pregnant participants and people above the scanner's
weight or height limits. Of the 5114 participants with a DXA record, 2452 adults aged 18--59 had a valid total body
fat value. A further 49 (2.0%) were missing at least one body measurement, leaving $n = 2403$ complete cases
(1245 women, 1158 men) for all models. Appendicular lean mass (ALM) is the sum of the four limb lean masses. It is
treated as missing if any limb value is missing, which leaves $n = 2316$ for that target.

#para[Why this dataset.] Answering the research questions requires the same people to have both simple body
measurements and a reference measurement of body composition, and few datasets offer that at scale. NHANES fits
these needs well. DXA is the accepted reference method for whole-body fat and lean mass, the body measurements were
taken by trained staff following a standard protocol, and the sample is large and covers a broad range of body
sizes, ages and ethnic groups. The data are also public, so every result in this report can be reproduced. I use
a single survey cycle so that all measurements follow the same protocol, and restrict the sample to adults
(18--59), the intended users of a fitness application and the upper age limit for DXA in NHANES. The main
drawbacks, a U.S.-only population and the absence of anyone over 59, are discussed under limitations.

== Variables
The *target* is DXA total body fat percentage (`DXDTOPF`). The *predictors* are sex,
age, weight, standing height, waist, hip and upper-arm circumference, and upper-arm and upper-leg length
(`BMX*` variables). BMI is used only in the baseline. Trunk fat percentage was excluded as a predictor because it is
itself a DXA output and correlates $r = 0.95$ with the target (target leakage). @tab-desc summarises the
analysis sample.

#figure(
  caption: [Analysis sample (complete cases), mean (SD). #super[\*]ALM available for $n = 2316$.],
  table(
    columns: 6,
    align: (left, center, center, left, center, center),
    toprule,
    [], [Women], [Men], table.vline(stroke: 0.5pt), [], [Women], [Men],
    [], [$n = 1245$], [$n = 1158$], [], [], [],
    midrule,
    [Age (years)], [38.5 (12.5)], [37.7 (12.6)], [Hip (cm)], [106.1 (14.1)], [103.0 (11.0)],
    [Height (cm)], [160.5 (6.8)], [173.2 (6.7)], [Arm circ. (cm)], [31.9 (5.4)], [34.3 (4.5)],
    [Weight (kg)], [74.0 (19.6)], [86.0 (19.4)], [Arm length (cm)], [35.6 (2.2)], [38.6 (2.2)],
    [BMI (kg/m#super[2])], [28.7 (7.2)], [28.6 (6.0)], [Leg length (cm)], [37.6 (3.1)], [41.6 (2.9)],
    [Waist (cm)], [94.0 (16.7)], [98.1 (15.7)], [*Body fat, DXA (%)*], [*38.6 (6.6)*], [*27.3 (6.4)*],
    [], [], [], [ALM#super[\*] (kg)], [17.9 (4.0)], [26.8 (5.0)],
    bottomrule,
  ),
) <tab-desc>

#figure(
  image("figures/fig2_scatter_bmi_waist.png", width: 80%),
  caption: [DXA body fat versus BMI and waist circumference. At the same BMI, women have about 11~pp more body fat
    than men. Within each sex the spread at a given BMI is wide, and waist is more closely related to fat than BMI,
    especially in men ($r = 0.83$ vs. $0.76$).],
) <fig-scatter>

An exploratory analysis of the sample showed two features that shape the modelling. First, the body
measurements are strongly collinear with each other (pairwise $r approx 0.8$--$0.9$ among weight, BMI, waist, hip and arm
circumference), so coefficient-level interpretation of a linear model is fragile and penalisation is helpful.
Second, the measurement--fat relationship differs by sex in both level and slope, and the BMI relationship is curved.
This motivates sex interactions and non-linear terms.

// =====================================================================
= Methods
// =====================================================================
== Models <sec-models>
Let $bold(x)$ be the vector of age and the seven measurements and $m in {0, 1}$ an indicator for male sex.
I compared the following models.

- *RFM formula* (no fitting): $"RFM" = 64 - 20 ("height" \/ "waist") + 12 dot "female"$,
  published by Woolcott and Bergman~@rfm from earlier NHANES cycles.
- *BMI + sex*: ordinary least squares (OLS) on BMI and sex. This is what a bathroom scale and a height measurement can give.
- *Linear*: OLS on all main effects.
- *Linear + sex interactions*: $f(bold(x), m) = beta_0 + gamma m + bold(beta)^top bold(x) + bold(delta)^top (m bold(x))$.
  Each variable gets its own slope for men and women.
- *Ridge / Lasso + sex interactions*: the same design with an $ell_2$~@ridge or
  $ell_1$~@lasso penalty. The penalty is chosen by an inner 5-fold CV on the training fold only.
- *Splines + sex interactions* (GAM-like): each continuous variable is expanded in a cubic B-spline
  basis with 5 knots at quantiles, and every basis function is also multiplied by $m$. This gives an additive model
  $f(bold(x), m) = beta_0 + gamma m + sum_j [s_j (x_j) + m thin t_j (x_j)]$ with separate smooth curves per sex,
  fitted by ridge regression with the penalty chosen by inner CV~@esl @wood.
- *Random forest*~@rf: 500 trees, minimum leaf size 5, 50% of features per split.
- *Gradient boosting*~@gbm: histogram-based, learning rate 0.05, 400 iterations, at most 15
  leaves, minimum leaf size 20.

The tree-model settings were fixed in advance, not tuned on the evaluation folds. All models were implemented in
scikit-learn~@sklearn.

#para[Why these models.] The models form a ladder of increasing flexibility, so that each step tests one
specific idea. The two baselines answer whether body measurements add anything to what is already used in practice.
The linear model tests whether the measurements carry information beyond BMI; the sex interactions test the
different slopes seen for men and women; ridge and lasso test whether the strong collinearity hurts prediction;
and the spline model tests whether the curvature seen in the exploratory analysis matters. Random forest and
gradient boosting are included as flexible "black-box" references. They find non-linearities and interactions
automatically, without the analyst specifying them, so if the spline model had missed an important structure, the
tree ensembles would be expected to beat it. The spline model was chosen over a deep or kernel-based method because
it stays interpretable: each input has one curve per sex that can be plotted and checked for plausibility.

#para[A numerical pitfall.] An early version of the spline model used equally spaced knots. Its error was
erratic (RMSE up to 58~pp in one fold). Weight and waist are right-skewed, so the outermost basis functions were
supported by almost no participants and were nearly constant within a training fold. Standardising these columns
divides by a near-zero SD, so a test participant in the tail received an extreme feature value. Placing knots at
quantiles and dropping the redundant intercept basis removed the problem (@sec-sens).

== Evaluation
Performance is estimated with 5-fold cross-validation repeated 3 times (15 train/test splits, identical for all
models). I report the mean RMSE, mean absolute error (MAE) and $R^2$ across folds, with the across-fold SD.
RMSE is the main measure because it is in the same unit as the target (percentage points of body fat), so it can be
read directly as the typical size of an error a user would see, and because it penalises large errors more than
MAE does. Repeated CV was used instead of a single train/test split because, with $n = 2403$, a single split
gives a noisy estimate, and the 15 folds also provide the paired differences needed for significance tests. Because CV
folds share training data, a naive paired $t$-test over folds is anti-conservative. Model differences are therefore
tested with the corrected resampled $t$-test of Nadeau and Bengio~@nadeau, which inflates the variance of the
mean fold difference $overline(d)$ by the test/train ratio:
$t = overline(d) \/ sqrt((1\/J + n_"test" \/ n_"train") s_d^2)$ with $J = 15$ and $J - 1$ degrees of freedom.

== Minimum measurement set (RQ2)
Greedy forward selection over the seven measurements, with sex and age always included because they are free to
ask, was run _nested_: inside each of the 15 outer training folds, the next measurement was chosen by inner 5-fold CV
of the linear-interaction model. The resulting subsets were then refitted (linear and spline models) and scored on the
outer test fold. This avoids the optimistic bias of selecting variables and scoring them on the same data.

== Robustness to measurement error (RQ3)
NHANES measurements were taken with a tape measure by trained staff, and a phone scan will be noisier. Models were trained on
clean training folds and tested on folds where Gaussian noise with SD $sigma in [0, 5]$~cm was added to the
circumferences and lengths. Height received noise with SD $sigma \/ 3$, and weight none, on the assumption that the user types it in. Each level was
repeated five times per fold. I also tested _noise-aware training_, which adds $sigma = 2$~cm noise to three
copies of the training data. The _break-even_ error is the $sigma$ at which a model's RMSE reaches that
of BMI + sex.

== Error analysis and survey weights
Out-of-fold predictions (one 5-fold split) were used for Bland--Altman analysis~@blandaltman and for errors
by sex, ethnicity, BMI class and age group. NHANES is a complex survey and my models are unweighted, since the aim is
prediction rather than population estimates. As a sensitivity analysis I computed RMSE weighted by the MEC exam weight
(`WTMEC2YR`) and refitted the best model with these weights.

// =====================================================================
= Results
// =====================================================================
== Model comparison (RQ1)

#figure(
  caption: [Cross-validated performance for body fat % (5-fold CV $times$ 3, mean (SD) over 15 folds).
    $Delta$ = RMSE difference from BMI + sex; $p$ from the corrected resampled $t$-test.],
  table(
    columns: 6,
    align: (left, center, center, center, center, center),
    toprule,
    [Model], [RMSE (pp)], [MAE (pp)], [$R^2$], [$Delta$ vs BMI], [$p$ vs best],
    midrule,
    [BMI + sex], [4.20 (0.16)], [3.33], [0.759], [--], [$< 10^(-4)$],
    [RFM formula (no fit)], [4.00 (0.15)], [3.16], [0.782], [$-0.21$], [$< 10^(-4)$],
    [Linear], [3.60 (0.15)], [2.85], [0.823], [$-0.60$], [$< 10^(-4)$],
    [Linear + sex int.], [3.45 (0.12)], [2.73], [0.838], [$-0.76$], [$< 10^(-4)$],
    [Ridge + sex int.], [3.45 (0.12)], [2.73], [0.838], [$-0.76$], [$< 10^(-4)$],
    [Lasso + sex int.], [3.47 (0.13)], [2.74], [0.836], [$-0.73$], [$< 10^(-4)$],
    [Gradient boosting], [3.39 (0.14)], [2.64], [0.843], [$-0.81$], [0.0002],
    [Random forest], [3.32 (0.13)], [2.60], [0.850], [$-0.88$], [0.004],
    [*Splines + sex int.*], [*3.19 (0.10)*], [*2.51*], [*0.861*], [$bold(-1.01)$], [--],
    bottomrule,
  ),
) <tab-models>

@tab-models and @fig-models show a clear ordering. All models that use the body measurements beat
both baselines ($p < 10^(-4)$). The fixed RFM formula is better than refitted BMI + sex ($-0.21$~pp, $p = 0.003$), which
confirms that waist relative to height carries more information than weight relative to height. Allowing separate slopes by sex
improves the linear model from 3.60 to 3.45~pp. Ridge and lasso do not improve on OLS ($n >> p$, so there is little
variance to remove), though they stabilise the coefficients. The spline model is best overall at 3.19~pp: 1.01~pp (24%) better than
BMI, 0.81~pp (20%) better than RFM, and significantly better than random forest ($-0.13$~pp, $p = 0.004$) and gradient
boosting ($-0.20$~pp, $p = 0.0002$). It also has the smallest variability across folds. The relationship between body
measurements and body fat is therefore well described by _smooth, additive, sex-specific_ effects. The extra
flexibility of tree ensembles to capture interactions does not pay off, and their piecewise-constant fits lose
accuracy in this smooth problem.

#figure(
  image("figures/fig_model_comparison.png", width: 72%),
  caption: [Cross-validated RMSE (dot) $plus.minus$ 1 SD across 15 folds. Grey: baselines. Dark blue: best model.],
) <fig-models>

#para[What the spline model learned.] @fig-shapes shows the fitted curves for four inputs, with
the other inputs held at their sex-specific medians. Waist has the largest effect. In men body fat rises steeply and almost linearly over
the whole waist range, whereas in women the curve flattens above about 100~cm. Given waist, hip still adds fat in both
sexes. _Holding the circumferences fixed_, heavier people have _lower_ predicted body fat: at a given waist and hip, extra
weight is mostly lean mass. This conditional effect is the reverse of the marginal one and shows why weight alone (and
hence BMI) confounds fat with muscle. Because the inputs are collinear, these curves should be read as conditional
effects within the observed data, not as causal effects.

#figure(
  image("figures/fig_spline_shapes.png", width: 100%),
  caption: [Fitted spline effects (centred) by sex for waist, hip, weight and height, with the other inputs at their
    sex-specific medians.],
) <fig-shapes>

== How many measurements are needed? (RQ2)
Nested forward selection was perfectly stable: in all 15 outer folds the selection order was waist, height, hip,
weight, arm circumference, leg length, arm length. @fig-fwd shows the outer-fold RMSE.

- *Waist alone* (with sex and age) gives 3.65~pp with splines, already better than BMI + sex (4.20) and RFM (4.00).
- *Waist + height + hip + weight* gives 3.20~pp, equal to the full seven-measurement model (3.19).
  Arm circumference and the two lengths add almost nothing (changes of 0.02~pp or less).
- Once at least one measurement is included, the spline model is 0.2--0.3~pp better than the linear model at
  every subset size, so the non-linearity matters even with few inputs.

For a phone application this is good news: only waist, hip and height need to be estimated from the scan, plus the
weight that the user types in.

#figure(
  image("figures/fig_forward_selection.png", width: 75%),
  caption: [Nested forward selection: outer-fold RMSE (mean $plus.minus$ SD) as measurements are added in the selected order.],
) <fig-fwd>

== Robustness to measurement error (RQ3)
@fig-noise shows test RMSE as simulated error grows. Among models trained on clean data, the spline model
stays the most accurate up to $sigma approx 2$~cm, where it meets the random forest. It is, however, the most sensitive to error: its smooth curves extrapolate the noise, and its
RMSE reaches the BMI baseline at $sigma approx 3.7$~cm. The linear model breaks even at 4.3~cm and the RFM formula already at 3.2~cm.
The random forest degrades slowly: it predicts by averaging training outcomes, so its predictions are bounded, and it
never falls behind BMI within 5~cm (3.82~pp at $sigma = 5$). Noise-aware training gives the spline model similar robustness
(3.54 vs. 3.83~pp at $sigma = 3$~cm, and still better than BMI at 5~cm) for a cost of only 0.03~pp on clean data. The practical
requirement is therefore that a phone scan should estimate circumferences with an error SD of about 2~cm or less to keep
most of the gain over BMI. If the error is larger, the model should be trained on noise-augmented data.

#figure(
  image("figures/fig_noise_robustness.png", width: 75%),
  caption: [Test RMSE under simulated Gaussian measurement error (5 folds $times$ 5 repetitions). Dotted: spline
    model trained with $sigma = 2$~cm noise augmentation. Dashed: BMI + sex, which uses only weight and height.],
) <fig-noise>

== Agreement and subgroup errors
Bland--Altman analysis (@fig-ba) shows no overall bias for either model. The 95% limits of agreement
narrow from $plus.minus 8.2$~pp (BMI + sex) to $plus.minus 6.3$~pp (splines). Both models shrink towards the mean (lean people are
over-predicted and fat people under-predicted), but much less so for the spline model. The slope of the residual on the true
value is 0.14 versus 0.24.

#figure(
  image("figures/fig_bland_altman.png", width: 88%),
  caption: [Bland--Altman plots of out-of-fold predictions: difference (measured $-$ predicted) against the mean,
    with bias and 95% limits of agreement.],
) <fig-ba>

#figure(
  caption: [Out-of-fold RMSE and mean bias (measured $-$ predicted, pp) by subgroup. NH = non-Hispanic.],
  table(
    columns: 7,
    align: (left, left, right, center, center, center, center),
    toprule,
    [], [], [], table.cell(colspan: 2)[BMI + sex], table.cell(colspan: 2)[Splines + sex int.],
    table.hline(start: 3, end: 5, stroke: 0.5pt),
    table.hline(start: 5, end: 7, stroke: 0.5pt),
    [], [Group], [$n$], [RMSE], [Bias], [RMSE], [Bias],
    midrule,
    [Sex], [Female], [1245], [4.22], [0.00], [3.29], [0.01],
    [], [Male], [1158], [4.20], [0.00], [3.09], [$-0.02$],
    midrule,
    [Ethnicity], [NH White], [737], [4.22], [$-0.05$], [3.16], [$-0.20$],
    [], [NH Black], [460], [4.72], [$-1.85$], [3.17], [$-0.57$],
    [], [NH Asian], [435], [4.19], [$+1.66$], [3.47], [$+1.34$],
    [], [Mexican American], [384], [3.64], [$+0.55$], [2.87], [$-0.18$],
    [], [Other Hispanic], [241], [4.18], [$-0.09$], [3.42], [$-0.64$],
    [], [Other/multiracial], [146], [3.91], [$-0.19$], [3.02], [$+0.27$],
    midrule,
    [BMI class], [$< 25$], [768], [4.71], [$-1.05$], [3.42], [$-0.07$],
    [], [25--30], [748], [4.22], [$+1.21$], [3.21], [$+0.14$],
    [], [$>= 30$], [887], [3.71], [$-0.12$], [2.97], [$-0.07$],
    midrule,
    [Age], [18--29], [740], [4.41], [$-0.82$], [3.08], [$-0.02$],
    [], [30--44], [796], [4.15], [$-0.20$], [3.26], [$+0.02$],
    [], [45--59], [867], [4.08], [$+0.87$], [3.23], [$-0.02$],
    bottomrule,
  ),
) <tab-sub>

@tab-sub shows that the spline model reduces error in every subgroup. It also removes most of the
systematic biases of BMI: the BMI model over-predicts fat in people with BMI $< 25$ and in young adults, and under-predicts in the
overweight group and in people aged 45--59. These biases are corrected because the measurements and age capture body shape and the
age-related shift from lean to fat mass. Ethnicity, which is not an input, is only partly corrected. The bias for
non-Hispanic Black participants shrinks from $-1.85$ to $-0.57$~pp, but non-Hispanic Asian participants remain
under-predicted by 1.34~pp and have the highest RMSE (3.47). This agrees with the known finding that Asian adults
have more body fat at a given BMI and body size~@deurenberg. A deployed model should either be calibrated per
population or be validated on the target population.

#para[Survey weights.] Weighting the evaluation by the MEC exam weights barely changes the picture
(weighted RMSE 3.14 for splines vs. 4.16 for BMI + sex, compared with 3.19 vs. 4.21 unweighted). Refitting the spline model with survey weights did
not improve the weighted error (3.20). The unweighted model is therefore adequate for prediction.

== Secondary target: appendicular lean mass

#figure(
  caption: [Cross-validated performance for appendicular lean mass ($n = 2316$, mean 22.2~kg).],
  table(
    columns: 5,
    align: (left, center, center, center, center),
    toprule,
    [Model], [RMSE (kg)], [% of mean], [MAE (kg)], [$R^2$],
    midrule,
    [BMI + sex], [3.03], [13.6], [2.35], [0.767],
    [Linear], [1.65], [7.4], [1.27], [0.931],
    [Linear + sex int.], [1.55], [7.0], [1.19], [0.939],
    [Splines + sex int.], [1.54], [6.9], [1.17], [0.939],
    [Gradient boosting], [1.75], [7.9], [1.31], [0.922],
    [Random forest], [1.83], [8.2], [1.38], [0.915],
    bottomrule,
  ),
) <tab-alm>

Lean mass is predicted even better than fat in relative terms (@tab-alm). Body measurements halve the BMI
error, from 3.03 to 1.54~kg ($R^2$ from 0.77 to 0.94). Here the linear and spline interaction models are equivalent, which
suggests the relationship between limb lean mass and size is close to linear, and the tree ensembles are clearly worse.

== Sensitivity analyses <sec-sens>
- *Number of spline knots:* 3--6 knots give RMSE 3.18--3.21~pp, so the result does not depend on this choice.
  With 8 knots the RMSE is 3.25, and with 10 knots it is 3.63 with a fold SD of 1.32: too many knots bring back the instability
  described in @sec-models, because outer basis functions again have very few observations.
- *Penalty:* the ridge penalty chosen for the spline model on the full data was $alpha approx 18$. The model is
  lightly regularised, as expected with $n = 2403$ and about 100 basis columns (6 per variable for 8 variables, plus sex and their sex interactions).
- *Survey weights:* see above. They do not change any conclusion.

// =====================================================================
= Discussion
// =====================================================================
#para[Answers to the research questions.]
*RQ1:* body measurements predict DXA body fat with an RMSE of 3.2~pp ($R^2 = 0.86$), a 24% reduction compared with BMI
and 20% compared with RFM. The best model is a penalised additive spline model with sex-specific curves, which is both more
accurate and more interpretable than random forest or boosting. *RQ2:* four inputs (waist, height, hip and weight) are
enough, and waist is by far the most important. *RQ3:* the gain over BMI survives measurement error up to about 3.7~cm
SD for the standard spline model. With noise-aware training, or with a random forest, it survives beyond 5~cm.

#para[Bias--variance perspective.] The results line up with the bias--variance trade-off. The BMI model is
heavily biased: it misses the sex-specific slopes, the waist information and the curvature. Sex interactions remove
part of this bias, and splines remove most of the rest, at little cost in variance thanks to the ridge penalty and large $n$.
Tree ensembles are flexible enough, but they spend their flexibility on interactions that are not needed. Under input noise the
picture flips. The spline model's low bias comes from steep, smooth curves that pass noise straight through to the prediction,
whereas averaging-based forests are biased towards the mean but stable. Noise-aware training is a form of
regularisation (closely related to ridge for linear models) that buys this stability back.

#para[Limitations.]
- _Population:_ cross-sectional U.S. data, ages 18--59, and excluding very heavy people (DXA limits). The
  results may not transfer to older adults, children, athletes or non-U.S. populations, and I found a residual bias for
  Asian participants.
- _Measurement source:_ predictors were taken by trained staff. My noise model (independent Gaussian error) is a
  simplification. Real phone-scan errors may be biased or correlated across measurements, for example from posture and
  clothing.
- _Reference standard:_ DXA is itself an estimate with its own error of about 1--2~pp, which bounds the
  attainable RMSE from below.
- _Validation:_ all estimates are internal (cross-validated within one survey cycle). An external test on
  another NHANES cycle, or on phone-scan data, is the natural next step.

#para[What I would do differently, and future work.]
- _Catch numerical problems earlier._ The unstable spline model with equally spaced knots was found only because
  its fold errors were erratic. Checking how many observations support each basis function before fitting would
  have revealed the problem at once, and is a simple check I would now always run for spline bases.
- _Use a dedicated GAM._ The spline model here is ridge regression on a B-spline basis with one shared penalty.
  A proper GAM with a separate smoothing penalty for each curve, chosen by REML or GCV~@wood, would let smooth
  inputs stay smooth and wiggly inputs bend, and would give confidence bands for the curves in @fig-shapes.
- _External validation._ Fitting on one NHANES cycle and testing on another would show whether the accuracy holds
  over time, and a small study with real phone-scan measurements would replace the simulated noise with real errors.
- _A more realistic noise model._ Phone-scan errors are likely correlated across measurements (a loose shirt
  inflates waist and hip together) and may be biased. Simulating correlated and biased errors, or training directly
  on paired scan/tape data, would give a more honest robustness estimate.
- _Address the population bias._ The under-prediction for Asian participants could be reduced by adding ethnicity as
  an input or by calibrating per population, though including ethnicity raises its own questions of fairness and
  self-reporting that would need to be weighed.

// =====================================================================
= Conclusion
// =====================================================================
Simple body measurements capture most of what BMI misses about body composition. A sex-specific additive spline model
using waist, height, hip and weight predicts DXA body fat to within about 3.2 percentage points and appendicular lean mass to
within about 1.5~kg. For a phone-scan fitness application the key requirement is measurement precision. Circumferences
should be estimated with an error of about 2~cm or better, or the model should be trained with noise augmentation so that it
degrades gracefully. The approach should also be checked for population-specific bias before it is deployed.

#para[Reproducibility.] All results come from `src/final_analysis.py`, which reads the raw NHANES
`.xpt` files and writes every table to `results/` and every figure to `docs/final_report/figures/`.
Seeds are fixed and the CV splits are shared across models.

// =====================================================================
#set text(size: 10pt)
#bibliography("refs.bib", title: "References", style: "ieee")
