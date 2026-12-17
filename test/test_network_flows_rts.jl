import JSON
import PowerOutputSchemas

const _RTS_EXCLUDED_LINES = Set{String}()
const _RTS_LOWERED_RATING_MW = 1.0

_is_monitored_line(line::PSY.Line) = !(PSY.get_name(line) in _RTS_EXCLUDED_LINES)

function _rts_template(network::POM.NetworkModel)
    template = POM.PowerOperationsProblemTemplate(network)
    POM.set_device_model!(template, PSY.ThermalStandard, POM.ThermalDispatchNoMin)
    POM.set_device_model!(template, PSY.RenewableDispatch, POM.RenewableFullDispatch)
    POM.set_device_model!(template, PSY.RenewableNonDispatch, POM.FixedOutput)
    POM.set_device_model!(template, PSY.PowerLoad, POM.StaticPowerLoad)
    POM.set_device_model!(
        template,
        POM.DeviceModel(PSY.Line, POM.StaticBranch;
            attributes = Dict{String, Any}(
                "device_filter" => PSY.make_selector(_is_monitored_line, PSY.Line),
            )),
    )
    POM.set_device_model!(template, PSY.HydroDispatch, POM.HydroDispatchRunOfRiver)
    POM.set_device_model!(template, PSY.TwoWindingTransformer, POM.StaticBranch)
    return template
end

# Solve `sys`; return the model (for its output dir) and the outputs loaded with the
# bundled system.
function _solve_rts(sys::PSY.System, network::POM.NetworkModel)
    model = POM.DecisionModel(_rts_template(network), sys;
        optimizer = HiGHS.Optimizer, horizon = Dates.Hour(24))
    @test POM.build!(model; output_dir = mktempdir()) == IOM.ModelBuildStatus.BUILT
    @test POM.solve!(model) == IOM.RunStatus.SUCCESSFULLY_FINALIZED
    return model, load_outputs(IOM.get_output_dir(model))
end

_test_rating(br::PSY.ACTransmission) = PSY.get_rating(br, PSY.MVA)
_test_rating(br::PSY.TwoWindingTransformer) = PSY.get_rating(PSY.get_circuit(br), PSY.MVA)

function _check_convention(model)
    raw = JSON.parsefile(joinpath(IOM.get_output_dir(model), "outputs.json"))
    return PowerOutputSchemas.check_power_convention(raw)
end

# Dense reference: sum over buses of PNM.PTDF(sys)[name, bus number] * injection, in MW.
# The labels are bus names; map each to its number through `sys`.
function _reference_flows(
    ptdf::PNM.PTDF, sys::PSY.System, br::PSY.ACTransmission, q::DataFrame)
    flow = zeros(DataFrames.nrow(q))
    for label in names(q)
        label == DATETIME_COL && continue
        number = PSY.get_number(PSY.get_component(PSY.ACBus, sys, label))
        flow .+= ptdf[PSY.get_name(br), number] .* q[!, label]
    end
    return flow
end

rts_sys = deepcopy(PSB.build_system(PSB.PSISystems, "modified_RTS_GMLC_DA_sys"))
union!(_RTS_EXCLUDED_LINES,
    first(sort!([PSY.get_name(l) for l in PSY.get_components(PSY.Line, rts_sys)]), 5))
rts_lowered =
    PSY.get_component(PSY.Line, rts_sys, first(sort!(collect(_RTS_EXCLUDED_LINES))))
PSY.set_rating!(
    rts_lowered,
    (_RTS_LOWERED_RATING_MW / PSY.get_base_power(rts_sys)) * PSY.u"SU",
)
rts_model, rts_out = _solve_rts(rts_sys, POM.NetworkModel(POM.PTDFNetworkModel))
rts_q = PA.read_key_wide(rts_out, PA.ExpressionName("ActivePowerBalance__ACBus"))
rts_ptdf = PNM.PTDF(rts_sys)
rts_branches = collect(PSY.get_available_components(PSY.ACTransmission, rts_sys))

@testset "RTS has no phase shifter (the dense reference has no shift term)" begin
    @test all(
        iszero(PSY.get_alpha(PSY.get_circuit(t))) for
        t in PSY.get_components(PSY.TwoWindingTransformer, rts_sys)
    )
end

@testset "the RTS PTDF artifact satisfies the power convention" begin
    @test isnothing(_check_convention(rts_model))
end

@testset "every RTS branch flow matches the dense PTDF reference" begin
    for br in rts_branches
        computed = get_data_vec(compute(calc_network_branch_flow, rts_out, br))
        @test isapprox(
            computed, _reference_flows(rts_ptdf, rts_sys, br, rts_q); atol = 1e-4)
    end
