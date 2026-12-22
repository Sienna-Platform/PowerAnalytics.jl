or_sys = PSB.build_system(PSB.PSITestSystems, "c_sys5")
or_key = PA.VariableName("ActivePowerVariable__ThermalStandard")
or_labels = _fixture_labels(or_sys, PSY.ThermalStandard)
or_steps = [(1, 1), (1, 2), (2, 1), (2, 2)]
or_v(name, e, c, h) = _fixture_value(name, e, c, h) * FIXTURE_BASE_POWER

@testset "a key built from types has IOM's dataset name" begin
    cases = [
        (PA.VariableName(IOM.ActivePowerVariable, PSY.ThermalStandard),
            IOM.VariableKey(IOM.ActivePowerVariable, PSY.ThermalStandard),
            "ActivePowerVariable__ThermalStandard"),
        (PA.AuxVariableName(POM.TimeDurationOn, PSY.ThermalStandard),
            IOM.AuxVarKey(POM.TimeDurationOn, PSY.ThermalStandard),
            "TimeDurationOn__ThermalStandard"),
        (PA.ParameterName(IOM.ActivePowerTimeSeriesParameter, PSY.PowerLoad),
            IOM.ParameterKey(IOM.ActivePowerTimeSeriesParameter, PSY.PowerLoad),
            "ActivePowerTimeSeriesParameter__PowerLoad"),
        (PA.ExpressionName(IOM.ProductionCostExpression, PSY.ThermalStandard),
            IOM.ExpressionKey(IOM.ProductionCostExpression, PSY.ThermalStandard),
            "ProductionCostExpression__ThermalStandard"),
        (PA.DualName(POM.CopperPlateBalanceConstraint, PSY.System),
            IOM.ConstraintKey(POM.CopperPlateBalanceConstraint, PSY.System),
            "CopperPlateBalanceConstraint__System"),
        (
            PA.VariableName(
                POM.ActivePowerReserveVariable,
                PSY.OnlineReserve{PSY.ReserveUp},
            ),
            IOM.VariableKey(
                POM.ActivePowerReserveVariable,
                PSY.OnlineReserve{PSY.ReserveUp},
            ), "ActivePowerReserveVariable__OnlineReserve__ReserveUp"),
    ]
    for (key, iom_key, name) in cases
        @test PA.get_name(key) == name
        @test IOM.encode_key_as_string(iom_key) == name
        @test isempty(PA.get_qualifiers(key))
    end
end

@testset "a key built from a unit-parameterized component type drops the unit parameter" begin
    reserve = PSY.get_component(
        PSY.OnlineReserve{PSY.ReserveUp},
        multi_axis_system(or_sys),
        "Reg_Up",
    )
    T = typeof(reserve)
    @test isconcretetype(T)
    name = "ActivePowerReserveVariable__OnlineReserve__ReserveUp"
    @test PA.get_name(PA.VariableName(POM.ActivePowerReserveVariable, T)) == name
    @test IOM.encode_key_as_string(IOM.VariableKey(POM.ActivePowerReserveVariable, T)) ==
          name
end

@testset "a key built from types reads the dataset its name reads" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), or_sys))
    @test PA.read_key_wide(
        out,
        PA.VariableName(IOM.ActivePowerVariable, PSY.ThermalStandard),
    ) ==
          PA.read_key_wide(out, or_key)
end

@testset "list_dataset_names lists each container's datasets, sorted" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), or_sys; with_bounds = true))
    @test list_dataset_names(out, PA.VariableName) ==
          ["ActivePowerVariable__ThermalStandard"]
    @test list_dataset_names(out, PA.AuxVariableName) == ["VoltageMagnitude__ACBus"]
    @test list_dataset_names(out, PA.ParameterName) ==
          ["ActivePowerTimeSeriesParameter__PowerLoad"]
    @test list_dataset_names(out, PA.ExpressionName) ==
          ["ProductionCostExpression__ThermalStandard"]
    @test list_dataset_names(out, PA.DualName) ==
          [
        "FlowRateConstraint__Line__lb",
        "FlowRateConstraint__Line__ub",
        "NodalBalanceConstraint__ACBus",
    ]
end

@testset "a dataset without a container annotation is in no list" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), or_sys))
    model = PA.get_model(out)
    datasets = IS.get_datasets(model)
    i = findfirst(d -> IS.get_name(d) == "NodalBalanceConstraint__ACBus", datasets)
    annotated = datasets[i]
    datasets[i] = IS.dataset_descriptor(
        IS.get_name(annotated), IS.get_entry_type(annotated),
        IS.get_dataset_axes(model, annotated);
        quantity_kind = IS.get_quantity_kind(annotated),
        unit_system = IS.get_unit_system(annotated),
    )
    for K in (
        PA.VariableName,
        PA.AuxVariableName,
        PA.ParameterName,
        PA.ExpressionName,
        PA.DualName,
    )
        @test !("NodalBalanceConstraint__ACBus" in list_dataset_names(out, K))
    end
