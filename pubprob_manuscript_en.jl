using Distributed
using Random
using Dates

# --- Set up parallel workers ---
if nprocs() == 1
    addprocs()
end

# =========================
# Logging (main process only)
# =========================
function save_simulation_log(script_path::String=abspath(PROGRAM_FILE), log_dir::String="logs")
    isdir(log_dir) || mkpath(log_dir)
    now = Dates.now()
    tsfmt = Dates.DateFormat("yyyymmdd_HHMMSS")
    isot  = Dates.DateFormat("yyyy-mm-dd\\THH:MM:SS")
    timestamp = Dates.format(now, tsfmt)

    script_log_path = joinpath(log_dir, "simulation_log_$(timestamp).txt")
    open(script_log_path, "w") do io
        write(io, "# Simulation started at: $(Dates.format(now, isot))\n\n")
        try
            if !isempty(script_path) && isfile(script_path)
                src = read(script_path, String)
                write(io, src)
            else
                write(io, "# [Warn] script source not available in this context.\n")
            end
        catch
            write(io, "# [Warn] failed to read script source: $script_path\n")
        end
    end

    progress_log_path = joinpath(log_dir, "progress_log_$(timestamp).txt")
    println("Simulation log: $script_log_path")
    println("Progress log: $progress_log_path")
    return progress_log_path
end

