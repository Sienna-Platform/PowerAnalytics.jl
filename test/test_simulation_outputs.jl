so_sys = PSB.build_system(PSB.PSITestSystems, "c_sys5")
so_dir = write_synthetic_simulation(mktempdir(), so_sys)
so = load_simulation_outputs(so_dir)
so_uc, so_ed, so_em = (get_model_outputs(so, n) for n in ("UC", "ED", "EM"))
so_key = PA.VariableName("ActivePowerVariable__ThermalStandard")
so_thermals = _fixture_labels(so_sys, PSY.ThermalStandard)
so_n_load = length(_fixture_labels(so_sys, PSY.PowerLoad))
so_n_bus = length(_fixture_labels(so_sys, PSY.ACBus))
so_h(i) = FIXTURE_START + Dates.Hour(i)
so_v(e, c, h) = _fixture_value("ActivePowerVariable", e, c, h) * FIXTURE_BASE_POWER
WIDE = IS.TableFormat.WIDE

function _long_matches_wide(long::DataFrame, wide::DataFrame)
    return isequal(
        long,
        DataFrames.stack(
            wide,
            Not("DateTime");
            variable_name = :name,
            value_name = :value,
        ),
    )
end

@testset "load_simulation_outputs refuses a FAILED run unless ignore_status" begin
    dir = write_synthetic_simulation(mktempdir(), so_sys; status = :failed)
    @test_throws ArgumentError load_simulation_outputs(dir)
    msg = _error_message(() -> load_simulation_outputs(dir))
    @test occursin("FAILED", msg) && occursin("ignore_status = true", msg)
    @test list_model_names(load_simulation_outputs(dir; ignore_status = true)) ==
          ["UC", "ED", "EM"]
end

@testset "each model's System keeps the document's UUID" begin
    for o in (so_uc, so_ed, so_em)
        @test PSY.get_system_uuid(IS.get_source_data(o)) == PSY.get_system_uuid(so_sys)
    end
end

@testset "models on one System share it" begin
    @test IS.get_source_data(so_uc) ===
          IS.get_source_data(so_ed) ===
          IS.get_source_data(so_em)
    @test count(startswith("system-"), readdir(so_dir)) == 1
end

@testset "two Systems load once each" begin
    ed_sys = deepcopy(so_sys)
    PSY.assign_new_uuid!(ed_sys)
    s2 = load_simulation_outputs(write_synthetic_simulation(mktempdir(), so_sys, ed_sys))
    uc, ed, em =
        (IS.get_source_data(get_model_outputs(s2, n)) for n in ("UC", "ED", "EM"))
    @test uc !== ed
    @test ed === em
    @test PSY.get_system_uuid(ed) == PSY.get_system_uuid(ed_sys)
    @test PSY.get_system_uuid(uc) == PSY.get_system_uuid(so_sys)
end

@testset "list_model_names follows execution_order" begin
    @test list_model_names(so) == ["UC", "ED", "EM"]
    @test_throws ArgumentError get_model_outputs(so, "PM")
    msg = _error_message(() -> get_model_outputs(so, "PM"))
    @test all(occursin(msg), ("PM", "UC", "ED", "EM"))
end

@testset "load_simulation_outputs refuses a single-model artifact" begin
    dir = write_synthetic_outputs(mktempdir(), so_sys)
    @test_throws ArgumentError load_simulation_outputs(dir)
    msg = _error_message(() -> load_simulation_outputs(dir))
    @test occursin("single", msg) && occursin("load_outputs", msg)
end

@testset "list_dataset_names lists each container of a simulation model" begin
    @test list_dataset_names(so_uc, PA.VariableName) ==
          ["ActivePowerVariable__ThermalStandard"]
    @test list_dataset_names(so_uc, PA.AuxVariableName) ==
          ["TimeDurationOn__ThermalStandard", "VoltageMagnitude__ACBus"]
    @test list_dataset_names(so_uc, PA.ParameterName) ==
          ["ActivePowerTimeSeriesParameter__PowerLoad"]
    @test list_dataset_names(so_uc, PA.ExpressionName) == [
        "ProductionCostExpression__ThermalStandard",
        "ShutDownCostExpression__ThermalStandard",
        "StartUpCostExpression__ThermalStandard",
    ]
    @test list_dataset_names(so_uc, PA.DualName) == ["NodalBalanceConstraint__ACBus"]
end

@testset "read_executions gives every ED execution in long and wide format" begin
    frames = read_executions(so_ed, so_key)
    @test collect(keys(frames)) == [so_h(k) for k in 0:7]
    for v in values(frames)
        @test length(unique(v.DateTime)) == 2
        @test length(unique(v.name)) == length(so_thermals)
    end
    wide = read_executions(so_ed, so_key; table_format = WIDE)
    @test collect(keys(wide)) == collect(keys(frames))
    for v in values(wide)
        @test size(v) == (2, 1 + length(so_thermals))
    end
