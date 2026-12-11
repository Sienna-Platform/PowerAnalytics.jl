test_nf_sys = PSB.build_system(PSB.PSITestSystems, "c_sys5")

const _NF_NODAL = Dict{String, Any}("network_resolution" => "nodal")

@testset "load_network_factors refuses a $value model" for value in ("area", "system")
    dir = write_synthetic_outputs(
        mktempdir(), test_nf_sys;
        settings = Dict{String, Any}("network_resolution" => value),
    )
    out = load_outputs(dir)
    @test_throws ArgumentError load_network_factors(out)
    msg = _error_message(() -> load_network_factors(out))
    @test occursin("network_resolution", msg)
    @test occursin("no branch flows", msg)
end

@testset "an artifact without network_resolution does not load" begin
    dir = write_synthetic_outputs(
        mktempdir(), test_nf_sys; with_network_resolution = false,
    )
    @test_throws Exception load_outputs(dir)
    @test occursin("settings", _error_message(() -> load_outputs(dir)))
end

@testset "load_network_factors refuses a nodal model without the attachment" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_nf_sys; settings = _NF_NODAL),
    )
    @test_throws ArgumentError load_network_factors(out)
    msg = _error_message(() -> load_network_factors(out))
    @test occursin("network_factors", msg)
    @test occursin("model", msg)
end

@testset "load_network_factors does not refuse a phase-shifter model" begin
    out = load_outputs(
        write_synthetic_outputs(
            mktempdir(), test_nf_sys;
            settings = _NF_NODAL, with_phase_shifter_angle = true,
        ),
    )
    @test !occursin("PhaseShifterAngle", _error_message(() -> load_network_factors(out)))
end

@testset "branch flows refuse variable phase shifters" begin
    out = load_outputs(
        write_synthetic_outputs(
            mktempdir(), test_nf_sys;
            settings = _NF_NODAL, with_phase_shifter_angle = true,
        ),
    )
    @test_throws ArgumentError PA._compute_branch_flow_frame(out)
    @test occursin(
        "PhaseShifterAngle",
        _error_message(() -> PA._compute_branch_flow_frame(out)),
    )
end

@testset "attachment format and version checks" begin
    good = IS.OutputAttachment(;
        name = "network_factors", format = "power_network_factors", format_version = 1)
    @test PA._check_attachment_format(good, "m") === nothing
    bad_format = IS.OutputAttachment(;
        name = "network_factors", format = "other", format_version = 1)
    @test_throws ArgumentError PA._check_attachment_format(bad_format, "m")
    @test occursin(
        "other",
        _error_message(() -> PA._check_attachment_format(bad_format, "m")),
    )
    bad_version = IS.OutputAttachment(;
        name = "network_factors", format = "power_network_factors", format_version = 2)
    @test_throws ArgumentError PA._check_attachment_format(bad_version, "m")
end

@testset "factor system UUID check" begin
    a = Base.UUID(1)
    b = Base.UUID(2)
    @test PA._check_system_uuid(a, a, "m") === nothing
    @test_throws ArgumentError PA._check_system_uuid(b, a, "m")
    msg = _error_message(() -> PA._check_system_uuid(b, a, "m"))
    @test occursin(string(a), msg) && occursin(string(b), msg)
    @test_throws ArgumentError PA._check_system_uuid(nothing, a, "m")
end

@testset "bus labels are bus names of the attached system" begin
    bus = PSY.get_component(PSY.ACBus, test_nf_sys, "nodeA")
    @test PA._bus_number(test_nf_sys, "nodeA", "ActivePowerBalance__ACBus") ==
          PSY.get_number(bus)
    @test_throws ArgumentError PA._bus_number(
        test_nf_sys, "no_such_bus", "ActivePowerBalance__ACBus")
    msg = _error_message(
        () -> PA._bus_number(test_nf_sys, "no_such_bus", "ActivePowerBalance__ACBus"),
    )
    @test occursin("no_such_bus", msg) && occursin("ActivePowerBalance__ACBus", msg)
end

@testset "load_outputs from the bundle keeps the source system UUID" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_nf_sys))
    @test PSY.get_system_uuid(IS.get_source_data(out)) ==
          Base.UUID(IS.get_source_data_uuid(PA.get_model(out)))
end

@testset "load_outputs keeps the UUID of a user-passed system" begin
    dir = write_synthetic_outputs(mktempdir(), test_nf_sys)
    uuid = PSY.get_system_uuid(test_nf_sys)
    out = load_outputs(dir, test_nf_sys)
    @test PSY.get_system_uuid(IS.get_source_data(out)) == uuid