@everywhere begin
    using Random

    # ========== Simulation parameters ==========
    const num_agent = 400              # Number of agents
    const num_periods = Int(400)       # Interaction periods per generation
    const cost_of_cooperation = 1.0    # Cost of cooperation
    const num_generations = 1000       # Number of generations
    const mutation_rate = 0.01         # Mutation probability per locus
    const simulation = 50              # Independent runs per parameter combination

    # Seed each process independently. Set explicit seeds here if needed.
    Random.seed!()

    # ========== Type definitions ==========
    mutable struct Agent
        id::Int
        payoff::Float64
        norm::Vector{Char}           # Four entries, each 'G' or 'B'
        reputation::Vector{Char}     # One entry per agent, either 'G' or 'B'
    end

    mutable struct PublicInstitution
        norm::Vector{Char}           # Four entries
        reputation::Vector{Char}     # One entry per agent
    end

    # ========== Helper functions ==========
    normstring(v::Vector{Char}) = String(v)

    function new_agent(id::Int)
        # Initialize each of the four norm entries independently as G or B.
        norm = [rand(Bool) ? 'G' : 'B' for _ in 1:4]
        rep = fill('G', num_agent)
        rep[id] = 'G'
        Agent(id, 0.0, norm, rep)
    end

    function decide_action(agent::Agent, recipient_rep::Char)::Char
        ns = normstring(agent.norm)
        if ns == "GGGG"
            return 'C'
        elseif ns == "BBBB"
            return 'D'
        end
        return recipient_rep == 'G' ? 'C' : 'D'
    end

    @inline function update_reputation_rule(norm::Vector{Char}, donor_action::Char, recipient_rep::Char)::Char
        if recipient_rep == 'G' && donor_action == 'C'
            return norm[1]
        elseif recipient_rep == 'G' && donor_action == 'D'
            return norm[2]
        elseif recipient_rep == 'B' && donor_action == 'C'
            return norm[3]
        else # recipient_rep == 'B' && donor_action == 'D'
            return norm[4]
        end
    end

    # Shuffle the agents and pair each donor with the next agent in the circular order.
    function assign_roles(n::Int)
        perm = randperm(n)
        pairs = Vector{Tuple{Int,Int}}(undef, n)
        @inbounds for i in 1:n
            donor = perm[i]
            recipient = perm[ i == n ? 1 : i+1 ]
            pairs[i] = (donor, recipient)
        end
        return pairs
    end

    # Calculate selection weights. Avoid @simd in loops with break.
    function calculate_selection_weights(agents::Vector{Agent})
        payoffs = [a.payoff for a in agents]
        allsame = true
        first = payoffs[1]
        @inbounds for i in 2:length(payoffs)
            if payoffs[i] != first
                allsame = false
                break
            end
        end
        if allsame
            return fill(1.0/length(payoffs), length(payoffs))
        end
        minp = minimum(payoffs)
        shifted = [p - minp for p in payoffs]
        # Square and sum the shifted payoffs without @simd.
        s = 0.0
        sq = similar(shifted)
        @inbounds for i in eachindex(shifted)
            v = shifted[i] * shifted[i]
            sq[i] = v
            s += v
        end
        if s == 0.0
            return fill(1.0/length(payoffs), length(payoffs))
        end
        return [x/s for x in sq]
    end

    # Draw one parent with replacement using the selection weights.
    @inline function sample_index(weights::Vector{Float64})::Int
        r = rand()
        acc = 0.0
        @inbounds for i in 1:length(weights)
            acc += weights[i]
            if r < acc
                return i
            end
        end
        return length(weights) # Handle floating-point rounding.
    end

    # Run one simulation for a given parameter combination.
    function run_simulation(params)
        error_rate_action, error_rate_evaluation, error_rate_public_evaluation, benefit_of_cooperation, probability, public_norm_str, sim = params
        # Initialize the population and the institution.
        agents = [new_agent(i) for i in 1:num_agent]
        public_institution = PublicInstitution(collect(public_norm_str), fill('G', num_agent))

        cooperation_rates = Vector{Float64}()
        norm_distribution = Vector{Vector{Vector{Char}}}()  # Private norms of all agents in each generation

        for generation in 1:num_generations
            cooperation_count = 0
            interaction_count = 0

            for period in 1:num_periods
                pairs = assign_roles(num_agent)
                # (donor, recipient, action)
                action_records = Vector{NTuple{3,Any}}()
                sizehint!(action_records, num_agent)

                for (donor_id, recipient_id) in pairs
                    donor = agents[donor_id]
                    recipient_rep = donor.reputation[recipient_id]

                    action = decide_action(donor, recipient_rep)
                    if rand() < error_rate_action
                        action = (action == 'C') ? 'D' : 'C'
                    end

                    push!(action_records, (donor_id, recipient_id, action))

                    # --- Update reputations immediately ---
                    # Institutional assessment
                    pr = public_institution.reputation[recipient_id]
                    public_institution.reputation[donor_id] =
                        update_reputation_rule(public_institution.norm, action, pr)
                    if rand() < error_rate_public_evaluation
                        public_institution.reputation[donor_id] =
                            (public_institution.reputation[donor_id] == 'G') ? 'B' : 'G'
                    end

                    # Iterate over evaluators.
                    # Use private assessment when rand() >= probability.
                    # Exclude the donor.
                    # Each evaluator either assesses the donor privately or adopts the institutional assessment.
                    # Prioritize correctness over vectorization.
                    for evaluator_id in 1:num_agent
                        if evaluator_id == donor_id
                            continue
                        end
                        if rand() >= probability
                            # Private assessment
                            recipient_rep_e = agents[evaluator_id].reputation[recipient_id]
                            newrep = update_reputation_rule(agents[evaluator_id].norm, action, recipient_rep_e)
                            if rand() < error_rate_evaluation
                                newrep = (newrep == 'G') ? 'B' : 'G'
                            end
                            agents[evaluator_id].reputation[donor_id] = newrep
                        else
                            # Adopt the institutional assessment.
                            agents[evaluator_id].reputation[donor_id] = public_institution.reputation[donor_id]
                        end
                    end

                    # Count cooperative actions during the final 20% of periods.
                    if period > Int(floor(0.8 * num_periods))
                        interaction_count += 1
                        if action == 'C'
                            cooperation_count += 1
                        end
                    end
                end

                # === Apply payoffs after all interactions in the period ===
                for rec in action_records
                    donor_id = rec[1]::Int
                    recipient_id = rec[2]::Int
                    action = rec[3]::Char
                    if action == 'C'
                        agents[donor_id].payoff -= cost_of_cooperation
                        agents[recipient_id].payoff += benefit_of_cooperation
                    end
                end
            end

            # Cooperation rate for this generation
            coop_rate = interaction_count == 0 ? 0.0 : cooperation_count / interaction_count
            push!(cooperation_rates, coop_rate)

            # Record each agent's private norm.
            push!(norm_distribution, [copy(a.norm) for a in agents])

            # Select parents and generate the next generation.
            weights = calculate_selection_weights(agents)
            new_agents = Vector{Agent}(undef, num_agent)
            for idx in 1:num_agent
                p1 = agents[sample_index(weights)]
                p2 = agents[sample_index(weights)]
                new_norm = Vector{Char}(undef, 4)
                @inbounds for g in 1:4
                    inherited = rand(Bool) ? p1.norm[g] : p2.norm[g]
                    if rand() < mutation_rate
                        new_norm[g] = (inherited == 'G') ? 'B' : 'G'
                    else
                        new_norm[g] = inherited
                    end
                end
                rep = fill('G', num_agent)
                rep[idx] = 'G'
                new_agents[idx] = Agent(idx, 0.0, new_norm, rep)
            end
            agents = new_agents
            public_institution.reputation .= 'G'
        end

        # Construct the filename prefix.
        # Omit the decimal suffix for integer benefit values.
        benefit_str = if isinteger(benefit_of_cooperation)
            string(Int(round(benefit_of_cooperation)))
        else
            string(benefit_of_cooperation)
        end
        
        file_prefix_without_sim = "$(num_agent)_$(public_norm_str)_probability$(probability)_action_error$(error_rate_action)_evaluate_error$(error_rate_evaluation)_public_error$(error_rate_public_evaluation)_benefit$(benefit_str)"
        file_prefix = file_prefix_without_sim * "_$(sim+1)"

        # Write the norm distribution to a CSV file.
        norm_file = "norm_distribution$(file_prefix).csv"
        open(norm_file, "w") do io
            # Header
            write(io, "Generation")
            for i in 1:num_agent
                write(io, ",Agent_$(i)")
            end
            write(io, "\n")
            # Use zero-based generation indices for compatibility with the Python analysis.
            for (gen_idx, norms) in enumerate(norm_distribution)
                write(io, string(gen_idx-1))
                for norm in norms
                    write(io, ",")
                    write(io, normstring(norm))
                end
                write(io, "\n")
            end
        end

        return Dict(
            "file_key" => file_prefix_without_sim,
            "sim" => sim,
            "cooperation_rates" => cooperation_rates
        )
    end

    # Run a simulation and log its progress.
    function run_and_log(index_param, progress_log_path::String, total::Int)
        i, param = index_param
        result = run_simulation(param)
        # Extract the values before interpolating them into the log entry.
        fk = result["file_key"]
        sm = result["sim"]
        open(progress_log_path, "a") do io
            write(io, "[ $(i+1)/$total ] Finished: $(fk) (Sim $(sm))\n")
        end
        return result
    end
