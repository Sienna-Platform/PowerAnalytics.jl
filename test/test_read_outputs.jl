test_ro_sys = PSB.build_system(PSB.PSITestSystems, "c_sys5")
const ro_key = PA.VariableName("ActivePowerVariable__ThermalStandard")
const ro_label = first(_fixture_labels(test_ro_sys, PSY.ThermalStandard))
ro_v(e, h) = _fixture_value("ActivePowerVariable", e, 1, h) * FIXTURE_BASE_POWER

@testset "read_key_wide scales SU values and joins executions" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys))
    df = PA.read_key_wide(out, PA.VariableName("ActivePowerVariable__ThermalStandard"))
    labels = _fixture_labels(test_ro_sys, PSY.ThermalStandard)
    @test names(df) == [PA.DATETIME_COL; labels]
    @test nrow(df) == 4
    @test df[!, PA.DATETIME_COL] == [FIXTURE_START + Dates.Hour(i) for i in 0:3]
    @test PA.realized_timestamps(out) == df[!, PA.DATETIME_COL]
    for (r, (e, h)) in enumerate([(1, 1), (1, 2), (2, 1), (2, 2)])
        for (c, label) in enumerate(labels)
            @test df[r, label] ==
                  _fixture_value("ActivePowerVariable", e, c, h) * FIXTURE_BASE_POWER
        end
    end
end

@testset "read_key_wide leaves NU values unchanged" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys))
    df = PA.read_key_wide(
        out, PA.ExpressionName("ProductionCostExpression__ThermalStandard"),
    )
    label = first(_fixture_labels(test_ro_sys, PSY.ThermalStandard))
    @test df[1, label] == _fixture_value("ProductionCostExpression", 1, 1, 1)
end

@testset "read_key_wide throws for CU data and names the dataset" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys))
    key = PA.AuxVariableName("VoltageMagnitude__ACBus")
    @test_throws ArgumentError PA.read_key_wide(out, key)
    msg = _error_message(() -> PA.read_key_wide(out, key))
    @test occursin("VoltageMagnitude__ACBus of kind Voltage", msg) &&
          occursin("model model", msg)
end

@testset "to_natural_units throws for an SU kind outside the table" begin
    odd = IS.dataset_descriptor(
        "OddVoltage__ACBus",
        "OddVoltage",
        IS.OutputAxis[
            IS.TimeAxis(FIXTURE_START, Dates.Millisecond(3600000), 2),
            IS.ComponentAxis([IS.ComponentAxisColumn("ACBus")], 1),
        ];
        quantity_kind = "Voltage",
        unit_system = IS.SU,
    )
    @test_throws ArgumentError PA.to_natural_units([1.0], odd, 100.0, "model")
    msg = _error_message(() -> PA.to_natural_units([1.0], odd, 100.0, "model"))
    @test occursin("OddVoltage__ACBus of kind Voltage", msg)
end

@testset "a dual reads in USD/MWh through DualName" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys))
    df = PA.read_key_wide(out, PA.DualName("NodalBalanceConstraint__ACBus"))
    label = first(_fixture_labels(test_ro_sys, PSY.ACBus))
    @test df[1, label] ==
          _fixture_value("NodalBalanceConstraint", 1, 1, 1) / FIXTURE_BASE_POWER
end

@testset "to_natural_units divides an SU price by the base power" begin
    dataset = IS.dataset_descriptor(
        "NodalBalanceConstraint__ACBus",
        "NodalBalanceConstraint",
        IS.OutputAxis[
            IS.TimeAxis(FIXTURE_START, Dates.Millisecond(3600000), 1),
            IS.ComponentAxis([IS.ComponentAxisColumn("ACBus")], 1),
        ];
        quantity_kind = "CostPerEnergy",
        unit_system = IS.SU,
    )
    columns = [[5989.0], [-1500.0]]
    @test PA.to_natural_units(columns, dataset, 100.0, "model") == [[59.89], [-15.0]]
    @test columns == [[5989.0], [-1500.0]]
    @test PA.to_natural_units([5989.0], dataset, 100.0, "model") == [59.89]
end

@testset "read_key_wide throws for a model whose executions do not join" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_ro_sys; realized = false),
    )
    @test_throws ArgumentError PA.read_key_wide(out, ro_key)
    msg = _error_message(() -> PA.read_key_wide(out, ro_key))
    @test occursin("model model", msg)
    @test occursin("supports_realized_values_post_calculation", msg) &&
          occursin("read_executions", msg)
    @test_throws ArgumentError PA.realized_timestamps(out)
end

