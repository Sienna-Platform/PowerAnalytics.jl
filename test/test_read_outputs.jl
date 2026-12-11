test_ro_sys = PSB.build_system(PSB.PSITestSystems, "c_sys5")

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

module RoOddKeys
import InfrastructureSystems as IS
import InfrastructureOptimizationModels as IOM
struct OddVoltage <: IOM.VariableType end
IOM.output_unit_system(::Type{OddVoltage}) = IS.SU
IOM.quantity_kind(::Type{OddVoltage}) = "Voltage"
end

@testset "to_natural_units throws for an SU kind outside the table" begin
    odd = IOM._dataset_descriptor(
        RoOddKeys.OddVoltage,
        "ACBus",
        "",
        IS.OutputAxis[
            IS.TimeAxis(FIXTURE_START, Dates.Millisecond(3600000), 2),
            IS.ComponentAxis([IS.ComponentAxisColumn("ACBus", true)], 1),
        ],
    )
    @test_throws ArgumentError PA.to_natural_units([1.0], odd, 100.0, "model")
    msg = _error_message(() -> PA.to_natural_units([1.0], odd, 100.0, "model"))
    @test occursin("OddVoltage__ACBus of kind Voltage", msg)
end

@testset "a dual reads in USD/MWh through DualName" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys))
    df = PA.read_key_wide(out, PA.DualName("NodalBalanceConstraint__ACBus"))
    label = first(_fixture_labels(test_ro_sys, PSY.ACBus))
    @test df[1, label] == _fixture_value("NodalBalanceConstraint", 1, 1, 1) / FIXTURE_BASE_POWER
end

@testset "to_natural_units divides an SU price by the base power" begin
    dataset = IOM._dataset_descriptor(
        OutputsFixtureKeys.NodalBalanceConstraint,
        "ACBus",
        "",
        IS.OutputAxis[
            IS.TimeAxis(FIXTURE_START, Dates.Millisecond(3600000), 1),
            IS.ComponentAxis([IS.ComponentAxisColumn("ACBus", true)], 1),
        ],
    )
    columns = [[5989.0], [-1500.0]]
    @test PA.to_natural_units(columns, dataset, 100.0, "model") == [[59.89], [-15.0]]
    @test columns == [[5989.0], [-1500.0]]
    @test PA.to_natural_units([5989.0], dataset, 100.0, "model") == [59.89]
end

@testset "read_key_wide throws when the interval exceeds the horizon" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_ro_sys; interval_steps = 5),
    )
    key = PA.VariableName("ActivePowerVariable__ThermalStandard")
    @test_throws ArgumentError PA.read_key_wide(out, key)
    msg = _error_message(() -> PA.read_key_wide(out, key))
    @test occursin("model model", msg) && occursin("5 hours", lowercase(msg)) ||
          occursin("18000000 milliseconds", msg)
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

@testset "read_key_wide keeps NaN of an unwritten execution" begin
    out = load_outputs(
        write_synthetic_outputs(mktempdir(), test_ro_sys; nan_execution = 2),
    )
    df = PA.read_key_wide(out, PA.VariableName("ActivePowerVariable__ThermalStandard"))
    label = first(_fixture_labels(test_ro_sys, PSY.ThermalStandard))
    @test all(isnan, df[3:4, label])
    @test !any(iszero, df[3:4, label])
    @test !any(isnan, df[1:2, label])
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
    dataset = IOM._dataset_descriptor(
        OutputsFixtureKeys.ActivePowerVariable,
        "ThermalStandard",
        "",
        IS.OutputAxis[
            IS.TimeAxis(FIXTURE_START, Dates.Millisecond(3600000), 1),
            IS.ComponentAxis([IS.ComponentAxisColumn("ThermalStandard", true)], 1),
        ],
    )
    columns = [[1.0], [2.0]]
    scaled = PA.to_natural_units(columns, dataset, 100.0, "model")
    @test scaled == [[100.0], [200.0]]
    @test columns == [[1.0], [2.0]]
    @test PA.to_natural_units(Int[1, 2], dataset, 2.5, "model") == [2.5, 5.0]
end

@testset "read_key_wide reads NU values from a model without base_power" begin
    dir = write_synthetic_outputs(mktempdir(), test_ro_sys; with_base_power = false)
    out = load_outputs(dir)
    df = PA.read_key_wide(
        out, PA.ExpressionName("ProductionCostExpression__ThermalStandard"),
    )
    label = first(_fixture_labels(test_ro_sys, PSY.ThermalStandard))
    @test df[1, label] == _fixture_value("ProductionCostExpression", 1, 1, 1)
    @test_throws ArgumentError PA.read_key_wide(
        out, PA.VariableName("ActivePowerVariable__ThermalStandard"),
    )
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
    @test length(PA._get_wide_frames(out)) == 1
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

@testset "the metric factories reject an entry type" begin
    @test_throws MethodError PA.make_component_metric_from_entry(
        "x", OutputsFixtureKeys.ActivePowerVariable,
    )
    @test_throws MethodError PA.make_system_indexed_metric(
        "x", OutputsFixtureKeys.ActivePowerVariable,
    )
end

@testset "write_synthetic_outputs rejects nan_execution for an emulation model" begin
    @test_throws ArgumentError write_synthetic_outputs(
        mktempdir(), test_ro_sys; model_type = "emulation", nan_execution = 1,
    )
end

@testset "read_component_output throws NoOutputError for a missing dataset" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys))
    thermal = first(PSY.get_components(PSY.ThermalStandard, test_ro_sys))
    bus = first(PSY.get_components(PSY.ACBus, test_ro_sys))
    read_thermal =
        () -> PA.read_component_output(out, PA.VariableName("StartVariable"), thermal)
    @test_throws NoOutputError read_thermal()
    @test occursin("StartVariable__ThermalStandard", _error_message(read_thermal))
    read_slack =
        () -> PA.read_system_indexed_output(
            out, PA.VariableName("SystemBalanceSlackUp"), bus,
        )
    @test_throws NoOutputError read_slack()
    @test occursin("SystemBalanceSlackUp__System", _error_message(read_slack))
end

@testset "new metrics read their own dataset" begin
    out = load_outputs(write_synthetic_outputs(mktempdir(), test_ro_sys))
    thermal = first(PSY.get_components(PSY.ThermalStandard, test_ro_sys))
    bus = first(PSY.get_components(PSY.ACBus, test_ro_sys))
    cases = [
        (PA.Metrics.calc_system_slack_down, bus, "SystemBalanceSlackDown__System"),
        (
            PA.Metrics.calc_active_power_in_forecast, thermal,
            "ActivePowerInTimeSeriesParameter__ThermalStandard",
        ),
        (
            PA.Metrics.calc_active_power_out_forecast, thermal,
            "ActivePowerOutTimeSeriesParameter__ThermalStandard",
        ),
        (PA.Metrics.calc_power_output, thermal, "PowerOutput__ThermalStandard"),
    ]
    for (metric, comp, dataset_name) in cases
        run = () -> metric(make_selector(comp), out)
        @test_throws NoOutputError run()
        @test occursin(dataset_name, _error_message(run))
    end
end