end # @everywhere

# --- Main routine ---
function main()
    # Create the log files on the main process only.
    progress_log_path = save_simulation_log()

    error_rates_self = [0.01]
    error_rates_public = [0.0, 0.01]
    benefit_values = [0.0, 0.2, 0.4, 0.6, 0.8, 1.0, 1.2, 1.4, 1.6, 1.8, 2.0, 2.2, 2.4, 2.6, 2.8, 3.0, 3.2, 3.4, 3.6, 3.8, 4.0, 4.2, 4.4, 4.6, 4.8, 5.0]
    probability_values = [0.00, 0.01, 0.02, 0.03, 0.04, 0.05, 0.06, 0.07, 0.08, 0.09, 0.10, 0.11, 0.12, 0.13, 0.14, 0.15, 0.16, 0.17, 0.18, 0.19, 0.20, 0.21, 0.22, 0.23, 0.24, 0.25, 0.26, 0.27, 0.28, 0.29, 0.30, 0.31, 0.32, 0.33, 0.34, 0.35, 0.36, 0.37, 0.38, 0.39, 0.40, 0.41, 0.42, 0.43, 0.44, 0.45, 0.46, 0.47, 0.48, 0.49, 0.50, 0.51, 0.52, 0.53, 0.54, 0.55, 0.56, 0.57, 0.58, 0.59, 0.60, 0.61, 0.62, 0.63, 0.64, 0.65, 0.66, 0.67, 0.68, 0.69, 0.70, 0.71, 0.72, 0.73, 0.74, 0.75, 0.76, 0.77, 0.78, 0.79, 0.80, 0.81, 0.82, 0.83, 0.84, 0.85, 0.86, 0.87, 0.88, 0.89, 0.90, 0.91, 0.92, 0.93, 0.94, 0.95, 0.96, 0.97, 0.98, 0.99, 1.00]
    public_norms = ["GBBG", "GBGB", "GBGG", "GBBB"]

    params = Vector{NTuple{7,Any}}()
    for error_rate_action in error_rates_self
        error_rate_evaluation = error_rate_action
        for error_rate_public_evaluation in error_rates_public
            for benefit_of_cooperation in benefit_values
                for probability in probability_values
                    for public_norm in public_norms
                        for sim in 0:(simulation-1)  # No @fetchfrom call is needed.
                            push!(params, (error_rate_action, error_rate_evaluation, error_rate_public_evaluation,
                                           benefit_of_cooperation, probability, public_norm, sim))
                        end
                    end
                end
            end
        end
    end

    total = length(params)

    # The @everywhere block defines the functions on all workers.
    idx_params = collect(enumerate(params))

    # Capture the log path and total number of runs in the closure.
    const_progress = progress_log_path
    const_total = total

    results = pmap(idx_params) do ip
        run_and_log(ip, const_progress, const_total)
    end

    # --- Aggregate results ---
    grouped = Dict{String, Dict{String, Vector{Float64}}}()
    max_gen = 0
    for result in results
        key = result["file_key"]::String
        sim = result["sim"]
        coop_rates = result["cooperation_rates"]::Vector{Float64}
        haskey(grouped, key) || (grouped[key] = Dict{String, Vector{Float64}}())
        grouped[key]["Sim$(sim)"] = coop_rates
        max_gen = max(max_gen, length(coop_rates))
    end

    # Write one CSV file per parameter combination, with one column per run.
    for (key, simdict) in grouped
        out = "cooperation_rates_$(key).csv"
        open(out, "w") do io
            # Header
            write(io, "Generation")
            simnames = sort(collect(keys(simdict)))  # "Sim0","Sim1",...
            for s in simnames
                write(io, ",")
                write(io, s)
            end
            write(io, "\n")
            # Data rows
            for gen in 1:max_gen
                write(io, string(gen))
                for s in simnames
                    rates = simdict[s]
                    val = gen <= length(rates) ? rates[gen] : ""
                    write(io, ",")
                    write(io, string(val))
                end
                write(io, "\n")
            end
        end
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    main()
end