@testset "the realized flag keeps the first interval of a single execution" begin
    out = load_outputs(
        write_synthetic_outputs(
            mktempdir(), test_ro_sys; executions = 1, realized = true,
        ),
    )
    df = PA.read_key_wide(out, ro_key)
    @test df[!, PA.DATETIME_COL] == [FIXTURE_START, FIXTURE_START + Dates.Hour(1)]
    @test df[!, ro_label] == [ro_v(1, 1), ro_v(1, 2)]
end

@testset "the fixture writes the realized flag by IOM's count rule" begin
    function flag(; kwargs...)
        dir = write_synthetic_outputs(mktempdir(), test_ro_sys; kwargs...)
        model = PA.get_model(load_outputs(dir))
        return IS.get_supports_realized_values_post_calculation(model)
    end
    @test flag() == true
    @test flag(; executions = 1) == false
    @test flag(; model_type = "emulation") == false
    @test flag(; horizon = 1) == false
end

@testset "read_key_wide with one execution gives all horizon steps" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys; executions = 1))
    df = PA.read_key_wide(out, PA.VariableName("ActivePowerVariable__ThermalStandard"))
    @test nrow(df) == 4
    @test df[!, PA.DATETIME_COL] == [FIXTURE_START + Dates.Hour(i) for i in 0:3]
end

@testset "read_key_wide of a one-step model gives one row per execution" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys; horizon = 1))
    df = PA.read_key_wide(out, PA.VariableName("ActivePowerVariable__ThermalStandard"))
    @test nrow(df) == 2
    @test df[!, PA.DATETIME_COL] == [FIXTURE_START, FIXTURE_START + Dates.Hour(2)]
    label = first(_fixture_labels(test_ro_sys, PSY.ThermalStandard))
    @test df[2, label] ==
          _fixture_value("ActivePowerVariable", 2, 1, 1) * FIXTURE_BASE_POWER
end

@testset "read_key_wide of an emulation model gives the stored timestamps" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_ro_sys; model_type = "emulation"),
    )
    df = PA.read_key_wide(out, PA.VariableName("ActivePowerVariable__ThermalStandard"))
    @test nrow(df) == 4
    @test df[!, PA.DATETIME_COL] == [FIXTURE_START + Dates.Hour(i) for i in 0:3]
    @test PA.realized_timestamps(out) == df[!, PA.DATETIME_COL]
    label = first(_fixture_labels(test_ro_sys, PSY.ThermalStandard))
    @test df[3, label] ==
          _fixture_value("ActivePowerVariable", 1, 1, 3) * FIXTURE_BASE_POWER
end

@testset "an unwritten execution reads as missing under ignore_status" begin
    dir = write_synthetic_outputs(
        mktempdir(), test_ro_sys; unwritten_executions = [2], status = :running,
    )
    df = PA.read_key_wide(load_outputs(dir; ignore_status = true), ro_key)
    @test eltype(df[!, ro_label]) == Union{Missing, Float64}
    @test all(ismissing, df[3:4, ro_label])
    @test df[1:2, ro_label] == [ro_v(1, 1), ro_v(1, 2)]
end

@testset "an unwritten execution throws without ignore_status" begin
    dir = write_synthetic_outputs(
        mktempdir(), test_ro_sys; unwritten_executions = [2], status = :running,
    )
    out = load_outputs(dir; ignore_status = true)
    strict = PA.LoadedOutputs(PA.get_reader(out), "model", IS.get_source_data(out), false)
    @test_throws ArgumentError PA.read_key_wide(strict, ro_key)
    msg = _error_message(() -> PA.read_key_wide(strict, ro_key))
    @test occursin("model model", msg) &&
          occursin("ActivePowerVariable__ThermalStandard", msg)
    @test occursin("UNWRITTEN", msg) && occursin("[2]", msg) &&
          occursin("ignore_status = true", msg)
end

@testset "a skipped execution reads as missing" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_ro_sys; skipped_executions = [2]),
    )
    df = PA.read_key_wide(out, ro_key)
    @test all(ismissing, df[3:4, ro_label])
    @test df[1:2, ro_label] == [ro_v(1, 1), ro_v(1, 2)]
    bus = first(_fixture_labels(test_ro_sys, PSY.ACBus))
    duals = PA.read_key_wide(out, PA.DualName("NodalBalanceConstraint__ACBus"))
    @test all(ismissing, duals[3:4, bus])
    @test duals[1, bus] ==
          _fixture_value("NodalBalanceConstraint", 1, 1, 1) / FIXTURE_BASE_POWER
end

@testset "a read with every execution skipped keeps the value column type" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_ro_sys; skipped_executions = [1, 2]),
    )
    for key in (ro_key, PA.DualName("NodalBalanceConstraint__ACBus"))
        df = PA.read_key_wide(out, key)
        @test all(ismissing, df[!, 2])
        @test eltype(df[!, 2]) == Union{Missing, Float64}
    end
