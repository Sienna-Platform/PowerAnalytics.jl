import JSON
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

    @test IS.get_settings(PA.get_model(out))["network_resolution"] == "aggregate"
    @test_throws ArgumentError load_network_factors(out)
    @test occursin("aggregate", _error_message(() -> load_network_factors(out)))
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
