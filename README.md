# Institutional monitoring and the evolution of cooperation

Source code for the paper “Institutional Norms and the Evolution of Cooperation in Heterogeneous Norm Ecosystems”.

This agent-based simulation examines how institutional monitoring shapes cooperation and the evolution of private social norms. After each interaction, each observer independently adopts the institution’s assessment of the donor with probability *q*. Otherwise, the observer applies their own private norm. The institutional norm remains fixed while private norms evolve across generations.

## Requirements

The simulation uses Julia and three standard libraries (`Distributed`, `Random`, and `Dates`). No third-party packages are required.

## Running the simulation

**Start with a small test.** The default settings cover 21,008 parameter combinations with 50 independent runs each. A full run generates over one million CSV files and requires substantial computing time, memory, and disk space.

For a test, make a copy of [pubprob_manuscript_en.jl](pubprob_manuscript_en.jl) named `test.jl`. Replace the following assignments in the copy, keeping them in their original locations.

Set the number of generations and runs near the top of the script.

```julia
const num_generations = 5
const simulation = 1
```

Limit the parameter grid in `main()` to one condition.

```julia
error_rates_public = [0.0]
benefit_values = [5.0]
probability_values = [0.05]
public_norms = ["GBGB"]
```

Run the test from a separate working directory containing the copy.

```sh
julia -p 1 test.jl
```

For the full simulation, run the original script from a clean working directory. The following example uses eight worker processes. Adjust the worker count to suit your hardware.

```sh
julia -p 8 pubprob_manuscript_en.jl
```

The script writes output to the current working directory. Repeating a run in the same directory can overwrite existing CSV files.

## Default settings

| Parameter | Value |
| --- | --- |
| Population size | 400 |
| Generations per run | 1,000 |
| Interaction periods per generation | 400 |
| Donation games per period | 400 |
| Cost of cooperation | 1 |
| Benefit-to-cost ratio (*b/c*) | 0 to 5 in steps of 0.2 |
| Institutional-assessment adoption probability (*q*) | 0 to 1 in steps of 0.01 |
| Institutional assessment error | 0% or 1% |
| Action error | 1% |
| Private assessment error | 1% |
| Mutation probability per locus | 1% |
| Independent runs per condition | 50 |

The four institutional norms are Shunning (`GBBB`), Stern judging (`GBBG`), Image scoring (`GBGB`), and Simple standing (`GBGG`). Private norms can take any of the 16 four-letter combinations of good (`G`) and bad (`B`).

## Output

| File | Contents | When written |
| --- | --- | --- |
| `norm_distribution*.csv` | Each agent’s private norm by generation, one file per run | After each run |
| `cooperation_rates_*.csv` | Cooperation rates by generation, one column per run and one file per condition | After all runs finish |
| `logs/simulation_log_*.txt` | Start time and a copy of the script when available | At startup |
| `logs/progress_log_*.txt` | Completed runs | During execution |

**Matching runs and generations.** Cooperation files label runs from `Sim0` to `Sim49` and generations from 1 to 1,000. Norm files use run suffixes from `_1.csv` to `_50.csv` and generations from 0 to 999. For example, generation 1 in `Sim0` corresponds to generation 0 in the matching norm file ending in `_1.csv`. Match runs by column name, since the columns are sorted alphabetically.

## Cooperation measures

The script calculates each generation’s cooperation rate as the fraction of realized actions that were cooperative during the final 80 periods (321–400). For the paper’s main analysis, average these rates over generations 801–1,000 separately for each run to obtain the final cooperation rate *C*.

| Outcome | Final cooperation rate |
| --- | --- |
| Low | *C* ≤ 0.10 |
| Intermediate | 0.10 < *C* < 0.80 |
| High | *C* ≥ 0.80 |

The final 200-generation averages, outcome classifications, and figures are computed separately from the simulation script.

## Reproducibility

The script initializes random number generators without fixed seeds. Independent executions can produce different trajectories and summary statistics under identical parameter settings.

## Citation

If you use this code in your research, please cite the accompanying paper “Institutional Norms and the Evolution of Cooperation in Heterogeneous Norm Ecosystems”.

## License

The source code is distributed under the MIT License.
