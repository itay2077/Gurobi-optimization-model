# OPT ONE: Israel power-sector optimization model

Linear capacity-expansion and hourly dispatch model of the Israeli power sector,
2023-2050 (MATLAB + Gurobi). By default it minimizes life-cycle emissions
under a budget and a solar land cap. Set `OBJECTIVE = 'cost'` for the least-cost
solution. Itay's version of the Dor Chen model.

This file is the user guide. Notes for AI coding agents working on the code are in
[`CLAUDE.md`](CLAUDE.md).

## Requirements
- MATLAB (tested on R2025b)
- Gurobi with its MATLAB interface (13.0.x) and a valid license
- The input workbook `ROTH 1 Model - Itay.xlsx` (tracked in this repository)
- About 16 GB of RAM: one scenario has ~4.7 million variables

## First time on a computer
1. Edit `config/machine_paths.m`. It is the only place with paths: the runs folder,
   the Excel file and the Gurobi MATLAB folder. Computers are told apart by
   `getenv('COMPUTERNAME')`; add a `case` for a new computer.
2. In MATLAB, from the project folder:
   ```matlab
   setup_paths            % adds the project folders to the path (once per session)
   run_model_tests(1)     % inputs and settings, ~1 min
   run_model_tests(2)     % + builds the LP and checks its structure, ~3-5 min
   ```
   Every line should read `PASS`. Do not start runs while any test reads `FAIL`.

## Running one run, step by step
1. Open `OPT_ONE_SENS.m` and edit the `THIS RUN` block (see the parameter table below).
   Use `RUN_TAG` and `RUN_DESCRIPTION` to say what the run is for.
2. Optional: `run_model_tests(1)` checks the settings and the Excel before a long run.
3. Run `OPT_ONE_SENS`. It may ask two questions in the Command Window:
   - **Run folder**: `U` = continue the last run (finished scenarios are skipped),
     `C` = choose an existing run folder, `N` = start a new run. For a new run, answer `N`.
   - **Registry check**, only if the code or the Excel changed since this version was
     fingerprinted: `y` if the change cannot change the results (for example a
     refactor or a comment), `n` to stop. After `n`, raise `CODE_VERSION` in
     `config/default_config.m` and run again.
4. Each scenario prints a banner, the Gurobi log and a summary. A cost-minimum
   scenario takes about 10 minutes. An emissions scenario with the budget pre-check
   takes about 20-25 minutes the first time for each land cap.
5. When the run ends, read `tables/KPI_summary.csv` in the run folder printed on the
   last line (`OutDir: ...`).

If MATLAB stops in the middle (crash, Ctrl+C, power), run `OPT_ONE_SENS` again and
answer `U`: finished scenarios are skipped. A scenario with `error.txt` is not
retried; delete its folder to run it again.

## Main parameters
The settings you change most often are in the `THIS RUN` block of `OPT_ONE_SENS.m`.
Every other setting has a default, with its documentation, in
`config/default_config.m`; to change it for one run, add a line `cfg.NAME = value;`
to the `THIS RUN` block.

| Parameter | Meaning | Typical value |
|---|---|---|
| `OBJECTIVE` | `'emissions'`: minimise life-cycle emissions under the budget. `'cost'`: least cost, no budget | `'emissions'` |
| `areaList` | Solar land caps to run [km2]. One scenario per value | `[400 600 1000]` |
| `budgetList` | Budgets to run [NIS, present value 2023-2050]. Ignored for `'cost'` | `[420 450] * 1e9` |
| `TEST_CELLS` | Run only some budget x land cells: rows `[budget_bn area_km2]`. `[]` = full grid | `[]` |
| `ENABLE_NUCLEAR` | Allow 3 GW of nuclear, built at the end of 2042 | `false` |
| `RE_TARGET_2050` | Minimum renewable share of generation in 2050 (0-1). 0 = no constraint | `0` |
| `RUN_TAG`, `RUN_DESCRIPTION` | Short tag in the run folder name, and one sentence on the purpose | |
| `solarRampList`, `battRampList` | Upper cap on yearly builds, in 100 MW steps. `RAMP_SCHEDULE` is the binding limit | `200` |
| `RAMP_SCHEDULE` | Yearly build-rate limit [GW/yr] for solar and batteries, at anchor years | see `default_config.m` |
| `ENABLE_BETA_SWEEP`, `betaList_onEnabled` | Battery capacity credit beta in the reserve margin | `true`, `1` |
| `DEMAND_PATH` | `'excel'` (Noga 2022, as in the Excel) or a sensitivity path | `'excel'` |
| `DC_FLAT_MW`, `DC_START_YEAR` | Extra flat load (data centres) [MW] from a given year | `0` |
| `LEGACY_RETIRE` | Retirement schedule of the existing fleet | coal out 2030, 8 GW gas out 2040 |
| `CARBON_PRICE` | Carbon price inside the cost [NIS/tCO2e] | `200` |
| `EPS_COST_TIEBREAK` | Small cost term that picks the cheapest of equal-emission solutions | `0.01` |
| `SKIP_INFEASIBLE_BUDGETS` | Pre-check: skip budgets below the cost-minimum of their land cap | `true` |
| `CODE_VERSION` | Model version. Raise it only when a change alters the results | `5` |