end

function _reduction_table(code::Int, windings::UnitRange{Int})
    return PA.PMC.BranchReductionTable(
        Dict{Tuple{Int, Int}, Tuple{Int, Int}}((0, w) => (code, 0) for w in windings),
    )
end

@testset "coverage rows name the reduction reason of a branch without a column" begin
    line = PSY.Line(nothing)
    label = PA._branch_label(line)
    zero_z = _reduction_table(PA.PMC.BRANCH_REDUCTION_ZERO_IMPEDANCE, 0:0)
    @test PA._coverage_rows(Set([label]), zero_z, line) ==
          [("Line", PSY.get_name(line), "computed", "")]
    @test PA._coverage_rows(Set{String}(), zero_z, line) ==
          [("Line", PSY.get_name(line), "reduced", "ZERO_IMPEDANCE")]
    has_arc = _reduction_table(PA.PMC.BRANCH_REDUCTION_HAS_ARC, 0:0)
    @test_throws ArgumentError PA._coverage_rows(Set{String}(), has_arc, line)
    msg = _error_message(() -> PA._coverage_rows(Set{String}(), has_arc, line))
    @test occursin("HAS_ARC", msg)
    @test occursin("no flow column", msg)
end

@testset "coverage rows of a three-winding transformer have one row per winding" begin
    xfmr = PSY.ThreeWindingTransformer(nothing)
    label = PA._branch_label(xfmr)
    table = PA.PMC.BranchReductionTable(
        Dict{Tuple{Int, Int}, Tuple{Int, Int}}(
            (0, 1) => (PA.PMC.BRANCH_REDUCTION_HAS_ARC, 0),
            (0, 2) => (PA.PMC.BRANCH_REDUCTION_WARD, 0),
            (0, 3) => (PA.PMC.BRANCH_REDUCTION_NOT_IN_NETWORK, 0),
        ),
    )
    rows = PA._coverage_rows(Set([label * "__winding_1"]), table, xfmr)
    name = PSY.get_name(xfmr)
    @test rows == [
        ("ThreeWindingTransformer", name * "__winding_1", "computed", ""),
        ("ThreeWindingTransformer", name * "__winding_2", "reduced", "WARD"),
        ("ThreeWindingTransformer", name * "__winding_3", "reduced", "NOT_IN_NETWORK"),
    ]
    @test_throws ArgumentError PA._coverage_rows(Set{String}(), table, xfmr)
end

@testset "load_network_factors refuses a system with another UUID" begin
    sys = PSB.build_system(PSB.PSITestSystems, "c_sys5")
    template = POM.PowerOperationsProblemTemplate(POM.NetworkModel(POM.PTDFNetworkModel))
    POM.set_device_model!(template, PSY.ThermalStandard, POM.ThermalBasicDispatch)
    POM.set_device_model!(template, PSY.PowerLoad, POM.StaticPowerLoad)
    POM.set_device_model!(template, PSY.Line, POM.StaticBranch)
    model = POM.DecisionModel(
        template, sys; optimizer = HiGHS.Optimizer, horizon = Dates.Hour(24))
    @test POM.build!(model; output_dir = mktempdir()) == IOM.ModelBuildStatus.BUILT
    @test POM.solve!(model) == IOM.RunStatus.SUCCESSFULLY_FINALIZED
    dir = IOM.get_output_dir(model)

    other = deepcopy(sys)
    PSY.assign_new_uuid!(other)
    @test PSY.get_system_uuid(other) != PSY.get_system_uuid(sys)
    out = load_outputs(dir, other)
    msg = _error_message(() -> load_network_factors(out))
    @test_throws ArgumentError load_network_factors(out)
    @test occursin(string(PSY.get_system_uuid(other)), msg)
    @test occursin(string(PSY.get_system_uuid(sys)), msg)
    @test occursin("load_outputs(dir)", msg)

    out = load_outputs(dir)
    factors = load_network_factors(out)
    bus_numbers = collect(PA.PMC.get_bus_axis(factors))
    PA._check_bus_axis(factors, bus_numbers, "m", "ds")
    err = _error_message(() -> PA._check_bus_axis(factors, bus_numbers[2:end], "m", "ds"))
    @test occursin("Missing from the dataset: [$(bus_numbers[1])]", err)
    @test_throws ArgumentError PA._check_bus_axis(
        factors, [bus_numbers; 9999], "m", "ds")
    @test occursin(
        "[9999]",
        _error_message(
            () -> PA._check_bus_axis(factors, [bus_numbers; 9999], "m", "ds")),
    )
end
