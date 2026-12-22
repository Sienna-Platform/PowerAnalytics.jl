ot_sys = PSB.build_system(PSB.PSITestSystems, "c_sys5")

@testset "read_output_table reads optimizer_stats with IOM's columns" begin
    df = PA.read_output_table(
        load_outputs(write_synthetic_outputs(mktempdir(), ot_sys)),
        "optimizer_stats",
    )
    @test names(df) == first.(FIXTURE_STATS_COLUMNS)
    @test df.execution == [1, 2]
    @test df.objective_value == [1000.0, 2000.0]
    @test df.solve_time == [10.0, 20.0]
    @test df.solve_bytes_alloc == [1.0e6, 2.0e6]
    @test df.termination_status == [1, 1]
end

@testset "an emulator's stats table has one row per time row" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), ot_sys; model_type = "emulation"),
    )
    @test PA.read_output_table(out, "optimizer_stats").objective_value ==
          [1000.0, 2000.0, 3000.0, 4000.0]
end

@testset "a skipped execution keeps its stats row" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), ot_sys; skipped_executions = [2]),
    )
    df = PA.read_output_table(out, "optimizer_stats")
    @test df.termination_status == [1, 2]
    @test df.objective_value == [1000.0, 2000.0]
end

@testset "an unwritten stats row reads as missing under ignore_status" begin
    dir = write_synthetic_outputs(
        mktempdir(), ot_sys; unwritten_executions = [2], status = :running,
    )
    out = load_outputs(dir; ignore_status = true)
    df = PA.read_output_table(out, "optimizer_stats")
    @test isequal(df.objective_value, [1000.0, missing])
    @test isequal(df.execution, [1, missing])
    strict = PA.LoadedOutputs(PA.get_reader(out), "model", IS.get_source_data(out), false)
    @test_throws ArgumentError PA.read_output_table(strict, "optimizer_stats")
    msg = _error_message(() -> PA.read_output_table(strict, "optimizer_stats"))
    @test occursin("optimizer_stats", msg) && occursin("UNWRITTEN", msg) &&
          occursin("2", msg)
end

@testset "an unknown table throws NoOutputError" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), ot_sys))
    @test_throws NoOutputError PA.read_output_table(out, "solver_log")
    msg = _error_message(() -> PA.read_output_table(out, "solver_log"))
    @test occursin("model model", msg) && occursin("solver_log", msg) &&
          occursin("optimizer_stats", msg)
end

@testset "the stats metrics sum IOM's columns" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), ot_sys))
    @test compute(calc_sum_objective_value, out)[1, OUTPUTS_COL] == 3000.0
    @test compute(calc_sum_solve_time, out)[1, OUTPUTS_COL] == 30.0
    @test compute(calc_sum_bytes_alloc, out)[1, OUTPUTS_COL] == 3.0e6
end

@testset "a stats sum over an unwritten row is missing" begin
    dir = write_synthetic_outputs(
        mktempdir(), ot_sys; unwritten_executions = [2], status = :running,
    )
    out = load_outputs(dir; ignore_status = true)
    @test ismissing(compute(calc_sum_objective_value, out)[1, OUTPUTS_COL])
end

@testset "the startup and shutdown cost metrics read the cost expressions" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), ot_sys; with_unit_commitment = true),
    )
    thermal = first(PSY.get_components(PSY.ThermalStandard, ot_sys))
    c = findfirst(==(PSY.get_name(thermal)), _fixture_labels(ot_sys, PSY.ThermalStandard))
    steps = [(1, 1), (1, 2), (2, 1), (2, 2)]
    @test get_data_vec(compute(calc_startup_cost, out, thermal)) ==
          [_fixture_value("StartUpCostExpression", e, c, h) for (e, h) in steps]
    @test get_data_vec(compute(calc_shutdown_cost, out, thermal)) ==
          [_fixture_value("ShutDownCostExpression", e, c, h) for (e, h) in steps]
    plain = load_outputs(write_synthetic_outputs(mktempdir(), ot_sys))
    @test_throws NoOutputError compute(calc_startup_cost, plain, thermal)
end
