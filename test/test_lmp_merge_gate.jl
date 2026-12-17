# Ratings that bind rows of every layout read_lmp prices. With the first set, a Line row, a
# series-chain row and a post-contingency Line row bind. With the second, the chain row and
# the post-contingency row of the parallel group under the geometric outage bind.
const _MG_COMPONENT_RATINGS = [
    (PSY.Line, "1-6-i_1", PSY.set_rating!, 0.6),
    (PSY.Line, "3-11-i_1", PSY.set_rating!, 1.2),
]
const _MG_LMP_CASES = (
    "component rows" => _MG_COMPONENT_RATINGS,
    "aggregate rows" => [
        (PSY.Line, "3-11-i_1", PSY.set_rating!, 1.2),
        (PSY.Line, "1-4-i_1", PSY.set_rating_b!, 0.8),
        (PSY.Line, "1-4-i_2", PSY.set_rating_b!, 0.8),
    ],
)

# The ratings of the aggregate-rows case bind the chain of 3-11-i_1 and the parallel group
# of the two 1-4 lines after an outage; POM labels the group `_MG_PARALLEL_GROUP`.
const _MG_SERIES_CHAIN = "3-11-i_1"
const _MG_PARALLEL_GROUP = "1_4_double_circuit"

function _mg_lmp_system(ratings)
    sys = merge_gate_system()
    for (T, name, setter, value) in ratings
        setter(PSY.get_component(T, sys, name), value * PSY.u"SU")
    end
    return sys
end

const _MG_TOL = 1e-6

# The units strictly inside their limits at each step, as (step, unit) pairs. The range
# expressions are the left-hand sides of a unit's limit rows: its output less its down reserve
# and its output plus its up reserve.
function _mg_marginal_units(model)
    container = IOM.get_optimization_container(model)
    lower = IOM.get_expression(
        container,
        POM.ActivePowerRangeExpressionLB,
        PSY.ThermalStandard,
    )
    upper = IOM.get_expression(
        container,
        POM.ActivePowerRangeExpressionUB,
        PSY.ThermalStandard,
    )
    marginal = Tuple{Int, PSY.ThermalStandard}[]
    for unit in PSY.get_components(PSY.ThermalStandard, IOM.get_system(model)),
        t in IOM.get_time_steps(container)

        name = PSY.get_name(unit)
        limits = PSY.get_active_power_limits(unit, PSY.u"SU")
        if JuMP.value(lower[name, t]) > limits.min + _MG_TOL &&
           JuMP.value(upper[name, t]) < limits.max - _MG_TOL
            push!(marginal, (t, unit))
        end
    end
    return marginal
end

# The row names of the constraints of `entry_type` in the solved `model` that bind at some step.
function _mg_binding_rows(model, entry_type::Type)
    container = IOM.get_optimization_container(model)
    rows = Set{String}()
    for key in _reference_keys(container, entry_type)
        for (index, con) in _constraint_cells(IOM.get_constraints(container)[key])
            abs(JuMP.dual(con)) > 1e-7 && push!(rows, string(index[end - 1]))
        end
    end
    return rows
end

# The name of the reference bus of the only subnetwork of `model`.
function _mg_reference_bus(model)
    network = IOM.get_network_model(IOM.get_template(model))
    number = only(keys(IOM.get_subnetworks(network)))
    return PSY.get_name(PSY.get_bus(IOM.get_system(model), number))
end

