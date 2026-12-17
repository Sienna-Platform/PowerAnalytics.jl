const _LMPC_RATING_SCALE = 0.7
const _LMPC_BASE_RATING_SCALE = 0.85
const _LMPC_NODAL = Dict{String, Any}("network_resolution" => "nodal")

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
    return model, IOM.get_output_dir(model)
end

lmpc_sys = _lmpc_system()
lmpc_model, lmpc_dir = _lmpc_solve(lmpc_sys)
lmpc_out = load_outputs(lmpc_dir)
lmpc_factors = load_network_factors(lmpc_out)
lmpc_reference = lmp_reference(lmpc_model)
lmpc_labels = lmpc_reference.buses
lmpc_source = PA._DualSource("model", "dataset")

@testset "the contingency solve registers outages and has binding post-contingency rows" begin
    @test length(PA.PMC.registered_outage_ids(lmpc_factors)) == 3
    @test nonzero_dual_count(lmpc_model, POM.PostContingencyFlowRateConstraint) >= 3
    @test any(!iszero, lmpc_reference.contingency)
    @test any(!iszero, lmpc_reference.congestion)
end

@testset "the contingency part equals the reference" begin
    part = read_lmp(lmpc_out; component = :contingency)
    @test names(part) == [DATETIME_COL; lmpc_labels]
    for (j, l) in enumerate(lmpc_labels)
        @test part[!, l] ≈ lmpc_reference.contingency[:, j] atol = 1e-6
    end
    @test any(c -> any(!iszero, part[!, c]), lmpc_labels)
end

@testset "the total adds the contingency part to energy and congestion" begin
    total = read_lmp(lmpc_out)
    energy = read_lmp(lmpc_out; component = :energy)
    congestion = read_lmp(lmpc_out; component = :congestion)
    contingency = read_lmp(lmpc_out; component = :contingency)
    expected =
        lmpc_reference.energy .+ lmpc_reference.congestion .+ lmpc_reference.contingency
    for (j, l) in enumerate(lmpc_labels)
        @test total[!, l] ≈ energy[!, l] .+ congestion[!, l] .+ contingency[!, l] atol =
            1e-9
        @test congestion[!, l] ≈ lmpc_reference.congestion[:, j] atol = 1e-6
        @test total[!, l] ≈ expected[:, j] atol = 1e-6
    end
end

@testset "an unregistered outage id raises" begin
    run = () -> PA._registered_outage(lmpc_factors, lmpc_source, 999999)
    @test_throws ArgumentError run()
    @test occursin("999999", _error_message(run))
    outages = PSY.get_supplemental_attributes(PSY.FixedForcedOutage, lmpc_sys)
    @test sort(collect(PA.PMC.registered_outage_ids(lmpc_factors))) ==
          sort!(IS.get_id.(outages))
end

@testset "the row of an outaged line is zero, and a binding dual on it raises" begin
    outages = PSY.get_supplemental_attributes(PSY.FixedForcedOutage, lmpc_sys)
    for outage in outages
        line = only(PSY.get_associated_components(lmpc_sys, outage))
        id = IS.get_id(outage)
        contingency = PA._registered_contingency(lmpc_factors, lmpc_source, id)
        arc = PA.PMC.get_branch_arc(lmpc_factors, IS.get_id(line))
        @test all(iszero, PA.PMC.post_contingency_arc_row(lmpc_factors, arc, contingency))
    end
    row = PA._ContingencyRow(2, 7, 1)
    run = () -> PA._check_row_live(zeros(3), lmpc_source, row, "x")
    @test_throws ArgumentError run()
    @test occursin("outage 7", _error_message(run))
    @test isnothing(PA._check_row_live([0.0, 0.1, 0.0], lmpc_source, row, "x"))
end

@testset "a post-contingency dual on axes with no row layout raises" begin
    p = PA._PriceInputs(lmpc_out)
    frame = DataFrame(DATETIME_COL => [Dates.DateTime(2024)], "x" => [1.0])
    axis = IS.LabelAxis("a", ["x"])
    run =
        () -> PA._push_contingency_rows!(PA._ContingencyRow[], p, lmpc_source, frame, axis)
    @test_throws ArgumentError run()
    @test occursin("on the axes a", _error_message(run))
end

@testset "a post-contingency dual names its outage kind" begin
    datasets = PA._dual_datasets(PA.get_model(lmpc_out), (PA._POST_CONTINGENCY_ENTRY,))
    @test !isempty(datasets)
    @test all(d -> PA._contingency_kind(lmpc_out, d) == "branch", datasets)
    for qualifiers in (Dict("contingency" => "area"), Dict("bound" => "upper"))
        d = IS.dataset_descriptor(
            "PostContingencyFlowRateConstraint__x",
            PA._POST_CONTINGENCY_ENTRY,
            IS.OutputAxis[IS.LabelAxis("a", ["x"])];
            quantity_kind = "CostPerEnergy",
            unit_system = IS.SU,
            qualifiers = qualifiers,
        )
        run = () -> PA._contingency_kind(lmpc_out, d)
        @test_throws ArgumentError run()
        @test occursin(
            "dataset PostContingencyFlowRateConstraint__x: the qualifier contingency must " *
            "be branch or generator",
            _error_message(run),
        )
    end
end

@testset "a model with registered outages and no post-contingency duals raises" begin
    small = PSB.build_system(PSB.PSITestSystems, "c_sys5")
    @test_throws ArgumentError PA._check_post_contingency_duals_present(
        load_outputs(write_synthetic_outputs(mktempdir(), small; settings = _LMPC_NODAL)),
        lmpc_factors,
    )
end
