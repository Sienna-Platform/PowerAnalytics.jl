import JSON
import JuMP
import PowerOutputSchemas

# One decision model solved by POM, written to disk, then read back through PA.
function _pom_outputs_template()
    template =
        POM.PowerOperationsProblemTemplate(POM.NetworkModel(POM.CopperPlateNetworkModel))
    POM.set_device_model!(template, PSY.ThermalStandard, POM.ThermalBasicDispatch)
    POM.set_device_model!(template, PSY.PowerLoad, POM.StaticPowerLoad)
    return template
end

@testset "load_outputs reads a POM decision model artifact" begin
    sys = PSB.build_system(PSB.PSITestSystems, "c_sys5")
    model = POM.DecisionModel(
        _pom_outputs_template(),
        sys;
        optimizer = HiGHS.Optimizer,
        horizon = Dates.Hour(24),
    )
    @test POM.build!(model; output_dir = mktempdir()) == IOM.ModelBuildStatus.BUILT
    @test POM.solve!(model) == IOM.RunStatus.SUCCESSFULLY_FINALIZED

    out = load_outputs(IOM.get_output_dir(model))
    base_power = PSY.get_base_power(sys, PSY.u"NU")
    @test PA.get_base_power(out) == base_power

    key = IOM.VariableKey(POM.ActivePowerVariable, PSY.ThermalStandard)
    memory =
        IOM.read_outputs(IOM.get_store(model), key; index = IOM.get_initial_time(model))
    # In-memory data is component x time, in SU.
    expected = permutedims(memory.data) .* base_power
    labels = String.(memory.axes[1])

    df = PA.read_key_wide(out, PA.VariableName("ActivePowerVariable__ThermalStandard"))
    n_steps = 24
    @test size(df, 1) == n_steps
    @test size(expected, 1) == n_steps
    initial_time = IOM.get_initial_time(model)
    resolution = IOM.get_resolution(model)
    expected_times = [initial_time + (i - 1) * resolution for i in 1:n_steps]
    @test df[!, "DateTime"] == expected_times
    @test df[1, "DateTime"] == initial_time
    @test df[end, "DateTime"] == initial_time + (n_steps - 1) * resolution
    @test all(==(resolution), diff(df[!, "DateTime"]))
    @test sort(names(df)) == sort(["DateTime"; labels])
    for (j, label) in enumerate(labels)
        @test isapprox(df[!, label], expected[:, j]; rtol = 1e-9)
    end

    @test IS.get_settings(PA.get_model(out))["network_resolution"] == "system"
    @test_throws ArgumentError load_network_factors(out)
    @test occursin("system", _error_message(() -> load_network_factors(out)))
    raw = JSON.parsefile(joinpath(IOM.get_output_dir(model), "outputs.json"))
    @test isnothing(PowerOutputSchemas.check_power_convention(raw))

    computed = compute(calc_active_power, out, make_selector(PSY.ThermalStandard))
    @test computed[!, "DateTime"] == expected_times
    @test isapprox(
        vec(sum(get_data_mat(computed); dims = 2)),
        vec(sum(expected; dims = 2));
        rtol = 1e-9,
    )
end

@testset "load_network_factors reads the factors of a POM PTDF model" begin
    sys = PSB.build_system(PSB.PSITestSystems, "c_sys5")
    template = POM.PowerOperationsProblemTemplate(POM.NetworkModel(POM.PTDFNetworkModel))
    POM.set_device_model!(template, PSY.ThermalStandard, POM.ThermalBasicDispatch)
    POM.set_device_model!(template, PSY.PowerLoad, POM.StaticPowerLoad)
    POM.set_device_model!(template, PSY.Line, POM.StaticBranch)
    model = POM.DecisionModel(
        template,
        sys;
        optimizer = HiGHS.Optimizer,
        horizon = Dates.Hour(24),
    )
    @test POM.build!(model; output_dir = mktempdir()) == IOM.ModelBuildStatus.BUILT
    @test POM.solve!(model) == IOM.RunStatus.SUCCESSFULLY_FINALIZED

    factors = load_network_factors(load_outputs(IOM.get_output_dir(model)))
    expected = sort([IS.get_id(b) for b in PSY.get_components(PSY.ACBranch, sys)])
    @test sort(PA.PMC.get_branch_ids(factors)) == expected