@testset "LMPs of the merge-gate model" begin
    for (case, ratings) in _MG_LMP_CASES
        @testset "$case" begin
            model, dir = merge_gate_model(; system = _mg_lmp_system(ratings))
            reference = lmp_reference(model)
            @test nonzero_dual_count(model, POM.FlowRateConstraint) >= 1
            @test nonzero_dual_count(model, POM.PostContingencyFlowRateConstraint) >= 1
            if case == "aggregate rows"
                @test _MG_SERIES_CHAIN in _mg_binding_rows(model, POM.FlowRateConstraint)
                @test _MG_PARALLEL_GROUP in
                      _mg_binding_rows(model, POM.PostContingencyFlowRateConstraint)
            end
            total = reference.energy .+ reference.congestion .+ reference.contingency
            @test any(
                t -> maximum(total[t, :]) - minimum(total[t, :]) > 1.0,
                axes(total, 1),
            )

            out = load_outputs(dir)
            parts = (
                energy = read_lmp(out; component = :energy),
                congestion = read_lmp(out; component = :congestion),
                contingency = read_lmp(out; component = :contingency),
                total = read_lmp(out),
            )
            expected = (
                energy = reference.energy,
                congestion = reference.congestion,
                contingency = reference.contingency,
                total = total,
            )
            for part in keys(parts)
                frame = parts[part]
                @test names(frame) == [DATETIME_COL; reference.buses]
                @test DataFrames.nrow(frame) == size(expected[part], 1)
                for (j, bus) in enumerate(reference.buses)
                    @test frame[!, bus] ≈ expected[part][:, j] atol = 1e-6
                end
            end

            # No limit binds on a unit strictly inside its limits, so the price at its bus
            # is its cost in USD/MWh, and the energy price is the cost of such a unit at the
            # reference bus.
            costs = Dict(MERGE_GATE_COSTS)
            marginal = _mg_marginal_units(model)
            @test length(unique(costs[PSY.get_name(u)] for (_, u) in marginal)) >= 2
            reference_bus = _mg_reference_bus(model)
            @test any(((_, u),) -> PSY.get_name(PSY.get_bus(u)) == reference_bus, marginal)
            for (t, unit) in marginal
                cost = costs[PSY.get_name(unit)]
                bus = PSY.get_name(PSY.get_bus(unit))
                @test parts.total[t, bus] ≈ cost atol = 1e-6
                if bus == reference_bus
                    @test parts.energy[t, bus] ≈ cost atol = 1e-6
                end
            end
        end
    end
end

# A generator contingency of the reserve: the outage of generator-3-1 monitors 4-5-i_1, so
# POM adds post-contingency rows keyed by the monitored line, then the outage. The flow slacks
# keep the model feasible when the emergency rating of 4-5-i_1 is cut.
const _MG_G1_GENERATOR = "generator-3-1"
const _MG_G1_MONITORED = "4-5-i_1"
const _MG_G1_BINDING = (PSY.Line, _MG_G1_MONITORED, PSY.set_rating_b!, 0.6)
const _MG_G1_RESERVE = POM.ServiceModel(
    PSY.OnlineReserve{PSY.ReserveUp},
    POM.SecurityConstrainedContingencyReserve;
    use_slacks = true,
)

function _mg_add_g1_outage!(sys::PSY.System)
    line = PSY.get_component(PSY.Line, sys, _MG_G1_MONITORED)
    outage = PSY.FixedForcedOutage(;
        outage_status = 1.0,
        monitored_components = PSY.ACTransmission[line],
    )
    PSY.add_supplemental_attribute!(
        sys,
        PSY.get_component(PSY.ThermalStandard, sys, _MG_G1_GENERATOR),
        outage,
    )
    PSY.add_supplemental_attribute!(
        sys,
        PSY.get_component(PSY.OnlineReserve{PSY.ReserveUp}, sys, MERGE_GATE_RESERVE),
        outage,
    )
    return
end

function _mg_g1_system(ratings)
    sys = _mg_lmp_system(ratings)
    _mg_add_g1_outage!(sys)
    return sys
end

# The merge-gate system with the generator contingency and no branch outage, so that the
# factor data registers no outage.
function _mg_g1_only_system()
    sys = _case11_with_forecast()
    _set_merge_gate_loads!(sys)
    _set_merge_gate_costs!(sys)
    _add_merge_gate_reserve!(sys)
    _mg_add_g1_outage!(sys)
    return sys
end