end

@testset "a fully written read keeps Float64 columns" begin
    df = PA.read_key_wide(
        load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys)), ro_key,
    )
    @test eltype(df[!, ro_label]) == Float64
end

@testset "a skipped emulator row reads as missing" begin
    out = load_outputs(
        write_synthetic_outputs(
            mktempdir(), test_ro_sys; model_type = "emulation", skipped_executions = [3],
        ),
    )
    df = PA.read_key_wide(out, ro_key)
    @test ismissing(df[3, ro_label])
    @test df[[1, 2, 4], ro_label] == [ro_v(1, t) for t in (1, 2, 4)]
end

@testset "a realized window across a skipped execution keeps its timestamps" begin
    out = load_outputs(
        write_synthetic_outputs(
            mktempdir(), test_ro_sys; executions = 3, skipped_executions = [2],
        ),
    )
    df = PA.read_key_wide(out, ro_key; start_time = FIXTURE_START + Dates.Hour(1), len = 4)
    @test df[!, PA.DATETIME_COL] == [FIXTURE_START + Dates.Hour(i) for i in 1:4]
    @test isequal(df[!, ro_label], [ro_v(1, 2), missing, missing, ro_v(3, 1)])
end

@testset "metrics carry missing through a skipped execution" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_ro_sys; skipped_executions = [2]),
    )
    labels = _fixture_labels(test_ro_sys, PSY.ThermalStandard)
    thermal = PSY.get_component(PSY.ThermalStandard, test_ro_sys, ro_label)
    @test all(ismissing, get_data_vec(compute(calc_active_power, out, thermal))[3:4])
    total = get_data_vec(
        compute(
            calc_active_power, out, make_selector(PSY.ThermalStandard; groupby = :all),
        ),
    )
    @test all(ismissing, total[3:4])
    @test total[1:2] == [
        sum(
            _fixture_value("ActivePowerVariable", 1, c, h) * FIXTURE_BASE_POWER for
            c in eachindex(labels)
        ) for h in 1:2
    ]
end

@testset "a missing weight makes the weighted mean missing" begin
    @test isequal(
        weighted_mean([[1.0, 2.0], [NaN, 4.0]], [[2.0, missing], [0.0, 1.0]]),
        [1.0, missing],
    )
    @test ismissing(weighted_mean([1.0, missing], [2.0, missing]))
    @test weighted_mean([1.0, NaN], [2.0, 0.0]) == 1.0
end

@testset "a time-weighted metric over a skipped execution is missing" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_ro_sys; skipped_executions = [2]),
    )
    thermal = make_selector(PSY.ThermalStandard; groupby = :all)
    written = compute(calc_integration, out, thermal; len = 2)
    @test !any(ismissing, get_data_vec(written))
    @test !ismissing(only(get_data_vec(aggregate_time(written))))
    full = compute(calc_integration, out, thermal)
    @test isequal(ismissing.(get_data_vec(full)), [false, false, true, true])
    @test ismissing(only(get_data_vec(aggregate_time(full))))
end

@testset "read_key_wide filters by start_time and len" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys))
    key = PA.VariableName("ActivePowerVariable__ThermalStandard")
    df = PA.read_key_wide(out, key; start_time = FIXTURE_START + Dates.Hour(1), len = 2)
    @test df[!, PA.DATETIME_COL] ==
          [FIXTURE_START + Dates.Hour(1), FIXTURE_START + Dates.Hour(2)]
    @test PA.realized_timestamps(out; len = 3) ==
          [FIXTURE_START + Dates.Hour(i) for i in 0:2]
end

@testset "read_component_output throws NoOutputError for a missing label" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys))
    comp = first(PSY.get_components(PSY.ThermalStandard, test_ro_sys))
    df = PA.read_component_output(out, PA.VariableName("ActivePowerVariable"), comp)
    @test names(df) == [PA.DATETIME_COL, PSY.get_name(comp)]
    original = PSY.get_name(comp)
    PSY.set_name!(test_ro_sys, comp, "not_a_label")
    try
        @test_throws NoOutputError PA.read_component_output(
            out, PA.VariableName("ActivePowerVariable"), comp,
        )
        msg = _error_message(
            () -> PA.read_component_output(
                out, PA.VariableName("ActivePowerVariable"), comp,
            ),
        )
        @test occursin("not_a_label", msg) && occursin("ActivePowerVariable", msg)
    finally
        PSY.set_name!(test_ro_sys, comp, original)
    end
end

