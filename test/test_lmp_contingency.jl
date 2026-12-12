const _LMPC_RATING_SCALE = 0.7
const _LMPC_BASE_RATING_SCALE = 0.85
const _LMPC_BALANCE = "CopperPlateBalanceConstraint__System"

function _lmpc_system()
    sys = deepcopy(PSB.build_system(PSB.PSISystems, "modified_RTS_GMLC_DA_sys"))
    lines = sort!(collect(PSY.get_components(PSY.Line, sys)); by = PSY.get_name)
    for line in lines[[1, 40, 80]]
        outage = PSY.FixedForcedOutage(; outage_status = 1.0, monitored_components = lines)
        PSY.add_supplemental_attribute!(sys, line, outage)
    end
    for line in lines
        rating = PSY.get_rating(line, PSY.u"SU")
        PSY.set_rating_b!(line, rating * _LMPC_RATING_SCALE * PSY.u"SU")
        PSY.set_rating!(line, rating * _LMPC_BASE_RATING_SCALE * PSY.u"SU")
    end
    return sys
end

function _lmpc_template()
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
        POM.DeviceModel(
            PSY.Line,
            POM.SecurityConstrainedStaticBranch;
            duals = [POM.FlowRateConstraint, POM.PostContingencyFlowRateConstraint],
        ),
    )
    POM.set_device_model!(template, PSY.HydroDispatch, POM.HydroDispatchRunOfRiver)
    POM.set_device_model!(template, PSY.TwoWindingTransformer, POM.StaticBranch)
    return template
end

function _lmpc_solve(sys::PSY.System)
    model = POM.DecisionModel(
        _lmpc_template(), sys; optimizer = HiGHS.Optimizer, horizon = Dates.Hour(24),
    )
    @test POM.build!(model; output_dir = mktempdir()) == IOM.ModelBuildStatus.BUILT
    @test POM.solve!(model) == IOM.RunStatus.SUCCESSFULLY_FINALIZED
    return IOM.get_output_dir(model)
end

lmpc_sys = _lmpc_system()
lmpc_out = load_outputs(_lmpc_solve(lmpc_sys))
lmpc_factors = load_network_factors(lmpc_out)
lmpc_labels = sort!([
    PSY.get_name(b) for b in PSY.get_components(PSY.ACBus, lmpc_sys) if
    PSY.get_number(b) in PA.PMC.get_bus_axis(lmpc_factors)
])

# The arc of a monitored line or merged group as a bus pair, and the sign of the line against it.
function _lmpc_arc(vmodf, sys::PSY.System, monitored::String)
    arcs = PNM.get_arc_axis(vmodf)
    m = match(r"^(\d+)_(\d+)_double_circuit$", monitored)
    ends = if isnothing(m)
        line = PSY.get_component(PSY.Line, sys, monitored)
        (
            PSY.get_number(PSY.get_from(PSY.get_arc(line))),
            PSY.get_number(PSY.get_to(PSY.get_arc(line))),
        )
    else
        (parse(Int, m[1]), parse(Int, m[2]))
    end
    ends in arcs && return (ends, 1.0)
    reverse(ends) in arcs && return (reverse(ends), -1.0)
    error("no arc for $monitored")
end

# Reference: a VirtualMODF built from the system, one post-contingency row per binding label.
function _lmpc_reference(o, sys::PSY.System, labels::Vector{String})
    vmodf = PNM.VirtualMODF(sys)
    specs = PNM.get_registered_contingencies(vmodf)
    bus_axis = collect(PNM.get_bus_axis(vmodf))
    position = Dict(n => i for (i, n) in enumerate(bus_axis))
    numbers = [PSY.get_number(PSY.get_component(PSY.ACBus, sys, l)) for l in labels]
    n_times = DataFrames.nrow(PA.read_key_wide(o, PA.DualName(_LMPC_BALANCE)))
    contingency = zeros(n_times, length(labels))
    binding = 0
    for meta in ("lb", "ub")
        duals = PA.read_key_wide(
            o, PA.DualName("PostContingencyFlowRateConstraint__Line__$meta"),
        )
        for label in names(duals)[2:end]
            mu = duals[!, label]
            any(!iszero, mu) || continue
            binding += 1
            (id_text, monitored) = split(label, "__"; limit = 2)
            (arc, sign) = _lmpc_arc(vmodf, sys, String(monitored))
            row = vmodf[arc, specs[parse(Int, id_text)].modification]
            for (j, number) in enumerate(numbers)
                contingency[:, j] .+= sign * row[position[number]] .* mu
            end
        end
    end
    return contingency, binding
