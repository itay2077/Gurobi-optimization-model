# CLAUDE.md: notes for AI agents working on OPT ONE

Read `README.md` first for what the model is, how a user runs it, the inputs and
the outputs. This file covers what an agent needs in order to run, change and
verify the code safely.

## Working with the user
- Work in small steps. Propose a plan and get explicit approval before writing code.
  After each step, report what changed and how it was verified, then stop.
- No new MATLAB toolboxes or external libraries without the user's approval.
- All code comments are in English.
- Never change model results silently. A change that alters results needs the
  user's approval and a `CODE_VERSION` bump (see "Versions" below).
- Do not commit run outputs, `.mat` files, figures, Word or PowerPoint files
  (see `.gitignore`). Only code, docs and `ROTH 1 Model - Itay.xlsx` are tracked.
- Work on a branch, not on `main`.
- `docs/thesis_model_context.md` and `docs/paper_model_context_v3.md` are older
  context notes. They describe the code before the refactor (single
  `OPT_ONE_SENS.m`, `run_overrides.m`). Where they conflict with this file or the
  code, this file and the code win.

## Environment
- MATLAB R2025b, Gurobi 13.0.x. `matlab` is on PATH on the personal PC.
- Paths: `config/machine_paths.m` only (personal PC and lab PC `RAZIEL-LAB`).
  On the personal PC the runs folder is the project folder itself, so run outputs
  live in `OPT_ONE_SENS/` inside the repo (git-ignored, ~30 GB).
- The project sits in OneDrive under a Hebrew path. Always quote paths. Write text
  files as UTF-8.
- Run MATLAB headless from a shell:
  ```
  matlab -batch "addpath('<project>'); setup_paths(); r = run_model_tests(1);"
  ```
  Run long jobs in the background and write the log to a file. Run independent
  heavy jobs one after another in separate `matlab -batch` processes: two LP
  builds in one process can exhaust the 16 GB of RAM and slow the build ~10x.
- `OPT_ONE_SENS.m` and `registry.m` use `input()` (run folder choice, registry
  question). In `-batch` mode `input()` fails. For automated runs set
  `cfg.AUTO_NEW_RUN = true` and call `run_batch` directly (see "Running from code").

## Code map
```
OPT_ONE_SENS.m      entry script: cfg = default_config(); THIS RUN edits; finalize_config; run_batch
setup_paths.m       addpath for all folders below
config/             default_config (all settings), finalize_config (derived), machine_paths, changes_text
model/              load_inputs -> build_params -> build_lp -> solve_lp -> compute_kpis
                    lp_index (column layout), solve_opt_one_once (wrapper: build + solve + KPIs)
runner/             run_batch (one run), run_sensitivities + sensitivity_settings + sensitivity_cfg,
                    classify_budget
registry/           registry (versions, run folders, fingerprint, index), find_run_kpi,
                    find_scenarios, registry_root, yearly_export
analysis/           figures and exports; they read run folders, never the model code
tests/              run_model_tests, load_run_config, compare_to_baseline, capture_baseline,
                    verify_results.py
docs/               model_map.html (interactive diagram), older context notes
```

Data flow: `cfg` (struct of settings) -> `D = load_inputs(xlsFile)` (Excel as is) ->
`P = build_params(cfg, D)` (shared parameters, called `P_common` in the runner) ->
per scenario `RES = solve_opt_one_once(maxCost, maxArea, maxRamp, beta, P)` ->
`results_heavy.mat` (`RES`) and `kpi_row.csv`.

## The LP
- Variable blocks, in order (`model/lp_index.m`, T = 245,280 hours, 5 sources):
  `U(i,t)` generation, `Z(i,t)` build steps, `K(i,t)` capacity, `ChB(t)` solar to
  battery, `Dump(t)` curtailment, `E(t)` battery energy, `C(t)` cumulative cost.
  Source order everywhere: 1 nuclear, 2 solar, 3 gas, 4 coal, 5 battery.
- Constraints in `model/build_lp.m`: C1 demand, C2 solar split, C2b U <= K, C3
  capacity dynamics with retirement, C4 build window (year-end hours only), C5
  nuclear every 20 years, C6 land by vintage (one row per year), C7 discounted cost
  accumulation, C8 build-rate limit on Z, C9-C11b battery, C12b nuclear must-run,
  C13 reserve margin at 10 peak + 10 no-sun peak hours per year, C14 RE share 2050.
- Money is scaled to million NIS inside the LP (`SCALE = 1e6`); the budget is the
  upper bound on `C(T)`. KPIs in `RES` are in NIS.