@testset "to_natural_units does not change its input" begin
    dataset = IS.dataset_descriptor(
        "ActivePowerVariable__ThermalStandard",
        "ActivePowerVariable",
        IS.OutputAxis[
            IS.TimeAxis(FIXTURE_START, Dates.Millisecond(3600000), 1),
            IS.ComponentAxis([IS.ComponentAxisColumn("ThermalStandard")], 1),
        ];
        quantity_kind = "ActivePower",
        unit_system = IS.SU,
    )
    columns = [[1.0], [2.0]]
    scaled = PA.to_natural_units(columns, dataset, 100.0, "model")
    @test scaled == [[100.0], [200.0]]
    @test columns == [[1.0], [2.0]]
    @test PA.to_natural_units(Int[1, 2], dataset, 2.5, "model") == [2.5, 5.0]
end

@testset "load_outputs rejects a model without base_power before any read" begin
    dir = write_synthetic_outputs(mktempdir(), test_ro_sys; with_base_power = false)
    @test_throws Exception load_outputs(dir)
end

@testset "_window caps a read length of typemax(Int)" begin
    ts = [FIXTURE_START + Dates.Hour(i) for i in 0:2]
    @test PA._window(ts, ts[2], typemax(Int)) == 2:3
    @test isempty(PA._window(ts, ts[2], 0))
    @test PA._window(ts, nothing, 2) == 1:2
end

@testset "windows are sliced from one cached full frame per dataset" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys))
    key = PA.VariableName("ActivePowerVariable__ThermalStandard")
    window = PA.read_key_wide(out, key; start_time = FIXTURE_START + Dates.Hour(1), len = 2)
    @test collect(keys(PA._get_wide_frames(out))) ==
          ["ActivePowerVariable__ThermalStandard"]
    PA.read_key_wide(out, key; start_time = FIXTURE_START, len = 1)
    @test length(PA._get_wide_frames(out)) == 1
    @test window == PA.read_key_wide(out, key)[2:3, :]
end

@testset "_steps_per_execution throws for a zero horizon resolution" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys))
    horizon = IS.HorizonAxis(Dates.Millisecond(0), 4)
    for n in (1, 2)
        exec = IS.ExecutionAxis(FIXTURE_START, Dates.Hour(2), n)
        @test_throws ArgumentError PA._steps_per_execution(exec, horizon, out, "dataset d")
    end
    msg = _error_message(
        () -> PA._steps_per_execution(
            IS.ExecutionAxis(FIXTURE_START, Dates.Hour(2), 2), horizon, out,
            "dataset d"),
    )
    @test occursin("model model", msg) && occursin("must be positive", msg)
end

module RoEntryTypes
import InfrastructureOptimizationModels as IOM
struct ActivePowerVariable <: IOM.VariableType end
end

@testset "the metric factories reject an entry type" begin
    @test_throws MethodError PA.make_component_metric_from_entry(
        "x", RoEntryTypes.ActivePowerVariable,
    )
    @test_throws MethodError PA.make_system_indexed_metric(
        "x", RoEntryTypes.ActivePowerVariable,
    )
end

@testset "read_component_output throws NoOutputError for a missing dataset" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys))
    thermal = first(PSY.get_components(PSY.ThermalStandard, test_ro_sys))
    bus = first(PSY.get_components(PSY.ACBus, test_ro_sys))
    read_thermal =
        () -> PA.read_component_output(out, PA.VariableName("StartVariable"), thermal)
    @test_throws NoOutputError read_thermal()
    msg = _error_message(read_thermal)
    @test occursin("entry type StartVariable", msg) && occursin("[ThermalStandard]", msg)
    read_slack =
        () -> PA.read_system_indexed_output(
            out, PA.VariableName("SystemBalanceSlackUp"), bus,
        )
    @test_throws NoOutputError read_slack()
    msg = _error_message(read_slack)
    @test occursin("entry type SystemBalanceSlackUp", msg) &&
          occursin("aggregate axis subnetworks", msg)
end

@testset "new metrics read their own dataset" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys))
    thermal = first(PSY.get_components(PSY.ThermalStandard, test_ro_sys))
    bus = first(PSY.get_components(PSY.ACBus, test_ro_sys))
    cases = [
        (
            PA.Metrics.calc_system_slack_down, bus, "SystemBalanceSlackDown",
            "aggregate axis subnetworks",
        ),
        (
            PA.Metrics.calc_active_power_in_forecast, thermal,
            "ActivePowerInTimeSeriesParameter", "[ThermalStandard]",
        ),
        (
            PA.Metrics.calc_active_power_out_forecast, thermal,
            "ActivePowerOutTimeSeriesParameter", "[ThermalStandard]",
        ),
        (PA.Metrics.calc_power_output, thermal, "PowerOutput", "[ThermalStandard]"),
    ]
    for (metric, comp, entry_type, wanted_rows) in cases
        run = () -> metric(make_selector(comp), out)
        @test_throws NoOutputError run()
        msg = _error_message(run)
        @test occursin("entry type $entry_type ", msg) && occursin(wanted_rows, msg)
    end