end

@testset "read_executions reads parameters, duals and expressions" begin
    cases = (
        (PA.ParameterName("ActivePowerTimeSeriesParameter__PowerLoad"), so_n_load),
        (PA.DualName("NodalBalanceConstraint__ACBus"), so_n_bus),
        (PA.ExpressionName("ProductionCostExpression__ThermalStandard"),
            length(so_thermals)),
    )
    for (key, n) in cases
        frames = read_executions(so_ed, key)
        @test length(frames) == 8
        for v in values(frames)
            @test length(unique(v.DateTime)) == 2
            @test length(unique(v.name)) == n
        end
    end
end

@testset "read_executions of UC gives the six-step horizon" begin
    frames = read_executions(so_uc, so_key)
    @test length(frames) == 2
    for v in values(frames)
        @test length(unique(v.DateTime)) == 6
    end
end

@testset "read_realized of several keys at once, long and wide" begin
    ks = [
        so_key,
        PA.AuxVariableName("TimeDurationOn__ThermalStandard"),
        PA.ExpressionName("StartUpCostExpression__ThermalStandard"),
    ]
    long = read_realized(so_uc, ks)
    wide = read_realized(so_uc, ks; table_format = WIDE)
    @test length(long) == 3
    for k in PA.get_name.(ks)
        @test unique(long[k].DateTime) == [so_h(i) for i in 0:7]
        @test _long_matches_wide(long[k], wide[k])
    end
    @test long["ActivePowerVariable__ThermalStandard"].value[1:8] ==
          [so_v(e, 1, h) for e in 1:2 for h in 1:4]
end

@testset "a key built from types reads like a key built from the name" begin
    typed = PA.VariableName(IOM.ActivePowerVariable, PSY.ThermalStandard)
    @test read_realized(so_uc, [typed]) == read_realized(so_uc, [so_key])
end

@testset "read_realized windows by start_time and len" begin
    full = read_realized(so_uc, so_key)
    @test read_realized(so_uc, so_key; start_time = so_h(1), len = 7) ==
          filter(:DateTime => >(FIXTURE_START), full)
    w = read_realized(so_uc, so_key; start_time = so_h(5), len = 2, table_format = WIDE)
    @test w.DateTime == [so_h(5), so_h(6)]
    @test w[!, so_thermals[1]] == [so_v(2, 1, 2), so_v(2, 1, 3)]
end

@testset "read_realized reads every key kind" begin
    parameter =
        read_realized(so_ed, PA.ParameterName("ActivePowerTimeSeriesParameter__PowerLoad"))
    @test nrow(parameter) == 8 * so_n_load
    dual = read_realized(so_ed, PA.DualName("NodalBalanceConstraint__ACBus"))
    @test nrow(dual) == 8 * so_n_bus
    @test first(dual.value) ==
          _fixture_value("NodalBalanceConstraint", 1, 1, 1) / FIXTURE_BASE_POWER
    cost =
        read_realized(so_ed, PA.ExpressionName("ProductionCostExpression__ThermalStandard"))
    @test nrow(cost) == 8 * length(so_thermals)
    aux = read_realized(so_ed, PA.AuxVariableName("TimeDurationOn__ThermalStandard"))
    @test first(aux.value) == _fixture_value("TimeDurationOn", 1, 1, 1)
end

@testset "an unknown dataset name throws NoOutputError" begin
    @test_throws NoOutputError read_realized(so_ed, PA.ParameterName("invalid"))
    @test_throws NoOutputError read_executions(so_ed, PA.VariableName("invalid"))
end

@testset "read_executions refuses a start_time off the execution starts and a len past the last" begin
    @test_throws ArgumentError read_executions(so_uc, so_key; start_time = so_h(1))
    @test_throws ArgumentError read_executions(so_uc, so_key; len = 3)
end

@testset "read_realized wide of several keys, windowed" begin
    read_wide(; kwargs...) =
        read_realized(so_ed, [so_key]; table_format = WIDE, kwargs...)["ActivePowerVariable__ThermalStandard"]
    df = read_wide()
    @test size(df) == (8, 1 + length(so_thermals))
    @test first(names(df)) == "DateTime"
    @test Set(names(df)[2:end]) == Set(so_thermals)
    @test eltype(df.DateTime) == DateTime
    @test first(read_wide(; start_time = so_h(1)).DateTime) == so_h(1)
    @test size(read_wide(; len = 2)) == (2, 1 + length(so_thermals))
end

@testset "the emulator reads every key kind realized" begin
    dual = read_realized(so_em, PA.DualName("NodalBalanceConstraint__ACBus"))
    @test nrow(dual) == 8 * so_n_bus
    parameter =
        read_realized(so_em, PA.ParameterName("ActivePowerTimeSeriesParameter__PowerLoad"))
    @test nrow(parameter) == 8 * so_n_load
    cost = read_realized(
        so_em, PA.ExpressionName("ProductionCostExpression__ThermalStandard"); len = 3,
    )
    @test unique(cost.DateTime) == [so_h(i) for i in 0:2]
    @test first(cost.value) == _fixture_value("ProductionCostExpression", 1, 1, 1)
