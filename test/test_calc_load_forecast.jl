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
const _LF_TIMESTAMPS = [Dates.DateTime(2024, 1, 1) + Dates.Hour(i) for i in 0:3]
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
    @test get_data_vec(computed_all) == -1 .* test_lf_values

    test_len = 2
    computed_short =
        compute(calc_load_forecast, test_lf_out, test_lf_selector; len = test_len)
    @test size(computed_short, 1) == test_len
    @test get_data_vec(computed_short) == -1 .* test_lf_values[1:test_len]

    test_start_time = _LF_TIMESTAMPS[2]
    computed_offset = compute(calc_load_forecast, test_lf_out, test_lf_selector;
        start_time = test_start_time, len = test_len)
    @test computed_offset[1, DATETIME_COL] == test_start_time
    @test size(computed_offset, 1) == test_len
    @test get_data_vec(computed_offset) == -1 .* test_lf_values[2:(1 + test_len)]
end