end

# Reference of the base congestion: one base PTDF row per binding limit label.
function _lmpc_base_reference(o, sys::PSY.System, labels::Vector{String})
    vmodf = PNM.VirtualMODF(sys)
    bus_axis = collect(PNM.get_bus_axis(vmodf))
    position = Dict(n => i for (i, n) in enumerate(bus_axis))
    numbers = [PSY.get_number(PSY.get_component(PSY.ACBus, sys, l)) for l in labels]
    n_times = DataFrames.nrow(PA.read_key_wide(o, PA.DualName(_LMPC_BALANCE)))
    congestion = zeros(n_times, length(labels))
    for meta in ("lb", "ub", "lb_groups", "ub_groups")
        duals = PA.read_key_wide(o, PA.DualName("FlowRateConstraint__Line__$meta"))
        for label in names(duals)[2:end]
            mu = duals[!, label]
            any(!iszero, mu) || continue
            (arc, sign) = _lmpc_arc(vmodf, sys, String(label))
            row = PNM.get_ptdf_row(vmodf, arc)
            for (j, number) in enumerate(numbers)
                congestion[:, j] .+= sign * row[position[number]] .* mu
            end
        end
    end
    return congestion
end

lmpc_reference, lmpc_binding = _lmpc_reference(lmpc_out, lmpc_sys, lmpc_labels)
lmpc_base = _lmpc_base_reference(lmpc_out, lmpc_sys, lmpc_labels)

@testset "the contingency solve registers outages and has binding post-contingency rows" begin
    @test length(PA.PMC.registered_outage_ids(lmpc_factors)) == 3
    @test lmpc_binding >= 3
    @test any(!iszero, lmpc_reference)
end

@testset "the contingency part equals the VirtualMODF reference" begin
    part = read_lmp(lmpc_out; component = :contingency)
    @test names(part)[1] == DATETIME_COL
    for (j, l) in enumerate(lmpc_labels)
        @test part[!, l] ≈ lmpc_reference[:, j] atol = 1e-6
    end
    @test any(c -> any(!iszero, part[!, c]), lmpc_labels)
end

@testset "the total adds the contingency part to energy and congestion" begin
    total = read_lmp(lmpc_out)
    energy = read_lmp(lmpc_out; component = :energy)
    congestion = read_lmp(lmpc_out; component = :congestion)
    contingency = read_lmp(lmpc_out; component = :contingency)
    for l in lmpc_labels
        @test total[!, l] ≈ energy[!, l] .+ congestion[!, l] .+ contingency[!, l] atol =
            1e-9
    end
end

@testset "a contingency label is an outage id and a monitored branch name" begin
    @test PA._parse_contingency_label("1204__DA-1") == (1204, "DA-1")
    @test PA._parse_contingency_label("7__115_121_double_circuit") ==
          (7, "115_121_double_circuit")
    @test PA._parse_contingency_label("12__a__b") == (12, "a__b")
    for bad in ("no separator", "x__line", "__line", "12__")
        @test_throws ArgumentError PA._parse_contingency_label(bad)
    end
end

@testset "an unregistered outage id raises" begin
    contingencies = Dict{Int, PA.PMC.RegisteredContingency}()
    @test_throws ArgumentError PA._post_contingency_row(
        lmpc_factors, lmpc_out, contingencies, 999999, "x",
    )
    msg = _error_message(
        () -> PA._post_contingency_row(lmpc_factors, lmpc_out, contingencies, 999999, "x"),
    )
    @test occursin("999999", msg)