end

@testset "execution_timestamps gives the execution starts or the emulator's time rows" begin
    start = FIXTURE_START
    @test execution_timestamps(
        load_outputs(write_synthetic_outputs(mktempdir(), or_sys)),
    ) ==
          [start, start + Dates.Hour(2)]
    @test execution_timestamps(
        load_outputs(write_synthetic_outputs(mktempdir(), or_sys; executions = 3)),
    ) ==
          [start, start + Dates.Hour(2), start + Dates.Hour(4)]
    @test execution_timestamps(
        load_outputs(
            write_synthetic_outputs(mktempdir(), or_sys; model_type = "emulation"),
        ),
    ) ==
          [start + Dates.Hour(i) for i in 0:3]
end

or_ma_sys = multi_axis_system(or_sys)
WIDE = IS.TableFormat.WIDE

@testset "read_realized long frame has IOM's columns and order" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), or_sys))
    long = read_realized(out, or_key)
    ts = [FIXTURE_START + Dates.Hour(i) for i in 0:3]
    @test names(long) == ["DateTime", "name", "value"]
    @test long.DateTime == repeat(ts; outer = length(or_labels))
    @test long.name == repeat(or_labels; inner = 4)
    @test long.value == [
        or_v("ActivePowerVariable", e, c, h) for c in eachindex(or_labels) for
        (e, h) in or_steps
    ]
end

@testset "read_realized wide equals read_realized_key_wide" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), or_sys))
    @test read_realized(out, or_key; table_format = WIDE) ==
          PA.read_realized_key_wide(out, or_key)
    window = (start_time = FIXTURE_START + Dates.Hour(1), len = 2)
    @test read_realized(out, or_key; table_format = WIDE, window...) ==
          PA.read_realized_key_wide(out, or_key; window...)
end

@testset "a long frame of two non-time axes adds name2" begin
    transformer = PSY.get_component(PSY.ThreeWindingTransformer, or_ma_sys, "T1")
    axis, data = multi_axis_component_axis([[transformer]])
    windings = IS.LabelAxis("winding", ["primary", "secondary", "tertiary"])
    out = load_outputs(
        write_multi_axis_outputs(
            mktempdir(),
            or_ma_sys,
            [axis, windings],
            Dict(IS.axis_name(axis) => data),
        ),
    )
    key = PA.VariableName("MultiAxisVariable__test")
    long = read_realized(out, key)
    @test names(long) == ["DateTime", "name", "name2", "value"]
    @test long.name == fill("T1", 12)
    @test long.name2 == repeat(["primary", "secondary", "tertiary"]; inner = 4)
    @test long.DateTime == repeat([FIXTURE_START + Dates.Hour(i) for i in 0:3]; outer = 3)
    @test long.value == [
        multi_axis_value(e, (1, j), h) * FIXTURE_BASE_POWER for j in 1:3 for
        (e, h) in or_steps
    ]
    @test unique(long.name .* "__" .* long.name2) ==
          names(read_realized(out, key; table_format = WIDE))[2:end]
    second = read_executions(out, key)[FIXTURE_START + Dates.Hour(2)]
    @test names(second) == ["DateTime", "name", "name2", "value"]
    @test second.name2 == repeat(["primary", "secondary", "tertiary"]; inner = 3)
    @test second.value ==
          [multi_axis_value(2, (1, j), h) * FIXTURE_BASE_POWER for j in 1:3 for h in 1:3]
end

@testset "a long frame of an axis without rows keeps its columns" begin
    axis = IS.ComponentAxis([IS.ComponentAxisColumn("ThermalStandard")], 0)
    data = IS.AxisData(Matrix{Int64}(undef, 1, 0), Matrix{String}(undef, 1, 0))
    windings = IS.LabelAxis("winding", ["primary", "secondary", "tertiary"])
    key = PA.VariableName("MultiAxisVariable__test")
    for (axes, columns) in (
        ([axis], ["DateTime", "name", "value"]),
        ([axis, windings], ["DateTime", "name", "name2", "value"]),
    )
        out = load_outputs(
            write_multi_axis_outputs(
                mktempdir(), or_ma_sys, axes, Dict(IS.axis_name(axis) => data),
            ),
        )
        for long in (read_realized(out, key), read_executions(out, key)[FIXTURE_START])
            @test names(long) == columns
            @test nrow(long) == 0
            @test eltype(long.value) == Float64
        end
    end
end