end

@testset "monitored branch flows match the POM flow output" begin
    entry = PA.ExpressionName("PTDFBranchFlow")
    # A parallel group is one row of the aggregate dataset of its branch type; every other
    # monitored branch is a row of the component dataset of its own type.
    groups = PA._read_aggregate_rows(
        rts_out, entry, PA.BRANCH_AGGREGATES_AXIS, nothing, nothing)
    @test !isempty(groups.members)
    for (label, ids) in groups.members
        computed = sum(
            get_data_vec(
                compute(calc_network_branch_flow, rts_out, IS.get_component(rts_sys, id)),
            ) for id in ids
        )
        @test isapprox(computed, groups.frame[!, label]; atol = 1e-4)
    end
    grouped = Set(Iterators.flatten(values(groups.members)))
    excluded = [PSY.get_component(PSY.Line, rts_sys, name) for name in _RTS_EXCLUDED_LINES]
    @test isdisjoint(grouped, IS.get_id.(excluded))
    lines = [
        line for line in PSY.get_components(PSY.Line, rts_sys) if
        _is_monitored_line(line) && !(IS.get_id(line) in grouped)
    ]
    transformers = [
        t for t in PSY.get_components(PSY.TwoWindingTransformer, rts_sys) if
        !(IS.get_id(t) in grouped)
    ]
    @test length(lines) > 50
    @test !isempty(transformers)
    for br in vcat(lines, transformers)
        computed = get_data_vec(compute(calc_network_branch_flow, rts_out, br))
        pom = get_data_vec(PA.read_component_output(rts_out, entry, br))
        @test isapprox(computed, pom; atol = 1e-4)
    end
    for line in excluded
        @test_throws NoOutputError PA.read_component_output(rts_out, entry, line)
    end
end

@testset "rating violation equals max(0, |flow| - rating) on every branch" begin
    for br in rts_branches
        ref = _reference_flows(rts_ptdf, rts_sys, br, rts_q)
        expected = max.(0.0, abs.(ref) .- _test_rating(br))
        computed = get_data_vec(compute(calc_rating_violation, rts_out, br))
        @test isapprox(computed, expected; atol = 1e-4)
    end
    lowered = get_data_vec(compute(calc_rating_violation, rts_out, rts_lowered))
    ref = _reference_flows(rts_ptdf, rts_sys, rts_lowered, rts_q)
    @test isapprox(lowered, max.(0.0, abs.(ref) .- _RTS_LOWERED_RATING_MW); atol = 1e-4)
    @test any(>(0.0), lowered)
end

@testset "windowed read equals the same rows of the full read" begin
    full = compute(calc_network_branch_flow, rts_out, rts_lowered)
    start = get_time_vec(full)[5]
    part =
        compute(calc_network_branch_flow, rts_out, rts_lowered; start_time = start, len = 3)
    @test get_time_vec(part) == get_time_vec(full)[5:7]
    @test get_data_vec(part) == get_data_vec(full)[5:7]
end

@testset "network metrics refuse a component that is not an AC branch" begin
    gen = first(PSY.get_components(PSY.ThermalStandard, rts_sys))
    @test_throws NoOutputError compute(calc_network_branch_flow, rts_out, gen)
    msg = _error_message(() -> compute(calc_network_branch_flow, rts_out, gen))
    @test occursin("ThermalStandard", msg)
end

@testset "network metrics refuse a three-winding transformer" begin
    # A detached transformer is enough: the method dispatches on the type and reads nothing.
    xfmr = PSY.ThreeWindingTransformer(nothing)
    for metric in (calc_network_branch_flow, calc_rating_violation)
        @test_throws NoOutputError compute(metric, rts_out, xfmr)
        msg = _error_message(() -> compute(metric, rts_out, xfmr))
        @test occursin("winding", msg)
    end
end

@testset "a rating violation is not defined for a GenericArcImpedance" begin
    arc = PSY.GenericArcImpedance(nothing)
    @test_throws NoOutputError compute(calc_rating_violation, rts_out, arc)
    @test occursin(
        "no static rating",
        _error_message(() -> compute(calc_rating_violation, rts_out, arc)),
    )
end

