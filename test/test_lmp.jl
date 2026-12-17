const _LMP_NODAL = Dict{String, Any}("network_resolution" => "nodal")
lmp_small_sys = PSB.build_system(PSB.PSITestSystems, "c_sys5")

function _lmp_template()
    network = POM.NetworkModel(
        POM.PTDFNetworkModel;
        duals = [POM.CopperPlateBalanceConstraint],
    )
    template = POM.PowerOperationsProblemTemplate(network)
    POM.set_device_model!(template, PSY.ThermalStandard, POM.ThermalDispatchNoMin)
    POM.set_device_model!(template, PSY.RenewableDispatch, POM.RenewableFullDispatch)
    POM.set_device_model!(template, PSY.RenewableNonDispatch, POM.FixedOutput)
    POM.set_device_model!(template, PSY.PowerLoad, POM.StaticPowerLoad)
    POM.set_device_model!(
        template,
        POM.DeviceModel(PSY.Line, POM.StaticBranch; duals = [POM.FlowRateConstraint]),
    )
    POM.set_device_model!(template, PSY.HydroDispatch, POM.HydroDispatchRunOfRiver)
    POM.set_device_model!(template, PSY.TwoWindingTransformer, POM.StaticBranch)
    return template
end

function _lmp_solve(sys::PSY.System)
    model = POM.DecisionModel(_lmp_template(), sys;
        optimizer = HiGHS.Optimizer, horizon = Dates.Hour(24))
    @test POM.build!(model; output_dir = mktempdir()) == IOM.ModelBuildStatus.BUILT
    @test POM.solve!(model) == IOM.RunStatus.SUCCESSFULLY_FINALIZED
    return model, IOM.get_output_dir(model)
end

# `true` when a limit row of a parallel group or series chain, which is no Line of the
# system, has a nonzero dual in the solved model.
function _lmp_aggregate_row_binds(model, sys::PSY.System)
    container = IOM.get_optimization_container(model)
    for key in _reference_keys(container, POM.FlowRateConstraint)
        for ((name, _), con) in _constraint_cells(IOM.get_constraints(container)[key])
            if isnothing(PSY.get_component(PSY.Line, sys, name)) &&
               abs(JuMP.dual(con)) > 1e-7
                return true
            end
        end
    end
    return false
end

lmp_sys = deepcopy(PSB.build_system(PSB.PSISystems, "modified_RTS_GMLC_DA_sys"))
lmp_model, lmp_dir = _lmp_solve(lmp_sys)
lmp_out = load_outputs(lmp_dir)
lmp_factors = load_network_factors(lmp_out)
lmp_reference_prices = lmp_reference(lmp_model)
lmp_labels = lmp_reference_prices.buses
lmp_source = PA._DualSource("model", "dataset")

@testset "the RTS solve has binding limits, including a parallel group" begin
    @test any(!iszero, lmp_reference_prices.congestion)
    @test _lmp_aggregate_row_binds(lmp_model, lmp_sys)
end

@testset "the energy part is the balance dual in USD/MWh" begin
    energy = read_lmp(lmp_out; component = :energy)
    @test names(energy) == [DATETIME_COL; lmp_labels]
    for (j, l) in enumerate(lmp_labels)
        @test energy[!, l] ≈ lmp_reference_prices.energy[:, j] atol = 1e-9
    end
end

@testset "the congestion part equals the reference" begin
    congestion = read_lmp(lmp_out; component = :congestion)
    for (j, l) in enumerate(lmp_labels)
        @test congestion[!, l] ≈ lmp_reference_prices.congestion[:, j] atol = 1e-6
    end
    @test any(c -> any(!iszero, congestion[!, c]), lmp_labels)
    @test any(c -> all(iszero, congestion[!, c]), lmp_labels)
end

@testset "the total is energy plus congestion and equals the reference" begin
    total = read_lmp(lmp_out)
    energy = read_lmp(lmp_out; component = :energy)
    congestion = read_lmp(lmp_out; component = :congestion)
    @test total[!, DATETIME_COL] == energy[!, DATETIME_COL]
    for (j, l) in enumerate(lmp_labels)
        @test total[!, l] ≈ energy[!, l] .+ congestion[!, l] atol = 1e-9
        @test total[!, l] ≈
              lmp_reference_prices.energy[:, j] .+ lmp_reference_prices.congestion[:, j] atol =
            1e-6
    end
end

@testset "the columns are the bus labels of the balance expression" begin
    balance = PA._wide_frame(
        lmp_out,
        PA._select_dataset(lmp_out, PA.ExpressionName("ActivePowerBalance"), ["ACBus"]),
        nothing,
        nothing,
    )
    @test Set(names(read_lmp(lmp_out))[2:end]) == Set(names(balance)[2:end])
end

@testset "a window equals the same rows of the full read" begin
    full = read_lmp(lmp_out)
    start = full[5, DATETIME_COL]
    part = read_lmp(lmp_out; start_time = start, len = 3)
    @test part == full[5:7, :]
    @test read_lmp(lmp_out; component = :congestion, start_time = start, len = 3) ==
          read_lmp(lmp_out; component = :congestion)[5:7, :]
end

@testset "each part is computed once per loaded artifact" begin
    fresh = lmp_out # the artifact cannot be opened twice in one process
    frames = PA._get_wide_frames(fresh)
    delete!(frames, PA._LMP_ENERGY_KEY)
    delete!(frames, PA._LMP_CONGESTION_KEY)
    delete!(frames, PA._LMP_CONTINGENCY_KEY)
    read_lmp(fresh; component = :energy)
    @test haskey(frames, PA._LMP_ENERGY_KEY)
    @test !haskey(frames, PA._LMP_CONGESTION_KEY)
    @test !haskey(frames, PA._LMP_CONTINGENCY_KEY)
    read_lmp(fresh; component = :congestion)
    cached = frames[PA._LMP_CONGESTION_KEY]
    read_lmp(fresh; component = :congestion)
    read_lmp(fresh)
    @test frames[PA._LMP_CONGESTION_KEY] === cached