end

# c_sys5 without Lines 2, 3, and 4 has two synchronous islands, {1, 2} and {3, 4, 5}. The
# units of the first cannot serve its peak load, so its balance slack is positive.
function _two_island_c_sys5()
    sys = deepcopy(PSB.build_system(PSB.PSITestSystems, "c_sys5"))
    for name in ("2", "3", "4")
        PSY.remove_component!(sys, PSY.get_component(PSY.Line, sys, name))
    end
    return sys
end

@testset "system slack by subnetwork" for network in
                                          (
    POM.CopperPlateNetworkModel,
    POM.PTDFNetworkModel,
)
    sys = _two_island_c_sys5()
    template =
        POM.PowerOperationsProblemTemplate(POM.NetworkModel(network; use_slacks = true))
    POM.set_device_model!(template, PSY.ThermalStandard, POM.ThermalBasicDispatch)
    POM.set_device_model!(template, PSY.PowerLoad, POM.StaticPowerLoad)
    POM.set_device_model!(template, PSY.Line, POM.StaticBranch)
    model = POM.DecisionModel(
        template, sys; optimizer = HiGHS.Optimizer, horizon = Dates.Hour(24))
    @test POM.build!(model; output_dir = mktempdir()) == IOM.ModelBuildStatus.BUILT
    @test POM.solve!(model) == IOM.RunStatus.SUCCESSFULLY_FINALIZED
    out = load_outputs(IOM.get_output_dir(model))

    subnetworks = IOM.get_subnetworks(IOM.get_network_model(IOM.get_template(model)))
    @test length(subnetworks) == 2
    references = Set(keys(subnetworks))
    is_reference = bus -> PSY.get_number(bus) in references

    rows = PA._read_aggregate_rows(
        out, PA.Metrics.SYSTEM_SLACK_UP_KEY, PA.SUBNETWORKS_AXIS, nothing, nothing)
    @test length(rows.members) == 2
    for (reference, numbers) in subnetworks
        bus_ids = sort!([IS.get_id(PSY.get_bus(sys, n)) for n in numbers])
        @test sort(rows.members[string(reference)]) == bus_ids
    end

    container = IOM.get_optimization_container(model)
    slack = IOM.get_variable(container, POM.SystemBalanceSlackUp, PSY.System)
    base = PA.get_base_power(out)
    steps = IOM.get_time_steps(container)
    # A metric names each column by the selector of its reference bus.
    solved = Dict(
        PSY.get_name(make_selector(PSY.get_bus(sys, r))) =>
            [JuMP.value(slack[r, t]) * base for t in steps] for r in references
    )

    per_row = calc_system_slack_up(make_selector(is_reference, PSY.ACBus), out)
    @test sort(get_data_cols(per_row)) == sort(collect(keys(solved)))
    for (name, values) in solved
        @test isapprox(per_row[!, name], values; atol = 1e-6)
    end
    total = calc_system_slack_up(
        make_selector(is_reference, PSY.ACBus; groupby = :all), out)
    solved_total = sum(values(solved))
    @test any(>(1e-3), solved_total)
    @test isapprox(get_data_vec(total), solved_total; atol = 1e-6)

    other = first(b for b in PSY.get_components(PSY.ACBus, sys) if !is_reference(b))
    run = () -> calc_system_slack_up(make_selector(other), out)
    @test_throws NoOutputError run()
    @test occursin("reference bus", _error_message(run))
    detached = PSY.ACBus(nothing)
    read_detached =
        () -> PA.read_system_indexed_output(out, PA.Metrics.SYSTEM_SLACK_UP_KEY, detached)
    @test_throws NoOutputError read_detached()
    @test occursin("no subnetwork row", _error_message(read_detached))
end