end

@testset "a system-indexed read refuses a component that indexes no row" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys))
    thermal = first(PSY.get_components(PSY.ThermalStandard, test_ro_sys))
    run = () -> PA.Metrics.calc_system_slack_up(make_selector(thermal), out)
    @test_throws NoOutputError run()
    msg = _error_message(run)
    @test occursin("SystemBalanceSlackUp", msg)
    @test occursin("ThermalStandard $(PSY.get_name(thermal))", msg)
    @test occursin("model $(PA.get_model_name(out))", msg)
    @test occursin("no dataset of entry type SystemBalanceSlackUp", msg)
end

@testset "named keys compare by kind, name, and qualifiers" begin
    upper = Dict("bound" => "upper")
    @test PA.DualName("A"; qualifiers = upper) ==
          PA.DualName("A"; qualifiers = Dict("bound" => "upper"))
    @test hash(PA.DualName("A"; qualifiers = upper)) ==
          hash(PA.DualName("A"; qualifiers = Dict("bound" => "upper")))
    @test PA.DualName("A"; qualifiers = upper) != PA.DualName("A")
    @test PA.DualName("A") != PA.VariableName("A")
    @test PA.VariableName("A") != PA.VariableName("B")
    @test length(Set([PA.VariableName("A"), PA.VariableName("A")])) == 1
end

@testset "read by entry type and component type" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys))
    labels = _fixture_labels(test_ro_sys, PSY.ThermalStandard)
    comp = PSY.get_component(PSY.ThermalStandard, test_ro_sys, labels[2])
    df = PA.read_component_output(out, PA.VariableName("ActivePowerVariable"), comp)
    @test names(df) == [PA.DATETIME_COL, labels[2]]
    @test df[!, labels[2]] == [
        _fixture_value("ActivePowerVariable", e, 2, h) * FIXTURE_BASE_POWER for
        (e, h) in [(1, 1), (1, 2), (2, 1), (2, 2)]
    ]
end

@testset "qualifiers select between datasets of one entry type" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_ro_sys; with_bounds = true),
    )
    labels = _fixture_labels(test_ro_sys, PSY.Line)
    line = PSY.get_component(PSY.Line, test_ro_sys, labels[2])
    dual = _fixture_value("FlowRateConstraint", 1, 2, 1) / FIXTURE_BASE_POWER
    upper = PA.DualName("FlowRateConstraint"; qualifiers = Dict("bound" => "upper"))
    lower = PA.DualName("FlowRateConstraint"; qualifiers = Dict("bound" => "lower"))
    @test PA.read_component_output(out, upper, line)[1, labels[2]] == dual
    @test PA.read_component_output(out, lower, line)[1, labels[2]] == -dual
    unqualified =
        () -> PA.read_component_output(out, PA.DualName("FlowRateConstraint"), line)
    @test_throws NoOutputError unqualified()
    msg = _error_message(unqualified)
    @test occursin("FlowRateConstraint__Line__lb (qualifiers {bound = lower}", msg)
    @test occursin("FlowRateConstraint__Line__ub (qualifiers {bound = upper}", msg)
end

@testset "a read by name checks the qualifiers a key gives" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_ro_sys; with_bounds = true),
    )
    name = "FlowRateConstraint__Line__ub"
    label = first(_fixture_labels(test_ro_sys, PSY.Line))
    dual = _fixture_value("FlowRateConstraint", 1, 1, 1) / FIXTURE_BASE_POWER
    lower = PA.DualName(name; qualifiers = Dict("bound" => "lower"))
    @test_throws ArgumentError PA.read_key_wide(out, lower)
    msg = _error_message(() -> PA.read_key_wide(out, lower))
    @test occursin("dataset $name", msg)
    @test occursin("{bound = lower}", msg) && occursin("{bound = upper}", msg)
    @test_throws ArgumentError PA.read_realized_key_wide(out, lower)
    upper = PA.DualName(name; qualifiers = Dict("bound" => "upper"))
    @test PA.read_key_wide(out, upper)[1, label] == dual
    @test PA.read_realized_key_wide(out, upper)[1, label] == dual
    @test PA.read_key_wide(out, PA.DualName(name))[1, label] == dual
end