end

@testset "a monitored name that no branch has raises" begin
    id = first(PA.PMC.registered_outage_ids(lmpc_factors))
    contingencies = Dict{Int, PA.PMC.RegisteredContingency}()
    @test_throws ArgumentError PA._post_contingency_row(
        lmpc_factors, lmpc_out, contingencies, id, "no_such_branch",
    )
    msg = _error_message(
        () -> PA._post_contingency_row(
            lmpc_factors, lmpc_out, contingencies, id, "no_such_branch",
        ),
    )
    @test occursin("no_such_branch", msg)
end

@testset "a monitored name under two branch types raises" begin
    twin = ["Line" => 1, "TwoWindingTransformer" => 2]
    @test_throws ArgumentError PA._monitored_arc(twin, "twin", "model")
    msg = _error_message(() -> PA._monitored_arc(twin, "twin", "model"))
    @test occursin("Line", msg) && occursin("TwoWindingTransformer", msg)
    @test PA._monitored_arc(["Line" => 5], "only", "model") == 5
    # Parallel branches of two types sit under both types with one arc.
    @test PA._monitored_arc(
        ["TapTransformer" => 3, "Transformer2W" => 3],
        "mix",
        "model",
    ) == 3
    @test_throws ArgumentError PA._monitored_arc(Pair{String, Int}[], "none", "model")
end

@testset "the row of an outaged line is zero, and a binding dual on it raises" begin
    contingencies = Dict{Int, PA.PMC.RegisteredContingency}()
    ids = PA.PMC.registered_outage_ids(lmpc_factors)
    # The outaged line of each contingency is its own first monitored branch: its row is zero.
    outaged = [
        PSY.get_name(first(PSY.get_associated_components(lmpc_sys, o))) for
        o in PSY.get_supplemental_attributes(PSY.FixedForcedOutage, lmpc_sys)
    ]
    @test length(outaged) == length(ids)
    removed = 0
    for id in ids, name in outaged
        row = PA._post_contingency_row(lmpc_factors, lmpc_out, contingencies, id, name)
        removed += all(iszero, row)
    end
    @test removed >= length(ids)
    @test_throws ArgumentError PA._check_row_live(zeros(3), 1, "x", "model")
    @test isnothing(PA._check_row_live([0.0, 0.1, 0.0], 1, "x", "model"))
end

@testset "a model with registered outages and no post-contingency duals raises" begin
    @test_throws ArgumentError PA._check_post_contingency_duals_present(
        load_outputs(
            write_synthetic_outputs(mktempdir(), lmp_small_sys; settings = _LMP_NODAL),
        ),
        lmpc_factors,
    )
end

@testset "two datasets that disagree on one row raise; agreeing ones count once" begin
    mu = [1.0, 2.0]
    seen = Dict{Tuple{String, Int, String}, Vector{Float64}}()
    @test PA._first_sighting!(seen, ("lb", 1, "a"), mu, "model", "1__a")
    @test !PA._first_sighting!(seen, ("lb", 1, "a"), copy(mu), "model", "1__a")
    @test_throws ArgumentError PA._first_sighting!(
        seen, ("lb", 1, "a"), [1.0, 2.5], "model", "1__a",
    )
    @test PA._first_sighting!(seen, ("ub", 1, "a"), mu, "model", "1__a")
end

@testset "the total equals the balance dual plus the independent congestion references" begin
    lambda = PA.read_key_wide(lmpc_out, PA.DualName(_LMPC_BALANCE))
    price = lambda[!, names(lambda)[2]]
    total = read_lmp(lmpc_out)
    for (j, l) in enumerate(lmpc_labels)
        @test total[!, l] ≈ price .+ lmpc_base[:, j] .+ lmpc_reference[:, j] atol = 1e-6
    end
    @test any(!iszero, lmpc_base)
end
