const _LMP_NODAL = Dict{String, Any}("network_resolution" => "nodal")
lmp_small_sys = PSB.build_system(PSB.PSITestSystems, "c_sys5")
const _LMP_BALANCE = "CopperPlateBalanceConstraint__System"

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
    return IOM.get_output_dir(model)
end

_lmp_values(df::DataFrame) = Matrix{Float64}(df[!, names(df)[2:end]])

# Members of a merged group of parallel circuits, named "<from>_<to>_double_circuit".
function _lmp_group_members(sys::PSY.System, label::String)
    m = match(r"^(\d+)_(\d+)_double_circuit$", label)
    ends = Set(parse.(Int, (m[1], m[2])))
    return [
        PSY.get_name(l) for l in PSY.get_components(PSY.Line, sys) if
        Set([
            PSY.get_number(PSY.get_from(PSY.get_arc(l))),
            PSY.get_number(PSY.get_to(PSY.get_arc(l))),
        ]) == ends
    ]
end

# Dense reference: balance dual plus the dense PTDF row of every binding limit times its dual.
# Returns the energy and congestion parts as (hour x bus) matrices over `labels`.
function _lmp_reference(o, sys::PSY.System, ptdf::PNM.PTDF, labels::Vector{String})
    lambda = vec(_lmp_values(PA.read_key_wide(o, PA.DualName(_LMP_BALANCE))))
    numbers = [PSY.get_number(PSY.get_component(PSY.ACBus, sys, l)) for l in labels]
    congestion = zeros(length(lambda), length(labels))
    for meta in ("lb", "ub", "lb_groups", "ub_groups")
        duals = PA.read_key_wide(o, PA.DualName("FlowRateConstraint__Line__$meta"))
        for label in names(duals)[2:end]
            mu = duals[!, label]
            any(!iszero, mu) || continue
            members =
                endswith(meta, "_groups") ? _lmp_group_members(sys, label) : [label]
            for (j, number) in enumerate(numbers)
                row = sum(ptdf[m, number] for m in members)
                congestion[:, j] .+= row .* mu
            end
        end
    end
    return lambda, congestion
end

lmp_sys = deepcopy(PSB.build_system(PSB.PSISystems, "modified_RTS_GMLC_DA_sys"))
lmp_dir = _lmp_solve(lmp_sys)
lmp_out = load_outputs(lmp_dir)
lmp_ptdf = PNM.PTDF(lmp_sys)
lmp_factors = load_network_factors(lmp_out)
lmp_labels = sort!([
    PSY.get_name(b) for b in PSY.get_components(PSY.ACBus, lmp_sys) if
    PSY.get_number(b) in PA.PMC.get_bus_axis(lmp_factors)
])
lmp_lambda, lmp_congestion = _lmp_reference(lmp_out, lmp_sys, lmp_ptdf, lmp_labels)

@testset "the RTS solve has binding limits, including a merged group" begin
    @test any(!iszero, lmp_congestion)
    groups = PA.read_key_wide(lmp_out, PA.DualName("FlowRateConstraint__Line__lb_groups"))
    @test any(c -> any(!iszero, groups[!, c]), names(groups)[2:end])
end

@testset "the energy part is the balance dual in USD/MWh" begin
    energy = read_lmp(lmp_out; component = :energy)
    @test names(energy)[1] == DATETIME_COL
    @test Set(names(energy)[2:end]) == Set(lmp_labels)
    for l in lmp_labels
        @test energy[!, l] ≈ lmp_lambda atol = 1e-9
    end
end

@testset "the congestion part equals the dense PTDF reference" begin
    congestion = read_lmp(lmp_out; component = :congestion)
    for (j, l) in enumerate(lmp_labels)
        @test congestion[!, l] ≈ lmp_congestion[:, j] atol = 1e-6
    end
    @test any(c -> any(!iszero, congestion[!, c]), lmp_labels)
    @test any(c -> all(iszero, congestion[!, c]), lmp_labels)
end

@testset "the total is energy plus congestion and equals the dense reference" begin
    total = read_lmp(lmp_out)
    energy = read_lmp(lmp_out; component = :energy)
    congestion = read_lmp(lmp_out; component = :congestion)
    @test total[!, DATETIME_COL] == energy[!, DATETIME_COL]
    for (j, l) in enumerate(lmp_labels)
        @test total[!, l] ≈ energy[!, l] .+ congestion[!, l] atol = 1e-9
        @test total[!, l] ≈ lmp_lambda .+ lmp_congestion[:, j] atol = 1e-6
    end
end

@testset "the columns are the bus labels of the balance expression" begin
    balance = PA.read_key_wide(lmp_out, PA.ExpressionName("ActivePowerBalance__ACBus"))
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

@testset "a limit label with no branch in the factor file raises" begin
    @test_throws ArgumentError PA._limit_row(
        lmp_factors, lmp_out, "FlowRateConstraint", "Line", "no_such_line",
    )
    msg = _error_message(
        () -> PA._limit_row(
            lmp_factors, lmp_out, "FlowRateConstraint", "Line", "no_such_line",
        ),
    )
    @test occursin("no_such_line", msg)
    @test occursin("model", msg)
end

@testset "the balance entry is the one balance dual the model holds" begin
    @test PA._pick_balance_entry(["CopperPlateBalanceConstraint", "Other"]) ==
          "CopperPlateBalanceConstraint"
    @test PA._pick_balance_entry(["SettlementBalanceConstraint"]) ==
          "SettlementBalanceConstraint"
    for types in
        (String["Other"], ["SettlementBalanceConstraint", "CopperPlateBalanceConstraint"])
        @test_throws ArgumentError PA._pick_balance_entry(types)
        msg = _error_message(() -> PA._pick_balance_entry(types))
        @test occursin("SettlementBalanceConstraint", msg)
        @test occursin("CopperPlateBalanceConstraint", msg)
    end
end

@testset "a model without a balance dual raises" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), lmp_small_sys; settings = _LMP_NODAL),
    )
    @test_throws ArgumentError PA._balance_entry(PA.get_model(out))
    @test_throws ArgumentError read_lmp(out)
end

@testset "no operational limit dual binds in a model without one" begin
    @test isnothing(PA._check_no_unsupported_duals(lmp_out))
end

@testset "a model without limit duals raises" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), lmp_small_sys; settings = _LMP_NODAL),
    )
    @test_throws ArgumentError PA._congestion_matrix(out, 4)
    @test occursin(
        "FlowRateConstraint",
        _error_message(() -> PA._congestion_matrix(out, 4)),
    )
end

@testset "NaN duals raise" begin
    frame = DataFrame(DATETIME_COL => [Dates.DateTime(2024)], "a" => [NaN])
    @test_throws ArgumentError PA._check_finite(frame, "dataset", "model")
    @test isnothing(
        PA._check_finite(
            DataFrame(DATETIME_COL => [Dates.DateTime(2024)], "a" => [1.0]),
            "dataset",
            "model",
        ),
    )
end

@testset "limit duals of devices that are not AC branches are skipped" begin
    @test PA._is_ac_branch_type("Line")
    @test PA._is_ac_branch_type("TwoWindingTransformer")
    @test !PA._is_ac_branch_type("TwoTerminalGenericHVDCLine")
    @test PA._is_ac_branch_type("NoSuchType")
end