@testset "a component read selects the subset dataset that holds the component" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_ro_sys; with_subsets = true),
    )
    key = PA.VariableName("PowerAboveMinimumVariable")
    labels = _fixture_labels(test_ro_sys, PSY.ThermalStandard)
    cells = [(1, 1), (1, 2), (2, 1), (2, 2)]
    expected(sign, c) = [
        sign * _fixture_value("PowerAboveMinimumVariable", e, c, h) * FIXTURE_BASE_POWER
        for (e, h) in cells
    ]
    for (subset, sign) in (("north", 1.0), ("south", -1.0))
        for (c, label) in enumerate(_fixture_subset_labels(labels, subset))
            comp = PSY.get_component(PSY.ThermalStandard, test_ro_sys, label)
            @test PA.read_component_output(out, key, comp)[!, label] == expected(sign, c)
        end
    end
    @test sort!(collect(keys(PA._get_axis_ids(out)))) ==
          ["ThermalStandard__north", "ThermalStandard__south"]
    south = PSY.get_component(
        PSY.ThermalStandard, test_ro_sys, first(_fixture_subset_labels(labels, "south")),
    )
    metric = PA.make_component_metric_from_entry("PowerAboveMinimum", key)
    @test get_data_vec(metric(make_selector(south), out)) == expected(-1.0, 1)
end

@testset "a component read throws when no subset dataset holds the component" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_ro_sys; with_subsets = true),
    )
    label = last(_fixture_labels(test_ro_sys, PSY.ThermalStandard))
    comp = PSY.get_component(PSY.ThermalStandard, test_ro_sys, label)
    read_uncovered =
        () -> PA.read_component_output(
            out, PA.VariableName("PowerAboveMinimumVariable"), comp,
        )
    @test_throws NoOutputError read_uncovered()
    msg = _error_message(read_uncovered)
    @test occursin("holds ThermalStandard $label (id $(IS.get_id(comp)))", msg)
    @test occursin("PowerAboveMinimumVariable__ThermalStandard__north (", msg)
    @test occursin("PowerAboveMinimumVariable__ThermalStandard__south (", msg)
end

@testset "a read without a component throws when several datasets match" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_ro_sys; with_subsets = true),
    )
    key = PA.VariableName("PowerAboveMinimumVariable")
    select = () -> PA._select_dataset(out, key, ["ThermalStandard"])
    @test_throws ArgumentError select()
    msg = _error_message(select)
    @test occursin("2 datasets of entry type PowerAboveMinimumVariable", msg)
    @test occursin("PowerAboveMinimumVariable__ThermalStandard__north (", msg)
    @test occursin("PowerAboveMinimumVariable__ThermalStandard__south (", msg)
end

@testset "the key kind must match the container annotation" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys))
    by_name = () -> PA.read_key_wide(out, PA.VariableName("NodalBalanceConstraint__ACBus"))
    @test_throws ArgumentError by_name()
    msg = _error_message(by_name)
    @test occursin("dataset NodalBalanceConstraint__ACBus", msg)
    @test occursin("container duals", msg) && occursin("container variables", msg)
    label = first(_fixture_labels(test_ro_sys, PSY.ACBus))
    bus = PSY.get_component(PSY.ACBus, test_ro_sys, label)
    @test_throws ArgumentError PA.read_component_output(
        out, PA.VariableName("NodalBalanceConstraint"), bus,
    )
    df = PA.read_component_output(out, PA.DualName("NodalBalanceConstraint"), bus)
    @test df[1, label] ==
          _fixture_value("NodalBalanceConstraint", 1, 1, 1) / FIXTURE_BASE_POWER
end

@testset "a dataset without a container annotation reads with any key kind" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys))
    model = PA.get_model(out)
    datasets = IS.get_datasets(model)
    i = findfirst(d -> IS.get_name(d) == "NodalBalanceConstraint__ACBus", datasets)
    annotated = datasets[i]
    datasets[i] = IS.dataset_descriptor(
        IS.get_name(annotated),
        IS.get_entry_type(annotated),
        IS.get_dataset_axes(model, annotated);
        quantity_kind = IS.get_quantity_kind(annotated),
        unit_system = IS.get_unit_system(annotated),
    )
    df = PA.read_key_wide(out, PA.VariableName("NodalBalanceConstraint__ACBus"))
    label = first(_fixture_labels(test_ro_sys, PSY.ACBus))
    @test df[1, label] ==
          _fixture_value("NodalBalanceConstraint", 1, 1, 1) / FIXTURE_BASE_POWER
end

test_ma_sys = multi_axis_system(test_ro_sys)
const MA_STEPS = [(1, 1), (1, 2), (2, 1), (2, 2)]

function _ma_read(axes, axis_data; kwargs...)
    out = load_outputs(
        write_multi_axis_outputs(
            mktempdir(), test_ma_sys, axes, axis_data; kwargs...,
        ),
    )
    return PA.read_key_wide(out, PA.VariableName("MultiAxisVariable__test"))