## Input data
Everything is read from `ROTH 1 Model - Itay.xlsx` by `model/load_inputs.m`:

| Sheet | Range | Content |
|---|---|---|
| `ROTH 1.0` | J6:J245285 | Hourly demand 2023-2050 [MW] |
| `ROTH 1.0` | L6:L8765 | Solar capacity factor of one year (repeated every year) |
| `capex`, `opex`, `var-opex` | year rows x 5 sources | Capital cost [NIS/MW], fixed O&M [NIS/MW-yr], variable cost [NIS/MWh] |
| `PVEmissions` | C9:C36 | Life-cycle emission factor of PV by year [t/MWh] |
| `StoargeEmission` | C8:C35 | Life-cycle emission factor of storage by year [t/MWh] |
| `area` | A:G | Solar land intensity by year (column G, dunam/MW) |
| `Read Me` | B2, B3 | Switches used by the sensitivities: data centres, battery capex multiplier |

Source order in every table: 1 nuclear, 2 solar, 3 gas, 4 coal, 5 battery. Cost rows
are read by position: row 1 = 2023 ... row 28 = 2050.

## Output
```
<runsRoot>/OPT_ONE_SENS/V5/
  V5_index.xlsx                     all runs and scenarios of version 5
  V5-R12_EMIS_noNuc_..._6sc/        one run
    tables/KPI_summary.csv          one row per scenario (the main result)
    tables/KPI_summary.mat
    scenarios/V5_R12_S001_.../
      results_heavy.mat             full results (RES): hourly U, K, Z, battery, costs by year
      kpi_row.csv                   the scenario's KPI row
      run.log                       console output of the scenario
    costmin_cache.csv               cost-minimum of each land cap (budget pre-check)
    meta/                           run_cfg.mat (all settings), run_config.json, code snapshot
```

Main KPI columns (money in NIS, present value 2023-2050 at 6%):

| Column | Meaning |
|---|---|
| `TotalCost_AllYears` | Total discounted cost: CAPEX + OPEX + carbon cost |
| `TotalEmissions_AllYears` | Life-cycle emissions 2023-2050 [tCO2e] |
| `RenewablesPct2050` | Share of 2050 generation from solar, batteries and nuclear [%] |
| `Cap2050_Solar`, `_Gas`, `_Battery`, ... | Installed capacity at the end of 2050 [MW] |
| `SolarLand_km2` | Peak land used by solar [km2] |
| `LandFullYear` | First year in which the land cap is full |
| `Dual_Land_Sum` | Shadow price of land, summed over years (emissions per km2, or million NIS per km2 for cost runs) |
| `Dual_Budget` | Emissions avoided per extra million NIS of budget (0 if the budget does not bind) |
| `LCOE_*_NIS_per_kWh` | Levelised cost of electricity, all years / 2024 / 2050 |
| `TotalDump_AllYears_MWh` | Curtailed solar |
| `CostMin_Area`, `BudgetVsMin_pct` | Cost-minimum of the land cap, and how far the budget is above it |
| `ResultStatus` | `OPTIMAL`, `INFEASIBLE_BUDGET` (not solved: budget below cost-minimum), `TIME_LIMIT`, ... |

`yearly_export(runDir)` writes `yearly_summary.csv` with year-by-year results of
every scenario in a run. The scripts in `analysis/` make the paper figures from
these files.

