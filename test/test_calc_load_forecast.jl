test_lf_sys = PSB.build_system(PSB.PSITestSystems, "c_sys5_all_components")
test_lf_out = load_outputs(write_synthetic_outputs(mktempdir(), test_lf_sys), test_lf_sys)
test_lf_labels = _fixture_labels(test_lf_sys, PowerLoad)
test_lf_label = first(test_lf_labels)
test_lf_comp = PSY.get_component(PowerLoad, test_lf_sys, test_lf_label)
test_lf_selector = make_selector(test_lf_comp)

# The fixture is SU: natural value = fixture value * FIXTURE_BASE_POWER. Executions 1 and 2
# hold two steps each, so the wide frame has four rows.
function _lf_values(c::Int)
    return [
        _fixture_value("ActivePowerTimeSeriesParameter", e, c, h) * FIXTURE_BASE_POWER
        for (e, h) in [(1, 1), (1, 2), (2, 1), (2, 2)]
    ]
end
const _LF_TIMESTAMPS = [FIXTURE_START + Dates.Hour(i) for i in 0:3]
test_lf_values = _lf_values(1)

@testset "ParameterName round-trips a component's column" begin
    key = PowerAnalytics.ParameterName("ActivePowerTimeSeriesParameter")
    df = read_component_output(test_lf_out, key, test_lf_comp)
    @test df[!, test_lf_label] == test_lf_values
end

@testset "calc_active_power_forecast reads a parameter by name" begin
    computed = compute(calc_active_power_forecast, test_lf_out, test_lf_selector)
    @test get_data_vec(computed) == test_lf_values
end

@testset "calc_load_forecast accepts and honours start_time/len kwargs (regression)" begin
    computed_all = compute(calc_load_forecast, test_lf_out, test_lf_selector)
    @test size(computed_all, 1) == length(_LF_TIMESTAMPS)
    @test get_data_vec(computed_all) == test_lf_values

    test_len = 2
    computed_short =
        compute(calc_load_forecast, test_lf_out, test_lf_selector; len = test_len)
    @test size(computed_short, 1) == test_len
    @test get_data_vec(computed_short) == test_lf_values[1:test_len]

    test_start_time = _LF_TIMESTAMPS[2]
    computed_offset = compute(calc_load_forecast, test_lf_out, test_lf_selector;
        start_time = test_start_time, len = test_len)
    @test computed_offset[1, DATETIME_COL] == test_start_time
    @test size(computed_offset, 1) == test_len
    @test get_data_vec(computed_offset) == test_lf_values[2:(1 + test_len)]
end

function _add_test_load!(sys, ::Type{T}, name, power) where {T}
    load = T(nothing)
    PSY.set_name!(load, name)
    PSY.set_bus!(load, PSY.get_bus(PSY.get_component(PowerLoad, sys, test_lf_label)))
    PSY.set_available!(load, true)
    PSY.add_component!(sys, load)
    PSY.set_active_power!(load, power * u"CU")
    return load
end

@testset "calc_load_forecast is the positive demand of each load type" begin
    sys = deepcopy(test_lf_sys)
    load = _add_test_load!(sys, PSY.InterruptiblePowerLoad, "il", 0.1)
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), sys; with_interruptible_load = true),
        sys,
    )
    computed = compute(calc_load_forecast, out, make_selector(load))
    @test get_data_vec(computed) == _lf_values(1)
    @test all(>(0), get_data_vec(computed))
end

@testset "calc_load_forecast gives the active power of a load without a column" begin
    sys = deepcopy(test_lf_sys)
    dir = write_synthetic_outputs(mktempdir(), sys)
    extra = _add_test_load!(sys, PSY.PowerLoad, "no_series", 0.42)
    interruptible = _add_test_load!(sys, PSY.InterruptiblePowerLoad, "il", 0.1)
    out = load_outputs(dir, sys)

    # One load of a type with a parameter, and one of a type with none.
    for load in (extra, interruptible)
        power = PSY.get_active_power(load, PSY.u"NU")
        computed = @test_logs (:warn, Regex("$(PSY.get_name(load)).*$power")) compute(
            calc_load_forecast, out, make_selector(load))
        @test computed[!, DATETIME_COL] == _LF_TIMESTAMPS
        @test get_data_vec(computed) == fill(power, 4)
        windowed = compute(calc_load_forecast, out, make_selector(load);
            start_time = _LF_TIMESTAMPS[2], len = 2)
        @test windowed[!, DATETIME_COL] == _LF_TIMESTAMPS[2:3]
        @test get_data_vec(windowed) == fill(power, 2)
    end

    with_column = sum(_lf_values(c) for c in eachindex(test_lf_labels))
    zip_load = first(PSY.get_components(PSY.StandardLoad, sys))
    zip_power = sum(
        f(zip_load, PSY.u"NU") for f in (
            PSY.get_constant_active_power,
            PSY.get_impedance_active_power,
            PSY.get_current_active_power,
        )
    )
    expected =
        with_column .+ zip_power .+
        PSY.get_active_power(extra, PSY.u"NU") .+
        PSY.get_active_power(interruptible, PSY.u"NU")
    system = compute(calc_system_load_forecast, out)
    @test get_data_vec(system) ≈ expected
    @test_throws PA.NoOutputError compute(
        calc_active_power_forecast, out, make_selector(extra))
end

@testset "calc_load_forecast of a shunt is an error" begin
    sys = deepcopy(test_lf_sys)
    dir = write_synthetic_outputs(mktempdir(), sys)
    shunt = PSY.FixedAdmittance(nothing)
    PSY.set_name!(shunt, "shunt")
    PSY.set_available!(shunt, true)
    PSY.set_bus!(shunt, PSY.get_bus(PSY.get_component(PowerLoad, sys, test_lf_label)))
    PSY.add_component!(sys, shunt)
    out = load_outputs(dir, sys)
    @test_throws PA.NoOutputError compute(calc_load_forecast, out, make_selector(shunt))
end