end

@testset "read_lmp refuses an unknown component" begin
    @test_throws ArgumentError read_lmp(lmp_out; component = :nonsense)
    msg = _error_message(() -> read_lmp(lmp_out; component = :nonsense))
    @test occursin("energy", msg) && occursin("contingency", msg)
end

@testset "a model without post-contingency rows has a zero contingency part" begin
    part = read_lmp(lmp_out; component = :contingency)
    @test all(iszero, Matrix{Float64}(part[!, names(part)[2:end]]))
    @test read_lmp(lmp_out) == read_lmp(lmp_out; component = :total)
end

@testset "a row id with no branch in the factor data raises" begin
    run = () -> PA._branch_arc(lmp_factors, lmp_source, 999999)
    @test_throws ArgumentError run()
    msg = _error_message(run)
    @test occursin("999999", msg) && occursin("model model, dataset dataset", msg)
    line = PSY.get_component(PSY.Line, lmp_sys, "A1")
    @test PA._branch_arc(lmp_factors, lmp_source, IS.get_id(line)) == 29
end

@testset "the members of an aggregate row must lie on one arc" begin
    lines = collect(PSY.get_components(PSY.Line, lmp_sys))
    arc_of = Dict(
        IS.get_id(l) => PA.PMC.get_branch_arc(lmp_factors, IS.get_id(l)) for
        l in lines if PA.PMC.has_branch(lmp_factors, IS.get_id(l))
    )
    a, b = first(
        (x, y) for x in keys(arc_of), y in keys(arc_of) if arc_of[x] != arc_of[y]
    )
    run = () -> PA._aggregate_arc(lmp_factors, lmp_source, "split", [a, b])
    @test_throws ArgumentError run()
    msg = _error_message(run)
    @test occursin("\"split\"", msg) && occursin("id $a", msg) && occursin("id $b", msg)
    @test PA._aggregate_arc(lmp_factors, lmp_source, "one", [a, a]) == arc_of[a]
    @test_throws ArgumentError PA._aggregate_arc(lmp_factors, lmp_source, "none", Int[])
end

@testset "a limit dual on axes with no row layout raises" begin
    p = PA._PriceInputs(lmp_out)
    frame = DataFrame(DATETIME_COL => [Dates.DateTime(2024)], "x" => [1.0])
    axis = IS.LabelAxis("a", ["x"])
    run = () -> PA._push_limit_rows!(PA._LimitRow[], p, lmp_source, frame, axis)
    @test_throws ArgumentError run()
    @test occursin("on the axes a", _error_message(run))
end

@testset "the balance entry is the one balance dual the model holds" begin
    @test PA._pick_balance_entry("m", ["CopperPlateBalanceConstraint", "Other"]) ==
          "CopperPlateBalanceConstraint"
    @test PA._pick_balance_entry("m", ["SettlementBalanceConstraint"]) ==
          "SettlementBalanceConstraint"
    for types in
        (String["Other"], ["SettlementBalanceConstraint", "CopperPlateBalanceConstraint"])
        @test_throws ArgumentError PA._pick_balance_entry("m", types)
        msg = _error_message(() -> PA._pick_balance_entry("m", types))
        @test occursin("model m: the model needs exactly one balance dual", msg)
        @test occursin("SettlementBalanceConstraint", msg)
        @test occursin("CopperPlateBalanceConstraint", msg)
    end
end

@testset "a model without a balance dual raises" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), lmp_small_sys; settings = _LMP_NODAL),
    )
    @test_throws ArgumentError PA._balance_entry(out)
    @test_throws ArgumentError read_lmp(out)
    @test occursin(
        "model $(PA.get_model_name(out)): the model needs exactly one balance dual",
        _error_message(() -> PA._balance_entry(out)),
    )
end

@testset "no operational limit dual binds in a model without one" begin
    @test isnothing(PA._check_no_unsupported_duals(lmp_out))
end

@testset "a model without limit duals raises" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), lmp_small_sys; settings = _LMP_NODAL),
    )
    p = PA._PriceInputs(out, lmp_factors, Dict{Int, PSY.Component}())
    run = () -> PA._congestion_matrix(p, DateTime[])
    @test_throws ArgumentError run()
    @test occursin("FlowRateConstraint", _error_message(run))
end

@testset "NaN duals raise" begin
    frame = DataFrame(DATETIME_COL => [Dates.DateTime(2024)], "a" => [NaN], "b" => [1.0])
    run = () -> PA._row_duals(lmp_source, frame, 2)
    @test_throws ArgumentError run()
    @test occursin("row a", _error_message(run))
    @test PA._row_duals(lmp_source, frame, 3) == [1.0]
end

@testset "limit duals of devices that are not AC branches add no row" begin
    p = PA._PriceInputs(lmp_out)
    rows = PA._LimitRow[]
    dc = first(PSY.get_components(PSY.TwoTerminalGenericHVDCLine, lmp_sys))
    PA._push_limit_row!(rows, p, lmp_source, 2, dc)
    @test isempty(rows)
    line = PSY.get_component(PSY.Line, lmp_sys, "A1")
    PA._push_limit_row!(rows, p, lmp_source, 3, line)
    @test only(rows) == PA._ArcRow(3, 29)
end