## Sensitivity analyses
```matlab
run_sensitivities('base', 'dry')   % print what would run, solve nothing
run_sensitivities('base')          % D1, A15, A15L, B06, B025, B0
run_sensitivities('D2')            % needs 'Read Me'!B2 = 1 in the Excel
run_sensitivities('S')             % needs 'Read Me'!B3 = 1.5 in the Excel
```
The settings are listed in `runner/sensitivity_settings.m`. Each one runs as a
least-cost phase and an emission-minimum phase. Progress is saved in
`sens_log.csv`, so after an interruption just call the same command again. Before
the first automated run after a code change, answer the registry question once with
a short manual run, otherwise the automated run stops at that question.

## Common problems
| Symptom | Cause and fix |
|---|---|
| `Undefined function 'machine_paths'` | Run `setup_paths` from the project folder |
| `Undefined function 'gurobi'` | Wrong `gurobiPath` in `config/machine_paths.m` |
| The run stops at "model code changed since V5" | Answer `y` if the change cannot alter results; otherwise raise `CODE_VERSION` |
| `INFEASIBLE_BUDGET` rows | The budget is below the cost-minimum of that land cap. This is a result, not an error |
| Very slow model build or "Out of memory" | Close other programs; one scenario needs several GB of RAM |
| `error.txt` in a scenario folder | Read it; the scenario is not retried until its folder is deleted |

## Code versions with Git