end

@testset "the emulator reads several keys wide" begin
    ks = [so_key, PA.ExpressionName("ProductionCostExpression__ThermalStandard")]
    frames = read_realized(so_em, ks; table_format = WIDE)
    @test length(frames) == 2
    for df in values(frames)
        @test size(df) == (8, 1 + length(so_thermals))
    end
end

@testset "the emulator realized window" begin
    df = read_realized(so_em, so_key; start_time = so_h(2), len = 4, table_format = WIDE)
    @test df.DateTime == [so_h(i) for i in 2:5]
end

@testset "wide frames hold DateTime and one column per component" begin
    @test names(read_realized(so_em, so_key; table_format = WIDE)) ==
          ["DateTime"; so_thermals]
end

@testset "read_output_table reads optimizer_stats of each model" begin
    @test read_output_table(so_uc, "optimizer_stats").objective_value == [1000.0, 2000.0]
    @test read_output_table(so_ed, "optimizer_stats").objective_value ==
          [1000.0 * p for p in 1:8]
    @test nrow(read_output_table(so_em, "optimizer_stats")) == 8
end

@testset "a one-step simulation keeps UC's full horizon" begin
    s1 = load_simulation_outputs(write_synthetic_simulation(mktempdir(), so_sys; steps = 1))
    @test unique(read_realized(get_model_outputs(s1, "UC"), so_key).DateTime) ==
          [so_h(i) for i in 0:5]
    @test unique(read_realized(get_model_outputs(s1, "ED"), so_key).DateTime) ==
          [so_h(i) for i in 0:3]
end

@testset "a skipped ED execution reads as missing" begin
    s3 = load_simulation_outputs(
        write_synthetic_simulation(mktempdir(), so_sys; skipped = Dict("ED" => [3])),
    )
    ed3 = get_model_outputs(s3, "ED")
    w = read_realized(ed3, so_key; table_format = WIDE)
    @test all(ismissing, Vector(w[3, 2:end]))
    @test w[2, so_thermals[1]] == so_v(2, 1, 1)
    @test all(ismissing, read_executions(ed3, so_key)[so_h(2)].value)
    @test read_output_table(ed3, "optimizer_stats").termination_status[3] == 2
end

@testset "a RUNNING run under ignore_status reads each model as far as it wrote" begin
    dir = write_synthetic_simulation(
        mktempdir(), so_sys;
        status = :running, unwritten = Dict("ED" => [7, 8], "EM" => [7, 8]),
    )
    @test_throws ArgumentError load_simulation_outputs(dir)
    s = load_simulation_outputs(dir; ignore_status = true)
    @test !any(ismissing, read_realized(get_model_outputs(s, "UC"), so_key).value)
    for name in ("ED", "EM")
        w = read_realized(get_model_outputs(s, name), so_key; table_format = WIDE)
        @test all(ismissing, Matrix(w[7:8, 2:end]))
        @test !any(ismissing, Matrix(w[1:6, 2:end]))
    end
    ed = get_model_outputs(s, "ED")
    @test isequal(
        read_output_table(ed, "optimizer_stats").objective_value,
        [[1000.0 * p for p in 1:6]; missing; missing],
    )
end

@testset "the 6.6 signatures exist" begin
    @test hasmethod(load_outputs, Tuple{String}, (:model, :ignore_status))
    @test hasmethod(load_outputs, Tuple{String, PSY.System}, (:model, :ignore_status))
    @test hasmethod(load_simulation_outputs, Tuple{String}, (:ignore_status,))
    @test hasmethod(list_model_names, Tuple{PA.SimulationOutputs})
    @test hasmethod(get_model_outputs, Tuple{PA.SimulationOutputs, String})
    @test hasmethod(list_dataset_names, Tuple{PA.LoadedOutputs, Type{PA.DualName}})
    @test hasmethod(execution_timestamps, Tuple{PA.LoadedOutputs})
    @test hasmethod(
        read_executions,
        Tuple{PA.LoadedOutputs, PA.VariableName},
        (:start_time, :len, :table_format),
    )
    @test hasmethod(
        read_realized,
        Tuple{PA.LoadedOutputs, PA.VariableName},
        (:start_time, :len, :table_format),
    )
    @test hasmethod(read_realized, Tuple{PA.LoadedOutputs, Vector{PA.VariableName}})
    @test hasmethod(read_output_table, Tuple{PA.LoadedOutputs, String})
    for K in (
        PA.VariableName,
        PA.AuxVariableName,
        PA.ParameterName,
        PA.ExpressionName,
        PA.DualName,
    )
        @test hasmethod(K, Tuple{Type, Type})
    end
end