# The merge-gate model with the generator contingency. The branch models request the duals of
# their post-contingency rows, and POM writes them for both outage kinds.
function _mg_g1_model(ratings)
    model, dir = merge_gate_model(;
        system = _mg_g1_system(ratings),
        template = merge_gate_template(; reserve = _MG_G1_RESERVE),
    )
    return model, load_outputs(dir)
end

function _mg_g1_datasets(out)
    return [
        d for d in IS.get_datasets(PA.get_model(out)) if
        IS.get_annotations(d)["container"] == "duals" &&
        IS.get_entry_type(d) == "PostContingencyFlowRateConstraint" &&
        IS.get_qualifiers(d)["contingency"] == "generator"
    ]
end

_mg_nonzero(x) = !isnan(x) && !iszero(x)

# The labels of the rows of dataset `d` with a nonzero dual at some step, joined as the
# columns of its wide frame are.
function _mg_nonzero_rows(out, d)
    reader = PA.get_reader(out)
    model = PA.get_model_name(out)
    values, axis_names = IS.read_dataset(Float64, reader, model, IS.get_name(d))
    dim = only(i for (i, n) in enumerate(axis_names) if !(n in ("execution", "horizon")))
    labels = IS.get_labels(IS.read_axis_data(reader, model, axis_names[dim]))
    return [
        join(labels[:, k], "__") for
        k in axes(values, dim) if any(_mg_nonzero, selectdim(values, dim, k))
    ]
end

@testset "generator-contingency rows of the merge-gate model" begin
    @testset "zero duals add nothing" begin
        model, out = _mg_g1_model(_MG_COMPONENT_RATINGS)
        datasets = _mg_g1_datasets(out)
        @test !isempty(datasets)
        @test all(d -> isempty(_mg_nonzero_rows(out, d)), datasets)
        reference = lmp_reference(model)
        @test any(!iszero, reference.contingency)
        expected = (
            energy = reference.energy,
            congestion = reference.congestion,
            contingency = reference.contingency,
            total = reference.energy .+ reference.congestion .+ reference.contingency,
        )
        for part in keys(expected)
            frame = read_lmp(out; component = part)
            @test names(frame) == [DATETIME_COL; reference.buses]
            for (j, bus) in enumerate(reference.buses)
                @test frame[!, bus] ≈ expected[part][:, j] atol = 1e-6
            end
        end
    end

    @testset "a nonzero dual throws" begin
        _, out = _mg_g1_model([_MG_COMPONENT_RATINGS; _MG_G1_BINDING])
        binding = [d for d in _mg_g1_datasets(out) if !isempty(_mg_nonzero_rows(out, d))]
        dataset = only(binding)
        row = first(_mg_nonzero_rows(out, dataset))
        @test occursin(_MG_G1_MONITORED, row)
        source = "model $(PA.get_model_name(out)), dataset $(IS.get_name(dataset)), row $row:"
        for part in (:contingency, :total)
            err = @test_throws ArgumentError read_lmp(out; component = part)
            message = sprint(showerror, err.value)
            @test occursin(source, message)
            @test occursin("Generator-contingency rows are not priced", message)
        end
    end

    @testset "rows without their dual throw" begin
        _, dir = merge_gate_model(;
            system = _mg_g1_only_system(),
            template = merge_gate_template(;
                reserve = _MG_G1_RESERVE,
                branch_duals = [POM.FlowRateConstraint],
            ),
        )
        out = load_outputs(dir)
        @test isempty(_mg_g1_datasets(out))
        @test isempty(PA.PMC.registered_outage_ids(load_network_factors(out)))
        flows = PA._post_contingency_flow_datasets(out, "generator")
        @test !isempty(flows)
        for part in (:contingency, :total)
            err = @test_throws ArgumentError read_lmp(out; component = part)
            message = sprint(showerror, err.value)
            @test occursin("model $(PA.get_model_name(out)):", message)
            @test occursin("PostContingencyFlowRateConstraint", message)
            @test occursin("contingency = generator", message)
            @test occursin(IS.get_name(first(flows)), message)
        end
        for part in (:energy, :congestion)
            @test read_lmp(out; component = part) isa DataFrame
        end
    end
end