end

# The cells of `df` in column `name` equal the fixture values of the rows `rows`.
function _ma_column_matches(df, name, rows, steps)
    return df[!, name] ==
           [multi_axis_value(e, rows, h) * FIXTURE_BASE_POWER for (e, h) in steps]
end

@testset "wide read of a two-column component axis" begin
    reserve = PSY.get_component(PSY.OnlineReserve{PSY.ReserveUp}, test_ma_sys, "Reg_Up")
    gens = [
        PSY.get_component(PSY.ThermalStandard, test_ma_sys, n) for
        n in _fixture_labels(test_ma_sys, PSY.ThermalStandard)[1:2]
    ]
    axis, data = multi_axis_component_axis([[reserve, reserve], gens])
    @test IS.axis_name(axis) == "OnlineReserve__ThermalStandard"
    df = _ma_read([axis], Dict(IS.axis_name(axis) => data))
    gen_names = PSY.get_name.(gens)
    @test names(df)[2:end] == ["Reg_Up__$(gen_names[1])", "Reg_Up__$(gen_names[2])"]
    @test df[!, PA.DATETIME_COL] == [FIXTURE_START + Dates.Hour(i) for i in 0:3]
    for (i, name) in enumerate(names(df)[2:end])
        @test _ma_column_matches(df, name, (i,), MA_STEPS)
    end
end

@testset "wide read of a component axis with a label axis" begin
    transformer = PSY.get_component(PSY.ThreeWindingTransformer, test_ma_sys, "T1")
    axis, data = multi_axis_component_axis([[transformer]])
    windings = IS.LabelAxis("winding", ["primary", "secondary", "tertiary"])
    df = _ma_read(
        [axis, windings], Dict(IS.axis_name(axis) => data),
    )
    @test names(df)[2:end] == ["T1__primary", "T1__secondary", "T1__tertiary"]
    # The winding axis is the last of the document axes, so it varies fastest.
    for (j, name) in enumerate(names(df)[2:end])
        @test _ma_column_matches(df, name, (1, j), MA_STEPS)
    end
    df = _ma_read([windings, axis], Dict(IS.axis_name(axis) => data))
    @test names(df)[2:end] == ["primary__T1", "secondary__T1", "tertiary__T1"]
    for (j, name) in enumerate(names(df)[2:end])
        @test _ma_column_matches(df, name, (j, 1), MA_STEPS)
    end
end

@testset "wide read of an aggregate axis" begin
    lines = sort!(
        collect(PSY.get_components(PSY.Line, test_ma_sys)); by = PSY.get_name,
    )
    ids = Int64[IS.get_id(l) for l in lines]
    axis = IS.AggregateAxis("branch_aggregates", 2)
    data = IS.AggregateAxisData(
        ["101_102_double_circuit", "L7"],
        [ids[1:2], ids[3:3]],
        [["Line", "Line"], ["Line"]],
    )
    df = _ma_read([axis], Dict("branch_aggregates" => data))
    @test names(df)[2:end] == ["101_102_double_circuit", "L7"]
    for (i, name) in enumerate(names(df)[2:end])
        @test _ma_column_matches(df, name, (i,), MA_STEPS)
    end
end

@testset "aggregate rows exclude a dataset that also has a label axis" begin
    lines = sort!(
        collect(PSY.get_components(PSY.Line, test_ma_sys)); by = PSY.get_name,
    )
    ids = Int64[IS.get_id(l) for l in lines]
    axis = IS.AggregateAxis("branch_aggregates", 2)
    data = IS.AggregateAxisData(
        ["101_102_double_circuit", "L7"],
        [ids[1:2], ids[3:3]],
        [["Line", "Line"], ["Line"]],
    )
    windings = IS.LabelAxis("winding", ["primary", "secondary"])
    key = PA.VariableName("MultiAxisVariable")
    for (axes, holds) in
        (([axis], true), ([axis, windings], false), ([windings, axis], false))
        out = load_outputs(
            write_multi_axis_outputs(
                mktempdir(), test_ma_sys, axes, Dict("branch_aggregates" => data),
            ),
        )
        model = PA.get_model(out)
        d = only(IS.get_datasets(model))
        @test PA._has_aggregate_rows(model, d, PA.BRANCH_AGGREGATES_AXIS) == holds
        @test !PA._has_aggregate_rows(model, d, PA.SUBNETWORKS_AXIS)
        if holds
            rows = PA._read_aggregate_rows(
                out, key, PA.BRANCH_AGGREGATES_AXIS, nothing, nothing,
            )
            @test rows.members["101_102_double_circuit"] == ids[1:2]
        else
            @test_throws NoOutputError PA._read_aggregate_rows(
                out, key, PA.BRANCH_AGGREGATES_AXIS, nothing, nothing,
            )
        end
    end