@testset "factor rows that match no branch are an ArgumentError naming the model" begin
    line = PSY.Line(nothing)
    xfmr = PSY.ThreeWindingTransformer(nothing)
    by_id = Dict{Int, PSY.ACTransmission}(1 => line, 2 => xfmr)
    leaf_labels = PA._leaf_labels
    @test leaf_labels([1, 2, 2], [0, 1, 2], by_id, "m") ==
          [PA._branch_label(line), PA._branch_label(xfmr) * "__winding_1",
        PA._branch_label(xfmr) * "__winding_2"]
    for (ids, windings, fragment) in (
        ([3], [0], "id 3"),
        ([1, 1], [0, 0], "repeats"),
        ([2, 2], [1, 1], "repeats"),
        ([1], [1], "two terminals"),
        ([2], [0], "three-winding"),
    )
        @test_throws ArgumentError leaf_labels(ids, windings, by_id, "m")
        msg = _error_message(() -> leaf_labels(ids, windings, by_id, "m"))
        @test occursin("model m", msg)
        @test occursin(fragment, msg)
    end
end

@testset "coverage of the full RTS network is all computed" begin
    cov = network_flow_coverage(rts_out)
    @test DataFrames.nrow(cov) ==
          length(collect(PSY.get_components(PSY.ACTransmission, rts_sys)))
    @test names(cov) == ["type", "name", "status", "reason"]
    for row in eachrow(cov)
        available = PSY.get_available(
            PSY.get_component(PSY.ACTransmission, rts_sys, row.name))
        @test row.status == ifelse(available, "computed", "reduced")
    end
end

const _RTS_REDUCTIONS =
    PNM.NetworkReduction[PNM.RadialReduction(), PNM.DegreeTwoReduction()]

red_sys = deepcopy(PSB.build_system(PSB.PSISystems, "modified_RTS_GMLC_DA_sys"))
red_off = PSY.get_component(PSY.Line, red_sys, first(sort!(collect(_RTS_EXCLUDED_LINES))))
PSY.set_available!(red_off, false)
red_model, red_out = _solve_rts(
    red_sys,
    POM.NetworkModel(POM.PTDFNetworkModel;
        network_source = POM.SystemNetworkSource(_RTS_REDUCTIONS)),
)
red_nrd = PNM.get_network_reduction_data(
    PNM.Ybus(red_sys; network_reductions = _RTS_REDUCTIONS))

@testset "the reduced RTS artifact satisfies the power convention" begin
    @test isnothing(_check_convention(red_model))
end

@testset "POM reduction equals the independent reduction" begin
    pom_nrd = POM.get_reduction(
        POM.get_network_data(IOM.get_network_model(IOM.get_template(red_model))))
    @test PNM.get_bus_reduction_map(pom_nrd) == PNM.get_bus_reduction_map(red_nrd)
end

# Independent expectation from the PNM reduction maps.
function _expected_status(nrd, br::PSY.ACTransmission)
    kept =
        haskey(PNM.get_reverse_direct_branch_map(nrd), br) ||
        haskey(PNM.get_reverse_parallel_branch_map(nrd), br) ||
        haskey(PNM.get_reverse_series_branch_map(nrd), br)
    if kept
        return "computed"
    end
    return "reduced"
end

@testset "coverage of the reduced RTS network" begin
    cov = network_flow_coverage(red_out)
    @test any(==("reduced"), cov.status)
    for row in eachrow(cov)
        br = PSY.get_component(getfield(PSY, Symbol(row.type)), red_sys, row.name)
        @test row.status == _expected_status(red_nrd, br)
        if row.status == "reduced" && PSY.get_available(br)
            radial = haskey(
                PNM.get_removed_arc_to_surviving_bus(red_nrd), PNM.get_arc_tuple(br))
            @test row.reason == ifelse(radial, "RADIAL", "NOT_IN_NETWORK")
        end
    end
    off = only(filter(r -> r.name == PSY.get_name(red_off), eachrow(cov)))
    @test off.status == "reduced"
    @test off.reason == "NOT_IN_NETWORK"
end

@testset "reduced RTS flows match the full-network reference" begin
    ptdf = PNM.PTDF(red_sys)
    q = PA.read_key_wide(red_out, PA.ExpressionName("ActivePowerBalance__ACBus"))
    cov = network_flow_coverage(red_out)
    for row in eachrow(cov)
        br = PSY.get_component(PSY.ACTransmission, red_sys, row.name)
        if row.status == "computed"
            computed = get_data_vec(compute(calc_network_branch_flow, red_out, br))
            @test isapprox(computed, _reference_flows(ptdf, red_sys, br, q); atol = 1e-4)
        else
            @test_throws NoOutputError compute(calc_network_branch_flow, red_out, br)
            msg = _error_message(() -> compute(calc_network_branch_flow, red_out, br))
            @test occursin(row.reason, msg)
        end
    end
end