The code lives in the lab's private repository
[BGU-Biomechanics-and-Robotics/israel-power-lp](https://github.com/BGU-Biomechanics-and-Robotics/israel-power-lp).
Only code, documentation and the input workbook are stored there. Run outputs,
Word and PowerPoint files, figures and videos stay on your computer (see `.gitignore`).

| Term | Meaning |
|---|---|
| Repository | The project folder plus its full history: one copy on your computer, one on GitHub |
| Commit | A saved snapshot with a message saying what changed; you can go back to any commit |
| Branch | A separate line of work; `main` is the official version |
| Push / Pull | Upload your commits to GitHub / download new commits from GitHub |
| Remote | The GitHub address of a repository. This project has `lab` (the lab repository) and `origin` (the older personal one, `itay2077/Gurobi-optimization-model`) |

### Set up a new computer (once)
1. Install [Git for Windows](https://git-scm.com/download/win). Optional: the GitHub CLI
   (`winget install --id GitHub.cli`), then sign in with `gh auth login`.
2. Download the code:
   ```powershell
   git clone https://github.com/BGU-Biomechanics-and-Robotics/israel-power-lp.git D:\israel-power-lp
   ```
   The first time, a GitHub sign-in window opens; use an account that is a member of
   the organization.
3. Edit `config/machine_paths.m` for this computer (runs folder, Excel, Gurobi), then in
   MATLAB: `cd D:\israel-power-lp`, `setup_paths`, `run_model_tests(1)`.

A folder created with `git clone` calls the lab repository `origin`, not `lab`. Use
`origin` in place of `lab` in the commands below on such a computer.

### Save and upload your changes
From the project folder, in PowerShell:
```powershell
git status                         # what changed since the last commit
git add -A                         # mark all changed files
git commit -m "Short description of the change"
git push lab main                  # upload to the lab repository
```
Write the message as what the change does, for example
`Add data-centre load from 2027 to the demand path`.

### Get the latest code on another computer
```powershell
git pull
```
Commit or discard your own local changes first; `git status` shows them.

### Bigger changes: work on a branch
For a change that may take several steps (for example a new constraint), work on a
branch so `main` stays runnable:
```powershell
git switch -c new-constraint       # create a branch and move to it
# ... edit, run the checks, commit as above ...
git push lab new-constraint        # upload the branch
```
On GitHub, open a pull request from the branch to `main`, look over the changes,
and press Merge when the checks pass. Then on each computer: `git switch main`, `git pull`.

### Good to know
- A commit that changes files in `model/` or `runner/` makes the next new run ask
  "model code changed since V5". Answer `y` only if results cannot change; otherwise
  raise `CODE_VERSION` (see "Versions" below).
- When a tracked file is removed from Git, the next `git pull` or merge also deletes it
  from disk on other computers. Keep a copy first if you still need it locally.
- Never commit passwords, license files or keys.

## How the model works

The model has two layers. **Layer 1** is the path a run takes through the code.
**Layer 2** is what the linear program itself decides. An interactive version of
both diagrams, where clicking a block explains it and highlights the related
blocks in the other layer, is in [`docs/model_map.html`](docs/model_map.html).

### Layer 1: the run path in the code

```mermaid
flowchart TD
    entry["OPT_ONE_SENS.m<br/>THIS RUN block"]
    sens["run_sensitivities.m<br/>8 settings x cost / emis"]
    config["default_config.m<br/>+ finalize_config.m"]
    paths["machine_paths.m<br/>runs folder, Excel, Gurobi"]
    batch["run_batch.m<br/>one run, start to end"]
    registry["registry.m<br/>run folder, version, fingerprint"]
    inputs["load_inputs.m<br/>Excel to data"]
    params["build_params.m<br/>data + cfg to P"]
    grid["scenario grid<br/>budget x land x beta"]
    subgraph loop["for each scenario"]
        pre["pre-check<br/>cost-min of the land cap"]
        lp["build_lp.m<br/>constraints C1-C14"]
        solve["solve_lp.m<br/>Gurobi barrier"]
        kpis["compute_kpis.m<br/>RES and KPIs"]
        pre --> lp --> solve --> kpis
    end
    outputs[("results_heavy.mat, kpi_row.csv<br/>KPI_summary.csv, V5_index.xlsx")]

    entry -- cfg --> batch
    sens -- cfg --> batch
    config --> entry
    config --> sens
    paths --> batch
    batch --> registry
    batch --> inputs --> params --> grid --> pre
    kpis --> outputs
```

**OPT_ONE_SENS.m** is the entry point for a manual run. You edit its `THIS RUN`
block (land caps, budgets, objective, nuclear, RE target, run tag). The script builds
`cfg` from `default_config`, applies these changes, calls `finalize_config` and hands
everything to `run_batch`.

**run_sensitivities.m** runs the paper's sensitivity analyses. Each setting
(`runner/sensitivity_settings.m`) runs in two phases: least cost per land cap, which
gives C*, then minimum emissions at budgets of f x C*. Its settings are built from
`default_config` by `runner/sensitivity_cfg.m`. The `THIS RUN` block is not used.
Progress is logged in `sens_log.csv`, so an interrupted call can simply be repeated.

**default_config.m / finalize_config.m** hold every run setting in one place, each
with its documentation: build-rate schedule, demand path, retirement table, carbon
price, tie-breaking term and budget pre-check. `finalize_config` derives `betaList`
and sets the budget to 1e13 when the objective is cost.

**machine_paths.m** is the only place with paths. The computer is recognised by
`COMPUTERNAME` (lab PC or personal PC).

**run_batch.m** manages one run. It picks the run folder (resume or new), reads the
inputs, builds the scenario grid, loops over the scenarios, and at the end writes
`KPI_summary` and updates the version index. A scenario that already has
`results_heavy.mat`, `infeasible_budget.txt` or `error.txt` is skipped, so a stopped
run can be resumed.

**registry.m** gives each run an ID (for example V5-R12) and its own folder. It
fingerprints the code in `model/` and `runner/` and the Excel file. When the
fingerprint changes, the run asks once whether results are expected to stay the
same. If they are, the version is kept. If not, raise `CODE_VERSION`.

**load_inputs.m** reads `ROTH 1 Model - Itay.xlsx` as is: hourly demand, a one-year
solar capacity-factor profile, CAPEX / fixed OPEX / variable OPEX, life-cycle emission
factors of PV and storage, and land per MW by year (sheet `area`). No run settings
are applied at this stage.

**build_params.m** builds `P`, the parameters shared by all scenarios. It applies the
demand path and the optional data-centre load. It builds the retirement schedule of
the existing fleet, the land intensity of each PV vintage and the build-rate
schedule, and adds the technology constants: lifetimes, emission factors, the 6%
discount rate and the battery parameters.

**Scenario grid.** Every combination of budget, land cap and beta is one scenario.
`TEST_CELLS` keeps only selected cells.

**Pre-check** runs only when the objective is emissions. For each land cap the
cost-minimum is solved once and cached in `costmin_cache`. A budget below it cannot
be feasible, so that scenario is recorded as `INFEASIBLE_BUDGET` without solving it.

**build_lp.m** builds the LP: about 4.7 million variables, 5.6 million constraints
and 14 million non-zeros. Every constraint in Layer 2 is built here. The variable
blocks (`lp_index.m`) are U (generation), Z (builds), K (capacity), ChB (battery
charging), Dump (curtailment), E (battery energy) and C (cumulative cost).

**solve_lp.m** solves with Gurobi: barrier, then crossover, NumericFocus 1 and a
4-hour time limit per scenario. A cost-minimum scenario takes about 10 minutes.

**compute_kpis.m** extracts the solution and computes the shadow prices (land per
year, and the budget net of the tie-breaking term). It also computes the discounted
costs by source and year, LCOE, the 2050 renewable share, 2050 capacities,
curtailment, and the year in which the land cap fills up.

**Outputs.** Each scenario gets `scenarios/<name>/results_heavy.mat` (the full `RES`)
and `kpi_row.csv`. Each run gets `tables/KPI_summary.csv`, and `meta/` with the
settings (`run_cfg.mat`) and a copy of the code. The scripts in `analysis/` read
these files.

### Layer 2: what the model decides

The LP makes two kinds of decisions: how much to build at the end of each year
(investment), and which source produces in each hour (dispatch). Three coupling
constraints connect them. Demand and the reserve margin **force** capacity up;
land, the build rate and the budget **hold it back**; the objective picks the mix.

```mermaid
flowchart TB
    subgraph inv["Every year-end: investment, 2023-2050"]
        direction LR
        land{{"Land cap C6"}}
        ramp{{"Build rate C8"}}
        build["Build Z<br/>new MW per source"]
        capacity["Capacity K<br/>C3: + builds - retirements"]
        legacy["Legacy fleet<br/>coal out 2030, 8 GW gas out 2040"]
        land -- limits --> build
        ramp -- limits --> build
        build --> capacity
        legacy -- retire --> capacity
    end

    subgraph link["Coupling: where investment meets dispatch"]
        direction LR
        uk{{"Capacity limits output<br/>U <= K, PV <= cf x K, E <= 4K"}}
        reserve{{"Reserve margin C13<br/>K_firm + beta x K_batt + 1.2 U_pv >= 1.2 D"}}
        budget{{"Budget C7<br/>CAPEX + O&M + var. cost + carbon <= B"}}
    end

    subgraph disp["Every hour: dispatch, 245,280 hours"]
        direction LR
        gas["Gas"]
        coal["Coal"]
        nuclear["Nuclear, must-run"]
        solar["Solar PV<br/>cf x K"]
        split["Split C2<br/>grid + ChB + Dump"]
        battery["Battery E<br/>4 h, C9-C11b"]
        demand["Demand C1<br/>sum U = D every hour"]
        re{{"RE 2050 C14"}}
        gas --> demand
        coal --> demand
        nuclear --> demand
        solar --> split
        split -- to grid --> demand
        split -- ChB --> battery
        battery -- discharge --> demand
        re -- "caps gas + coal" --> demand
    end

    objective(["Objective: min life-cycle emissions of all sources + eps x C(T)"])

    capacity -- limits --> uk
    reserve -- forces firm K --> capacity
    capacity -- CAPEX, O&M --> budget
    uk -- "U <= K" --> disp
    demand -- "must be met: needs K" --> uk
    demand -- peak demand --> reserve
    disp -- "var. cost, carbon" --> budget
    disp -- "life-cycle emissions of every source" --> objective
    budget -. "eps x C(T)" .-> objective
```

#### Investment

**Build Z** is the investment decision: how many MW of each source to build at the
end of each year. Solar, gas, coal and batteries are built in 100 MW steps, nuclear
in 1,000 MW steps (C4). Nuclear can be built only every 20 years (C5). A build at the
end of year y enters service in year y+1.

**Capacity K** is the installed capacity. At each year-end it grows by the new builds
and shrinks by retirements (C3). A new vintage retires after its lifetime: 30 years
for solar, gas and coal, 20 for batteries, 60 for nuclear. K is the link between the
two layers: the three coupling constraints below decide how much K is needed and
what it costs.

**Legacy fleet** is the capacity installed in 2023: 5.9 GW solar, 11.7 GW gas,
5.6 GW coal and 0.37 GW batteries. Coal leaves on 1.1.2030 and 8 GW of old gas leaves
on 1.1.2040 (`LEGACY_RETIRE` in `default_config.m`). Each retirement opens a gap that
new builds must fill.

**Land cap (C6).** Each PV vintage occupies land at the intensity of the year it
entered service (sheet `area`, dunam per MW). The constraint is written once per
year, and its shadow price is saved in `Dual_Land_year`.

**Build rate (C8)** caps the new builds in each year. The schedule has anchor years
per source (default: solar 2.25 GW/yr in 2025 rising to 6.75 GW/yr in 2050), with linear
interpolation between them. Builds that replace retired capacity count against the
cap.

#### Coupling

**Capacity limits output** is the first link. In every hour each source is limited by
its capacity: gas, coal and nuclear up to K (C2b), solar up to cf x K (C2), and the
battery up to K in power and 4 x K in energy (C10, C11). Because demand must be met
in every hour (C1), this is how demand forces the model to build enough capacity in
every year.

**Reserve margin (C13)** is the second link. In the 20 critical hours of each year
(the 10 highest-demand hours and the 10 highest-demand hours without sun), firm
capacity must cover 120% of the demand left after solar. Nuclear, gas and coal count
in full; batteries count for a share beta of their capacity. This is what keeps gas
capacity in the system even when it hardly produces. It ties K to the demand and the
solar output of those hours.

**Budget (C7)** is the third link. The cumulative discounted cost C(T) collects costs
from both layers. From investment: CAPEX as an annuity over the asset's lifetime, and
fixed O&M. From dispatch: variable cost and a carbon price of 200 NIS per tonne on
life-cycle emissions. With the emissions objective, C(T) is capped by the budget.
With the cost objective there is no cap, and C(T) is what is minimised.

#### Dispatch

**Demand (C1).** In each of the 245,280 hours from 2023 to 2050, total generation to
the grid (gas, coal, nuclear, solar and battery discharge) equals demand. The demand
path is Noga 2022, about 78 TWh in 2023. Demand drives the whole model: it pulls
capacity up through the hourly capacity limits and, at peak hours, through the
reserve margin.

**Gas, coal and nuclear** produce up to their capacity. Life-cycle emission factors
are 0.486 t/MWh for gas, 0.9 t/MWh for coal and 0.012 t/MWh for nuclear. Coal gets no
new builds (its build cap is 0). Nuclear is optional (`ENABLE_NUCLEAR`): when on, 3 GW are built at the end of
2042 and run at full load every hour (C12b).

**Solar PV** can produce, in each hour, the hour's capacity factor times the
installed capacity. **Split (C2)** sends all of it to one of three uses: the grid,
battery charging (ChB) or curtailment (Dump). The PV life-cycle emission factor
changes by year (sheet `PVEmissions`) and applies to all of it, curtailment included.

**Battery E** is the battery energy balance (C9-C11b): 4 hours of storage, 0.95
charging efficiency and 0.90 discharging efficiency. It charges from solar only.
Its life-cycle emission factor changes by year (sheet `StoargeEmission`) and applies
to the discharge.

**RE 2050 (C14)** limits gas and coal generation in 2050 to (1 - `RE_TARGET_2050`)
of demand. A value of 0 turns it off.

#### Objective

Minimise total life-cycle emissions in tonnes CO2e, summed over **every technology**
and every hour: gas, coal and nuclear on their generation, solar on all its output
(grid, battery charging and curtailment), and storage on its discharge. The term eps x C(T), with eps = 0.01 t per million NIS, picks the cheapest
solution among those with the same emissions. With `OBJECTIVE = 'cost'`, C(T)
itself is minimised.

## Layout
```
OPT_ONE_SENS.m          entry point: settings of one run (THIS RUN block)
setup_paths.m           adds the folders below to the MATLAB path
config/   default_config.m (all settings, documented), finalize_config.m,
          machine_paths.m, changes_text.m
model/    load_inputs.m    Excel -> data, as is
          build_params.m   data + settings -> common parameters P
          build_lp.m       constraints C1-C14 -> Gurobi model
          solve_lp.m       Gurobi parameters and solve
          compute_kpis.m   solution, shadow prices, costs, KPIs (RES)
          lp_index.m       column layout of the LP
          solve_opt_one_once.m  build + solve + KPIs for one scenario
runner/   run_batch.m      one run: folder, scenario grid, loop, KPI summary
          run_sensitivities.m, sensitivity_settings.m, sensitivity_cfg.m
          classify_budget.m (budget pre-check)
registry/ run registry (versions, run folders, index), result lookup, yearly_export
analysis/ plots and exports that read run results
tests/    run_model_tests.m, verify_results.py, refactor checks (compare_to_baseline.m)
docs/     model and paper context notes
```

## Versions (CODE_VERSION)
`CODE_VERSION` in `config/default_config.m` changes only when a code or data change
changes the results. The registry fingerprints the code in `model/` and `runner/`
and the Excel file. After a change that does not affect results (for example a
refactor), the first new run asks once whether to keep the version. Answer `y`.
