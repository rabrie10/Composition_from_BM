# Predicting Body Composition from Body Measurements

Code and results for a project in Statistical Learning (ACIT4510) at OsloMet.

The project asks how well simple body measurements (waist, hip, height, weight and a few others) can predict
body fat percentage measured by DXA, compared with BMI. It uses public data from NHANES 2017–2018 (2403 adults
aged 18–59).

**Main results**

- A spline model with separate curves for men and women predicts DXA body fat with an RMSE of 3.19 percentage
  points. BMI with sex gives 4.20, and the published Relative Fat Mass formula gives 4.00.
- Four measurements (waist, height, hip and weight) are enough to reach this accuracy.
- The spline model stays better than BMI until the measurement error reaches about 3.7 cm (SD). With
  noise-aware training, or with a random forest, the gain lasts beyond 5 cm.

## Repository contents

| Path | Content |
|---|---|
| `src/final_analysis.py` | The full analysis in one script. Every number and figure in the report comes from it, except the BMI/waist scatter plot. |
| `results/` | Output tables from the script (`*.csv`, `summary.json`) and the run log (`run_log.txt`). |
| `notebooks/01_nhanes_exploration.ipynb` | Exploratory analysis. Produces the descriptive figures in `notebooks/figures/`, including the BMI/waist scatter plot used in the report. |
| `requirements.txt` | Python packages needed. |

The data files are not stored in this repository. See the next section.

## Getting the data

Download these three files from the NHANES 2017–2018 pages of the U.S. Centers for Disease Control and Prevention
(<https://wwwn.cdc.gov/nchs/nhanes/>) and place them in `data/raw/nhanes/`:

| File | NHANES component | Content |
|---|---|---|
| `DEMO_J.xpt` | Demographics | Sex, age, ethnicity, survey weights |
| `BMX_J.xpt` | Examination: Body Measures | Weight, height, circumferences, lengths |
| `DXX_J.xpt` | Examination: Dual-Energy X-ray Absorptiometry, Whole Body | Body fat and lean mass |

```
data/raw/nhanes/DEMO_J.xpt
data/raw/nhanes/BMX_J.xpt
data/raw/nhanes/DXX_J.xpt
```

## Running the analysis

The analysis was run with Python 3.13.

```
pip install -r requirements.txt
python src/final_analysis.py            # full run, about 5-10 minutes
python src/final_analysis.py --quick    # fast test run with fewer repeats and trees
```

The script writes the tables to `results/` and the figures to `docs/final_report/figures/` (the folder is created
if it does not exist). Random seeds are fixed and all models use the same cross-validation splits, so a full run
should reproduce the tables in `results/`. Small differences are possible with other package versions.

To reproduce the exploratory figures, open `notebooks/01_nhanes_exploration.ipynb` and run all cells.

## What the script does

1. Merges the three NHANES files, keeps adults aged 18–59 with a valid DXA scan, and drops incomplete cases.
2. Compares nine models for body fat percentage with 5-fold cross-validation repeated 3 times, and tests the
   differences with the corrected resampled t-test (Nadeau and Bengio, 2003).
3. Checks how the number of spline knots affects the result.
4. Finds the smallest useful set of measurements with nested forward selection.
5. Adds simulated measurement noise to test robustness, with and without noise-aware training.
6. Analyses errors on out-of-fold predictions: Bland–Altman, subgroups and survey weights.
7. Repeats the model comparison for appendicular lean mass.
8. Plots the fitted spline curves by sex.

## Data source

Centers for Disease Control and Prevention, National Center for Health Statistics. *National Health and Nutrition
Examination Survey Data, 2017–2018.* Hyattsville, MD: U.S. Department of Health and Human Services.

## Author

Robel Weldemichael Ghebremedhin, OsloMet.