- Objective: life-cycle emissions [t] + `EPS_COST` x `C(T)` (emissions run), or
  `C(T)` (cost run). Reported emissions subtract the tie-breaking term.
- Builds happen at year-end hours `t = 8760*y` and count from year y+1.
- The LP is built with `addCoef` and global triplet arrays. It is slow (2-4 min per
  build) but exact. Vectorising it is a known improvement; it needs the user's
  approval and must pass `compare_to_baseline`.
- Gurobi: barrier + crossover, NumericFocus 1, BarHomogeneous 1, 4 h time limit
  (`model/solve_lp.m`). A cost run solves in ~10 min.

## Settings
- Every setting lives in `config/default_config.m` with its documentation. To add
  one: add it there with a comment, use it through `cfg` (in `build_params` or
  `run_batch`), and record it in the registry if it defines the run.
- Derived settings (`betaList`, budget 1e13 for cost runs) are set only in
  `config/finalize_config.m`. Call it after all changes to `cfg`.
- Sensitivities: add an entry in `runner/sensitivity_settings.m` as
  `{name, value; ...}` changes. `sensitivity_cfg.m` builds the cfg from
  `default_config`, not from `OPT_ONE_SENS.m`.

## Versions and the registry
- `CODE_VERSION` (in `default_config.m`, currently 5) changes only when a code or
  data change alters results. Runs are stored per version: `OPT_ONE_SENS/V5/...`.
- The registry fingerprints all `.m` files in `model/` and `runner/` plus the Excel
  file. Any edit there, even a comment, makes the next new run ask the user whether
  results are unchanged. Tell the user to expect that question.
- Every run folder keeps `meta/run_cfg.mat`, `meta/run_config.json` and a copy of
  the fingerprinted code in `meta/code_snapshot/`.

## Verifying a change
Pick the checks by what the change touches. All must pass before a commit.

| Change | Check |
|---|---|
| Anything | `run_model_tests(1)`: settings, Excel, demand path, costs (~1 min) |
| `build_params`, `build_lp`, `lp_index`, settings defaults | `compare_to_baseline`: rebuilds the LP of two reference cases and compares `A`, `rhs`, `obj`, `sense`, `lb`, `ub` and `P` to `tests/baseline/baseline_v5.mat` (~5 min). It uses `default_config` plus the baseline's own settings (`baseline_changes` in the file), not the THIS RUN block. Must print IDENTICAL for a change that should not alter results. If a default in `default_config.m` changes on purpose, add the old value to `baseline_changes` |
| Model structure (intended change) | `run_model_tests(2)` (LP structure checks); then capture a new baseline with the user's approval |
| `compute_kpis` | Recompute `RES` from a saved solution and compare every field: load `results_heavy.mat`, `build_lp` with `RES.P` and `RES.meta`, `compute_kpis(RES.result, ...)` |
| `run_batch`, runner, registry | End-to-end: call `run_batch` with `cfg.AUTO_NEW_RUN = true` and `MP.runsRoot` set to a scratch folder; compare `kpi_row.csv` with a stored run. Reference: V5-R08 (cost, 3,000 km2, RE 100%) and V5-R09 (emissions, budget 525 bn, same settings) |
| Results checked independently | `python tests/verify_results.py <results_heavy.mat>` (numpy, h5py) |

`tests/baseline/` is git-ignored and local. If it is missing, ask the user before
creating a new one: the baseline must come from code whose results are trusted.

## Running from code
```matlab
setup_paths();
W   = load_run_config(root);       % cfg exactly as OPT_ONE_SENS.m would build it, plus D and P
cfg = W.cfg;  cfg.AUTO_NEW_RUN = true;
MP  = machine_paths();  addpath(MP.gurobiPath);
MP.runsRoot = '<scratch folder>';  % keep test runs out of the real registry
entry = struct('scriptFile', fullfile(root, 'OPT_ONE_SENS.m'), 'changes', {{}});
outDir = run_batch(cfg, MP, entry);
```
Never write test runs into the real runs folder: they would get real run numbers in
the version index.

## Known pitfalls
- `results_heavy.mat` files must stay readable by `analysis/` scripts and
  `verify_results.py`. Do not rename or remove `RES` fields.
- KPI columns are listed once in `kpi_columns()` in `runner/run_batch.m`. Adding a
  column: add it there and fill it in `kpi_row()`. Old rows get NaN in the summary.
- Cost sheets are read by row position (row 1 = 2023). Extra filled columns next to
  the cost tables are read as sources and break the model; `run_model_tests(1)`
  checks for this.
- `INFEASIBLE_BUDGET` and `INFEASIBLE_COSTMIN` rows are results, not errors.
- Scenario folders with `error.txt` are skipped on resume until deleted.