@testset "a long frame keeps a joined component label whole" begin
    reserve = PSY.get_component(PSY.OnlineReserve{PSY.ReserveUp}, or_ma_sys, "Reg_Up")
    gens = [
        PSY.get_component(PSY.ThermalStandard, or_ma_sys, n) for
        n in _fixture_labels(or_ma_sys, PSY.ThermalStandard)[1:2]
    ]
    axis, data = multi_axis_component_axis([[reserve, reserve], gens])
    out = load_outputs(
        write_multi_axis_outputs(
            mktempdir(),
            or_ma_sys,
            [axis],
            Dict(IS.axis_name(axis) => data),
        ),
    )
    long = read_realized(out, PA.VariableName("MultiAxisVariable__test"))
    @test names(long) == ["DateTime", "name", "value"]
    @test long.name == repeat(
        ["Reg_Up__$(PSY.get_name(gens[1]))", "Reg_Up__$(PSY.get_name(gens[2]))"];
        inner = 4,
    )
end

@testset "read_executions gives each execution's full horizon" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), or_sys))
    frames = read_executions(out, or_key)
    @test frames isa SortedDict{DateTime, DataFrame}
    second_start = FIXTURE_START + Dates.Hour(2)
    @test collect(keys(frames)) == [FIXTURE_START, second_start]
    second = frames[second_start]
    @test names(second) == ["DateTime", "name", "value"]
    @test second.DateTime ==
          repeat([second_start + Dates.Hour(h - 1) for h in 1:4]; outer = length(or_labels))
    @test second.value ==
          [or_v("ActivePowerVariable", 2, c, h) for c in eachindex(or_labels) for h in 1:4]
    wide = read_executions(out, or_key; table_format = WIDE)
    @test size(wide[FIXTURE_START]) == (4, 1 + length(or_labels))
    @test wide[FIXTURE_START][!, or_labels[1]] ==
          [or_v("ActivePowerVariable", 1, 1, h) for h in 1:4]
end

@testset "read_executions works when executions do not join" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), or_sys; realized = false))
    @test length(read_executions(out, or_key)) == 2
end

@testset "read_executions selects by start_time and len" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), or_sys; executions = 3))
    h(i) = FIXTURE_START + Dates.Hour(i)
    @test collect(keys(read_executions(out, or_key; start_time = h(2)))) == [h(2), h(4)]
    @test collect(keys(read_executions(out, or_key; len = 1))) == [h(0)]
    @test collect(keys(read_executions(out, or_key; start_time = h(2), len = 2))) ==
          [h(2), h(4)]
end

@testset "read_executions refuses a start_time off the execution starts and a len past the last" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), or_sys; executions = 3))
    off = FIXTURE_START + Dates.Hour(1)
    @test_throws ArgumentError read_executions(out, or_key; start_time = off)
    msg = _error_message(() -> read_executions(out, or_key; start_time = off))
    @test occursin("2024-01-01T01:00:00", msg) && occursin("execution start", msg)
    @test_throws ArgumentError read_executions(out, or_key; len = 4)
    @test_throws ArgumentError read_executions(out, or_key; len = 0)
    @test_throws ArgumentError read_executions(
        out,
        or_key;
        start_time = FIXTURE_START + Dates.Hour(4),
        len = 2,
    )
end

@testset "read_executions of a one-step layout gives one row per execution" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), or_sys; horizon = 1))
    second_start = FIXTURE_START + Dates.Hour(2)
    @test read_executions(out, or_key)[second_start].DateTime ==
          fill(second_start, length(or_labels))
    @test nrow(read_executions(out, or_key; table_format = WIDE)[second_start]) == 1
end

@testset "read_executions refuses an emulation model" begin
    out =
        load_outputs(write_synthetic_outputs(mktempdir(), or_sys; model_type = "emulation"))
    @test_throws ArgumentError read_executions(out, or_key)
    @test occursin("read_realized", _error_message(() -> read_executions(out, or_key)))
end

@testset "read_executions reads a skipped execution as missing" begin
    out =
        load_outputs(write_synthetic_outputs(mktempdir(), or_sys; skipped_executions = [2]))
    frames = read_executions(out, or_key)
    @test all(ismissing, frames[FIXTURE_START + Dates.Hour(2)].value)
    @test !any(ismissing, frames[FIXTURE_START].value)
end

@testset "read_realized of several keys returns one frame per dataset name" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), or_sys))
    dual = PA.DualName("NodalBalanceConstraint__ACBus")
    res = read_realized(out, [or_key, dual])
    @test Set(keys(res)) ==
          Set(["ActivePowerVariable__ThermalStandard", "NodalBalanceConstraint__ACBus"])
    @test res["NodalBalanceConstraint__ACBus"] == read_realized(out, dual)
    @test size(
        read_realized(out, [or_key]; table_format = WIDE)["ActivePowerVariable__ThermalStandard"],
    ) == (4, 1 + length(or_labels))
end