end

@testset "wide read of two component axes" begin
    areas = [PSY.get_component(PSY.Area, test_ma_sys, n) for n in ("area1", "area2")]
    outages = sort!(
        collect(
            PSY.get_supplemental_attributes(
                PSY.GeometricDistributionForcedOutage, test_ma_sys,
            ),
        );
        by = IS.get_id,
    )
    area_axis, area_data = multi_axis_component_axis([areas])
    outage_axis, outage_data = multi_axis_component_axis([outages])
    @test IS.axis_name(outage_axis) == "GeometricDistributionForcedOutage"
    df = _ma_read(
        [area_axis, outage_axis],
        Dict(
            IS.axis_name(area_axis) => area_data,
            IS.axis_name(outage_axis) => outage_data,
        ),
    )
    o = [IS.output_label(x) for x in outages]
    # IS returns the dimensions in the reverse of the document axes, so the outage axis,
    # the last document axis, varies fastest. A name joins the rows in document order.
    @test names(df)[2:end] ==
          ["area1__$(o[1])", "area1__$(o[2])", "area2__$(o[1])", "area2__$(o[2])"]
    for (area, outage) in Iterators.product(1:2, 1:2)
        name = "area$(area)__$(o[outage])"
        @test _ma_column_matches(df, name, (area, outage), MA_STEPS)
    end
end

@testset "the price reader finds the column of an outage and aggregate pair" begin
    outages = sort!(
        collect(
            PSY.get_supplemental_attributes(
                PSY.GeometricDistributionForcedOutage, test_ma_sys,
            ),
        );
        by = IS.get_id,
    )
    outage_axis, outage_data = multi_axis_component_axis([outages])
    ids = Int64[IS.get_id(l) for l in PSY.get_components(PSY.Line, test_ma_sys)]
    labels = ["g1", "g2", "g3"]
    aggregate_axis = IS.AggregateAxis("branch_aggregates", 3)
    aggregate_data = IS.AggregateAxisData(
        labels, [ids[1:1], ids[2:2], ids[3:3]], [["Line"], ["Line"], ["Line"]],
    )
    df = _ma_read(
        [outage_axis, aggregate_axis],
        Dict(
            IS.axis_name(outage_axis) => outage_data,
            "branch_aggregates" => aggregate_data,
        ),
    )
    o = [IS.output_label(x) for x in outages]
    for i in eachindex(outages), j in eachindex(labels)
        column = PA._frame_column(i, j, length(labels))
        @test names(df)[column] == "$(o[i])__$(labels[j])"
        @test _ma_column_matches(df, names(df)[column], (i, j), MA_STEPS)
    end
end

@testset "wide read of a multi-axis emulation dataset" begin
    reserve = PSY.get_component(PSY.OnlineReserve{PSY.ReserveUp}, test_ma_sys, "Reg_Up")
    gens = [
        PSY.get_component(PSY.ThermalStandard, test_ma_sys, n) for
        n in _fixture_labels(test_ma_sys, PSY.ThermalStandard)[1:2]
    ]
    axis, data = multi_axis_component_axis([[reserve, reserve], gens])
    windings = IS.LabelAxis("winding", ["primary", "secondary"])
    df = _ma_read(
        [axis, windings], Dict(IS.axis_name(axis) => data);
        model_type = "emulation", horizon = 4,
    )
    g = PSY.get_name.(gens)
    @test names(df)[2:end] ==
          ["Reg_Up__$(g[1])__primary", "Reg_Up__$(g[1])__secondary",
        "Reg_Up__$(g[2])__primary", "Reg_Up__$(g[2])__secondary"]
    @test nrow(df) == 4
    for (i, j) in Iterators.product(1:2, 1:2)
        name = "Reg_Up__$(g[i])__" * ("primary", "secondary")[j]
        @test _ma_column_matches(df, name, (i, j), [(1, h) for h in 1:4])
    end
end

@testset "a dataset with three non-time axes throws and names the dataset" begin
    transformer = PSY.get_component(PSY.ThreeWindingTransformer, test_ma_sys, "T1")
    axis, data = multi_axis_component_axis([[transformer]])
    a = IS.LabelAxis("a", ["x"])
    b = IS.LabelAxis("b", ["y"])
    msg = _error_message(
        () -> _ma_read([axis, a, b], Dict(IS.axis_name(axis) => data)),
    )
    @test occursin("MultiAxisVariable__test", msg) && occursin("model model", msg)
end
