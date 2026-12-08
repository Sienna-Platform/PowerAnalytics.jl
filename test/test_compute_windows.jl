cw_sys = PSB.build_system(PSB.PSITestSystems, "c_sys5")
cw_thermal = first(PSY.get_components(PSY.ThermalStandard, cw_sys))
cw_load = first(PSY.get_components(PSY.PowerLoad, cw_sys))
cw_out = load_outputs(write_synthetic_outputs(mktempdir(), cw_sys; executions = 3))
cw_ts = PA.realized_timestamps(cw_out)

@testset "fixture has six hourly realized timestamps" begin
    @test cw_ts == [FIXTURE_START + Hour(i) for i in 0:5]
end

@testset "initial_time and horizon select a step window across executions" begin
    cases = [
        (calc_active_power, (cw_out, cw_thermal)),
        (calc_active_power, (cw_out, make_selector(ThermalStandard; groupby = :all))),
        (calc_load_forecast, (cw_out, cw_load)),
        (calc_system_load_forecast, (cw_out,)),
    ]
    for (metric, args) in cases
        full = compute(metric, args...)
        t0 = full[2, DATETIME_COL]
        w = compute(metric, args...; initial_time = t0, horizon = 3)
        @test get_time_vec(w) == get_time_vec(full)[2:4]
        @test get_data_vec(w) ≈ get_data_vec(full)[2:4]
        @test compute(metric, args...; initial_time = t0, horizon = Hour(3)) == w
        @test compute(metric, args...; start_time = t0, len = 3) == w
    end
end

@testset "compute_all honors the window" begin
    t0 = cw_ts[2]
    df = compute_all(
        cw_out,
        [calc_active_power],
        make_selector(ThermalStandard; groupby = :all);
        initial_time = t0,
        horizon = 3,
    )
    @test nrow(df) == 3
end

@testset "emulation window" begin
    emu = load_outputs(
        write_synthetic_outputs(
            mktempdir(), cw_sys; model_type = "emulation", horizon = 6,
        ),
    )
    t0 = FIXTURE_START + Hour(1)
    w = compute(calc_active_power, emu, cw_thermal; initial_time = t0, horizon = 2)
    @test nrow(w) == 2
    @test w[1, DATETIME_COL] == t0
end

@testset "invalid windows throw ArgumentError" begin
    t0 = cw_ts[2]
    last_t = last(cw_ts)
    m = calc_active_power
    @test_throws ArgumentError compute(m, cw_out, cw_thermal; horizon = Minute(90))
    @test_throws ArgumentError compute(m, cw_out, cw_thermal; horizon = Month(1))
    @test_throws ArgumentError compute(m, cw_out, cw_thermal; horizon = 0)
    @test_throws ArgumentError compute(m, cw_out, cw_thermal; horizon = Hour(0))
    @test_throws ArgumentError compute(m, cw_out, cw_thermal; horizon = 7)
    @test_throws ArgumentError compute(
        m, cw_out, cw_thermal; initial_time = t0, horizon = typemax(Int),
    )
    @test_throws ArgumentError compute(m, cw_out, cw_thermal; horizon = true)
    @test_throws ArgumentError compute(
        m, cw_out, cw_thermal; initial_time = t0, start_time = t0,
    )
    @test_throws ArgumentError compute(m, cw_out, cw_thermal; horizon = 3, len = 3)
    @test_throws ArgumentError compute(
        m, cw_out, cw_thermal; initial_time = FIXTURE_START + Minute(30),
    )
    @test_throws ArgumentError compute(
        m, cw_out, cw_thermal; initial_time = last_t - Hour(1), horizon = 3,
    )
    @test_throws ArgumentError compute(
        m, cw_out, cw_thermal; initial_time = FIXTURE_START - Hour(1),
    )
    msg = _error_message(
        () -> compute(
            m, cw_out, cw_thermal; initial_time = FIXTURE_START + Minute(30),
        ),
    )
    @test occursin(
        "initial_time $(FIXTURE_START + Minute(30)) is not one of the outputs " *
        "timestamps ($(first(cw_ts)) to $last_t)",
        msg,
    )
    msg = _error_message(
        () -> compute(
            m, cw_out, cw_thermal; initial_time = last_t - Hour(1), horizon = 3,
        ),
    )
    @test occursin(
        "a horizon of 3 steps from $(last_t - Hour(1)) runs past the end of the " *
        "outputs ($last_t)",
        msg,
    )
    msg = _error_message(() -> compute(m, cw_out, cw_thermal; horizon = 0))
    @test occursin("horizon must be at least one time step, got 0", msg)
end

@testset "period horizon needs two realized timestamps" begin
    one = load_outputs(
        write_synthetic_outputs(
            mktempdir(), cw_sys; model_type = "emulation", horizon = 1,
        ),
    )
    @test length(PA.realized_timestamps(one)) == 1
    @test_throws ArgumentError compute(
        calc_active_power, one, cw_thermal; horizon = Hour(1),
    )
    @test nrow(compute(calc_active_power, one, cw_thermal; horizon = 1)) == 1
end

@testset "start_time and len keep clamping" begin
    df = compute(calc_active_power, cw_out, cw_thermal; start_time = last(cw_ts) + Hour(1))
    @test nrow(df) == 0
end

@testset "valid window edges" begin
    last_t = last(cw_ts)
    m = calc_active_power
    @test nrow(compute(m, cw_out, cw_thermal; initial_time = last_t, horizon = 1)) == 1
    @test nrow(compute(m, cw_out, cw_thermal; horizon = 6)) == 6
end