@testset "system slack by area" begin
    sys = deepcopy(PSB.build_system(PSB.PSISystems, "two_area_pjm_DA"))
    PSY.transform_single_time_series!(sys, Dates.Hour(24), Dates.Hour(1))
    template = POM.PowerOperationsProblemTemplate(
        POM.NetworkModel(POM.AreaBalanceNetworkModel; use_slacks = true))
    POM.set_device_model!(template, PSY.ThermalStandard, POM.ThermalBasicDispatch)
    POM.set_device_model!(template, PSY.PowerLoad, POM.StaticPowerLoad)
    POM.set_device_model!(template, PSY.AreaInterchange, POM.StaticBranch)
    model = POM.DecisionModel(
        template, sys; optimizer = HiGHS.Optimizer, resolution = Dates.Hour(1))
    @test POM.build!(model; output_dir = mktempdir()) == IOM.ModelBuildStatus.BUILT
    @test POM.solve!(model) == IOM.RunStatus.SUCCESSFULLY_FINALIZED
    out = load_outputs(IOM.get_output_dir(model))

    container = IOM.get_optimization_container(model)
    slack = IOM.get_variable(container, POM.SystemBalanceSlackUp, PSY.Area)
    base = PA.get_base_power(out)
    steps = IOM.get_time_steps(container)
    areas = collect(PSY.get_components(PSY.Area, sys))
    @test length(areas) == 2
    for area in areas
        name = PSY.get_name(area)
        df = PA.read_system_indexed_output(out, PA.Metrics.SYSTEM_SLACK_UP_KEY, area)
        @test names(df) == [DATETIME_COL, name]
        solved = [JuMP.value(slack[name, t]) * base for t in steps]
        @test isapprox(df[!, name], solved; atol = 1e-6)
    end
end

@testset "a POM artifact's optimizer_stats has the fixture's columns" begin
    sys = PSB.build_system(PSB.PSITestSystems, "c_sys5")
    model = POM.DecisionModel(
        _pom_outputs_template(),
        sys;
        optimizer = HiGHS.Optimizer,
        horizon = Dates.Hour(24),
    )
    @test POM.build!(model; output_dir = mktempdir()) == IOM.ModelBuildStatus.BUILT
    @test POM.solve!(model) == IOM.RunStatus.SUCCESSFULLY_FINALIZED
    out = load_outputs(IOM.get_output_dir(model))
    table = only(
        filter(
            t -> IS.get_name(t) == "optimizer_stats", IS.get_tables(PA.get_model(out))),
    )
    @test [(IS.get_name(c), IS.get_dtype(c)) for c in IS.get_columns(table)] ==
          FIXTURE_STATS_COLUMNS
    @test isapprox(
        compute(calc_sum_objective_value, out)[1, OUTPUTS_COL],
        JuMP.objective_value(IOM.get_jump_model(model));
        rtol = 1e-9,
    )
    @test PSY.get_system_uuid(IS.get_source_data(out)) == PSY.get_system_uuid(sys)
end

@testset "the startup and shutdown cost metrics equal the solved cost expressions" begin
    sys = PSB.build_system(PSB.PSITestSystems, "c_sys5_uc")
    template =
        POM.PowerOperationsProblemTemplate(POM.NetworkModel(POM.CopperPlateNetworkModel))
    POM.set_device_model!(template, PSY.ThermalStandard, POM.ThermalBasicUnitCommitment)
    POM.set_device_model!(template, PSY.PowerLoad, POM.StaticPowerLoad)
    model = POM.DecisionModel(
        template, sys; optimizer = HiGHS.Optimizer, horizon = Dates.Hour(24))
    @test POM.build!(model; output_dir = mktempdir()) == IOM.ModelBuildStatus.BUILT
    @test POM.solve!(model) == IOM.RunStatus.SUCCESSFULLY_FINALIZED
    out = load_outputs(IOM.get_output_dir(model))
    container = IOM.get_optimization_container(model)
    for (metric, E) in (
        (calc_startup_cost, IOM.StartUpCostExpression),
        (calc_shutdown_cost, IOM.ShutDownCostExpression),
    )
        expr = IOM.get_expression(container, E, PSY.ThermalStandard)
        @test any(>(1e-3), JuMP.value.(expr))
        for gen in PSY.get_components(PSY.ThermalStandard, sys)
            solved = collect(JuMP.value.(expr[PSY.get_name(gen), :]))
            @test isapprox(get_data_vec(compute(metric, out, gen)), solved; atol = 1e-6)
        end
    end
end
